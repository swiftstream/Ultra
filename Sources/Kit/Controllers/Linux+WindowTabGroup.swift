#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore
import UltraGTK

/// A GTK realization of Ultra's portable logical tab topology.
///
/// Logical group and tab identities remain authoritative. GTK windows and
/// notebooks are private reconciliation state owned by this root.
@MainActor
public final class WindowTabGroup<ID: Hashable>: AppBuilderContent, AnyWindowTabGroup,
    WindowTabGroupRuntime, _GTKWindowTabGroupRuntimeBinding {
    private struct ClosePlan {
        let groupID: UUID
        let tabIDs: [AnyHashable]
        let topology: WindowTabTopology<ID>
        let tabs: [AnyHashable: AnyWindowTab]
    }

    public var appBuilderContent: AppBuilderItem { .windowTabGroup(self) }
    public let topologyState: UState<WindowTabTopology<ID>>
    public private(set) var materializationStates: [UUID: WindowTabMaterializationState] = [:]

    private let stateBindingHolder = TempStatesHolder()
    private var tabs: [AnyHashable: AnyWindowTab] = [:]
    private var tabRegistrationOrder: [AnyHashable] = []
    private var collections: [AnyWindowTabCollection] = []
    private var materializationEventHandler: ((WindowTabGroupEvent) -> Void)?
    private var onCloseRequestHandler: ((ID, UUID) -> WindowTabCloseDecision)?
    private var gtkRuntime: _GTKWindowTabGroupRuntime<ID>?
    private var pendingClosePlans: [UUID: ClosePlan] = [:]
    private var evaluatingCloseGroups: Set<UUID> = []
    private var isApplyingTopology = false
    private var isActivated = false
    private var isTerminal = false

    /// Creates a group from a value topology.
    public init(
        _ topology: WindowTabTopology<ID>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        topologyState = UState(wrappedValue: topology)
        process(content().windowTabBuilderItem)
        installTopologyListener()
    }

    /// Creates a group bound to the supplied topology state.
    public init(
        _ topology: UState<WindowTabTopology<ID>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        topologyState = topology
        process(content().windowTabBuilderItem)
        installTopologyListener()
    }

    /// Activates reconciliation after the GTK AppBuilder root is installed.
    public func activate() {
        guard !isTerminal else { return }
        isActivated = true
        normalizeTopologyToRegisteredTabs()
        topologyState.wrappedValue.groups.forEach { group in
            if materializationStates[group.id] == nil {
                setMaterializationState(.unrequested, for: group.id)
            }
        }
        if let gtkRuntime {
            gtkRuntime.reconcile(snapshot: runtimeSnapshot)
        }
    }

    /// Returns the current typed GTK materialization state for a logical group.
    public func materializationState(for groupID: UUID) -> WindowTabMaterializationState? {
        guard topologyState.wrappedValue.groups.contains(where: { $0.id == groupID }) else {
            return nil
        }
        return materializationStates[groupID] ?? .unrequested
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
        _ handler: @escaping (_ tabID: ID, _ groupID: UUID) -> WindowTabCloseDecision
    ) -> Self {
        onCloseRequestHandler = handler
        return self
    }

    /// Selects a tab in the group that currently contains it.
    @discardableResult
    public func selectTab(_ id: ID) -> Self {
        let topology = topologyState.wrappedValue
        guard topology.group(containing: id) != nil else { return self }
        topologyState.wrappedValue = topology.selecting(id)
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
        topologyState.wrappedValue = topologyState.wrappedValue.moving(id, to: groupID, at: index)
        return self
    }

    /// Moves a tab only when it belongs to the supplied source group.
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

    /// Detaches a tab into a new logical group.
    @discardableResult
    public func detachTab(_ id: ID, into newGroupID: UUID = UUID()) -> Self {
        topologyState.wrappedValue = topologyState.wrappedValue.detaching(id, newGroupID: newGroupID)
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
        topologyState.wrappedValue = topologyState.wrappedValue.merging(
            group: groupID,
            into: targetGroupID
        )
        return self
    }

    /// Requests a policy-aware close for a registered tab.
    @discardableResult
    public func requestCloseTab(_ id: ID) -> Self {
        let anyID = AnyHashable(id)
        guard let group = topologyState.wrappedValue.group(containing: id),
              let token = prepareClosePlan(groupID: group.id, tabIDs: [anyID]) else { return self }
        _ = _gtkCommitPreparedGroupClose(token)
        return self
    }

    /// Requests a close only when the tab belongs to the supplied group.
    @discardableResult
    public func requestCloseTab(_ id: ID, in groupID: UUID) -> Self {
        guard topologyState.wrappedValue.groups.contains(where: {
            $0.id == groupID && $0.tabIDs.contains(id)
        }) else { return self }
        return requestCloseTab(id)
    }

    /// Makes one explicit attempt to materialize a logical group.
    @discardableResult
    public func retryMaterialization(for groupID: UUID) -> WindowTabRetryOutcome {
        guard let state = materializationState(for: groupID) else { return .groupNotFound }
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
        precondition(tabs[tab.anyID] == nil, "WindowTabGroup received a duplicate tab ID")
        precondition(tab is _GTKWindowTab, "GTK WindowTabGroup requires GTK WindowTab instances")
        tabs[tab.anyID] = tab
        tabRegistrationOrder.append(tab.anyID)
        if let gtkRuntime {
            (tab as? _GTKWindowTab)?._attachGTKRuntime(gtkRuntime.applicationRuntime)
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
        gtkRuntime?.desiredStateDidChange()
        let removedIDs = Set(oldIDs).subtracting(newIDs)
        removedIDs.forEach(removeRegisteredTab)
        collection.currentTabs.forEach { pair in
            if tabs[pair.0] == nil { register(tab: pair.1) }
        }
        normalizeTopologyToRegisteredTabs()
        reorderTopology(for: newIDs)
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
        gtkRuntime?.teardown()
        gtkRuntime = nil
        collections.forEach { ($0 as? _GTKWindowTabCollectionTeardown)?._teardownGTKCollection() }
        for tab in tabs.values {
            (tab as? _GTKWindowTab)?._teardownGTKWindowTab()
        }
        tabs.removeAll(keepingCapacity: false)
        tabRegistrationOrder.removeAll(keepingCapacity: false)
        collections.removeAll(keepingCapacity: false)
        pendingClosePlans.removeAll(keepingCapacity: false)
        evaluatingCloseGroups.removeAll(keepingCapacity: false)
        stateBindingHolder.invalidateStates()
    }

    package var _gtkMaterializedWindowCount: Int {
        gtkRuntime?.presentationCount ?? 0
    }

    package var _gtkPresentationAllocationCount: Int {
        gtkRuntime?.presentationAllocations ?? 0
    }

    var _gtkRuntimeSnapshot: _GTKWindowTabGroupSnapshot<ID> { runtimeSnapshot }

    package func _gtkNotebook(for groupID: UUID) -> GTKNotebook? {
        gtkRuntime?.notebook(for: groupID)
    }

    package func _gtkWindow(for groupID: UUID) -> GTKWindow? {
        gtkRuntime?.window(for: groupID)
    }

    package func _gtkNativePage(for id: AnyHashable) -> GTKBox? {
        gtkRuntime?.nativePage(for: id)
    }

    package func _gtkProvisionalGroupID(for id: AnyHashable) -> UUID? {
        gtkRuntime?.provisionalGroupID(for: id)
    }

    package func _gtkProvisionalNotebook(for id: AnyHashable) -> GTKNotebook? {
        gtkRuntime?.provisionalNotebook(for: id)
    }

    package func _gtkRequestTearoutForTesting(_ id: AnyHashable) -> UUID? {
        gtkRuntime?.requestTearoutForTesting(tabID: id)
    }

    package func _gtkTearoutTokenForTesting(_ id: AnyHashable) -> UUID? {
        gtkRuntime?.tearoutTokenForTesting(tabID: id)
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
        in groupID: UUID
    ) {
        gtkRuntime?.replaySignalOrderForTesting(tabID: id, signals: signals, groupID: groupID)
    }

    package func _gtkApplyNativeTopology(_ topology: WindowTabTopology<ID>) {
        writeTopology(topology)
    }

    package func _gtkReorderSources(to topologyOrder: [AnyHashable]) {
        let order = Dictionary(uniqueKeysWithValues: topologyOrder.enumerated().map { ($0.element, $0.offset) })
        for collection in collections {
            let ownedIDs = collection.currentTabs.map(\.0)
            let reordered = ownedIDs.sorted {
                (order[$0] ?? Int.max) < (order[$1] ?? Int.max)
            }
            collection.reorderSource(to: reordered)
        }
    }

    package func _gtkPrepareGroupClose(_ groupID: UUID) -> UUID? {
        guard let group = topologyState.wrappedValue.groups.first(where: { $0.id == groupID }) else { return nil }
        return prepareClosePlan(groupID: groupID, tabIDs: group.tabIDs.map(AnyHashable.init))
    }

    package func _gtkCancelPreparedGroupClose(_ token: UUID) {
        pendingClosePlans.removeValue(forKey: token)
    }

    package func _gtkCommitPreparedGroupClose(_ token: UUID) -> Bool {
        guard let plan = pendingClosePlans.removeValue(forKey: token),
              !isTerminal,
              topologyState.wrappedValue == plan.topology,
              let group = plan.topology.groups.first(where: { $0.id == plan.groupID }),
              group.tabIDs.map(AnyHashable.init).filter({ plan.tabIDs.contains($0) }) == plan.tabIDs,
              plan.tabIDs.allSatisfy({ id in
                  guard let expected = plan.tabs[id], let current = tabs[id] else { return false }
                  return expected === current
              }) else { return false }

        // All source, tab, and topology writes begin only after every close callback
        // has allowed the exact captured group and the topology has been revalidated.
        gtkRuntime?.desiredStateDidChange()
        for id in plan.tabIDs { collections.forEach { $0.removeSourceItem(with: id) } }
        for id in plan.tabIDs { removeRegisteredTab(id) }

        let next = plan.tabIDs.reduce(plan.topology) { current, anyID in
            guard let typedID = anyID.base as? ID else { return current }
            return current.removing(typedID)
        }
        writeTopology(next)
        reconcileIfActive()
        return true
    }

    package func _gtkPageTabIDs(for groupID: UUID) -> [AnyHashable] {
        gtkRuntime?.tabIDs(in: groupID) ?? []
    }

    package func _gtkSelectedTabID(for groupID: UUID) -> AnyHashable? {
        gtkRuntime?.selectedTabID(in: groupID)
    }

    package func _gtkRegisteredTab(for id: AnyHashable) -> AnyWindowTab? {
        tabs[id]
    }

    package func _gtkSetMaterializationState(
        _ state: WindowTabMaterializationState,
        for groupID: UUID
    ) {
        setMaterializationState(state, for: groupID)
    }

    package func _gtkGroupDidDiscard(_ groupID: UUID) {
        materializationStates.removeValue(forKey: groupID)
        materializationEventHandler?(.groupDiscarded(groupID: groupID, sessionIdentifier: nil))
    }

    package func _gtkRemoveMaterializationState(for groupID: UUID) {
        materializationStates.removeValue(forKey: groupID)
    }

    package var _gtkRegisteredTabs: [AnyHashable: AnyWindowTab] { tabs }

    // MARK: Private topology management

    private var runtimeSnapshot: _GTKWindowTabGroupSnapshot<ID> {
        let groups = topologyState.wrappedValue.groups.map { group in
            _GTKWindowTabGroupSnapshot<ID>.Group(
                id: group.id,
                tabIDs: group.tabIDs.map(AnyHashable.init),
                selectedTabID: AnyHashable(group.selectedTabID)
            )
        }
        return _GTKWindowTabGroupSnapshot(
            groups: groups,
            activeGroupID: topologyState.wrappedValue.activeGroupID,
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

    private func installTopologyListener() {
        topologyState.listen { [weak self] old, new in
            guard let self, !self.isApplyingTopology, !self.isTerminal else { return }
            self.topologyDidChange(from: old, to: new)
        }.hold(in: stateBindingHolder)
    }

    private func topologyDidChange(
        from old: WindowTabTopology<ID>,
        to requested: WindowTabTopology<ID>
    ) {
        gtkRuntime?.desiredStateDidChange()
        let requestedIDs = Set(requested.tabIDs.map(AnyHashable.init))
        let removedIDs = Set(old.tabIDs.map(AnyHashable.init)).subtracting(requestedIDs)
        removedIDs.forEach { id in
            collections.forEach { $0.removeSourceItem(with: id) }
            removeRegisteredTab(id)
        }

        let normalized = normalizedTopology(requested)
        if normalized != topologyState.wrappedValue {
            writeTopology(normalized)
        }

        let oldGroupIDs = Set(old.groups.map(\.id))
        let newGroupIDs = Set(normalized.groups.map(\.id))
        for group in normalized.groups where materializationStates[group.id] == nil {
            setMaterializationState(.unrequested, for: group.id)
        }

        if let gtkRuntime, isActivated {
            gtkRuntime.reconcile(snapshot: runtimeSnapshot)
        } else {
            oldGroupIDs.subtracting(newGroupIDs).forEach { materializationStates.removeValue(forKey: $0) }
        }
    }

    private func normalizeTopologyToRegisteredTabs() {
        let current = topologyState.wrappedValue
        let normalized = normalizedTopology(current)
        if normalized != current { writeTopology(normalized) }
    }

    private func normalizedTopology(
        _ current: WindowTabTopology<ID>
    ) -> WindowTabTopology<ID> {
        let registered = tabRegistrationOrder.filter { tabs[$0] != nil }
        guard !registered.isEmpty else { return .empty }

        let registeredSet = Set(registered)
        var seen: Set<AnyHashable> = []
        var groups: [WindowTabTopology<ID>.Group] = []
        for group in current.groups {
            let ids = group.tabIDs.filter { id in
                let anyID = AnyHashable(id)
                guard registeredSet.contains(anyID), seen.insert(anyID).inserted else { return false }
                return true
            }
            guard !ids.isEmpty else { continue }
            let selected = ids.contains(group.selectedTabID) ? group.selectedTabID : ids[0]
            groups.append(.init(id: group.id, tabIDs: ids, selectedTabID: selected))
        }

        let missing = registered.filter { !seen.contains($0) }.compactMap { $0.base as? ID }
        if groups.isEmpty {
            guard let first = missing.first else { return .empty }
            groups = [
                .init(
                    id: current.groups.first?.id ?? UUID(),
                    tabIDs: missing,
                    selectedTabID: first
                )
            ]
        } else if !missing.isEmpty {
            let targetIndex = groups.firstIndex(where: { $0.id == current.activeGroupID }) ?? 0
            let target = groups[targetIndex]
            groups[targetIndex] = .init(
                id: target.id,
                tabIDs: target.tabIDs + missing,
                selectedTabID: target.selectedTabID
            )
        }
        let activeGroupID = current.activeGroupID.flatMap { active in
            groups.contains(where: { $0.id == active }) ? active : nil
        } ?? groups.first?.id
        return WindowTabTopology(groups: groups, activeGroupID: activeGroupID)
    }

    private func reorderTopology(for collectionIDs: [AnyHashable]) {
        guard !collectionIDs.isEmpty else { return }
        let sourceOrder = Dictionary(uniqueKeysWithValues: collectionIDs.enumerated().map { ($0.element, $0.offset) })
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
        writeTopology(WindowTabTopology(groups: groups, activeGroupID: current.activeGroupID))
    }

    private func writeTopology(_ topology: WindowTabTopology<ID>) {
        isApplyingTopology = true
        topologyState.wrappedValue = topology
        isApplyingTopology = false
    }

    private func prepareClosePlan(groupID: UUID, tabIDs: [AnyHashable]) -> UUID? {
        guard !isTerminal, !tabIDs.isEmpty, evaluatingCloseGroups.insert(groupID).inserted else { return nil }
        defer { evaluatingCloseGroups.remove(groupID) }

        let topology = topologyState.wrappedValue
        guard let group = topology.groups.first(where: { $0.id == groupID }),
              group.tabIDs.map(AnyHashable.init).filter({ tabIDs.contains($0) }) == tabIDs,
              Set(tabIDs).count == tabIDs.count else { return nil }
        var capturedTabs: [AnyHashable: AnyWindowTab] = [:]
        var allowed = true

        // Evaluate every eligible tab in logical order before any source or topology mutation.
        for anyID in tabIDs {
            guard let tab = tabs[anyID], let typedID = anyID.base as? ID else {
                allowed = false
                continue
            }
            capturedTabs[anyID] = tab
            guard tab.closeAllowed else {
                allowed = false
                continue
            }
            switch onCloseRequestHandler?(typedID, groupID) ?? .allow {
            case .allow: break
            case .deny, .handled: allowed = false
            }
        }

        guard allowed,
              !isTerminal,
              topologyState.wrappedValue == topology,
              let currentGroup = topologyState.wrappedValue.groups.first(where: { $0.id == groupID }),
              currentGroup.tabIDs.map(AnyHashable.init).filter({ tabIDs.contains($0) }) == tabIDs,
              capturedTabs.values.allSatisfy({ $0.closeAllowed }),
              tabIDs.allSatisfy({ id in
                  guard let expected = capturedTabs[id], let current = tabs[id] else { return false }
                  return expected === current
              }) else { return nil }

        let token = UUID()
        pendingClosePlans[token] = ClosePlan(groupID: groupID, tabIDs: tabIDs, topology: topology, tabs: capturedTabs)
        return token
    }

    private func removeRegisteredTab(_ id: AnyHashable) {
        guard let tab = tabs.removeValue(forKey: id) else { return }
        tabRegistrationOrder.removeAll { $0 == id }
        gtkRuntime?.removeTab(id: id, tab: tab)
        (tab as? _GTKWindowTab)?._teardownGTKWindowTab()
    }

    private func reconcileIfActive() {
        guard isActivated, let gtkRuntime else { return }
        let current = topologyState.wrappedValue
        for group in current.groups where materializationStates[group.id] == nil {
            setMaterializationState(.unrequested, for: group.id)
        }
        gtkRuntime.reconcile(snapshot: runtimeSnapshot)
    }

    private func setMaterializationState(
        _ state: WindowTabMaterializationState,
        for groupID: UUID
    ) {
        guard materializationStates[groupID] != state else { return }
        materializationStates[groupID] = state
        materializationEventHandler?(.materializationChanged(groupID: groupID, state: state))
    }
}

#endif
