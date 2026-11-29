#if os(iOS) || os(tvOS)
#if !ULTRA_TUI_BACKEND
import UIKit
import UltraCore

@MainActor
@available(iOS 13.0, tvOS 13.0, *)
protocol _IOSWindowTabSceneRuntime: AnyWindowTabGroup {
    @available(iOS 13.0, tvOS 13.0, *)
    func connect(
        scene: UIWindowScene,
        session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UIWindow?
    func restorationActivity(for sessionIdentifier: String) -> NSUserActivity?
    func disconnect(sessionIdentifier: String)
    func discard(sessionIdentifier: String)
}

@MainActor
protocol _IOSWindowTabSingleWindowRuntime: AnyWindowTabGroup {
    func makeSingleWindow() -> UIWindow?
}

enum _IOSWindowTabSceneIdentity {
    case absent
    case identified(UUID)
    case malformed(String)
}

/// A UIKit scene-backed realization of the common logical tab layout.
///
/// Native sessions and hosts are reconciliation state. WindowTabLayout
/// remains the only desired presentation layout.
@MainActor
public final class WindowTabGroup<Id: Hashable>: AppBuilderContent, AnyWindowTabGroup,
    WindowTabGroupRuntime {
    private static var activityType: String { "com.swiftstream.Ultra.WindowTabGroup" }
    private static var legacyGroupIdKey: String { "Ultra.WindowTabGroup.groupID" }
    private static var windowIdKey: String { "Ultra.WindowTabGroup.windowId" }

    public var appBuilderContent: AppBuilderItem { .windowTabGroup(self) }
    public let layoutState: UState<WindowTabLayout<Id>>
    public private(set) var materializationStates: [UUID: WindowTabMaterializationState] = [:]

    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var tabs: [AnyHashable: AnyWindowTab] = [:]
    private var tabRegistrationOrder: [AnyHashable] = []
    private var tabOwnership = _WindowTabOwnershipRegistry()
    private var collections: [AnyWindowTabCollection] = []
    private var emptyWindowContent: ((UUID) -> BodyBuilder.Result)?
    private var hosts: [UUID: WindowTabHost] = [:]
    private var sessionToWindowId: [String: UUID] = [:]
    private var windowIdToSessionIdentifier: [UUID: String] = [:]
    private var windowIdToSession: [UUID: AnyObject] = [:]
    private var activationRequestTokens: [UUID: UUID] = [:]
    private var onEventHandler: ((WindowTabGroupEvent) -> Void)?
    private var onCloseRequestHandler: ((Id, UUID) -> WindowTabCloseDecision)?
    private var activated = false
    private var isApplyingLayout = false
    private var initialConnectionProcessed = false
    private var bootstrapConsumed = false
    var multipleScenesSupportedOverride: Bool?
    var activationRequestOverride: ((NSUserActivity, @escaping (Error) -> Void) -> Void)?
    var destructionRequestOverride: ((String, @escaping (Error) -> Void) -> Void)?

    private init(
        _ layout: UState<WindowTabLayout<Id>>,
        content: @escaping WindowTabBuilder.Block,
        emptyWindowContent: ((UUID) -> BodyBuilder.Result)?
    ) {
        layoutState = layout
        self.emptyWindowContent = emptyWindowContent
        process(content().windowTabBuilderItem)
        installLayoutListener()
    }

    public convenience init(
        _ layout: WindowTabLayout<Id>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        self.init(UState(wrappedValue: layout), content: content, emptyWindowContent: nil)
    }

    public convenience init(
        _ layout: UState<WindowTabLayout<Id>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        self.init(layout, content: content, emptyWindowContent: nil)
    }

    public convenience init(
        _ layout: WindowTabLayout<Id>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block,
        @BodyBuilder emptyWindow: @escaping (UUID) -> BodyBuilder.Result
    ) {
        self.init(
            UState(wrappedValue: layout),
            content: content,
            emptyWindowContent: emptyWindow
        )
    }

    public convenience init(
        _ layout: UState<WindowTabLayout<Id>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block,
        @BodyBuilder emptyWindow: @escaping (UUID) -> BodyBuilder.Result
    ) {
        self.init(layout, content: content, emptyWindowContent: emptyWindow)
    }

    /// Starts reconciliation after the root is parsed by AppBuilder.
    public func activate() {
        guard !activated else { return }
        activated = true
        normalizeLayoutToRegisteredTabs()
        layoutState.wrappedValue.windows.forEach { group in
            if materializationStates[group.id] == nil {
                setMaterializationState(.unrequested, for: group.id)
            }
        }
        if !supportsMultipleScenes {
            let primary = layoutState.wrappedValue.activeWindowId
                ?? layoutState.wrappedValue.windows.first?.id
            layoutState.wrappedValue.windows
                .filter { $0.id != primary }
                .forEach { setMaterializationState(.unsupported(reason: .multipleScenesUnavailable), for: $0.id) }
        }
        updateHosts()
    }

    /// Reads the current native materialization state for a logical window.
    public func materializationState(for windowId: UUID) -> WindowTabMaterializationState? {
        guard layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
            return nil
        }
        return materializationStates[windowId] ?? .unrequested
    }

    /// Observes typed native materialization and scene lifecycle events.
    @discardableResult
    public func onMaterializationEvent(
        _ handler: @escaping (WindowTabGroupEvent) -> Void
    ) -> Self {
        onEventHandler = handler
        return self
    }

    /// Handles a portable close request that has no native UIKit close control.
    @discardableResult
    public func onCloseRequest(
        _ handler: @escaping (_ tabId: Id, _ windowId: UUID) -> WindowTabCloseDecision
    ) -> Self {
        onCloseRequestHandler = handler
        return self
    }

    /// Selects a tab in the group containing its stable identity.
    @discardableResult
    public func selectTab(_ id: Id) -> Self {
        let layout = layoutState.wrappedValue
        guard layout.window(containing: id) != nil else { return self }
        replaceLayout(layout.selecting(id))
        return self
    }

    /// Selects a tab only when it belongs to the supplied logical window.
    @discardableResult
    public func selectTab(_ id: Id, in windowId: UUID) -> Self {
        guard layoutState.wrappedValue.windows.contains(where: {
            $0.id == windowId && $0.tabIds.contains(id)
        }) else { return self }
        return selectTab(id)
    }

    /// Moves a tab within or between logical windows.
    @discardableResult
    public func moveTab(_ id: Id, to windowId: UUID, at index: Int) -> Self {
        replaceLayout(layoutState.wrappedValue.moving(id, to: windowId, at: index))
        return self
    }

    /// Moves a tab only when it currently belongs to the supplied source group.
    @discardableResult
    public func moveTab(
        _ id: Id,
        from sourceWindowId: UUID,
        to targetWindowId: UUID,
        at index: Int
    ) -> Self {
        guard layoutState.wrappedValue.windows.contains(where: {
            $0.id == sourceWindowId && $0.tabIds.contains(id)
        }) else { return self }
        return moveTab(id, to: targetWindowId, at: index)
    }

    /// Detaches a tab into a new logical window and requests native materialization.
    @discardableResult
    public func detachTab(_ id: Id, into newWindowId: UUID = UUID()) -> Self {
        replaceLayout(layoutState.wrappedValue.detaching(id, newWindowId: newWindowId))
        return self
    }

    /// Detaches a tab only when it belongs to the supplied source group.
    @discardableResult
    public func detachTab(
        _ id: Id,
        from sourceWindowId: UUID,
        into newWindowId: UUID = UUID()
    ) -> Self {
        guard layoutState.wrappedValue.windows.contains(where: {
            $0.id == sourceWindowId && $0.tabIds.contains(id)
        }) else { return self }
        return detachTab(id, into: newWindowId)
    }

    /// Merges one logical window into another.
    @discardableResult
    public func mergeWindow(_ windowId: UUID, into targetWindowId: UUID) -> Self {
        replaceLayout(layoutState.wrappedValue.merging(window: windowId, into: targetWindowId))
        return self
    }

    /// Requests a policy-aware close for a stable tab identity.
    @discardableResult
    public func requestCloseTab(_ id: Id) -> Self {
        guard let tab = tabs[AnyHashable(id)],
              tab.closeAllowed,
              let group = layoutState.wrappedValue.window(containing: id) else {
            return self
        }
        switch onCloseRequestHandler?(id, group.id) ?? .allow {
        case .handled, .deny:
            return self
        case .allow:
            removePresentationTab(AnyHashable(id))
        }
        return self
    }

    /// Requests a policy-aware close only when the tab belongs to the supplied group.
    @discardableResult
    public func requestCloseTab(_ id: Id, in windowId: UUID) -> Self {
        guard layoutState.wrappedValue.windows.contains(where: {
            $0.id == windowId && $0.tabIds.contains(id)
        }) else { return self }
        return requestCloseTab(id)
    }

    /// Makes one explicit, idempotent attempt to materialize a logical window.
    @discardableResult
    public func retryMaterialization(for windowId: UUID) -> WindowTabRetryOutcome {
        guard layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
            return .windowNotFound
        }
        switch materializationStates[windowId] ?? .unrequested {
        case .pending:
            return .alreadyPending
        case .materialized:
            return .alreadyMaterialized
        case .materializedSingleWindow:
            return .alreadyMaterialized
        case .materializedNative:
            return .alreadyMaterialized
        case .unrequested, .failed, .unsupported:
            return requestMaterialization(for: windowId)
        }
    }

    public func register(tab: AnyWindowTab) {
        let id = tab.anyId
        do {
            try tabOwnership.validateDirectRegistration(id)
        } catch {
            preconditionFailure("WindowTabGroup received a tab Id already owned in this root: \(error)")
        }
        register(tab: tab, ownedBy: .direct)
    }

    private func register(tab: AnyWindowTab, ownedBy owner: _WindowTabOwnershipRegistry.Owner) {
        let id = tab.anyId
        tabs[id] = tab
        tabOwnership.claim(id, for: owner)
        tabRegistrationOrder.append(id)
        if let metadataOwner = tab as? _IOSWindowTabMetadataOwner {
            metadataOwner.metadataDidChange = { [weak self] in
                self?.updateHosts(containing: id)
            }
        }
    }

    public func attach(collection: AnyWindowTabCollection) {
        guard !collections.contains(where: { $0 === collection }) else { return }
        let snapshot = collection.currentTabs
        do {
            try tabOwnership.validateCollectionSnapshot(snapshot, from: collection, registeredTabs: tabs)
        } catch {
            preconditionFailure("WindowTabGroup rejected a collection tab ownership conflict: \(error)")
        }
        collections.append(collection)
        let owner = _WindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collection))
        for (id, tab) in snapshot where tabOwnership.owner(for: id) == nil {
            register(tab: tab, ownedBy: owner)
        }
    }

    public func collectionDidChange(
        _ collection: AnyWindowTabCollection,
        oldIds: [AnyHashable],
        newIds: [AnyHashable],
        moves: [WindowTabMove]
    ) {
        _ = newIds
        _ = moves
        let snapshot = collection.currentTabs
        do {
            try tabOwnership.validateCollectionSnapshot(snapshot, from: collection, registeredTabs: tabs)
        } catch {
            preconditionFailure("WindowTabGroup rejected a collection tab ownership conflict: \(error)")
        }

        let owner = _WindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collection))
        let currentIds = snapshot.map(\.0)
        let removed = Set(oldIds).subtracting(currentIds)
        for id in removed where tabOwnership.owner(for: id) == owner {
            _ = unregisterTab(id, ownedBy: owner)
        }
        for (id, tab) in snapshot where tabOwnership.owner(for: id) == nil {
            register(tab: tab, ownedBy: owner)
        }
        normalizeLayoutToRegisteredTabs()
        reorderLayout(for: currentIds)
        updateHosts()
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func connect(
        scene: UIWindowScene,
        session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UIWindow? {
        let sessionIdentifier = session.persistentIdentifier
        let windowId: UUID
        if let existingWindowId = sessionToWindowId[sessionIdentifier] {
            guard layoutState.wrappedValue.windows.contains(where: { $0.id == existingWindowId }) else {
                handleOrphan(session, reason: .windowNoLongerExists(existingWindowId))
                return nil
            }
            windowId = existingWindowId
        } else {
            let isInitialConnection = !initialConnectionProcessed
            switch incomingIdentity(for: session, scene: scene, options: options) {
            case .identified(let restoredWindowId):
                guard layoutState.wrappedValue.windows.contains(where: { $0.id == restoredWindowId }) else {
                    handleOrphan(session, reason: .restorationMappingFailed("Unknown logical window \(restoredWindowId.uuidString)"))
                    return nil
                }
                windowId = restoredWindowId
            case .malformed(let reason):
                handleOrphan(session, reason: .restorationMappingFailed(reason))
                return nil
            case .absent:
                guard let bootstrapId = bootstrapWindowId(
                    isInitialConnection: isInitialConnection,
                    isRestoration: session.stateRestorationActivity != nil
                ) else {
                    handleOrphan(
                        session,
                        reason: .restorationMappingFailed("No logical window mapping for native session")
                    )
                    return nil
                }
                windowId = bootstrapId
            }
            initialConnectionProcessed = true
        }

        guard let group = layoutState.wrappedValue.windows.first(where: { $0.id == windowId }) else {
            handleOrphan(session, reason: .windowNoLongerExists(windowId))
            return nil
        }
        if let failure = bindSessionIdentifier(sessionIdentifier, to: windowId) {
            handleOrphan(session, reason: failure)
            return nil
        }

        windowIdToSession[windowId] = session
        let host = host(for: group)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        scene.userActivity = makeActivity(for: windowId)
        initialConnectionProcessed = true
        markSessionConnected(sessionIdentifier, to: windowId)
        ensureUnrequestedGroupsMaterialize(excluding: windowId)
        return window
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func restorationActivity(for sessionIdentifier: String) -> NSUserActivity? {
        guard let windowId = sessionToWindowId[sessionIdentifier] else { return nil }
        return makeActivity(for: windowId)
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func disconnect(sessionIdentifier: String) {
        guard let windowId = sessionToWindowId[sessionIdentifier],
              layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
            return
        }
        setMaterializationState(
            .materialized(
                sessionIdentifier: sessionIdentifier,
                connection: .disconnected
            ),
            for: windowId
        )
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func discard(sessionIdentifier: String) {
        guard let windowId = sessionToWindowId.removeValue(forKey: sessionIdentifier) else { return }
        windowIdToSessionIdentifier.removeValue(forKey: windowId)
        windowIdToSession.removeValue(forKey: windowId)
        guard let window = layoutState.wrappedValue.windows.first(where: { $0.id == windowId }) else { return }
        if let host = hosts[windowId] {
            host.update(tabs: [], selectedId: nil)
        }
        hosts.removeValue(forKey: windowId)
        materializationStates.removeValue(forKey: windowId)
        onEventHandler?(.windowDiscarded(windowId: windowId, sessionIdentifier: sessionIdentifier))

        for id in window.tabIds {
            let anyId = AnyHashable(id)
            if let owner = tabOwnership.owner(for: anyId) {
                removeSourceItem(for: anyId, ownedBy: owner)
                _ = unregisterTab(anyId, ownedBy: owner)
            }
        }
        replaceLayout(layoutState.wrappedValue.removingWindow(windowId), removeMissingSourceItems: false)
    }

    func makeSingleWindow() -> UIWindow? {
        let layout = layoutState.wrappedValue
        let primaryId = layout.activeWindowId ?? layout.windows.first?.id
        guard let group = layout.windows.first(where: { $0.id == primaryId }) else { return nil }
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = host(for: group)
        initialConnectionProcessed = true
        window.makeKeyAndVisible()
        setMaterializationState(
            .materializedSingleWindow(connection: .connected),
            for: group.id
        )
        layoutState.wrappedValue.windows
            .filter { $0.id != group.id }
            .forEach { setMaterializationState(.unsupported(reason: .multipleScenesUnavailable), for: $0.id) }
        return window
    }

    private var deterministicBootstrapWindowId: UUID? {
        let layout = layoutState.wrappedValue
        if let active = layout.activeWindowId,
           layout.windows.contains(where: { $0.id == active }) {
            return active
        }
        return layout.windows.first?.id
    }

    func bootstrapWindowId(isInitialConnection: Bool, isRestoration: Bool) -> UUID? {
        guard isInitialConnection, !isRestoration, !bootstrapConsumed,
              let windowId = deterministicBootstrapWindowId else {
            return nil
        }
        bootstrapConsumed = true
        return windowId
    }

    func bindSessionIdentifier(
        _ sessionIdentifier: String,
        to windowId: UUID
    ) -> WindowTabMaterializationFailure? {
        guard layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
            return .windowNoLongerExists(windowId)
        }
        if let mappedWindowId = sessionToWindowId[sessionIdentifier], mappedWindowId != windowId {
            return .restorationMappingFailed("Native session already maps to another logical window")
        }
        if let mappedSessionIdentifier = windowIdToSessionIdentifier[windowId],
           mappedSessionIdentifier != sessionIdentifier {
            return .restorationMappingFailed("Logical window already maps to another native session")
        }
        sessionToWindowId[sessionIdentifier] = windowId
        windowIdToSessionIdentifier[windowId] = sessionIdentifier
        return nil
    }

    func markSessionConnected(_ sessionIdentifier: String, to windowId: UUID) {
        guard sessionToWindowId[sessionIdentifier] == windowId,
              layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
            return
        }
        activationRequestTokens.removeValue(forKey: windowId)
        setMaterializationState(
            .materialized(sessionIdentifier: sessionIdentifier, connection: .connected),
            for: windowId
        )
    }

    private var supportsMultipleScenes: Bool {
        if let multipleScenesSupportedOverride {
            return multipleScenesSupportedOverride
        }
        #if os(iOS)
        guard #available(iOS 13.0, *) else { return false }
        let manifest = Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any]
        return manifest?["UIApplicationSupportsMultipleScenes"] as? Bool == true
        #else
        return false
        #endif
    }

    private func requestMaterialization(for windowId: UUID) -> WindowTabRetryOutcome {
        guard layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
            return .windowNotFound
        }
        let currentState = materializationStates[windowId] ?? .unrequested
        if case .pending = currentState { return .alreadyPending }
        if case .materialized = currentState { return .alreadyMaterialized }
        if case .materializedSingleWindow = currentState { return .alreadyMaterialized }
        if case .materializedNative = currentState { return .alreadyMaterialized }

        guard supportsMultipleScenes else {
            let reason = WindowTabMaterializationFailure.multipleScenesUnavailable
            setMaterializationState(.unsupported(reason: reason), for: windowId)
            return .unsupported(reason: reason)
        }
        guard #available(iOS 13.0, tvOS 13.0, *) else {
            let reason = WindowTabMaterializationFailure.multipleScenesUnavailable
            setMaterializationState(.unsupported(reason: reason), for: windowId)
            return .unsupported(reason: reason)
        }

        let requestToken = UUID()
        activationRequestTokens[windowId] = requestToken
        setMaterializationState(.pending, for: windowId)
        let activity = makeActivity(for: windowId)
        let failureHandler: (Error) -> Void = { [weak self] error in
            Task { @MainActor in
                guard let self,
                      self.activationRequestTokens[windowId] == requestToken,
                      self.layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
                    return
                }
                self.activationRequestTokens.removeValue(forKey: windowId)
                if #available(iOS 13.0, tvOS 13.0, *),
                   self.sessionToWindowId.values.contains(windowId) {
                    return
                }
                self.setMaterializationState(
                    .failed(reason: .activationFailed(String(describing: error))),
                    for: windowId
                )
            }
        }
        if let activationRequestOverride {
            activationRequestOverride(activity, failureHandler)
        } else {
            UIApplication.shared.requestSceneSessionActivation(
                nil,
                userActivity: activity,
                options: nil,
                errorHandler: failureHandler
            )
        }
        return .requested
    }

    private func ensureUnrequestedGroupsMaterialize(excluding connectedWindowId: UUID) {
        guard initialConnectionProcessed else { return }
        for group in layoutState.wrappedValue.windows where group.id != connectedWindowId {
            guard case .unrequested = materializationStates[group.id] ?? .unrequested else { continue }
            _ = requestMaterialization(for: group.id)
        }
    }

    @available(iOS 13.0, tvOS 13.0, *)
    private func incomingIdentity(
        for session: UISceneSession,
        scene: UIWindowScene,
        options: UIScene.ConnectionOptions
    ) -> _IOSWindowTabSceneIdentity {
        resolveIncomingIdentity(
            restorationActivity: session.stateRestorationActivity,
            sceneActivity: scene.userActivity,
            optionsActivities: Array(options.userActivities)
        )
    }

    func resolveIncomingIdentity(
        restorationActivity: NSUserActivity?,
        sceneActivity: NSUserActivity?,
        optionsActivities: [NSUserActivity]
    ) -> _IOSWindowTabSceneIdentity {
        var activities: [NSUserActivity] = []
        if let restorationActivity { activities.append(restorationActivity) }
        if let sceneActivity, sceneActivity.activityType == Self.activityType {
            activities.append(sceneActivity)
        }
        activities.append(contentsOf: optionsActivities.filter { $0.activityType == Self.activityType })
        guard !activities.isEmpty else {
            return restorationActivity == nil ? .absent : .malformed("Restoration activity has no WindowTabGroup identity")
        }

        var windowIds: Set<UUID> = []
        for activity in activities {
            guard activity.activityType == Self.activityType,
                  let windowId = resolvedWindowId(in: activity) else {
                return .malformed("WindowTabGroup restoration activity has an invalid Window.id")
            }
            windowIds.insert(windowId)
        }
        guard windowIds.count == 1, let windowId = windowIds.first else {
            return .malformed("Conflicting WindowTabGroup restoration identities")
        }
        return .identified(windowId)
    }

    private func resolvedWindowId(in activity: NSUserActivity) -> UUID? {
        guard let userInfo = activity.userInfo else { return nil }
        let recognizedKeys = [Self.legacyGroupIdKey, Self.windowIdKey]
        let presentKeys = recognizedKeys.filter { userInfo.keys.contains($0) }
        guard !presentKeys.isEmpty else { return nil }

        var resolvedIds: Set<UUID> = []
        for key in presentKeys {
            guard let raw = userInfo[key] as? String,
                  let windowId = UUID(uuidString: raw) else {
                return nil
            }
            resolvedIds.insert(windowId)
        }
        guard resolvedIds.count == 1 else { return nil }
        return resolvedIds.first
    }

    private func makeActivity(for windowId: UUID) -> NSUserActivity {
        let activity = NSUserActivity(activityType: Self.activityType)
        activity.userInfo = [Self.legacyGroupIdKey: windowId.uuidString]
        activity.title = "Ultra WindowTabGroup \(windowId.uuidString)"
        return activity
    }

    @available(iOS 13.0, tvOS 13.0, *)
    private func handleOrphan(_ session: UISceneSession, reason: WindowTabMaterializationFailure) {
        let sessionIdentifier = session.persistentIdentifier
        onEventHandler?(.orphanSession(sessionIdentifier: sessionIdentifier, reason: reason))
        destroy(session: session)
    }

    @available(iOS 13.0, tvOS 13.0, *)
    private func destroy(session: UISceneSession) {
        let failureHandler: (Error) -> Void = { [weak self] error in
            Task { @MainActor in
                self?.onEventHandler?(
                    .orphanSession(
                        sessionIdentifier: session.persistentIdentifier,
                        reason: .sceneDestructionFailed(String(describing: error))
                    )
                )
            }
        }
        if let destructionRequestOverride {
            destructionRequestOverride(session.persistentIdentifier, failureHandler)
        } else {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil, errorHandler: failureHandler)
        }
    }

    private func host(for group: WindowTabLayout<Id>.Window) -> WindowTabHost {
        let host: WindowTabHost
        if let existing = hosts[group.id] {
            host = existing
        } else {
            let emptyControllerFactory: (() -> UIViewController)?
            if let emptyWindowContent {
                emptyControllerFactory = {
                    ViewController { emptyWindowContent(group.id) }
                }
            } else {
                emptyControllerFactory = nil
            }
            host = WindowTabHost(
                windowId: group.id,
                emptyWindowContent: emptyControllerFactory
            )
        }
        hosts[group.id] = host
        host.onSelectTab = { [weak self] anyId in
            guard let self,
                  let id = anyId.base as? Id,
                  self.layoutState.wrappedValue.windows.contains(where: {
                      $0.id == group.id && $0.tabIds.contains(id)
                  }) else {
                return
            }
            self.selectTab(id, in: group.id)
        }
        let tabs = group.tabIds.compactMap { id -> (AnyHashable, AnyWindowTab)? in
            let anyId = AnyHashable(id)
            guard let tab = self.tabs[anyId] else { return nil }
            return (anyId, tab)
        }
        host.update(tabs: tabs, selectedId: group.selectedTabId.map(AnyHashable.init))
        return host
    }

    private func updateHosts(containing tabId: AnyHashable? = nil) {
        for group in layoutState.wrappedValue.windows {
            if let tabId, !group.tabIds.contains(where: { AnyHashable($0) == tabId }) { continue }
            guard let host = hosts[group.id] else { continue }
            let tabs = group.tabIds.compactMap { id -> (AnyHashable, AnyWindowTab)? in
                let anyId = AnyHashable(id)
                guard let tab = self.tabs[anyId] else { return nil }
                return (anyId, tab)
            }
            host.update(tabs: tabs, selectedId: group.selectedTabId.map(AnyHashable.init))
        }
    }

    private func process(_ item: WindowTabBuilderItem) {
        switch item {
        case .none:
            break
        case .tab(let tab):
            register(tab: tab)
        case .collection(let collection):
            collection.install(into: self)
        case .items(let items):
            items.forEach(process)
        }
    }

    private func installLayoutListener() {
        layoutState.listen { [weak self] old, new in
            guard let self, !self.isApplyingLayout else { return }
            self.layoutDidChange(from: old, to: new, removeMissingSourceItems: false)
            self.normalizeLayoutToRegisteredTabs()
        }.hold(in: stateBindingHolder)
    }

    private func replaceLayout(
        _ layout: WindowTabLayout<Id>,
        removeMissingSourceItems: Bool = false
    ) {
        let old = layoutState.wrappedValue
        guard old != layout else { return }
        isApplyingLayout = true
        layoutState.wrappedValue = layout
        isApplyingLayout = false
        layoutDidChange(from: old, to: layout, removeMissingSourceItems: removeMissingSourceItems)
    }

    private func layoutDidChange(
        from old: WindowTabLayout<Id>,
        to new: WindowTabLayout<Id>,
        removeMissingSourceItems: Bool
    ) {
        let oldWindowIds = Set(old.windows.map(\.id))
        let newWindowIds = Set(new.windows.map(\.id))
        for windowId in oldWindowIds.subtracting(newWindowIds) {
            activationRequestTokens.removeValue(forKey: windowId)
            if #available(iOS 13.0, tvOS 13.0, *) {
                removeNativeMapping(for: windowId)
            }
            materializationStates.removeValue(forKey: windowId)
            if let host = hosts[windowId] {
                host.update(tabs: [], selectedId: nil)
            }
            hosts.removeValue(forKey: windowId)
        }

        let newTabIds = Set(new.tabIds.map { AnyHashable($0) })
        let removedTabIds = old.tabIds.map { AnyHashable($0) }.filter { !newTabIds.contains($0) }
        for anyId in removedTabIds {
            if removeMissingSourceItems {
                if let owner = tabOwnership.owner(for: anyId) {
                    removeSourceItem(for: anyId, ownedBy: owner)
                    _ = unregisterTab(anyId, ownedBy: owner)
                }
            }
        }

        for group in new.windows where materializationStates[group.id] == nil {
            setMaterializationState(.unrequested, for: group.id)
        }
        updateHosts()
        for windowId in newWindowIds.subtracting(oldWindowIds) {
            if activated && initialConnectionProcessed {
                _ = requestMaterialization(for: windowId)
            }
        }
    }

    private func normalizeLayoutToRegisteredTabs() {
        let current = layoutState.wrappedValue
        let registered = tabRegistrationOrder.compactMap { id -> Id? in
            guard tabs[id] != nil else { return nil }
            return id.base as? Id
        }
        let normalized = current.normalizingRegisteredTabs(registered)
        if normalized != current {
            replaceLayout(normalized, removeMissingSourceItems: false)
        }
    }

    private func reorderLayout(for collectionIds: [AnyHashable]) {
        guard !collectionIds.isEmpty else { return }
        let sourceOrder = Dictionary(
            uniqueKeysWithValues: collectionIds.enumerated().map { ($0.element, $0.offset) }
        )
        let current = layoutState.wrappedValue
        let windows = current.windows.map { window -> WindowTabLayout<Id>.Window in
            let ids = window.tabIds.sorted {
                (sourceOrder[AnyHashable($0)] ?? Int.max) < (sourceOrder[AnyHashable($1)] ?? Int.max)
            }
            let selectedTabId = window.selectedTabId.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            return .init(
                id: window.id,
                tabIds: ids,
                selectedTabId: selectedTabId
            )
        }
        guard windows != current.windows else { return }
        replaceLayout(
            WindowTabLayout(windows: windows, activeWindowId: current.activeWindowId),
            removeMissingSourceItems: false
        )
    }

    private func removePresentationTab(_ id: AnyHashable) {
        guard let typedId = id.base as? Id else { return }
        guard let owner = tabOwnership.owner(for: id) else { return }
        removeSourceItem(for: id, ownedBy: owner)
        _ = unregisterTab(id, ownedBy: owner)
        replaceLayout(layoutState.wrappedValue.removing(typedId), removeMissingSourceItems: false)
    }

    private func unregisterTab(
        _ id: AnyHashable,
        ownedBy owner: _WindowTabOwnershipRegistry.Owner
    ) -> AnyWindowTab? {
        guard tabOwnership.owner(for: id) == owner,
              let tab = tabs.removeValue(forKey: id) else { return nil }
        precondition(tabOwnership.remove(id, ownedBy: owner), "WindowTabGroup tab ownership was lost")
        tabRegistrationOrder.removeAll { $0 == id }
        if let metadataOwner = tab as? _IOSWindowTabMetadataOwner {
            metadataOwner.metadataDidChange = nil
        }
        return tab
    }

    private func removeSourceItem(
        for id: AnyHashable,
        ownedBy owner: _WindowTabOwnershipRegistry.Owner
    ) {
        guard case .collection(let collectionId) = owner,
              let collection = collections.first(where: { ObjectIdentifier($0) == collectionId }) else {
            return
        }
        collection.removeSourceItem(with: id)
    }

    @available(iOS 13.0, tvOS 13.0, *)
    private func removeNativeMapping(for windowId: UUID) {
        if let sessionIdentifier = windowIdToSessionIdentifier.removeValue(forKey: windowId) {
            sessionToWindowId.removeValue(forKey: sessionIdentifier)
        }
        guard let storedSession = windowIdToSession.removeValue(forKey: windowId),
              let session = storedSession as? UISceneSession else { return }
        destroy(session: session)
    }

    private func setMaterializationState(
        _ state: WindowTabMaterializationState,
        for windowId: UUID
    ) {
        guard materializationStates[windowId] != state else { return }
        materializationStates[windowId] = state
        onEventHandler?(.materializationChanged(windowId: windowId, state: state))
    }
}

@available(iOS 13.0, tvOS 13.0, *)
extension WindowTabGroup: _IOSWindowTabSceneRuntime {}

extension WindowTabGroup: _IOSWindowTabSingleWindowRuntime {}
#endif
#endif
