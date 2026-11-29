#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
private final class _WindowTabNotificationToken: @unchecked Sendable {
    let value: NSObjectProtocol

    init(value: NSObjectProtocol) {
        self.value = value
    }
}

@MainActor
private protocol _WindowTabReconciliationSink: AnyObject {
    func scheduleNativeReconciliation()
}

@MainActor
private final class _WindowTabReconciliationRelay: @unchecked Sendable {
    weak var owner: (any _WindowTabReconciliationSink)?

    init(owner: any _WindowTabReconciliationSink) {
        self.owner = owner
    }

    func schedule() {
        owner?.scheduleNativeReconciliation()
    }
}

@MainActor
private protocol _WindowTabForeignMembershipRuntime: AnyObject {
    func requestLayoutRestoreAfterForeignMembership()
}

/// A native AppKit group with declarative layout and lazy tab content.
@MainActor
public final class WindowTabGroup<Id: Hashable>: AppBuilderContent, AnyWindowTabGroup, WindowTabGroupRuntime {
    /// The app-builder item that activates this native tab group.
    public var appBuilderContent: AppBuilderItem { .windowTabGroups([self]) }
    /// Two-way logical layout state for ordering, windows, and selection.
    public let layoutState: UState<WindowTabLayout<Id>>

    private let rootTabbingIdentifier = "com.swiftstream.Ultra.WindowTabGroup.\(UUID().uuidString)"
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var collections: [AnyWindowTabCollection] = []
    private var tabs: [AnyHashable: AnyWindowTab] = [:]
    private var tabRegistrationOrder: [AnyHashable] = []
    private var tabOwnership = _WindowTabOwnershipRegistry()
    private var groupObservers: [NSKeyValueObservation] = []
    private var windowObservers: [_WindowTabNotificationToken] = []
    private var windowConfigurations: [(Window) -> Window] = []
    private var windowProxies: [ObjectIdentifier: WindowProxy] = [:]
    private var delegateProxies: [ObjectIdentifier: _WindowTabDelegateProxy] = [:]
    private var emptyPresentations: [UUID: NSWindow] = [:]
    private var emptyWindowContent: ((UUID) -> BodyBuilder.Result)?
    private var pendingEmptyWindowFrames: [UUID: NSRect] = [:]
    private struct PendingClosedTab {
        let tab: AnyWindowTab
        let windowProxy: WindowProxy?
        let delegateProxy: _WindowTabDelegateProxy?
    }
    private struct PendingClosedPresentation {
        let window: NSWindow
        let windowProxy: WindowProxy?
        let delegateProxy: _WindowTabDelegateProxy?
    }
    private var pendingClosedTabs: [AnyHashable: PendingClosedTab] = [:]
    private var pendingClosedPresentations: [UUID: PendingClosedPresentation] = [:]
    private var programmaticCloseAuthorizations: Set<ObjectIdentifier> = []
    private var materializationStates: [UUID: WindowTabMaterializationState] = [:]
    private var materializationEventHandler: ((WindowTabGroupEvent) -> Void)?
    private var nativePresentationWindowIds: [UUID: ObjectIdentifier] = [:]
    private lazy var reconciliationRelay = _WindowTabReconciliationRelay(owner: self)
    private var isApplyingLayout = false
    private var isRepairingMixedNativeGroups = false
    private var needsLayoutRestoreAfterForeignMembership = false
    private var activationCompleted = false
    private var pendingNativeReconciliation = false
    private var onNewTabHandler: ((UUID?) -> Void)?
    private var onCloseRequestHandler: ((Id, UUID) -> WindowTabCloseDecision)?
    private var onLastTabCloseHandler:
        ((Id, UUID, NSWindow) -> WindowTabCloseDecision)?
    private var requestedTabOverviewVisibility: Bool?

    deinit {
        groupObservers.forEach { $0.invalidate() }
        windowObservers.forEach { NotificationCenter.default.removeObserver($0.value) }
    }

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

    /// Creates a group with an internally retained layout state.
    public convenience init(
        _ layout: WindowTabLayout<Id>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        self.init(UState(wrappedValue: layout), content: content, emptyWindowContent: nil)
    }

    /// Creates a group bound to the supplied two-way layout state.
    public convenience init(
        _ layout: UState<WindowTabLayout<Id>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        self.init(layout, content: content, emptyWindowContent: nil)
    }

    /// Creates a group with BodyBuilder content for every empty logical window.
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

    /// Creates a bound group with BodyBuilder content for every empty logical window.
    public convenience init(
        _ layout: UState<WindowTabLayout<Id>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block,
        @BodyBuilder emptyWindow: @escaping (UUID) -> BodyBuilder.Result
    ) {
        self.init(layout, content: content, emptyWindowContent: emptyWindow)
    }

    /// Installs the group into Ultra `AppBuilder` and materializes its native windows.
    public func activate() {
        guard !activationCompleted else { return }
        activationCompleted = true
        normalizeLayoutToRegisteredTabs()
        guard activationCompleted else { return }
        applyLayoutToNative(layoutState.wrappedValue, presentSelection: true)
        guard activationCompleted else { return }
        observeNativeGroups()
    }

    func _deactivateMacAppBuilderRoot() {
        guard activationCompleted else { return }
        activationCompleted = false
        groupObservers.forEach { $0.invalidate() }
        groupObservers.removeAll(keepingCapacity: false)
        windowObservers.forEach { NotificationCenter.default.removeObserver($0.value) }
        windowObservers.removeAll(keepingCapacity: false)
        collections.forEach { ($0 as? _WindowTabCollectionTeardown)?._teardownWindowTabCollection() }
        stateBindingHolder.invalidateStates()

        for (id, tab) in tabs {
            let ownership = detachWindowOwnership(from: tab.window, restoreDelegate: false)
            retainPendingClose(id, tab: tab, ownership: ownership)
            tab.window.close()
        }
        for windowId in Array(emptyPresentations.keys) {
            retireEmptyPresentation(for: windowId, transferringFrameTo: nil)
        }

        materializationStates.removeAll(keepingCapacity: false)
        nativePresentationWindowIds.removeAll(keepingCapacity: false)
        tabs.removeAll(keepingCapacity: false)
        tabRegistrationOrder.removeAll(keepingCapacity: false)
        tabOwnership.removeAll()
        collections.removeAll(keepingCapacity: false)
        pendingNativeReconciliation = false
    }

    /// Returns the AppKit presentation state for a logical window.
    public func materializationState(for windowId: UUID) -> WindowTabMaterializationState? {
        guard layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
            return nil
        }
        return materializationStates[windowId] ?? .unrequested
    }

    /// Observes typed presentation lifecycle changes without exposing AppKit types.
    @discardableResult
    public func onMaterializationEvent(
        _ handler: @escaping (WindowTabGroupEvent) -> Void
    ) -> Self {
        materializationEventHandler = handler
        return self
    }

    /// Synchronously activates or reconciles a valid, unmaterialized group.
    @discardableResult
    public func retryMaterialization(for windowId: UUID) -> WindowTabRetryOutcome {
        guard let state = materializationState(for: windowId) else { return .windowNotFound }
        switch state {
        case .pending:
            return .alreadyPending
        case .materialized, .materializedSingleWindow, .materializedNative:
            return .alreadyMaterialized
        case .unrequested, .failed, .unsupported:
            if activationCompleted {
                applyLayoutToNative(layoutState.wrappedValue, presentSelection: true)
            } else {
                activate()
            }
            return .requested
        }
    }

    /// Configures each registered window and retains its proxy for live state bindings.
    ///
    /// The closure is applied immediately to existing windows and to every
    /// subsequently registered window. State-backed modifiers remain live for
    /// the lifetime of the tab group, including after a tab changes windows.
    @discardableResult
    public func configureEachWindow(_ configure: @escaping (Window) -> Window) -> Self {
        windowConfigurations.append(configure)
        tabs.values.forEach { applyWindowConfiguration(to: $0) }
        emptyPresentations.values.forEach { applyWindowConfiguration(to: $0) }
        return self
    }

    /// Handles the native tab-bar plus button and `newWindowForTab(_:)` responder action.
    @discardableResult
    public func onNewTab(_ handler: @escaping (_ windowId: UUID?) -> Void) -> Self {
        onNewTabHandler = handler
        return self
    }

    /// Applies portable close policy before AppKit's native close operation.
    ///
    /// The handler receives only stable tab and logical window identities.
    /// Keep `onLastTabClose(_:)` for macOS-specific decisions that need the
    /// native `NSWindow`.
    @discardableResult
    public func onCloseRequest(
        _ handler: @escaping (_ tabId: Id, _ windowId: UUID) -> WindowTabCloseDecision
    ) -> Self {
        onCloseRequestHandler = handler
        return self
    }

    /// Intercepts a user close request when this is the only tab in its
    /// logical native group.
    ///
    /// Return `.allow` to continue with AppKit's normal close, `.deny` to
    /// reject the close and beep, or `.handled` when the application has
    /// replaced the tab itself and the native close must be suppressed. The
    /// callback runs for the native close button, Command-W, and
    /// `requestCloseTab(_:)`; source-array removals remain force-close
    /// operations and do not invoke it.
    @discardableResult
    public func onLastTabClose(
        _ handler: @escaping (
            _ tabId: Id,
            _ windowId: UUID,
            _ window: NSWindow
        ) -> WindowTabCloseDecision
    ) -> Self {
        onLastTabCloseHandler = handler
        return self
    }

    /// Selects a registered tab and updates the bound layout.
    @discardableResult
    public func selectTab(_ id: Id) -> Self {
        layoutState.wrappedValue = layoutState.wrappedValue.selecting(id)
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

    /// Requests a tab close through its current close policy.
    @discardableResult
    public func requestCloseTab(_ id: Id) -> Self {
        let anyId = AnyHashable(id)
        guard let tab = tabs[anyId] else { return self }

        guard tab.closeAllowed else {
            NSSound.beep()
            return self
        }

        guard let windowId = layoutState.wrappedValue.window(containing: id)?.id else {
            tab.window.performClose(nil)
            return self
        }
        if let decision = onCloseRequestHandler?(id, windowId) {
            switch decision {
            case .handled:
                return self
            case .deny:
                NSSound.beep()
                return self
            case .allow:
                break
            }
        }

        let nativeWindowId = ObjectIdentifier(tab.window)
        programmaticCloseAuthorizations.insert(nativeWindowId)
        DispatchQueue.main.async { [weak self] in
            self?.programmaticCloseAuthorizations.remove(nativeWindowId)
        }
        tab.window.performClose(nil)
        return self
    }

    /// Requests a close only when the tab belongs to the supplied group.
    @discardableResult
    public func requestCloseTab(_ id: Id, in windowId: UUID) -> Self {
        guard layoutState.wrappedValue.windows.contains(where: {
            $0.id == windowId && $0.tabIds.contains(id)
        }) else { return self }
        return requestCloseTab(id)
    }

    /// Moves a tab to a target logical window and index.
    @discardableResult
    public func moveTab(_ id: Id, to windowId: UUID, at index: Int) -> Self {
        layoutState.wrappedValue = layoutState.wrappedValue.moving(id, to: windowId, at: index)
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

    /// Detaches a tab into a new logical native group.
    @discardableResult
    public func detachTab(_ id: Id, into newWindowId: UUID = UUID()) -> Self {
        layoutState.wrappedValue = layoutState.wrappedValue.detaching(id, newWindowId: newWindowId)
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

    /// Merges one logical window into another and reattaches its native tabs.
    @discardableResult
    public func mergeWindow(_ windowId: UUID, into targetWindowId: UUID) -> Self {
        layoutState.wrappedValue = layoutState.wrappedValue.merging(
            window: windowId,
            into: targetWindowId
        )
        return self
    }

    /// Toggles the native tab bar for the active window.
    @discardableResult
    public func toggleTabBar() -> Self {
        activeWindow?.toggleTabBar(nil)
        return self
    }

    /// Shows AppKit's native tab bar for the active window when it is hidden.
    ///
    /// AppKit hides the native bar automatically when a group contains one
    /// window. This idempotent counterpart to `toggleTabBar()` keeps the
    /// discoverable tab affordance (including the plus button) available for
    /// singleton windows and detached project windows.
    @discardableResult
    public func showTabBar() -> Self {
        if let window = activeWindow {
            ensureTabBarVisible(for: window)
        }
        return self
    }

    /// Toggles AppKit's native tab overview for the active window.
    @discardableResult
    public func toggleTabOverview() -> Self {
        activeWindow?.toggleTabOverview(nil)
        return self
    }

    /// Sets whether the active native group's tab overview is visible.
    ///
    /// The requested value is retained until native activation makes the
    /// active group available. Later calls replace the requested value.
    @discardableResult
    public func tabOverviewVisible(_ value: Bool) -> Self {
        requestedTabOverviewVisibility = value
        applyRequestedTabOverviewVisibility()
        return self
    }

    /// Binds the active native group's tab-overview visibility one way to a
    /// Boolean state. The current value is applied immediately; repeated calls
    /// add bindings held by the group until teardown.
    @discardableResult
    public func tabOverviewVisible(_ state: UState<Bool>) -> Self {
        _ = tabOverviewVisible(state.wrappedValue)
        state.listen { [weak self] in _ = self?.tabOverviewVisible($0) }
            .hold(in: stateBindingHolder)
        return self
    }

    /// The native window currently selected in the active logical window.
    public var activeWindow: NSWindow? {
        guard let activeId = layoutState.wrappedValue.activeWindowId,
              let window = layoutState.wrappedValue.windows.first(where: { $0.id == activeId }) else {
            return nil
        }
        if let selectedTabId = window.selectedTabId {
            return tabs[AnyHashable(selectedTabId)]?.window
        }
        return emptyPresentations[activeId]
    }

    /// The active AppKit tab group, when the logical active group is native.
    ///
    /// This is a read-only escape hatch for AppKit APIs that Ultra does
    /// not reinterpret. Use the layout modifiers for membership, ordering,
    /// and selection changes so the caller-owned state remains authoritative.
    public var activeNativeGroup: NSWindowTabGroup? {
        activeWindow?.tabGroup
    }

    /// The active AppKit group's windows in native leading-to-trailing order.
    public var activeNativeWindows: [NSWindow] {
        activeNativeGroup?.windows ?? activeWindow.map { [$0] } ?? []
    }

    /// Whether AppKit currently displays the active group's tab bar.
    public var isTabBarVisible: Bool {
        activeNativeGroup?.isTabBarVisible ?? false
    }

    /// Whether AppKit currently displays the active group's tab overview.
    public var isTabOverviewVisible: Bool {
        activeNativeGroup?.isOverviewVisible ?? false
    }

    /// Returns the native AppKit group containing a registered window.
    public func nativeGroup(for window: NSWindow? = nil) -> NSWindowTabGroup? {
        (window ?? activeWindow)?.tabGroup
    }

    /// Returns the logical native-group identity containing the supplied
    /// AppKit window. The lookup uses the current native group membership, so
    /// it remains correct immediately after a tab is detached or reattached,
    /// before the deferred KVO reconciliation pass runs.
    public func logicalWindowId(for window: NSWindow?) -> UUID? {
        guard let window else { return layoutState.wrappedValue.activeWindowId }
        if let emptyWindowId = emptyPresentations.first(where: { $0.value === window })?.key {
            return emptyWindowId
        }
        let nativeWindows = window.tabGroup?.windows ?? [window]
        let nativeIds = Set(nativeWindows.compactMap { nativeTabId(for: $0) })
        guard !nativeIds.isEmpty else { return layoutState.wrappedValue.activeWindowId }

        return layoutState.wrappedValue.windows.first { logicalWindow in
            Set(logicalWindow.tabIds.map { AnyHashable($0) }) == nativeIds
        }?.id
    }

    /// Reconciles declarative layout with AppKit immediately.
    ///
    /// Native tab actions are delivered before the next queued KVO pass. Call
    /// this at command-routing boundaries (for example, Cmd+T) when the
    /// command must target the window that is currently key right now. Pass
    /// the action's source window when AppKit has just detached a tab; this
    /// preserves the detached group's identity even before key-window KVO is
    /// delivered.
    @discardableResult
    public func synchronizeNativeLayout(preferredWindow: NSWindow? = nil) -> Self {
        guard activationCompleted else { return self }
        pendingNativeReconciliation = false
        reconcileFromNative(preferredWindow: preferredWindow)
        return self
    }

    // MARK: WindowTabGroupRuntime

    /// Registers one concrete tab and installs its close/plus delegate proxy.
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
        let proxy = _WindowTabDelegateProxy(
            group: self,
            sourceWindow: tab.window,
            forward: tab.window.delegate
        )
        delegateProxies[ObjectIdentifier(tab.window)] = proxy
        tab.window.delegate = proxy
        applyWindowConfiguration(to: tab)
    }

    /// Attaches a dynamic collection and registers its current tabs.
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

    /// Applies a source identity change to the native group.
    public func collectionDidChange(
        _ collection: AnyWindowTabCollection,
        oldIds: [AnyHashable],
        newIds: [AnyHashable]
    ) {
        collectionDidChange(collection, oldIds: oldIds, newIds: newIds, moves: [])
    }

    /// Applies a source identity change and its explicit move diff.
    public func collectionDidChange(
        _ collection: AnyWindowTabCollection,
        oldIds: [AnyHashable],
        newIds: [AnyHashable],
        moves: [WindowTabMove]
    ) {
        // The current identity/tab snapshot is the preflight boundary for the
        // complete update; do not mutate any root registration before it passes.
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
        let oldSet = Set(oldIds)
        let newSet = Set(currentIds)
        for id in oldSet.subtracting(newSet) where tabOwnership.owner(for: id) == owner {
            closeTab(id, force: true, expectedOwner: owner, removeSource: false)
        }
        for (id, tab) in snapshot where tabOwnership.owner(for: id) == nil {
            register(tab: tab, ownedBy: owner)
        }
        normalizeLayoutToRegisteredTabs()
        // Normalize first so source additions receive stable logical slots;
        // then fill every existing collection slot with the exact new order.
        reorderLayout(for: currentIds)
        normalizeLayoutToRegisteredTabs()
        if activationCompleted {
            applyLayoutToNative(layoutState.wrappedValue, presentSelection: false)
        }
    }

    // MARK: Private runtime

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

    private func applyWindowConfiguration(to tab: AnyWindowTab) {
        let window = windowProxy(for: tab.window, managesTabbing: true)
        windowConfigurations.forEach { _ = $0(window) }
        enforceRootTabbingIdentity(on: tab.window)
    }

    private func applyWindowConfiguration(to nativeWindow: NSWindow) {
        guard !windowConfigurations.isEmpty else { return }
        let window = windowProxy(for: nativeWindow, managesTabbing: false)
        windowConfigurations.forEach { _ = $0(window) }
    }

    private func windowProxy(for nativeWindow: NSWindow, managesTabbing: Bool) -> WindowProxy {
        let key = ObjectIdentifier(nativeWindow)
        let window = windowProxies[key] ?? WindowProxy(window: nativeWindow)
        windowProxies[key] = window
        if managesTabbing {
            window._installManagedTabbingPolicy(
                identifier: rootTabbingIdentifier,
                mode: .preferred
            )
        }
        return window
    }

    private func enforceRootTabbingIdentity(on window: NSWindow) {
        window.tabbingIdentifier = rootTabbingIdentifier
        window.tabbingMode = .preferred
    }

    private func ensureEmptyPresentation(for windowId: UUID) {
        guard emptyPresentations[windowId] == nil else { return }
        let preferredFrame = pendingEmptyWindowFrames.removeValue(forKey: windowId)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Window"
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        emptyPresentations[windowId] = window
        applyWindowConfiguration(to: window)
        if let preferredFrame {
            window.setFrame(preferredFrame, display: false)
        } else {
            window.center()
        }

        if let emptyWindowContent {
            let presentationFrame = window.frame
            window.contentViewController = ViewController {
                emptyWindowContent(windowId)
            }
            window.contentView?.layoutSubtreeIfNeeded()
            window.setFrame(presentationFrame, display: false)
            window.contentView?.layoutSubtreeIfNeeded()
        }

        let proxy = _WindowTabDelegateProxy(
            group: self,
            sourceWindow: window,
            forward: window.delegate
        )
        delegateProxies[ObjectIdentifier(window)] = proxy
        window.delegate = proxy
        window.orderFront(nil)
    }

    private func reconcileEmptyPresentations(for layout: WindowTabLayout<Id>) {
        for (windowId, presentation) in Array(emptyPresentations) {
            guard let model = layout.windows.first(where: { $0.id == windowId }),
                  model.tabIds.isEmpty else {
                let destination = layout.windows.first(where: { $0.id == windowId })?
                    .tabIds.compactMap { tabs[AnyHashable($0)]?.window }.first
                retireEmptyPresentation(for: windowId, transferringFrameTo: destination)
                continue
            }
            _ = presentation
        }

        for window in layout.windows where window.tabIds.isEmpty {
            ensureEmptyPresentation(for: window.id)
        }
    }

    private func retireEmptyPresentation(
        for windowId: UUID,
        transferringFrameTo destination: NSWindow?
    ) {
        guard let window = emptyPresentations.removeValue(forKey: windowId) else { return }
        destination?.setFrame(window.frame, display: false)
        retainPendingClosedPresentation(windowId, window: window)
        window.close()
    }

    private func retainPendingClosedPresentation(_ id: UUID, window: NSWindow) {
        let ownership = detachWindowOwnership(from: window)
        pendingClosedPresentations[id] = .init(
            window: window,
            windowProxy: ownership.windowProxy,
            delegateProxy: ownership.delegateProxy
        )
        DispatchQueue.main.async { [weak self] in
            self?.pendingClosedPresentations.removeValue(forKey: id)
        }
    }

    private func installLayoutListener() {
        layoutState.listen { [weak self] _, new in
            guard let self, !self.isApplyingLayout else { return }
            self.normalizeLayoutToRegisteredTabs()
            guard self.activationCompleted else { return }
            self.applyLayoutToNative(self.layoutState.wrappedValue, presentSelection: true)
        }.hold(in: stateBindingHolder)
    }

    private func normalizeLayoutToRegisteredTabs() {
        let current = layoutState.wrappedValue
        let registered = tabRegistrationOrder.compactMap { id -> Id? in
            guard tabs[id] != nil else { return nil }
            return id.base as? Id
        }
        let normalized = current.normalizingRegisteredTabs(registered)
        if normalized != current {
            isApplyingLayout = true
            layoutState.wrappedValue = normalized
            isApplyingLayout = false
        }
    }

    private func reorderLayout(for collectionIds: [AnyHashable]) {
        guard !collectionIds.isEmpty else { return }
        let sourceOrder = Dictionary(
            uniqueKeysWithValues: collectionIds.enumerated().map { ($0.element, $0.offset) }
        )
        let current = layoutState.wrappedValue
        let windows = current.windows.map { window -> WindowTabLayout<Id>.Window in
            // Source-array updates must not flatten native windows. Reorder
            // only the tabs that already belong to this group; group
            // membership is owned by WindowTabLayout and native detach/
            // reattach reconciliation, not by the collection's flat order.
            let ids = window.tabIds.sorted {
                (sourceOrder[AnyHashable($0)] ?? Int.max)
                    < (sourceOrder[AnyHashable($1)] ?? Int.max)
            }
            let selectedTabId = window.selectedTabId.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            return .init(id: window.id, tabIds: ids, selectedTabId: selectedTabId)
        }
        guard windows != current.windows else { return }
        isApplyingLayout = true
        layoutState.wrappedValue = .init(windows: windows, activeWindowId: current.activeWindowId)
        isApplyingLayout = false
    }

    private func applyLayoutToNative(
        _ layout: WindowTabLayout<Id>,
        presentSelection: Bool
    ) {
        guard activationCompleted else { return }
        tabs.values.forEach { enforceRootTabbingIdentity(on: $0.window) }
        if !isRepairingMixedNativeGroups, repairMixedNativeGroupsIfNeeded() {
            return
        }
        isApplyingLayout = true
        defer { isApplyingLayout = false }

        reconcileEmptyPresentations(for: layout)
        guard activationCompleted else { return }

        // Materialize selected content before AppKit changes the visible
        // native selection. The selected tab can otherwise draw its empty
        // pre-materialization window while the controller is being built.
        materializeSelections(in: layout)
        guard activationCompleted else { return }

        // Keep already-detached native windows intact. Removing every window
        // from every group first looks deterministic, but AppKit may reuse a
        // just-emptied NSWindowTabGroup when the next window is inserted; a
        // detached singleton then gets merged back into the source group.
        // Instead, each desired logical window claims one existing native group
        // and only windows that actually move are removed.
        let desiredGroups: [(model: WindowTabLayout<Id>.Window, windows: [NSWindow])] =
            layout.windows.compactMap { model in
                let windows = model.tabIds.compactMap { tabs[AnyHashable($0)]?.window }
                guard !windows.isEmpty else { return nil }
                return (model, windows)
            }
        var claimedNativeGroups: Set<ObjectIdentifier> = []
        var nativeTargets: [UUID: NSWindowTabGroup] = [:]

        for desired in desiredGroups {
            let candidate = desired.windows.lazy.compactMap(\.tabGroup).first { nativeGroup in
                claimedNativeGroups.insert(ObjectIdentifier(nativeGroup)).inserted
            }
            if let candidate {
                nativeTargets[desired.model.id] = candidate
            }
        }
        for desired in desiredGroups {
            guard activationCompleted else { return }
            let windows = desired.windows
            guard let first = windows.first else { continue }
            first.tabbingMode = .preferred
            let group = nativeTargets[desired.model.id]
            let groupFrame = first.frame

            if let group {
                let desiredSet = Set(windows.map(ObjectIdentifier.init))
                let localSet = Set(tabs.values.map { ObjectIdentifier($0.window) })
                for extra in Array(group.windows)
                where localSet.contains(ObjectIdentifier(extra))
                    && !desiredSet.contains(ObjectIdentifier(extra)) {
                    group.removeWindow(extra)
                }

                for (index, window) in windows.enumerated() {
                    if window.tabGroup !== group {
                        window.tabGroup?.removeWindow(window)
                        window.setFrame(groupFrame, display: false)
                        group.insertWindow(window, at: min(index, group.windows.count))
                    } else if group.windows.firstIndex(of: window) != index {
                        group.removeWindow(window)
                        group.insertWindow(window, at: min(index, group.windows.count))
                    }
                }
            } else {
                // No existing group can be reused (the logical layout split
                // one old group into multiple windows). Explicitly ungroup the
                // desired windows, then let AppKit create a fresh group from
                // the first window.
                windows.forEach { $0.tabGroup?.removeWindow($0) }
                for (index, window) in windows.dropFirst().enumerated() {
                    window.setFrame(groupFrame, display: false)
                    first.addTabbedWindow(window, ordered: .above)
                    if let nativeGroup = first.tabGroup {
                        nativeGroup.insertWindow(window, at: index + 1)
                    }
                }
            }

            if let selected = tabs[AnyHashable(desired.model.selectedTabId)]?.window,
               let nativeGroup = first.tabGroup {
                nativeGroup.selectedWindow = selected
            }

            if desired.model.tabIds.count == 1 {
                ensureTabBarVisible(for: first)
                first.orderFront(nil)
            }
        }

        guard activationCompleted else { return }
        if presentSelection,
           let activeId = layout.activeWindowId,
           let activeWindow = layout.windows.first(where: { $0.id == activeId }) {
            if let selectedTabId = activeWindow.selectedTabId,
               let selected = tabs[AnyHashable(selectedTabId)]?.window {
                selected.makeKeyAndOrderFront(nil)
            } else {
                emptyPresentations[activeId]?.makeKeyAndOrderFront(nil)
            }
        }

        applyRequestedTabOverviewVisibility()

        // A source-array insertion can create the first native group after
        // activation; refresh KVO coverage after every native layout write.
        observeNativeGroups()
        guard activationCompleted else { return }
        isApplyingLayout = false
        updateMaterializationProjection()
    }

    /// Repairs an AppKit group that contains windows owned by another root.
    /// Only local windows are detached; the foreign root is asked to restore
    /// its own unchanged declarative layout on its next reconciliation pass.
    private func repairMixedNativeGroupsIfNeeded() -> Bool {
        guard !isRepairingMixedNativeGroups else { return false }
        let localWindows = tabs.values.map(\.window)
        let localIds = Set(localWindows.map(ObjectIdentifier.init))
        var seenGroups: Set<ObjectIdentifier> = []
        let mixedGroups = localWindows.compactMap(\.tabGroup).filter { group in
            seenGroups.insert(ObjectIdentifier(group)).inserted
                && group.windows.contains { !localIds.contains(ObjectIdentifier($0)) }
        }
        guard !mixedGroups.isEmpty else { return false }

        isRepairingMixedNativeGroups = true
        defer { isRepairingMixedNativeGroups = false }

        for group in mixedGroups {
            for foreignWindow in group.windows
            where !localIds.contains(ObjectIdentifier(foreignWindow)) {
                guard let proxy = foreignWindow.delegate as? _WindowTabDelegateProxy,
                      let foreignRoot = proxy.group as? _WindowTabForeignMembershipRuntime,
                      (foreignRoot as AnyObject) !== self else {
                    continue
                }
                foreignRoot.requestLayoutRestoreAfterForeignMembership()
            }
        }

        for group in mixedGroups {
            for localWindow in Array(group.windows)
            where localIds.contains(ObjectIdentifier(localWindow)) {
                enforceRootTabbingIdentity(on: localWindow)
                group.removeWindow(localWindow)
            }
        }

        applyLayoutToNative(layoutState.wrappedValue, presentSelection: false)
        return true
    }

    private func updateMaterializationProjection() {
        guard activationCompleted else { return }

        let layout = layoutState.wrappedValue
        var nextNativeWindowIds: [UUID: ObjectIdentifier] = [:]
        var nextStates: [UUID: WindowTabMaterializationState] = [:]
        let connected = WindowTabMaterializationState.materializedNative(connection: .connected)

        for window in layout.windows {
            let windows = window.tabIds.compactMap { tabs[AnyHashable($0)]?.window }
            if let first = windows.first {
                nextStates[window.id] = connected
                if let nativeGroup = first.tabGroup {
                    nextNativeWindowIds[window.id] = ObjectIdentifier(nativeGroup)
                } else if windows.count == 1 {
                    nextNativeWindowIds[window.id] = ObjectIdentifier(first)
                }
            } else if let presentation = emptyPresentations[window.id] {
                nextStates[window.id] = connected
                nextNativeWindowIds[window.id] = ObjectIdentifier(presentation)
            }
        }

        let previousNativeWindowIds = nativePresentationWindowIds
        let currentNativeIdentities = Set(nextNativeWindowIds.values)
        var discardedWindowIds: [UUID] = []
        for (windowId, nativeId) in previousNativeWindowIds {
            guard nextNativeWindowIds[windowId] == nil,
                  !currentNativeIdentities.contains(nativeId) else {
                continue
            }
            discardedWindowIds.append(windowId)
        }

        var materializationEvents: [WindowTabGroupEvent] = []
        for (windowId, state) in nextStates {
            guard materializationStates[windowId] != state else { continue }
            materializationEvents.append(.materializationChanged(windowId: windowId, state: state))
        }

        materializationStates = nextStates
        nativePresentationWindowIds = nextNativeWindowIds

        for event in materializationEvents {
            guard activationCompleted else { return }
            materializationEventHandler?(event)
        }
        for windowId in discardedWindowIds {
            guard activationCompleted else { return }
            materializationEventHandler?(.windowDiscarded(windowId: windowId, sessionIdentifier: nil))
        }
    }

    private func observeNativeGroups() {
        groupObservers.forEach { $0.invalidate() }
        groupObservers.removeAll()
        windowObservers.forEach { NotificationCenter.default.removeObserver($0.value) }
        windowObservers.removeAll()
        var observed: Set<ObjectIdentifier> = []
        for tab in tabs.values {
            windowObservers.append(
                _WindowTabNotificationToken(value: NotificationCenter.default.addObserver(
                    forName: NSWindow.didBecomeKeyNotification,
                    object: tab.window,
                    queue: .main
                ) { [relay = reconciliationRelay] _ in
                    Task { @MainActor in relay.schedule() }
                })
            )
            guard let group = tab.window.tabGroup else { continue }
            let identifier = ObjectIdentifier(group)
            guard observed.insert(identifier).inserted else { continue }
            groupObservers.append(group.observe(\.windows, options: [.new]) { [relay = reconciliationRelay] _, _ in
                Task { @MainActor in relay.schedule() }
            })
            groupObservers.append(group.observe(\.selectedWindow, options: [.new]) { [relay = reconciliationRelay] _, _ in
                Task { @MainActor in relay.schedule() }
            })
        }
        for window in emptyPresentations.values {
            windowObservers.append(
                _WindowTabNotificationToken(value: NotificationCenter.default.addObserver(
                    forName: NSWindow.didBecomeKeyNotification,
                    object: window,
                    queue: .main
                ) { [relay = reconciliationRelay] _ in
                    Task { @MainActor in relay.schedule() }
                })
            )
        }
    }

    fileprivate func scheduleNativeReconciliation() {
        guard activationCompleted, !isApplyingLayout, !pendingNativeReconciliation else { return }
        pendingNativeReconciliation = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingNativeReconciliation = false
            self.reconcileFromNative()
        }
    }

    fileprivate func requestLayoutRestoreAfterForeignMembership() {
        guard activationCompleted else { return }
        needsLayoutRestoreAfterForeignMembership = true
        scheduleNativeReconciliation()
    }

    private func reconcileFromNative(preferredWindow: NSWindow? = nil) {
        guard !isApplyingLayout else { return }
        if needsLayoutRestoreAfterForeignMembership {
            needsLayoutRestoreAfterForeignMembership = false
            applyLayoutToNative(layoutState.wrappedValue, presentSelection: false)
            return
        }
        if repairMixedNativeGroupsIfNeeded() { return }

        let previous = layoutState.wrappedValue
        var nativeGroups: [(windows: [NSWindow], selected: NSWindow?)] = []
        var seenGroups: Set<ObjectIdentifier> = []

        for tabId in previous.tabIds {
            guard let window = tabs[AnyHashable(tabId)]?.window else { continue }
            if let group = window.tabGroup {
                let identifier = ObjectIdentifier(group)
                guard seenGroups.insert(identifier).inserted else { continue }
                nativeGroups.append((group.windows, group.selectedWindow))
            } else {
                nativeGroups.append(([window], window))
            }
        }

        // AppKit has already switched its selected window by the time KVO is
        // delivered. Build that controller before the next display pass so a
        // first visit cannot expose a transparent/empty native window.
        nativeGroups.forEach { native in
            guard let selected = native.selected,
                  let tab = tabs.first(where: { $0.value.window === selected })?.value else {
                return
            }
            tab.materialize()
        }

        var usedPrevious: Set<UUID> = []
        var assignedWindowIds: Set<UUID> = []
        let previousWindowIds = Set(previous.windows.map(\.id))
        var nativeLayouts: [(window: WindowTabLayout<Id>.Window, previousIndex: Int?, nativeIndex: Int)] = []
        for (nativeIndex, native) in nativeGroups.enumerated() {
            let ids = native.windows.compactMap { window in
                tabs.first { $0.value.window === window }?.key.base as? Id
            }
            guard !ids.isEmpty else { continue }
            let previousMatch = previous.windows.enumerated()
                .compactMap { index, candidate -> (index: Int, overlap: Int, window: WindowTabLayout<Id>.Window)? in
                    guard !candidate.tabIds.isEmpty, !usedPrevious.contains(candidate.id) else {
                        return nil
                    }
                    let overlap = candidate.tabIds.filter(ids.contains).count
                    guard overlap > 0 else { return nil }
                    return (index, overlap, candidate)
                }
                .sorted { lhs, rhs in
                    lhs.overlap == rhs.overlap
                        ? lhs.index < rhs.index
                        : lhs.overlap > rhs.overlap
                }
                .first

            let windowId: UUID
            let previousIndex: Int?
            if let previousMatch {
                windowId = previousMatch.window.id
                previousIndex = previousMatch.index
                usedPrevious.insert(previousMatch.window.id)
            } else {
                var freshId = UUID()
                while previousWindowIds.contains(freshId) || assignedWindowIds.contains(freshId) {
                    freshId = UUID()
                }
                windowId = freshId
                previousIndex = nil
            }
            assignedWindowIds.insert(windowId)
            let selected = native.selected.flatMap { selectedWindow in
                tabs.first { $0.value.window === selectedWindow }?.key.base as? Id
            } ?? ids.first
            nativeLayouts.append((
                .init(id: windowId, tabIds: ids, selectedTabId: selected),
                previousIndex,
                nativeIndex
            ))
        }

        var orderedLayouts = nativeLayouts.map { entry in
            (order: entry.previousIndex ?? (previous.windows.count + entry.nativeIndex),
             tie: entry.nativeIndex,
             window: entry.window)
        }
        for (index, window) in previous.windows.enumerated()
        where window.tabIds.isEmpty {
            orderedLayouts.append((index, -1, window))
        }
        let windows = orderedLayouts.sorted {
            $0.order == $1.order ? $0.tie < $1.tie : $0.order < $1.order
        }.map(\.window)

        guard !windows.isEmpty else { return }
        let preferredWindowId = preferredWindow.flatMap { window in
            if let emptyWindowId = emptyPresentations.first(where: { $0.value === window })?.key {
                return emptyWindowId
            }
            return nativeLayouts.first { entry in
                nativeGroups[entry.nativeIndex].windows.contains { $0 === window }
            }?.window.id
        }
        let activeWindowId = preferredWindowId
            ?? nativeLayouts.first { entry in
                nativeGroups[entry.nativeIndex].windows.contains(where: \.isKeyWindow)
            }?.window.id
            ?? windows.first { window in
                window.tabIds.isEmpty && emptyPresentations[window.id]?.isKeyWindow == true
            }?.id
            ?? previous.activeWindowId.flatMap { id in windows.contains { $0.id == id } ? id : nil }
            ?? windows[0].id
        let next = WindowTabLayout(windows: windows, activeWindowId: activeWindowId)
        isApplyingLayout = true
        layoutState.wrappedValue = next
        isApplyingLayout = false
        updateCollectionOrders(from: next)
        materializeSelections(in: next)
        ensureTabBarsVisible(in: next)
        observeNativeGroups()
        updateMaterializationProjection()
    }

    private func updateCollectionOrders(from layout: WindowTabLayout<Id>) {
        for collection in collections {
            let collectionIds = Set(collection.currentTabs.map(\.0))
            let ordered = layout.tabIds.compactMap { id -> AnyHashable? in
                let any = AnyHashable(id)
                return collectionIds.contains(any) ? any : nil
            }
            collection.reorderSource(to: ordered)
        }
    }

    private func closeTab(
        _ anyId: AnyHashable,
        force: Bool,
        expectedOwner: _WindowTabOwnershipRegistry.Owner? = nil,
        removeSource: Bool = true
    ) {
        guard let owner = tabOwnership.owner(for: anyId),
              expectedOwner == nil || expectedOwner == owner,
              let currentTab = tabs[anyId] else { return }
        rememberEmptyWindowFrame(for: anyId, window: currentTab.window)
        guard let tab = unregisterTab(anyId, ownedBy: owner) else { return }
        // Clear the proxy before closing the native window. Otherwise AppKit
        // can send its close notifications to a proxy that was already
        // released from `delegateProxies`, leaving a dangling delegate.
        let ownership = detachWindowOwnership(from: tab.window)
        retainPendingClose(anyId, tab: tab, ownership: ownership)
        let nextLayout: WindowTabLayout<Id>
        if let id = anyId.base as? Id {
            nextLayout = layoutState.wrappedValue.removing(id)
        } else {
            nextLayout = layoutState.wrappedValue
        }
        isApplyingLayout = true
        layoutState.wrappedValue = nextLayout
        isApplyingLayout = false
        if removeSource {
            removeSourceItem(for: anyId, ownedBy: owner)
        }
        if force {
            tab.window.close()
        } else {
            tab.window.performClose(nil)
        }
    }

    private func unregisterTab(
        _ id: AnyHashable,
        ownedBy owner: _WindowTabOwnershipRegistry.Owner
    ) -> AnyWindowTab? {
        guard tabOwnership.owner(for: id) == owner,
              let tab = tabs.removeValue(forKey: id) else { return nil }
        precondition(tabOwnership.remove(id, ownedBy: owner), "WindowTabGroup tab ownership was lost")
        tabRegistrationOrder.removeAll { $0 == id }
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

    private func rememberEmptyWindowFrame(for anyId: AnyHashable, window: NSWindow) {
        guard let id = anyId.base as? Id,
              let model = layoutState.wrappedValue.window(containing: id),
              model.tabIds.count == 1 else { return }
        pendingEmptyWindowFrames[model.id] = window.frame
    }

    fileprivate func closeDecision(window: NSWindow) -> WindowTabCloseDecision {
        let portablePolicyAlreadyEvaluated =
            programmaticCloseAuthorizations.remove(ObjectIdentifier(window)) != nil
        guard let tab = tabs.first(where: { $0.value.window === window })?.value else {
            return .allow
        }
        guard tab.closeAllowed else { return .deny }

        guard let tabId = tabs.first(where: { $0.value.window === window })?.key.base as? Id,
              let group = layoutState.wrappedValue.window(containing: tabId) else {
            return .allow
        }
        if !portablePolicyAlreadyEvaluated,
           let decision = onCloseRequestHandler?(tabId, group.id),
           decision != .allow {
            return decision
        }

        guard let onLastTabCloseHandler,
              let lastTabGroup = layoutState.wrappedValue.windows.first(where: {
                  $0.tabIds.count == 1 && $0.tabIds.contains(tabId)
              }) else {
            return .allow
        }

        return onLastTabCloseHandler(tabId, lastTabGroup.id, window)
    }

    fileprivate func didClose(window: NSWindow) {
        if let windowId = emptyPresentations.first(where: { $0.value === window })?.key {
            emptyPresentations.removeValue(forKey: windowId)
            retainPendingClosedPresentation(windowId, window: window)
            guard !isApplyingLayout else { return }
            isApplyingLayout = true
            layoutState.wrappedValue = layoutState.wrappedValue.removingWindow(windowId)
            isApplyingLayout = false
            if activationCompleted {
                applyLayoutToNative(layoutState.wrappedValue, presentSelection: true)
            }
            return
        }
        guard let anyId = tabs.first(where: { $0.value.window === window })?.key else { return }
        guard tabs[anyId]?.closeAllowed != false else { return }
        guard let id = anyId.base as? Id else { return }
        guard let registrationOwner = tabOwnership.owner(for: anyId),
              let tab = unregisterTab(anyId, ownedBy: registrationOwner) else { return }
        // `windowWillClose` is currently executing on the delegate proxy, so
        // detach the native delegate first and keep the proxy alive through
        // the callback's `withExtendedLifetime` scope below.
        let ownership = detachWindowOwnership(from: window)
        retainPendingClose(anyId, tab: tab, ownership: ownership)
        let currentLayout = layoutState.wrappedValue
        let nextLayout = currentLayout.window(containing: id).map { logicalWindow in
            logicalWindow.tabIds.count == 1
                ? currentLayout.removingWindow(logicalWindow.id)
                : currentLayout.removing(id)
        } ?? currentLayout.removing(id)
        isApplyingLayout = true
        layoutState.wrappedValue = nextLayout
        isApplyingLayout = false
        removeSourceItem(for: anyId, ownedBy: registrationOwner)
        normalizeLayoutToRegisteredTabs()
        if activationCompleted {
            applyLayoutToNative(layoutState.wrappedValue, presentSelection: true)
        } else {
            observeNativeGroups()
        }
    }

    fileprivate func newWindowForTab(from sourceWindow: NSWindow?) {
        synchronizeNativeLayout(preferredWindow: sourceWindow)
        // Reconciliation derives activeWindowId from the native key window;
        // use that authoritative selection after the synchronous pass rather
        // than a potentially stale identity lookup during AppKit's action.
        onNewTabHandler?(layoutState.wrappedValue.activeWindowId)
    }

    private func materializeSelections(in layout: WindowTabLayout<Id>) {
        for window in layout.windows {
            guard activationCompleted else { return }
            guard let selectedTabId = window.selectedTabId else { continue }
            tabs[AnyHashable(selectedTabId)]?.materialize()
            guard activationCompleted else { return }
        }
    }

    private func ensureTabBarsVisible(in layout: WindowTabLayout<Id>) {
        layout.windows
            .filter { $0.tabIds.count == 1 }
            .compactMap { tabs[AnyHashable($0.tabIds[0])]?.window }
            .forEach(ensureTabBarVisible(for:))
    }

    private func ensureTabBarVisible(for window: NSWindow) {
        guard window.tabGroup?.isTabBarVisible != true else { return }
        window.toggleTabBar(nil)
    }

    private func applyRequestedTabOverviewVisibility() {
        guard let requestedTabOverviewVisibility,
              let tabGroup = activeWindow?.tabGroup else { return }
        tabGroup.isOverviewVisible = requestedTabOverviewVisibility
    }

    private func nativeTabId(for window: NSWindow) -> AnyHashable? {
        tabs.first { $0.value.window === window }?.key
    }

    private func detachWindowOwnership(
        from window: NSWindow,
        restoreDelegate: Bool = true
    ) -> (windowProxy: WindowProxy?, delegateProxy: _WindowTabDelegateProxy?) {
        let windowId = ObjectIdentifier(window)
        let delegateProxy = delegateProxies.removeValue(forKey: windowId)
        if let delegateProxy {
            if restoreDelegate {
                delegateProxy.restoreDelegate(on: window)
            } else {
                window.delegate = nil
            }
        }
        return (
            windowProxy: windowProxies.removeValue(forKey: windowId),
            delegateProxy: delegateProxy
        )
    }

    private func retainPendingClose(
        _ id: AnyHashable,
        tab: AnyWindowTab,
        ownership: (windowProxy: WindowProxy?, delegateProxy: _WindowTabDelegateProxy?)
    ) {
        pendingClosedTabs[id] = .init(
            tab: tab,
            windowProxy: ownership.windowProxy,
            delegateProxy: ownership.delegateProxy
        )
        DispatchQueue.main.async { [weak self] in
            self?.pendingClosedTabs.removeValue(forKey: id)
        }
    }

}

extension WindowTabGroup: _MacAppBuilderRootLifetime {}

extension WindowTabGroup: _WindowTabForeignMembershipRuntime {}

@MainActor
private final class _WindowTabDelegateProxy: NSObject, NSWindowDelegate {
    weak var group: (any WindowTabGroupRuntime)?
    weak var sourceWindow: NSWindow?
    // NSObject's Objective-C forwarding hooks are nonisolated. AppKit calls
    // them synchronously on the main thread, so this weak bridge avoids
    // crossing the actor boundary while preserving the delegate's lifetime.
    // [PA1][RT5]
    nonisolated(unsafe) weak var forward: NSWindowDelegate?

    init(
        group: any WindowTabGroupRuntime,
        sourceWindow: NSWindow,
        forward: NSWindowDelegate?
    ) {
        self.group = group
        self.sourceWindow = sourceWindow
        self.forward = forward
        super.init()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let decision = (group as? _WindowTabCloseRuntime)?.closeDecision(window: sender) ?? .allow
        switch decision {
        case .handled:
            return false
        case .deny:
            NSSound.beep()
            return false
        case .allow:
            break
        }
        return forward?.windowShouldClose?(sender) ?? true
    }

    func windowWillClose(_ notification: Notification) {
        withExtendedLifetime(self) {
            if let window = notification.object as? NSWindow {
                (group as? _WindowTabCloseRuntime)?.didClose(window: window)
            }
            forward?.windowWillClose?(notification)
        }
    }

    /// Receives AppKit's native tab-bar plus action.
    @objc func newWindowForTab(_ sender: Any?) {
        (group as? _WindowTabNewTabRuntime)?.newWindowForTab(from: sourceWindow)
    }

    override func responds(to selector: Selector!) -> Bool {
        if selector == #selector(windowShouldClose(_:))
            || selector == #selector(windowWillClose(_:))
            || #selector(newWindowForTab(_:)) == selector {
            return true
        }
        return forward?.responds(to: selector) == true || super.responds(to: selector)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        if selector == #selector(windowShouldClose(_:))
            || selector == #selector(windowWillClose(_:))
            || #selector(newWindowForTab(_:)) == selector {
            return nil
        }
        if forward?.responds(to: selector) == true {
            return forward
        }
        return super.forwardingTarget(for: selector)
    }

    fileprivate func restoreDelegate(on window: NSWindow) {
        window.delegate = forward
    }
}

@MainActor
private protocol _WindowTabCloseRuntime: AnyObject {
    func closeDecision(window: NSWindow) -> WindowTabCloseDecision
    func didClose(window: NSWindow)
}

@MainActor
private protocol _WindowTabNewTabRuntime: AnyObject {
    func newWindowForTab(from sourceWindow: NSWindow?)
}

/// A lightweight proxy used by group-level window configuration closures.
@MainActor
private final class WindowProxy: Window {
    init(window: NSWindow) {
        super.init(existing: window)
    }
}

extension WindowTabGroup: _WindowTabCloseRuntime {}
extension WindowTabGroup: _WindowTabNewTabRuntime {}
extension WindowTabGroup: _WindowTabReconciliationSink {}

extension WindowTabGroup: WindowTabBuilderContent {
    /// Groups are app-builder roots rather than nested tab expressions.
    public var windowTabBuilderItem: WindowTabBuilderItem { .none }
}
#endif
#endif
#endif
