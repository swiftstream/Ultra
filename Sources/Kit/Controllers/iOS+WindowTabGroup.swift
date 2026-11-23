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

/// A UIKit scene-backed realization of the common logical tab topology.
///
/// Native sessions and hosts are reconciliation state. WindowTabTopology
/// remains the only desired presentation topology.
@MainActor
public final class WindowTabGroup<ID: Hashable>: AppBuilderContent, AnyWindowTabGroup,
    WindowTabGroupRuntime {
    private static var activityType: String { "com.swiftstream.Ultra.WindowTabGroup" }
    private static var groupIDKey: String { "Ultra.WindowTabGroup.groupID" }

    public var appBuilderContent: AppBuilderItem { .windowTabGroup(self) }
    public let topologyState: UState<WindowTabTopology<ID>>
    public private(set) var materializationStates: [UUID: WindowTabMaterializationState] = [:]

    private let stateBindingHolder = TempStatesHolder()
    private var tabs: [AnyHashable: AnyWindowTab] = [:]
    private var tabRegistrationOrder: [AnyHashable] = []
    private var collections: [AnyWindowTabCollection] = []
    private var hosts: [UUID: WindowTabHost] = [:]
    private var sessionToGroupID: [String: UUID] = [:]
    private var groupIDToSessionIdentifier: [UUID: String] = [:]
    private var groupIDToSession: [UUID: AnyObject] = [:]
    private var activationRequestTokens: [UUID: UUID] = [:]
    private var onEventHandler: ((WindowTabGroupEvent) -> Void)?
    private var onCloseRequestHandler: ((ID, UUID) -> WindowTabCloseDecision)?
    private var activated = false
    private var isApplyingTopology = false
    private var initialConnectionProcessed = false
    private var bootstrapConsumed = false
    var multipleScenesSupportedOverride: Bool?
    var activationRequestOverride: ((NSUserActivity, @escaping (Error) -> Void) -> Void)?
    var destructionRequestOverride: ((String, @escaping (Error) -> Void) -> Void)?

    public init(
        _ topology: WindowTabTopology<ID>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        topologyState = UState(wrappedValue: topology)
        process(content().windowTabBuilderItem)
        installTopologyListener()
    }

    public init(
        _ topology: UState<WindowTabTopology<ID>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        topologyState = topology
        process(content().windowTabBuilderItem)
        installTopologyListener()
    }

    /// Starts reconciliation after the root is parsed by AppBuilder.
    public func activate() {
        guard !activated else { return }
        activated = true
        normalizeTopologyToRegisteredTabs()
        topologyState.wrappedValue.groups.forEach { group in
            if materializationStates[group.id] == nil {
                setMaterializationState(.unrequested, for: group.id)
            }
        }
        if !supportsMultipleScenes {
            let primary = topologyState.wrappedValue.activeGroupID
                ?? topologyState.wrappedValue.groups.first?.id
            topologyState.wrappedValue.groups
                .filter { $0.id != primary }
                .forEach { setMaterializationState(.unsupported(reason: .multipleScenesUnavailable), for: $0.id) }
        }
        updateHosts()
    }

    /// Reads the current native materialization state for a logical group.
    public func materializationState(for groupID: UUID) -> WindowTabMaterializationState? {
        guard topologyState.wrappedValue.groups.contains(where: { $0.id == groupID }) else {
            return nil
        }
        return materializationStates[groupID] ?? .unrequested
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
        _ handler: @escaping (_ tabID: ID, _ groupID: UUID) -> WindowTabCloseDecision
    ) -> Self {
        onCloseRequestHandler = handler
        return self
    }

    /// Selects a tab in the group containing its stable identity.
    @discardableResult
    public func selectTab(_ id: ID) -> Self {
        let topology = topologyState.wrappedValue
        guard topology.group(containing: id) != nil else { return self }
        replaceTopology(topology.selecting(id))
        return self
    }

    /// Selects a tab only when it belongs to the supplied logical group.
    @discardableResult
    public func selectTab(_ id: ID, in groupID: UUID) -> Self {
        guard topologyState.wrappedValue.groups.contains(where: {
            $0.id == groupID && $0.tabIDs.contains(id)
        }) else { return self }
        return selectTab(id)
    }

    /// Moves a tab within or between logical groups.
    @discardableResult
    public func moveTab(_ id: ID, to groupID: UUID, at index: Int) -> Self {
        replaceTopology(topologyState.wrappedValue.moving(id, to: groupID, at: index))
        return self
    }

    /// Moves a tab only when it currently belongs to the supplied source group.
    @discardableResult
    public func moveTab(
        _ id: ID,
        from sourceGroupID: UUID,
        to targetGroupID: UUID,
        at index: Int
    ) -> Self {
        guard topologyState.wrappedValue.groups.contains(where: {
            $0.id == sourceGroupID && $0.tabIDs.contains(id)
        }) else { return self }
        return moveTab(id, to: targetGroupID, at: index)
    }

    /// Detaches a tab into a new logical group and requests native materialization.
    @discardableResult
    public func detachTab(_ id: ID, into newGroupID: UUID = UUID()) -> Self {
        replaceTopology(topologyState.wrappedValue.detaching(id, newGroupID: newGroupID))
        return self
    }

    /// Detaches a tab only when it belongs to the supplied source group.
    @discardableResult
    public func detachTab(
        _ id: ID,
        from sourceGroupID: UUID,
        into newGroupID: UUID = UUID()
    ) -> Self {
        guard topologyState.wrappedValue.groups.contains(where: {
            $0.id == sourceGroupID && $0.tabIDs.contains(id)
        }) else { return self }
        return detachTab(id, into: newGroupID)
    }

    /// Merges one logical group into another.
    @discardableResult
    public func mergeGroup(_ groupID: UUID, into targetGroupID: UUID) -> Self {
        replaceTopology(topologyState.wrappedValue.merging(group: groupID, into: targetGroupID))
        return self
    }

    /// Requests a policy-aware close for a stable tab identity.
    @discardableResult
    public func requestCloseTab(_ id: ID) -> Self {
        guard let tab = tabs[AnyHashable(id)],
              tab.closeAllowed,
              let group = topologyState.wrappedValue.group(containing: id) else {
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
    public func requestCloseTab(_ id: ID, in groupID: UUID) -> Self {
        guard topologyState.wrappedValue.groups.contains(where: {
            $0.id == groupID && $0.tabIDs.contains(id)
        }) else { return self }
        return requestCloseTab(id)
    }

    /// Makes one explicit, idempotent attempt to materialize a logical group.
    @discardableResult
    public func retryMaterialization(for groupID: UUID) -> WindowTabRetryOutcome {
        guard topologyState.wrappedValue.groups.contains(where: { $0.id == groupID }) else {
            return .groupNotFound
        }
        switch materializationStates[groupID] ?? .unrequested {
        case .pending:
            return .alreadyPending
        case .materialized:
            return .alreadyMaterialized
        case .materializedSingleWindow:
            return .alreadyMaterialized
        case .materializedNative:
            return .alreadyMaterialized
        case .unrequested, .failed, .unsupported:
            return requestMaterialization(for: groupID)
        }
    }

    public func register(tab: AnyWindowTab) {
        let id = tab.anyID
        precondition(tabs[id] == nil, "WindowTabGroup received a duplicate tab ID")
        tabs[id] = tab
        tabRegistrationOrder.append(id)
        if let metadataOwner = tab as? _IOSWindowTabMetadataOwner {
            metadataOwner.metadataDidChange = { [weak self] in
                self?.updateHosts(containing: id)
            }
        }
    }

    public func attach(collection: AnyWindowTabCollection) {
        guard !collections.contains(where: { $0 === collection }) else { return }
        collections.append(collection)
        collection.currentTabs.forEach { pair in
            if tabs[pair.0] == nil { register(tab: pair.1) }
        }
    }

    public func collectionDidChange(
        _ collection: AnyWindowTabCollection,
        oldIDs: [AnyHashable],
        newIDs: [AnyHashable],
        moves: [WindowTabMove]
    ) {
        _ = moves
        let removed = Set(oldIDs).subtracting(newIDs)
        for id in removed {
            tabs.removeValue(forKey: id)
            tabRegistrationOrder.removeAll { $0 == id }
        }
        collection.currentTabs.forEach { pair in
            if tabs[pair.0] == nil { register(tab: pair.1) }
        }
        normalizeTopologyToRegisteredTabs()
        reorderTopology(for: newIDs)
        updateHosts()
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func connect(
        scene: UIWindowScene,
        session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UIWindow? {
        let sessionIdentifier = session.persistentIdentifier
        let groupID: UUID
        if let existingGroupID = sessionToGroupID[sessionIdentifier] {
            guard topologyState.wrappedValue.groups.contains(where: { $0.id == existingGroupID }) else {
                handleOrphan(session, reason: .groupNoLongerExists(existingGroupID))
                return nil
            }
            groupID = existingGroupID
        } else {
            let isInitialConnection = !initialConnectionProcessed
            switch incomingIdentity(for: session, scene: scene, options: options) {
            case .identified(let restoredGroupID):
                guard topologyState.wrappedValue.groups.contains(where: { $0.id == restoredGroupID }) else {
                    handleOrphan(session, reason: .restorationMappingFailed("Unknown logical group \(restoredGroupID.uuidString)"))
                    return nil
                }
                groupID = restoredGroupID
            case .malformed(let reason):
                handleOrphan(session, reason: .restorationMappingFailed(reason))
                return nil
            case .absent:
                guard let bootstrapID = bootstrapGroupID(
                    isInitialConnection: isInitialConnection,
                    isRestoration: session.stateRestorationActivity != nil
                ) else {
                    handleOrphan(
                        session,
                        reason: .restorationMappingFailed("No logical group mapping for native session")
                    )
                    return nil
                }
                groupID = bootstrapID
            }
            initialConnectionProcessed = true
        }

        guard let group = topologyState.wrappedValue.groups.first(where: { $0.id == groupID }) else {
            handleOrphan(session, reason: .groupNoLongerExists(groupID))
            return nil
        }
        if let failure = bindSessionIdentifier(sessionIdentifier, to: groupID) {
            handleOrphan(session, reason: failure)
            return nil
        }

        groupIDToSession[groupID] = session
        let host = host(for: group)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        scene.userActivity = makeActivity(for: groupID)
        initialConnectionProcessed = true
        markSessionConnected(sessionIdentifier, to: groupID)
        ensureUnrequestedGroupsMaterialize(excluding: groupID)
        return window
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func restorationActivity(for sessionIdentifier: String) -> NSUserActivity? {
        guard let groupID = sessionToGroupID[sessionIdentifier] else { return nil }
        return makeActivity(for: groupID)
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func disconnect(sessionIdentifier: String) {
        guard let groupID = sessionToGroupID[sessionIdentifier],
              topologyState.wrappedValue.groups.contains(where: { $0.id == groupID }) else {
            return
        }
        setMaterializationState(
            .materialized(
                sessionIdentifier: sessionIdentifier,
                connection: .disconnected
            ),
            for: groupID
        )
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func discard(sessionIdentifier: String) {
        guard let groupID = sessionToGroupID.removeValue(forKey: sessionIdentifier) else { return }
        groupIDToSessionIdentifier.removeValue(forKey: groupID)
        groupIDToSession.removeValue(forKey: groupID)
        guard let group = topologyState.wrappedValue.groups.first(where: { $0.id == groupID }) else { return }
        if let host = hosts[groupID] {
            host.update(tabs: [], selectedID: nil)
        }
        hosts.removeValue(forKey: groupID)
        materializationStates.removeValue(forKey: groupID)
        onEventHandler?(.groupDiscarded(groupID: groupID, sessionIdentifier: sessionIdentifier))

        for id in group.tabIDs {
            let anyID = AnyHashable(id)
            collections.forEach { $0.removeSourceItem(with: anyID) }
            tabs.removeValue(forKey: anyID)
            tabRegistrationOrder.removeAll { $0 == anyID }
        }
        let current = topologyState.wrappedValue
        let remaining = current.groups.filter { $0.id != groupID }
        let active = current.activeGroupID.flatMap { activeID in
            remaining.contains(where: { $0.id == activeID }) ? activeID : nil
        } ?? remaining.first?.id
        replaceTopology(
            WindowTabTopology(groups: remaining, activeGroupID: active),
            removeMissingSourceItems: false
        )
    }

    func makeSingleWindow() -> UIWindow? {
        let topology = topologyState.wrappedValue
        let primaryID = topology.activeGroupID ?? topology.groups.first?.id
        guard let group = topology.groups.first(where: { $0.id == primaryID }) else { return nil }
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = host(for: group)
        initialConnectionProcessed = true
        window.makeKeyAndVisible()
        setMaterializationState(
            .materializedSingleWindow(connection: .connected),
            for: group.id
        )
        topologyState.wrappedValue.groups
            .filter { $0.id != group.id }
            .forEach { setMaterializationState(.unsupported(reason: .multipleScenesUnavailable), for: $0.id) }
        return window
    }

    private var deterministicBootstrapGroupID: UUID? {
        let topology = topologyState.wrappedValue
        if let active = topology.activeGroupID,
           topology.groups.contains(where: { $0.id == active }) {
            return active
        }
        return topology.groups.first?.id
    }

    func bootstrapGroupID(isInitialConnection: Bool, isRestoration: Bool) -> UUID? {
        guard isInitialConnection, !isRestoration, !bootstrapConsumed,
              let groupID = deterministicBootstrapGroupID else {
            return nil
        }
        bootstrapConsumed = true
        return groupID
    }

    func bindSessionIdentifier(
        _ sessionIdentifier: String,
        to groupID: UUID
    ) -> WindowTabMaterializationFailure? {
        guard topologyState.wrappedValue.groups.contains(where: { $0.id == groupID }) else {
            return .groupNoLongerExists(groupID)
        }
        if let mappedGroupID = sessionToGroupID[sessionIdentifier], mappedGroupID != groupID {
            return .restorationMappingFailed("Native session already maps to another logical group")
        }
        if let mappedSessionIdentifier = groupIDToSessionIdentifier[groupID],
           mappedSessionIdentifier != sessionIdentifier {
            return .restorationMappingFailed("Logical group already maps to another native session")
        }
        sessionToGroupID[sessionIdentifier] = groupID
        groupIDToSessionIdentifier[groupID] = sessionIdentifier
        return nil
    }

    func markSessionConnected(_ sessionIdentifier: String, to groupID: UUID) {
        guard sessionToGroupID[sessionIdentifier] == groupID,
              topologyState.wrappedValue.groups.contains(where: { $0.id == groupID }) else {
            return
        }
        activationRequestTokens.removeValue(forKey: groupID)
        setMaterializationState(
            .materialized(sessionIdentifier: sessionIdentifier, connection: .connected),
            for: groupID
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

    private func requestMaterialization(for groupID: UUID) -> WindowTabRetryOutcome {
        guard topologyState.wrappedValue.groups.contains(where: { $0.id == groupID }) else {
            return .groupNotFound
        }
        let currentState = materializationStates[groupID] ?? .unrequested
        if case .pending = currentState { return .alreadyPending }
        if case .materialized = currentState { return .alreadyMaterialized }
        if case .materializedSingleWindow = currentState { return .alreadyMaterialized }
        if case .materializedNative = currentState { return .alreadyMaterialized }

        guard supportsMultipleScenes else {
            let reason = WindowTabMaterializationFailure.multipleScenesUnavailable
            setMaterializationState(.unsupported(reason: reason), for: groupID)
            return .unsupported(reason: reason)
        }
        guard #available(iOS 13.0, tvOS 13.0, *) else {
            let reason = WindowTabMaterializationFailure.multipleScenesUnavailable
            setMaterializationState(.unsupported(reason: reason), for: groupID)
            return .unsupported(reason: reason)
        }

        let requestToken = UUID()
        activationRequestTokens[groupID] = requestToken
        setMaterializationState(.pending, for: groupID)
        let activity = makeActivity(for: groupID)
        let failureHandler: (Error) -> Void = { [weak self] error in
            Task { @MainActor in
                guard let self,
                      self.activationRequestTokens[groupID] == requestToken,
                      self.topologyState.wrappedValue.groups.contains(where: { $0.id == groupID }) else {
                    return
                }
                self.activationRequestTokens.removeValue(forKey: groupID)
                if #available(iOS 13.0, tvOS 13.0, *),
                   self.sessionToGroupID.values.contains(groupID) {
                    return
                }
                self.setMaterializationState(
                    .failed(reason: .activationFailed(String(describing: error))),
                    for: groupID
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

    private func ensureUnrequestedGroupsMaterialize(excluding connectedGroupID: UUID) {
        guard initialConnectionProcessed else { return }
        for group in topologyState.wrappedValue.groups where group.id != connectedGroupID {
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

        var groupIDs: Set<UUID> = []
        for activity in activities {
            guard activity.activityType == Self.activityType,
                  let raw = activity.userInfo?[Self.groupIDKey] as? String,
                  let groupID = UUID(uuidString: raw) else {
                return .malformed("WindowTabGroup restoration activity has an invalid Group.id")
            }
            groupIDs.insert(groupID)
        }
        guard groupIDs.count == 1, let groupID = groupIDs.first else {
            return .malformed("Conflicting WindowTabGroup restoration identities")
        }
        return .identified(groupID)
    }

    private func makeActivity(for groupID: UUID) -> NSUserActivity {
        let activity = NSUserActivity(activityType: Self.activityType)
        activity.userInfo = [Self.groupIDKey: groupID.uuidString]
        activity.title = "Ultra WindowTabGroup \(groupID.uuidString)"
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

    private func host(for group: WindowTabTopology<ID>.Group) -> WindowTabHost {
        let host = hosts[group.id] ?? WindowTabHost(groupID: group.id)
        hosts[group.id] = host
        host.onSelectTab = { [weak self] anyID in
            guard let self,
                  let id = anyID.base as? ID,
                  self.topologyState.wrappedValue.groups.contains(where: {
                      $0.id == group.id && $0.tabIDs.contains(id)
                  }) else {
                return
            }
            self.selectTab(id, in: group.id)
        }
        let tabs = group.tabIDs.compactMap { id -> (AnyHashable, AnyWindowTab)? in
            let anyID = AnyHashable(id)
            guard let tab = self.tabs[anyID] else { return nil }
            return (anyID, tab)
        }
        host.update(tabs: tabs, selectedID: AnyHashable(group.selectedTabID))
        return host
    }

    private func updateHosts(containing tabID: AnyHashable? = nil) {
        for group in topologyState.wrappedValue.groups {
            if let tabID, !group.tabIDs.contains(where: { AnyHashable($0) == tabID }) { continue }
            guard let host = hosts[group.id] else { continue }
            let tabs = group.tabIDs.compactMap { id -> (AnyHashable, AnyWindowTab)? in
                let anyID = AnyHashable(id)
                guard let tab = self.tabs[anyID] else { return nil }
                return (anyID, tab)
            }
            host.update(tabs: tabs, selectedID: AnyHashable(group.selectedTabID))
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

    private func installTopologyListener() {
        topologyState.listen { [weak self] old, new in
            guard let self, !self.isApplyingTopology else { return }
            self.topologyDidChange(from: old, to: new, removeMissingSourceItems: true)
        }.hold(in: stateBindingHolder)
    }

    private func replaceTopology(
        _ topology: WindowTabTopology<ID>,
        removeMissingSourceItems: Bool = true
    ) {
        let old = topologyState.wrappedValue
        guard old != topology else { return }
        isApplyingTopology = true
        topologyState.wrappedValue = topology
        isApplyingTopology = false
        topologyDidChange(from: old, to: topology, removeMissingSourceItems: removeMissingSourceItems)
    }

    private func topologyDidChange(
        from old: WindowTabTopology<ID>,
        to new: WindowTabTopology<ID>,
        removeMissingSourceItems: Bool
    ) {
        let oldGroupIDs = Set(old.groups.map(\.id))
        let newGroupIDs = Set(new.groups.map(\.id))
        for groupID in oldGroupIDs.subtracting(newGroupIDs) {
            activationRequestTokens.removeValue(forKey: groupID)
            if #available(iOS 13.0, tvOS 13.0, *) {
                removeNativeMapping(for: groupID)
            }
            materializationStates.removeValue(forKey: groupID)
            if let host = hosts[groupID] {
                host.update(tabs: [], selectedID: nil)
            }
            hosts.removeValue(forKey: groupID)
        }

        let newTabIDs = Set(new.tabIDs.map { AnyHashable($0) })
        let removedTabIDs = old.tabIDs.map { AnyHashable($0) }.filter { !newTabIDs.contains($0) }
        for anyID in removedTabIDs {
            if removeMissingSourceItems {
                collections.forEach { $0.removeSourceItem(with: anyID) }
            }
            tabs.removeValue(forKey: anyID)
            tabRegistrationOrder.removeAll { $0 == anyID }
        }

        for group in new.groups where materializationStates[group.id] == nil {
            setMaterializationState(.unrequested, for: group.id)
        }
        updateHosts()
        for groupID in newGroupIDs.subtracting(oldGroupIDs) {
            if activated && initialConnectionProcessed {
                _ = requestMaterialization(for: groupID)
            }
        }
    }

    private func normalizeTopologyToRegisteredTabs() {
        let registered = tabRegistrationOrder.filter { tabs[$0] != nil }
        let current = topologyState.wrappedValue
        guard !registered.isEmpty else {
            if !current.groups.isEmpty {
                replaceTopology(.empty, removeMissingSourceItems: false)
            }
            return
        }

        var groups: [WindowTabTopology<ID>.Group] = []
        var seen: Set<AnyHashable> = []
        for group in current.groups {
            let ids = group.tabIDs.compactMap { id -> ID? in
                let anyID = AnyHashable(id)
                guard registered.contains(anyID), !seen.contains(anyID) else { return nil }
                seen.insert(anyID)
                return id
            }
            guard !ids.isEmpty else { continue }
            let selected = ids.contains(group.selectedTabID) ? group.selectedTabID : ids[0]
            groups.append(.init(id: group.id, tabIDs: ids, selectedTabID: selected))
        }

        let missing = registered.filter { !seen.contains($0) }.compactMap { $0.base as? ID }
        if groups.isEmpty {
            groups = [.init(id: current.groups.first?.id ?? UUID(), tabIDs: missing, selectedTabID: missing[0])]
        } else if !missing.isEmpty {
            let targetIndex = groups.firstIndex(where: { $0.id == current.activeGroupID }) ?? 0
            let target = groups[targetIndex]
            groups[targetIndex] = .init(
                id: target.id,
                tabIDs: target.tabIDs + missing,
                selectedTabID: target.selectedTabID
            )
        }
        let active = current.activeGroupID.flatMap { id in groups.contains(where: { $0.id == id }) ? id : nil }
            ?? groups.first?.id
        let normalized = WindowTabTopology(groups: groups, activeGroupID: active)
        if normalized != current {
            replaceTopology(normalized, removeMissingSourceItems: false)
        }
    }

    private func reorderTopology(for collectionIDs: [AnyHashable]) {
        guard !collectionIDs.isEmpty else { return }
        let sourceOrder = Dictionary(
            uniqueKeysWithValues: collectionIDs.enumerated().map { ($0.element, $0.offset) }
        )
        let current = topologyState.wrappedValue
        let groups = current.groups.map { group -> WindowTabTopology<ID>.Group in
            let ids = group.tabIDs.sorted {
                (sourceOrder[AnyHashable($0)] ?? Int.max) < (sourceOrder[AnyHashable($1)] ?? Int.max)
            }
            return .init(
                id: group.id,
                tabIDs: ids,
                selectedTabID: ids.contains(group.selectedTabID) ? group.selectedTabID : ids[0]
            )
        }
        guard groups != current.groups else { return }
        replaceTopology(
            WindowTabTopology(groups: groups, activeGroupID: current.activeGroupID),
            removeMissingSourceItems: false
        )
    }

    private func removePresentationTab(_ id: AnyHashable) {
        guard let typedID = id.base as? ID else { return }
        collections.forEach { $0.removeSourceItem(with: id) }
        tabs.removeValue(forKey: id)
        tabRegistrationOrder.removeAll { $0 == id }
        replaceTopology(topologyState.wrappedValue.removing(typedID), removeMissingSourceItems: false)
    }

    @available(iOS 13.0, tvOS 13.0, *)
    private func removeNativeMapping(for groupID: UUID) {
        if let sessionIdentifier = groupIDToSessionIdentifier.removeValue(forKey: groupID) {
            sessionToGroupID.removeValue(forKey: sessionIdentifier)
        }
        guard let storedSession = groupIDToSession.removeValue(forKey: groupID),
              let session = storedSession as? UISceneSession else { return }
        destroy(session: session)
    }

    private func setMaterializationState(
        _ state: WindowTabMaterializationState,
        for groupID: UUID
    ) {
        guard materializationStates[groupID] != state else { return }
        materializationStates[groupID] = state
        onEventHandler?(.materializationChanged(groupID: groupID, state: state))
    }
}

@available(iOS 13.0, tvOS 13.0, *)
extension WindowTabGroup: _IOSWindowTabSceneRuntime {}

extension WindowTabGroup: _IOSWindowTabSingleWindowRuntime {}
#endif
#endif
