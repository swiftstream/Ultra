#if os(Linux) && ULTRA_QT_BACKEND

import Foundation
import UltraCore
import UltraQtRuntime

@MainActor
package protocol _QtWindowTabGroupRuntimeBinding: AnyWindowTabGroup {
    var _qtMaterializedWindowCount: Int { get }
    func _qtInstallRuntime() throws
    func _qtShowRuntime() throws
    func _qtTeardownRuntime() -> Int32
}

@MainActor
package struct _QtWindowTabGroupSnapshot<Id: Hashable> {
    package struct Window {
        package let id: UUID
        package let tabIds: [AnyHashable]
        package let selectedTabId: AnyHashable?
    }

    package let windows: [Window]
    package let activeWindowId: UUID?
    package let tabs: [AnyHashable: AnyWindowTab]
}

@MainActor
private struct _QtWindowTabOwnershipRegistry {
    enum Owner: Equatable {
        case direct
        case collection(ObjectIdentifier)
    }

    enum ValidationError: Error {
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
        precondition(owners[id] == nil, "Qt WindowTabGroup tab ownership must be unique within a root")
        owners[id] = owner
    }

    @discardableResult
    mutating func remove(_ id: AnyHashable, ownedBy owner: Owner) -> Bool {
        guard owners[id] == owner else { return false }
        owners.removeValue(forKey: id)
        return true
    }
}

/// A Qt WindowTabGroup whose native presentation is owned by a private root runtime.
@MainActor
public final class WindowTabGroup<Id: Hashable>: AppBuilderContent, AnyWindowTabGroup,
    WindowTabGroupRuntime, _QtWindowTabGroupRuntimeBinding {
    private struct NativeClosePlan {
        let event: UltraQtTabEventSnapshot
        let desiredGeneration: UInt64
        let windowId: UUID
        let tabIds: [AnyHashable]
        let windowTabIds: [AnyHashable]
        let layout: WindowTabLayout<Id>
        let tabs: [AnyHashable: AnyWindowTab]
        let owners: [AnyHashable: _QtWindowTabOwnershipRegistry.Owner]
        let sourceCollections: [AnyHashable: AnyWindowTabCollection]
    }

    public var appBuilderContent: AppBuilderItem { .windowTabGroup(self) }
    public let layoutState: UState<WindowTabLayout<Id>>

    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var tabs: [AnyHashable: AnyWindowTab] = [:]
    private var tabRegistrationOrder: [AnyHashable] = []
    private var tabOwnership = _QtWindowTabOwnershipRegistry()
    private var collections: [AnyWindowTabCollection] = []
    private var metadataObservations: [AnyHashable: (any _QtWindowTabMetadataObserver, UUID)] = [:]
    private let emptyWindowContent: ((UUID) -> BodyBuilder.Result)?
    private var onCloseRequestHandler: ((Id, UUID) -> WindowTabCloseDecision)?
    private var isApplyingLayout = false
    private var isUpdatingSource = false
    private var qtRuntime: _QtWindowTabGroupRuntime<Id>?
    private var nativeClosePlans: [UUID: NativeClosePlan] = [:]
    private var evaluatingCloseWindows: Set<UUID> = []

    private init(
        _ layout: UState<WindowTabLayout<Id>>,
        content: @escaping WindowTabBuilder.Block,
        emptyWindowContent: ((UUID) -> BodyBuilder.Result)?
    ) {
        layoutState = layout
        self.emptyWindowContent = emptyWindowContent
        let contentItem = content().windowTabBuilderItem
        validateUniqueOwnership(in: contentItem)
        process(contentItem)
        normalizeLayoutToRegisteredTabs()
        installLayoutListener()
    }

    /// Creates a group with a static logical layout value.
    public convenience init(
        _ layout: WindowTabLayout<Id>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        self.init(
            UState(wrappedValue: layout),
            content: content,
            emptyWindowContent: nil
        )
    }

    /// Creates a group bound to the application's logical layout state.
    public convenience init(
        _ layout: UState<WindowTabLayout<Id>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block
    ) {
        self.init(layout, content: content, emptyWindowContent: nil)
    }

    /// Creates a group with lazy content for each logically empty window.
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

    /// Creates a state-bound group with lazy content for each logically empty window.
    public convenience init(
        _ layout: UState<WindowTabLayout<Id>>,
        @WindowTabBuilder content: @escaping WindowTabBuilder.Block,
        @BodyBuilder emptyWindow: @escaping (UUID) -> BodyBuilder.Result
    ) {
        self.init(layout, content: content, emptyWindowContent: emptyWindow)
    }

    package var _qtHasEmptyWindowContentForTesting: Bool {
        emptyWindowContent != nil
    }

    package var _qtRegisteredTabIdsForTesting: [AnyHashable] {
        tabRegistrationOrder
    }

    package var _qtMaterializedWindowCount: Int {
        qtRuntime?.windowCount ?? 0
    }

    package var _qtPendingNativeClosePlanCountForTesting: Int {
        nativeClosePlans.count
    }

    /// Activates this root's Qt-native window/tab presentation.
    public func activate() {
        do {
            try _qtInstallRuntime()
            try _qtShowRuntime()
        } catch {
            preconditionFailure("Qt WindowTabGroup activation failed: \(error)")
        }
    }

    package func _qtInstallRuntime() throws {
        guard qtRuntime == nil else { return }
        normalizeLayoutToRegisteredTabs()
        let runtime = _QtWindowTabGroupRuntime(owner: self)
        qtRuntime = runtime
        try runtime.install()
    }

    package func _qtShowRuntime() throws {
        guard let qtRuntime else {
            throw _QtRuntimeFailure(operation: "Qt WindowTabGroup show without installation", status: nil)
        }
        try qtRuntime.showWindows()
    }

    package func _qtTeardownRuntime() -> Int32 {
        guard let qtRuntime else { return UltraQtRuntimeStatus.ok }
        let status = qtRuntime.teardown()
        if status == UltraQtRuntimeStatus.ok {
            self.qtRuntime = nil
        }
        return status
    }

    package func _qtSnapshot() -> _QtWindowTabGroupSnapshot<Id> {
        let layout = layoutState.wrappedValue
        return _QtWindowTabGroupSnapshot(
            windows: layout.windows.map {
                .init(
                    id: $0.id,
                    tabIds: $0.tabIds.map { AnyHashable($0) },
                    selectedTabId: $0.selectedTabId.map { AnyHashable($0) }
                )
            },
            activeWindowId: layout.activeWindowId,
            tabs: tabs
        )
    }

    package func _qtTestingSnapshot() -> _QtWindowTabGroupTestingSnapshot? {
        qtRuntime?.testingSnapshot()
    }

    package func _qtTakeSettledNativeObservationsForTesting() -> [UltraQtTabEventSnapshot] {
        qtRuntime?.takeSettledNativeObservations() ?? []
    }

    package func _qtTakeSettlementCallbackDepthsForTesting() -> [UInt32] {
        qtRuntime?.takeSettlementCallbackDepthsForTesting() ?? []
    }

    package func _qtTakeSettledNativeActivationObservationsForTesting() -> [UltraQtTabEventSnapshot] {
        qtRuntime?.takeSettledNativeActivationObservationsForTesting() ?? []
    }

    package func _qtTakeActivationSettlementCallbackDepthsForTesting() -> [UInt32] {
        qtRuntime?.takeActivationSettlementCallbackDepthsForTesting() ?? []
    }

    package func _qtLastReceivedActivationEventSequenceForTesting() -> UInt64 {
        qtRuntime?.lastReceivedActivationEventSequenceForTesting() ?? 0
    }

    package func _qtDesiredStateDidChange() {
        qtRuntime?.desiredStateDidChange()
    }

    package func _qtPrepareNativeClose(
        _ event: UltraQtTabEventSnapshot,
        desiredGeneration: UInt64,
        windowId: UUID,
        tabId: AnyHashable?
    ) -> UUID? {
        guard let kind = event.kind,
              kind == .closeRequested || kind == .windowCloseRequested,
              !evaluatingCloseWindows.contains(windowId),
              evaluatingCloseWindows.insert(windowId).inserted else { return nil }
        defer { evaluatingCloseWindows.remove(windowId) }

        let capturedLayout = layoutState.wrappedValue
        guard let window = capturedLayout.windows.first(where: { $0.id == windowId }) else {
            return nil
        }
        let capturedWindowTabIds = window.tabIds.map(AnyHashable.init)
        let tabIds: [AnyHashable]
        switch kind {
        case .closeRequested:
            guard let tabId,
                  event.tabToken != 0,
                  window.tabIds.contains(where: { AnyHashable($0) == tabId }) else { return nil }
            tabIds = [tabId]
        case .windowCloseRequested:
            guard tabId == nil, event.tabToken == 0 else { return nil }
            tabIds = window.tabIds.map(AnyHashable.init)
        default:
            return nil
        }

        var capturedTabs: [AnyHashable: AnyWindowTab] = [:]
        var capturedOwners: [AnyHashable: _QtWindowTabOwnershipRegistry.Owner] = [:]
        var capturedSources: [AnyHashable: AnyWindowTabCollection] = [:]
        for id in tabIds {
            guard let tab = tabs[id],
                  let registrationOwner = tabOwnership.owner(for: id) else { return nil }
            capturedTabs[id] = tab
            capturedOwners[id] = registrationOwner
            if case .collection(let collectionId) = registrationOwner {
                guard let collection = collections.first(where: {
                    ObjectIdentifier($0) == collectionId
                }), collection.currentTabs.contains(where: {
                    $0.0 == id && $0.1 === tab
                }) else { return nil }
                capturedSources[id] = collection
            }
        }

        var allowed = true
        // All captured tabs are evaluated in logical order. In particular,
        // closeAllowed=false does not suppress its application policy call.
        for id in tabIds {
            guard let tab = capturedTabs[id], let typedId = id.base as? Id else {
                allowed = false
                continue
            }
            if !tab.closeAllowed { allowed = false }
            let decision = onCloseRequestHandler?(typedId, windowId) ?? .allow
            if decision != .allow { allowed = false }
        }

        guard allowed,
              layoutState.wrappedValue == capturedLayout,
              let currentWindow = layoutState.wrappedValue.windows.first(where: { $0.id == windowId }),
              currentWindow.tabIds.map(AnyHashable.init) == capturedWindowTabIds,
              tabIds.allSatisfy({ id in
                  guard let expected = capturedTabs[id],
                        let current = tabs[id],
                        expected === current,
                        expected.closeAllowed,
                        let expectedOwner = capturedOwners[id],
                        tabOwnership.owner(for: id) == expectedOwner else { return false }
                  if let source = capturedSources[id] {
                      return collections.contains(where: { $0 === source })
                          && source.currentTabs.contains(where: { $0.0 == id && $0.1 === expected })
                  }
                  return true
              }) else { return nil }

        let planId = UUID()
        nativeClosePlans[planId] = NativeClosePlan(
            event: event,
            desiredGeneration: desiredGeneration,
            windowId: windowId,
            tabIds: tabIds,
            windowTabIds: capturedWindowTabIds,
            layout: capturedLayout,
            tabs: capturedTabs,
            owners: capturedOwners,
            sourceCollections: capturedSources
        )
        return planId
    }

    package func _qtCancelNativeClosePlan(_ planId: UUID) {
        nativeClosePlans.removeValue(forKey: planId)
    }

    package func _qtCancelAllNativeClosePlans() {
        nativeClosePlans.removeAll(keepingCapacity: false)
        evaluatingCloseWindows.removeAll(keepingCapacity: false)
    }

    package func _qtCommitNativeClosePlan(
        _ planId: UUID,
        event: UltraQtTabEventSnapshot,
        currentDesiredGeneration: UInt64
    ) -> Bool {
        guard let plan = nativeClosePlans.removeValue(forKey: planId),
              let kind = plan.event.kind,
              event.kind == kind,
              event.eventSequence == plan.event.eventSequence,
              event.rootToken == plan.event.rootToken,
              event.runtimeGeneration == plan.event.runtimeGeneration,
              event.windowToken == plan.event.windowToken,
              event.windowGeneration == plan.event.windowGeneration,
              event.tabToken == plan.event.tabToken,
              event.tabGeneration == plan.event.tabGeneration,
              plan.desiredGeneration == currentDesiredGeneration,
              layoutState.wrappedValue == plan.layout,
              let currentWindow = layoutState.wrappedValue.windows.first(where: { $0.id == plan.windowId }),
              currentWindow.tabIds.map(AnyHashable.init) == plan.windowTabIds,
              plan.tabIds.allSatisfy({ id in
                  guard let expected = plan.tabs[id],
                        let current = tabs[id],
                        expected === current,
                        expected.closeAllowed,
                        let expectedOwner = plan.owners[id],
                        tabOwnership.owner(for: id) == expectedOwner else { return false }
                  if let source = plan.sourceCollections[id] {
                      return collections.contains(where: { $0 === source })
                          && source.currentTabs.contains(where: { $0.0 == id && $0.1 === expected })
                  }
                  return true
              }) else { return false }

        for id in plan.tabIds {
            if let source = plan.sourceCollections[id] {
                source.removeSourceItem(with: id)
            }
        }
        for id in plan.tabIds {
            guard let expectedOwner = plan.owners[id] else { return false }
            removeRegisteredTab(id, ownedBy: expectedOwner)
        }

        switch kind {
        case .closeRequested:
            guard let id = plan.tabIds.first?.base as? Id else { return false }
            writeLayout(plan.layout.removing(id))
        case .windowCloseRequested:
            writeLayout(plan.layout.removingWindow(plan.windowId))
        default:
            return false
        }
        return true
    }

    package func _qtCommitNativeSelection(_ tabId: AnyHashable, in windowId: UUID) {
        guard let typedTabId = tabId.base as? Id else { return }
        let current = layoutState.wrappedValue
        guard let window = current.windows.first(where: {
            $0.id == windowId && $0.tabIds.contains(typedTabId)
        }) else { return }
        guard window.selectedTabId != typedTabId else { return }
        let windows = current.windows.map { value -> WindowTabLayout<Id>.Window in
            guard value.id == windowId else { return value }
            return .init(id: value.id, tabIds: value.tabIds, selectedTabId: typedTabId)
        }
        writeLayout(WindowTabLayout(windows: windows, activeWindowId: current.activeWindowId))
    }

    package func _qtCommitNativeActiveWindow(_ windowId: UUID) {
        let current = layoutState.wrappedValue
        guard current.activeWindowId != windowId,
              current.windows.contains(where: { $0.id == windowId }) else { return }
        writeLayout(WindowTabLayout(windows: current.windows, activeWindowId: windowId))
    }

    package func _qtCommitNativeOrder(_ orderedTabIds: [AnyHashable], in windowId: UUID) {
        let current = layoutState.wrappedValue
        guard let target = current.windows.first(where: { $0.id == windowId }),
              orderedTabIds.count == target.tabIds.count,
              Set(orderedTabIds) == Set(target.tabIds.map { AnyHashable($0) }) else { return }
        let typedIds = orderedTabIds.compactMap { $0.base as? Id }
        guard typedIds.count == orderedTabIds.count else { return }
        let windows = current.windows.map { value -> WindowTabLayout<Id>.Window in
            guard value.id == windowId else { return value }
            let selected = value.selectedTabId.flatMap {
                typedIds.contains($0) ? $0 : nil
            } ?? typedIds.first
            return .init(id: value.id, tabIds: typedIds, selectedTabId: selected)
        }
        let next = WindowTabLayout(windows: windows, activeWindowId: current.activeWindowId)
        if next != current {
            writeLayout(next)
        }
        mirrorCollectionRelativeOrderToLayout()
    }

    package func _qtCommitNativeMove(
        _ tabId: AnyHashable,
        from sourceWindowId: UUID,
        to destinationWindowId: UUID,
        at destinationIndex: Int
    ) {
        guard let typedTabId = tabId.base as? Id else { return }
        let current = layoutState.wrappedValue
        guard sourceWindowId != destinationWindowId,
              let source = current.windows.first(where: { $0.id == sourceWindowId }),
              source.tabIds.contains(typedTabId),
              let destination = current.windows.first(where: { $0.id == destinationWindowId }),
              destinationIndex >= 0,
              destinationIndex <= destination.tabIds.count else { return }
        let moved = current.moving(typedTabId, to: destinationWindowId, at: destinationIndex)
        guard moved != current else { return }
        var windows = moved.windows
        if source.tabIds.count == 1 {
            windows = moved.windows.filter { $0.id != sourceWindowId }
            guard windows.count == moved.windows.count - 1,
                  windows.contains(where: { $0.id == destinationWindowId }) else { return }
        }
        let next = WindowTabLayout(windows: windows, activeWindowId: destinationWindowId)
        writeLayout(next)
        mirrorCollectionRelativeOrderToLayout()
    }

    package func _qtCommitNativeTearOut(_ tabId: AnyHashable, from sourceWindowId: UUID) {
        guard let typedTabId = tabId.base as? Id else { return }
        let current = layoutState.wrappedValue
        guard let source = current.windows.first(where: {
            $0.id == sourceWindowId && $0.tabIds.contains(typedTabId)
        }) else { return }

        var newWindowId = UUID()
        while current.windows.contains(where: { $0.id == newWindowId }) {
            newWindowId = UUID()
        }

        var windows: [WindowTabLayout<Id>.Window] = []
        windows.reserveCapacity(current.windows.count + 1)
        for window in current.windows {
            guard window.id == sourceWindowId else {
                windows.append(window)
                continue
            }
            let remainingTabIds = window.tabIds.filter { $0 != typedTabId }
            let selectedTabId = window.selectedTabId.flatMap {
                remainingTabIds.contains($0) ? $0 : nil
            } ?? remainingTabIds.first
            windows.append(.init(
                id: window.id,
                tabIds: remainingTabIds,
                selectedTabId: selectedTabId
            ))
            windows.append(.init(
                id: newWindowId,
                tabIds: [typedTabId],
                selectedTabId: typedTabId
            ))
        }
        guard windows.count == current.windows.count + 1 else { return }
        writeLayout(WindowTabLayout(windows: windows, activeWindowId: current.activeWindowId))
    }

    /// Stores the policy callback for the later native close-request wave.
    @discardableResult
    public func onCloseRequest(
        _ handler: @escaping (_ tabId: Id, _ windowId: UUID) -> WindowTabCloseDecision
    ) -> Self {
        onCloseRequestHandler = handler
        return self
    }

    /// Selects a tab in the logical window that contains it.
    @discardableResult
    public func selectTab(_ id: Id) -> Self {
        guard layoutState.wrappedValue.window(containing: id) != nil else { return self }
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

    /// Moves a tab within or between logical windows.
    @discardableResult
    public func moveTab(_ id: Id, to windowId: UUID, at index: Int) -> Self {
        layoutState.wrappedValue = layoutState.wrappedValue.moving(id, to: windowId, at: index)
        return self
    }

    /// Moves a tab only when it belongs to the supplied source window.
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

    /// Detaches a tab only when it belongs to the supplied source window.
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

    // MARK: WindowTabGroupRuntime

    public func register(tab: AnyWindowTab) {
        do {
            try tabOwnership.validateDirectRegistration(tab.anyId)
        } catch {
            preconditionFailure("Qt WindowTabGroup rejected a duplicate tab Id: \(error)")
        }
        isUpdatingSource = true
        defer {
            isUpdatingSource = false
            _qtDesiredStateDidChange()
        }
        register(tab: tab, ownedBy: .direct)
        normalizeLayoutToRegisteredTabs()
    }

    public func attach(collection: AnyWindowTabCollection) {
        guard !collections.contains(where: { $0 === collection }) else { return }
        isUpdatingSource = true
        defer {
            isUpdatingSource = false
            _qtDesiredStateDidChange()
        }
        let snapshot = collection.currentTabs
        do {
            try tabOwnership.validateCollectionSnapshot(snapshot, from: collection, registeredTabs: tabs)
        } catch {
            preconditionFailure("Qt WindowTabGroup rejected a collection ownership conflict: \(error)")
        }

        collections.append(collection)
        let owner = _QtWindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collection))
        for (id, tab) in snapshot where tabOwnership.owner(for: id) == nil {
            register(tab: tab, ownedBy: owner)
        }
        normalizeLayoutToRegisteredTabs()
    }

    public func collectionDidChange(
        _ collection: AnyWindowTabCollection,
        oldIds: [AnyHashable],
        newIds: [AnyHashable],
        moves: [WindowTabMove]
    ) {
        guard collections.contains(where: { $0 === collection }) else {
            preconditionFailure("Qt WindowTabGroup received a change from an unattached collection")
        }
        isUpdatingSource = true
        defer {
            isUpdatingSource = false
            _qtDesiredStateDidChange()
        }
        let snapshot = collection.currentTabs
        do {
            try tabOwnership.validateCollectionSnapshot(snapshot, from: collection, registeredTabs: tabs)
        } catch {
            preconditionFailure("Qt WindowTabGroup rejected a changed collection snapshot: \(error)")
        }

        let currentIds = snapshot.map(\.0)
        precondition(currentIds == newIds, "Qt WindowTabGroup collection Id snapshot changed during notification")
        let owner = _QtWindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collection))
        let removedIds = Set(oldIds).subtracting(currentIds)
        for id in removedIds where tabOwnership.owner(for: id) == owner {
            removeRegisteredTab(id, ownedBy: owner)
        }
        for (id, tab) in snapshot where tabOwnership.owner(for: id) == nil {
            register(tab: tab, ownedBy: owner)
        }

        _ = moves
        normalizeLayoutToRegisteredTabs()
        reorderLayout(for: currentIds)
    }

    private func process(_ item: WindowTabBuilderItem) {
        switch item {
        case .none:
            break
        case .tab(let tab):
            register(tab: tab, ownedBy: .direct)
        case .collection(let collection):
            collection.install(into: self)
        case .items(let items):
            items.forEach(process)
        }
    }

    private func validateUniqueOwnership(in item: WindowTabBuilderItem) {
        var owners: [AnyHashable: _QtWindowTabOwnershipRegistry.Owner] = [:]
        var visitedCollections: Set<ObjectIdentifier> = []

        func visit(_ item: WindowTabBuilderItem) {
            switch item {
            case .none:
                break
            case .tab(let tab):
                guard owners[tab.anyId] == nil else {
                    preconditionFailure("Qt WindowTabGroup tab Ids must be unique within one root")
                }
                owners[tab.anyId] = .direct
            case .collection(let collection):
                let collectionId = ObjectIdentifier(collection)
                guard visitedCollections.insert(collectionId).inserted else { return }
                for (id, _) in collection.currentTabs {
                    guard owners[id] == nil else {
                        preconditionFailure("Qt WindowTabGroup tab Ids must be unique within one root")
                    }
                    owners[id] = .collection(collectionId)
                }
            case .items(let items):
                items.forEach(visit)
            }
        }

        visit(item)
    }

    private func installLayoutListener() {
        layoutState.listen { [weak self] _, requested in
            self?.layoutWasUpdated(to: requested)
        }.hold(in: stateBindingHolder)
    }

    private func layoutWasUpdated(to requested: WindowTabLayout<Id>) {
        guard !isApplyingLayout else { return }
        let normalized = normalizedLayout(requested)
        if normalized != requested {
            writeLayout(normalized)
        } else {
            _qtDesiredStateDidChange()
        }
    }

    private func normalizeLayoutToRegisteredTabs() {
        let current = layoutState.wrappedValue
        let normalized = normalizedLayout(current)
        if normalized != current {
            writeLayout(normalized)
        }
    }

    private func normalizedLayout(
        _ current: WindowTabLayout<Id>
    ) -> WindowTabLayout<Id> {
        let registeredIds = tabRegistrationOrder.compactMap { id -> Id? in
            guard tabs[id] != nil else { return nil }
            return id.base as? Id
        }
        return current.normalizingRegisteredTabs(registeredIds)
    }

    private func reorderLayout(for collectionIds: [AnyHashable]) {
        guard !collectionIds.isEmpty else { return }
        let sourceOrder = Dictionary(uniqueKeysWithValues: collectionIds.enumerated().map {
            ($0.element, $0.offset)
        })
        let current = layoutState.wrappedValue
        let windows = current.windows.map { window -> WindowTabLayout<Id>.Window in
            let tabIds = window.tabIds.enumerated().sorted { left, right in
                switch (sourceOrder[AnyHashable(left.element)], sourceOrder[AnyHashable(right.element)]) {
                case let (leftOrder?, rightOrder?):
                    return leftOrder == rightOrder ? left.offset < right.offset : leftOrder < rightOrder
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return left.offset < right.offset
                }
            }.map(\.element)
            let selectedTabId = window.selectedTabId.flatMap {
                tabIds.contains($0) ? $0 : nil
            } ?? tabIds.first
            return .init(id: window.id, tabIds: tabIds, selectedTabId: selectedTabId)
        }

        guard windows != current.windows else { return }
        writeLayout(WindowTabLayout(windows: windows, activeWindowId: current.activeWindowId))
    }

    private func writeLayout(_ layout: WindowTabLayout<Id>) {
        guard layoutState.wrappedValue != layout else { return }
        isApplyingLayout = true
        defer { isApplyingLayout = false }
        layoutState.wrappedValue = layout
        if !isUpdatingSource {
            _qtDesiredStateDidChange()
        }
    }

    private func mirrorCollectionRelativeOrderToLayout() {
        let flattenedLayoutIds = layoutState.wrappedValue.tabIds.map { AnyHashable($0) }
        for collection in collections {
            let sourceIds = collection.currentTabs.map(\.0)
            let sourceIdSet = Set(sourceIds)
            let settledRelativeOrder = flattenedLayoutIds.filter { sourceIdSet.contains($0) }
            guard settledRelativeOrder.count == sourceIds.count,
                  settledRelativeOrder != sourceIds else { continue }
            collection.reorderSource(to: settledRelativeOrder)
        }
    }

    private func register(
        tab: AnyWindowTab,
        ownedBy owner: _QtWindowTabOwnershipRegistry.Owner
    ) {
        precondition(tabs[tab.anyId] == nil, "Qt WindowTabGroup tab ownership must be unique within a root")
        tabs[tab.anyId] = tab
        tabOwnership.claim(tab.anyId, for: owner)
        tabRegistrationOrder.append(tab.anyId)
        if let observable = tab as? any _QtWindowTabMetadataObserver {
            let observationId = observable._qtAddMetadataObserver { [weak self] in
                self?._qtDesiredStateDidChange()
            }
            metadataObservations[tab.anyId] = (observable, observationId)
        }
    }

    private func removeRegisteredTab(
        _ id: AnyHashable,
        ownedBy expectedOwner: _QtWindowTabOwnershipRegistry.Owner
    ) {
        guard tabs[id] != nil else { return }
        precondition(
            tabOwnership.remove(id, ownedBy: expectedOwner),
            "Qt WindowTabGroup tab ownership was lost"
        )
        if let (observable, observationId) = metadataObservations.removeValue(forKey: id) {
            observable._qtRemoveMetadataObserver(observationId)
        }
        tabs.removeValue(forKey: id)
        tabRegistrationOrder.removeAll { $0 == id }
    }
}

#endif
