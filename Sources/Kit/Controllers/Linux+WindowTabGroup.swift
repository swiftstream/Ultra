#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore
import UltraGTK

@MainActor
struct _GTKWindowTabOwnershipRegistry {
    enum Owner: Equatable {
        case direct
        case collection(ObjectIdentifier)
    }

    enum ValidationError: Error, Equatable {
        case duplicateIdInSnapshot
        case alreadyOwned
        case retainedTabIdentityChanged
    }

    private var owners: [AnyHashable: Owner] = [:]

    func owner(for id: AnyHashable) -> Owner? {
        owners[id]
    }

    func validateDirectRegistration(_ id: AnyHashable) throws {
        guard owners[id] == nil else { throw ValidationError.alreadyOwned }
    }

    func validateCollectionSnapshot(
        _ snapshot: [(AnyHashable, AnyWindowTab)],
        from collection: AnyWindowTabCollection,
        registeredTabs: [AnyHashable: AnyWindowTab]
    ) throws {
        let collectionOwner = Owner.collection(ObjectIdentifier(collection))
        var seenIds: Set<AnyHashable> = []
        for (id, tab) in snapshot {
            guard seenIds.insert(id).inserted else {
                throw ValidationError.duplicateIdInSnapshot
            }
            guard let existingOwner = owners[id] else { continue }
            guard existingOwner == collectionOwner else {
                throw ValidationError.alreadyOwned
            }
            guard let retainedTab = registeredTabs[id], retainedTab === tab else {
                throw ValidationError.retainedTabIdentityChanged
            }
        }
    }

    mutating func claim(_ id: AnyHashable, for owner: Owner) {
        precondition(owners[id] == nil, "GTK WindowTabGroup tab ownership must be unique within a root")
        owners[id] = owner
    }

    @discardableResult
    mutating func remove(_ id: AnyHashable, ownedBy owner: Owner) -> Bool {
        guard owners[id] == owner else { return false }
        owners.removeValue(forKey: id)
        return true
    }

    mutating func removeAll() {
        owners.removeAll(keepingCapacity: false)
    }
}

/// A GTK realization of Ultra's portable logical tab layout.
///
/// Logical window and tab identities remain authoritative. GTK windows and
/// notebooks are private reconciliation state owned by this root.
@MainActor
public final class WindowTabGroup<Id: Hashable>: AppBuilderContent, AnyWindowTabGroup,
    WindowTabGroupRuntime, _GTKWindowTabGroupRuntimeBinding {
    private struct ClosePlan {
        let windowId: UUID
        let tabIds: [AnyHashable]
        let layout: WindowTabLayout<Id>
        let tabs: [AnyHashable: AnyWindowTab]
    }

    public var appBuilderContent: AppBuilderItem { .windowTabGroup(self) }
    public let layoutState: UState<WindowTabLayout<Id>>
    public private(set) var materializationStates: [UUID: WindowTabMaterializationState] = [:]

    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var tabs: [AnyHashable: AnyWindowTab] = [:]
    private var tabRegistrationOrder: [AnyHashable] = []
    private var tabOwnership = _GTKWindowTabOwnershipRegistry()
    private var collections: [AnyWindowTabCollection] = []
    private var emptyWindowContent: ((UUID) -> BodyBuilder.Result)?
    private var materializationEventHandler: ((WindowTabGroupEvent) -> Void)?
    private var onCloseRequestHandler: ((Id, UUID) -> WindowTabCloseDecision)?
    private var gtkRuntime: _GTKWindowTabGroupRuntime<Id>?
    private var pendingClosePlans: [UUID: ClosePlan] = [:]
    private var evaluatingCloseWindows: Set<UUID> = []
    private var isApplyingLayout = false
    private var isActivated = false
    private var isTerminal = false
    private var gtkRuntimeTeardownCount = 0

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

    /// Creates a group from a value layout.
    public convenience init(
        _ layout: WindowTabLayout<Id>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        self.init(UState(wrappedValue: layout), content: content, emptyWindowContent: nil)
    }

    /// Creates a group bound to the supplied layout state.
    public convenience init(
        _ layout: UState<WindowTabLayout<Id>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        self.init(layout, content: content, emptyWindowContent: nil)
    }

    /// Creates a group that shows portable content while a logical window is empty.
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

    /// Creates a state-bound group that shows portable content while a logical window is empty.
    public convenience init(
        _ layout: UState<WindowTabLayout<Id>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block,
        @BodyBuilder emptyWindow: @escaping (UUID) -> BodyBuilder.Result
    ) {
        self.init(layout, content: content, emptyWindowContent: emptyWindow)
    }

    package func _gtkMakeEmptyWindowRoot(for windowId: UUID) -> BodyBuilder.Result? {
        emptyWindowContent?(windowId)
    }

    /// Activates reconciliation after the GTK AppBuilder root is installed.
    public func activate() {
        guard !isTerminal else { return }
        isActivated = true
        normalizeLayoutToRegisteredTabs()
        guard !isTerminal else { return }
        for group in layoutState.wrappedValue.windows {
            guard !isTerminal else { return }
            if materializationStates[group.id] == nil {
                setMaterializationState(.unrequested, for: group.id)
            }
            guard !isTerminal else { return }
        }
        guard !isTerminal, let gtkRuntime else { return }
        gtkRuntime.reconcile(snapshot: runtimeSnapshot)
    }

    /// Returns the current typed GTK materialization state for a logical window.
    public func materializationState(for windowId: UUID) -> WindowTabMaterializationState? {
        guard layoutState.wrappedValue.windows.contains(where: { $0.id == windowId }) else {
            return nil
        }
        return materializationStates[windowId] ?? .unrequested
    }

    /// Observes typed GTK presentation lifecycle changes.
    @discardableResult
    public func onMaterializationEvent(
        _ handler: @escaping (WindowTabGroupEvent) -> Void
    ) -> Self {
        materializationEventHandler = handler
        return self
    }

    /// Handles an explicit policy-aware close request for one tab.
    @discardableResult
    public func onCloseRequest(
        _ handler: @escaping (_ tabId: Id, _ windowId: UUID) -> WindowTabCloseDecision
    ) -> Self {
        onCloseRequestHandler = handler
        return self
    }

    /// Selects a tab in the group that currently contains it.
    @discardableResult
    public func selectTab(_ id: Id) -> Self {
        let layout = layoutState.wrappedValue
        guard layout.window(containing: id) != nil else { return self }
        layoutState.wrappedValue = layout.selecting(id)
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
        layoutState.wrappedValue = layoutState.wrappedValue.moving(id, to: windowId, at: index)
        return self
    }

    /// Moves a tab only when it belongs to the supplied source group.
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

    /// Detaches a tab into a new logical window.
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

    /// Merges one logical window into another.
    @discardableResult
    public func mergeWindow(_ windowId: UUID, into targetWindowId: UUID) -> Self {
        layoutState.wrappedValue = layoutState.wrappedValue.merging(
            window: windowId,
            into: targetWindowId
        )
        return self
    }

    /// Requests a policy-aware close for a registered tab.
    @discardableResult
    public func requestCloseTab(_ id: Id) -> Self {
        let anyId = AnyHashable(id)
        guard let window = layoutState.wrappedValue.window(containing: id),
              let token = prepareClosePlan(windowId: window.id, tabIds: [anyId]) else { return self }
        _ = commitPreparedTabClose(token, id: id)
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

    /// Makes one explicit attempt to materialize a logical window.
    @discardableResult
    public func retryMaterialization(for windowId: UUID) -> WindowTabRetryOutcome {
        guard let state = materializationState(for: windowId) else { return .windowNotFound }
        switch state {
        case .pending:
            return .alreadyPending
        case .materialized, .materializedSingleWindow, .materializedNative:
            return .alreadyMaterialized
        case .unsupported(let reason):
            return .unsupported(reason: reason)
        case .unrequested, .failed:
            if !isActivated { activate() }
            if let gtkRuntime { gtkRuntime.reconcile(snapshot: runtimeSnapshot) }
            return .requested
        }
    }

    // MARK: WindowTabGroupRuntime

    public func register(tab: AnyWindowTab) {
        precondition(!isTerminal, "A released GTK WindowTabGroup cannot accept tabs")
        do {
            try tabOwnership.validateDirectRegistration(tab.anyId)
        } catch {
            preconditionFailure("GTK WindowTabGroup received a tab Id already owned in this root: \(error)")
        }
        register(tab: tab, ownedBy: .direct)
    }

    private func register(tab: AnyWindowTab, ownedBy owner: _GTKWindowTabOwnershipRegistry.Owner) {
        precondition(!isTerminal, "A released GTK WindowTabGroup cannot accept tabs")
        precondition(tab is _GTKWindowTab, "GTK WindowTabGroup requires GTK WindowTab instances")
        precondition(tabs[tab.anyId] == nil && tabOwnership.owner(for: tab.anyId) == nil,
                     "GTK WindowTabGroup tab ownership must be unique within a root")
        tabs[tab.anyId] = tab
        tabOwnership.claim(tab.anyId, for: owner)
        tabRegistrationOrder.append(tab.anyId)
        if let gtkRuntime {
            (tab as? _GTKWindowTab)?._attachGTKRuntime(gtkRuntime.applicationRuntime)
        }
    }

    public func attach(collection: AnyWindowTabCollection) {
        guard !collections.contains(where: { $0 === collection }) else { return }
        let snapshot = collection.currentTabs
        do {
            try tabOwnership.validateCollectionSnapshot(snapshot, from: collection, registeredTabs: tabs)
        } catch {
            preconditionFailure("GTK WindowTabGroup rejected a collection tab ownership conflict: \(error)")
        }
        collections.append(collection)
        let owner = _GTKWindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collection))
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
            preconditionFailure("GTK WindowTabGroup rejected a collection tab ownership conflict: \(error)")
        }

        let owner = _GTKWindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collection))
        let currentIds = snapshot.map(\.0)
        gtkRuntime?.desiredStateDidChange()
        let removedIds = Set(oldIds).subtracting(currentIds)
        for id in removedIds where tabOwnership.owner(for: id) == owner {
            removeRegisteredTab(id, ownedBy: owner)
        }
        for (id, tab) in snapshot where tabOwnership.owner(for: id) == nil {
            register(tab: tab, ownedBy: owner)
        }
        normalizeLayoutToRegisteredTabs()
        reorderLayout(for: currentIds)
        reconcileIfActive()
    }

    // MARK: GTK root binding

    func _bindGTKRuntime(to application: GTKApplication) {
        precondition(!isTerminal, "A released GTK WindowTabGroup cannot be rebound")
        if let gtkRuntime {
            precondition(gtkRuntime.isBound(to: application), "GTK WindowTabGroup rebound to a different application")
            return
        }
        gtkRuntime = _GTKWindowTabGroupRuntime(owner: self, application: application)
        tabs.values.forEach { ($0 as? _GTKWindowTab)?._attachGTKRuntime(application.runtime) }
        if isActivated {
            gtkRuntime?.reconcile(snapshot: runtimeSnapshot)
        }
    }

    func _teardownGTKRuntime() {
        guard !isTerminal else { return }
        isTerminal = true
        gtkRuntimeTeardownCount += 1
        gtkRuntime?.teardown()
        gtkRuntime = nil
        collections.forEach { ($0 as? _GTKWindowTabCollectionTeardown)?._teardownGTKCollection() }
        for tab in tabs.values {
            (tab as? _GTKWindowTab)?._teardownGTKWindowTab()
        }
        tabs.removeAll(keepingCapacity: false)
        tabRegistrationOrder.removeAll(keepingCapacity: false)
        tabOwnership.removeAll()
        collections.removeAll(keepingCapacity: false)
        pendingClosePlans.removeAll(keepingCapacity: false)
        evaluatingCloseWindows.removeAll(keepingCapacity: false)
        stateBindingHolder.invalidateStates()
    }

    package var _gtkMaterializedWindowCount: Int {
        gtkRuntime?.presentationCount ?? 0
    }

    package var _gtkPresentationAllocationCount: Int {
        gtkRuntime?.presentationAllocations ?? 0
    }

    package var _gtkRuntimeNotebookGroupNameForTesting: String? {
        gtkRuntime?._gtkNotebookGroupNameForTesting
    }

    package var _gtkRuntimeTeardownCountForTesting: Int {
        gtkRuntimeTeardownCount
    }

    var _gtkRuntimeSnapshot: _GTKWindowTabGroupSnapshot<Id> { runtimeSnapshot }

    package func _gtkNotebook(for windowId: UUID) -> GTKNotebook? {
        gtkRuntime?.notebook(for: windowId)
    }

    package func _gtkWindow(for windowId: UUID) -> GTKWindow? {
        gtkRuntime?.window(for: windowId)
    }

    package func _gtkShowsEmptyWindowContent(for windowId: UUID) -> Bool {
        gtkRuntime?.isShowingEmptyWindowContent(for: windowId) ?? false
    }

    package func _gtkEmptyWindowView(for windowId: UUID) -> GTKView? {
        gtkRuntime?.emptyWindowView(for: windowId)
    }

    package func _gtkNativePage(for id: AnyHashable) -> GTKBox? {
        gtkRuntime?.nativePage(for: id)
    }

    package func _gtkProvisionalWindowId(for id: AnyHashable) -> UUID? {
        gtkRuntime?.provisionalWindowId(for: id)
    }

    package func _gtkProvisionalNotebook(for id: AnyHashable) -> GTKNotebook? {
        gtkRuntime?.provisionalNotebook(for: id)
    }

    package func _gtkRequestTearoutForTesting(_ id: AnyHashable) -> UUID? {
        gtkRuntime?.requestTearoutForTesting(tabId: id)
    }

    package func _gtkTearoutTokenForTesting(_ id: AnyHashable) -> UUID? {
        gtkRuntime?.tearoutTokenForTesting(tabId: id)
    }

    package func _gtkReplayTearoutSettlementForTesting(_ token: UUID) {
        gtkRuntime?.replayTearoutSettlementForTesting(token: token)
    }

    package var _gtkNativeEventTrace: [String] {
        gtkRuntime?._gtkNativeEventTrace ?? []
    }

    package func _gtkReplaySignalOrderForTesting(
        _ id: AnyHashable,
        signals: [String],
        in windowId: UUID
    ) {
        gtkRuntime?.replaySignalOrderForTesting(tabId: id, signals: signals, windowId: windowId)
    }

    package func _gtkApplyNativeLayout(_ layout: WindowTabLayout<Id>) {
        writeLayout(layout)
    }

    package func _gtkReorderSources(to layoutOrder: [AnyHashable]) {
        let order = Dictionary(uniqueKeysWithValues: layoutOrder.enumerated().map { ($0.element, $0.offset) })
        for collection in collections {
            let ownedIds = collection.currentTabs.map(\.0)
            let reordered = ownedIds.sorted {
                (order[$0] ?? Int.max) < (order[$1] ?? Int.max)
            }
            collection.reorderSource(to: reordered)
        }
    }

    package func _gtkPrepareWindowClose(_ windowId: UUID) -> UUID? {
        guard let window = layoutState.wrappedValue.windows.first(where: { $0.id == windowId }) else { return nil }
        return prepareClosePlan(windowId: windowId, tabIds: window.tabIds.map(AnyHashable.init))
    }

    package func _gtkCancelPreparedWindowClose(_ token: UUID) {
        pendingClosePlans.removeValue(forKey: token)
    }

    package func _gtkCommitPreparedWindowClose(_ token: UUID) -> Bool {
        guard let plan = pendingClosePlans.removeValue(forKey: token),
              !isTerminal,
              layoutState.wrappedValue == plan.layout,
              let window = plan.layout.windows.first(where: { $0.id == plan.windowId }),
              window.tabIds.map(AnyHashable.init).filter({ plan.tabIds.contains($0) }) == plan.tabIds,
              plan.tabIds.allSatisfy({ id in
                  guard let expected = plan.tabs[id], let current = tabs[id] else { return false }
                  return expected === current
              }) else { return false }

        // All source, tab, and layout writes begin only after every close callback
        // has allowed the exact captured group and the layout has been revalidated.
        gtkRuntime?.desiredStateDidChange()
        for id in plan.tabIds { removeSourceItem(for: id) }
        for id in plan.tabIds { removeRegisteredTab(id) }

        writeLayout(plan.layout.removingWindow(plan.windowId))
        reconcileIfActive()
        return true
    }

    private func commitPreparedTabClose(_ token: UUID, id: Id) -> Bool {
        let anyId = AnyHashable(id)
        guard let plan = pendingClosePlans.removeValue(forKey: token),
              !isTerminal,
              plan.tabIds == [anyId],
              layoutState.wrappedValue == plan.layout,
              plan.layout.window(containing: id)?.id == plan.windowId,
              let expected = plan.tabs[anyId],
              let current = tabs[anyId],
              expected === current else { return false }

        gtkRuntime?.desiredStateDidChange()
        removeSourceItem(for: anyId)
        removeRegisteredTab(anyId)
        writeLayout(plan.layout.removing(id))
        reconcileIfActive()
        return true
    }

    package func _gtkPageTabIds(for windowId: UUID) -> [AnyHashable] {
        gtkRuntime?.tabIds(in: windowId) ?? []
    }

    package func _gtkSelectedTabId(for windowId: UUID) -> AnyHashable? {
        gtkRuntime?.selectedTabId(in: windowId)
    }

    package func _gtkRegisteredTab(for id: AnyHashable) -> AnyWindowTab? {
        tabs[id]
    }

    package func _gtkSetMaterializationState(
        _ state: WindowTabMaterializationState,
        for windowId: UUID
    ) {
        setMaterializationState(state, for: windowId)
    }

    package func _gtkWindowDidDiscard(_ windowId: UUID) {
        guard !isTerminal else { return }
        materializationStates.removeValue(forKey: windowId)
        materializationEventHandler?(.windowDiscarded(windowId: windowId, sessionIdentifier: nil))
    }

    package func _gtkRemoveMaterializationState(for windowId: UUID) {
        materializationStates.removeValue(forKey: windowId)
    }

    package var _gtkRegisteredTabs: [AnyHashable: AnyWindowTab] { tabs }

    // MARK: Private layout management

    private var runtimeSnapshot: _GTKWindowTabGroupSnapshot<Id> {
        let windows = layoutState.wrappedValue.windows.map { group in
            _GTKWindowTabGroupSnapshot<Id>.Window(
                id: group.id,
                tabIds: group.tabIds.map(AnyHashable.init),
                selectedTabId: group.selectedTabId.map(AnyHashable.init)
            )
        }
        return _GTKWindowTabGroupSnapshot(
            windows: windows,
            activeWindowId: layoutState.wrappedValue.activeWindowId,
            tabs: tabs
        )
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
            guard let self, !self.isApplyingLayout, !self.isTerminal else { return }
            self.layoutDidChange(from: old, to: new)
        }.hold(in: stateBindingHolder)
    }

    private func layoutDidChange(
        from old: WindowTabLayout<Id>,
        to requested: WindowTabLayout<Id>
    ) {
        guard !isTerminal else { return }
        gtkRuntime?.desiredStateDidChange()
        guard !isTerminal else { return }
        let normalized = normalizedLayout(requested)
        if normalized != layoutState.wrappedValue {
            writeLayout(normalized)
        }
        guard !isTerminal else { return }

        let oldWindowIds = Set(old.windows.map(\.id))
        let newWindowIds = Set(normalized.windows.map(\.id))
        for group in normalized.windows {
            guard !isTerminal else { return }
            if materializationStates[group.id] == nil {
                setMaterializationState(.unrequested, for: group.id)
            }
        }

        guard !isTerminal else { return }
        if let gtkRuntime, isActivated {
            gtkRuntime.reconcile(snapshot: runtimeSnapshot)
        } else if !isTerminal {
            oldWindowIds.subtracting(newWindowIds).forEach { materializationStates.removeValue(forKey: $0) }
        }
    }

    private func normalizeLayoutToRegisteredTabs() {
        let current = layoutState.wrappedValue
        let normalized = normalizedLayout(current)
        if normalized != current { writeLayout(normalized) }
    }

    private func normalizedLayout(
        _ current: WindowTabLayout<Id>
    ) -> WindowTabLayout<Id> {
        let registered = tabRegistrationOrder.compactMap { id -> Id? in
            guard tabs[id] != nil else { return nil }
            return id.base as? Id
        }
        return current.normalizingRegisteredTabs(registered)
    }

    private func reorderLayout(for collectionIds: [AnyHashable]) {
        guard !collectionIds.isEmpty else { return }
        let sourceOrder = Dictionary(uniqueKeysWithValues: collectionIds.enumerated().map { ($0.element, $0.offset) })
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
        writeLayout(WindowTabLayout(windows: windows, activeWindowId: current.activeWindowId))
    }

    private func writeLayout(_ layout: WindowTabLayout<Id>) {
        isApplyingLayout = true
        layoutState.wrappedValue = layout
        isApplyingLayout = false
    }

    private func prepareClosePlan(windowId: UUID, tabIds: [AnyHashable]) -> UUID? {
        guard !isTerminal, evaluatingCloseWindows.insert(windowId).inserted else { return nil }
        defer { evaluatingCloseWindows.remove(windowId) }

        let layout = layoutState.wrappedValue
        guard let window = layout.windows.first(where: { $0.id == windowId }),
              window.tabIds.map(AnyHashable.init).filter({ tabIds.contains($0) }) == tabIds,
              Set(tabIds).count == tabIds.count else { return nil }
        var capturedTabs: [AnyHashable: AnyWindowTab] = [:]
        var allowed = true

        // Evaluate every eligible tab in logical order before any source or layout mutation.
        for anyId in tabIds {
            guard let tab = tabs[anyId], let typedId = anyId.base as? Id else {
                allowed = false
                continue
            }
            capturedTabs[anyId] = tab
            guard tab.closeAllowed else {
                allowed = false
                continue
            }
            switch onCloseRequestHandler?(typedId, windowId) ?? .allow {
            case .allow: break
            case .deny, .handled: allowed = false
            }
        }

        guard allowed,
              !isTerminal,
              layoutState.wrappedValue == layout,
              let currentWindow = layoutState.wrappedValue.windows.first(where: { $0.id == windowId }),
              currentWindow.tabIds.map(AnyHashable.init).filter({ tabIds.contains($0) }) == tabIds,
              capturedTabs.values.allSatisfy({ $0.closeAllowed }),
              tabIds.allSatisfy({ id in
                  guard let expected = capturedTabs[id], let current = tabs[id] else { return false }
                  return expected === current
              }) else { return nil }

        let token = UUID()
        pendingClosePlans[token] = ClosePlan(windowId: windowId, tabIds: tabIds, layout: layout, tabs: capturedTabs)
        return token
    }

    private func removeSourceItem(for id: AnyHashable) {
        guard case .collection(let collectionId) = tabOwnership.owner(for: id),
              let collection = collections.first(where: { ObjectIdentifier($0) == collectionId }) else {
            return
        }
        collection.removeSourceItem(with: id)
    }

    private func removeRegisteredTab(
        _ id: AnyHashable,
        ownedBy expectedOwner: _GTKWindowTabOwnershipRegistry.Owner? = nil
    ) {
        guard let owner = tabOwnership.owner(for: id),
              expectedOwner == nil || expectedOwner == owner,
              let tab = tabs.removeValue(forKey: id) else { return }
        precondition(tabOwnership.remove(id, ownedBy: owner), "GTK WindowTabGroup tab ownership was lost")
        tabRegistrationOrder.removeAll { $0 == id }
        gtkRuntime?.removeTab(id: id, tab: tab)
        (tab as? _GTKWindowTab)?._teardownGTKWindowTab()
    }

    private func reconcileIfActive() {
        guard !isTerminal, isActivated, let gtkRuntime else { return }
        let current = layoutState.wrappedValue
        for group in current.windows {
            guard !isTerminal else { return }
            if materializationStates[group.id] == nil {
                setMaterializationState(.unrequested, for: group.id)
            }
        }
        guard !isTerminal else { return }
        gtkRuntime.reconcile(snapshot: runtimeSnapshot)
    }

    private func setMaterializationState(
        _ state: WindowTabMaterializationState,
        for windowId: UUID
    ) {
        guard !isTerminal, materializationStates[windowId] != state else { return }
        materializationStates[windowId] = state
        materializationEventHandler?(.materializationChanged(windowId: windowId, state: state))
    }
}

#endif
