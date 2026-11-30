#if os(Linux) && ULTRA_QT_BACKEND

import Foundation
import UltraCore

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

/// A portable Qt WindowTabGroup model; QWT-01 installs no native presentation runtime.
@MainActor
public final class WindowTabGroup<Id: Hashable>: AppBuilderContent, AnyWindowTabGroup,
    WindowTabGroupRuntime {
    public var appBuilderContent: AppBuilderItem { .windowTabGroup(self) }
    public let layoutState: UState<WindowTabLayout<Id>>

    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var tabs: [AnyHashable: AnyWindowTab] = [:]
    private var tabRegistrationOrder: [AnyHashable] = []
    private var tabOwnership = _QtWindowTabOwnershipRegistry()
    private var collections: [AnyWindowTabCollection] = []
    private let emptyWindowContent: ((UUID) -> BodyBuilder.Result)?
    private var onCloseRequestHandler: ((Id, UUID) -> WindowTabCloseDecision)?
    private var isApplyingLayout = false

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

    /// Keeps the common root hook logical-only until the Qt runtime wave exists.
    public func activate() {
        normalizeLayoutToRegisteredTabs()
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
        register(tab: tab, ownedBy: .direct)
        normalizeLayoutToRegisteredTabs()
    }

    public func attach(collection: AnyWindowTabCollection) {
        guard !collections.contains(where: { $0 === collection }) else { return }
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
        if normalized != layoutState.wrappedValue {
            writeLayout(normalized)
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
    }

    private func register(
        tab: AnyWindowTab,
        ownedBy owner: _QtWindowTabOwnershipRegistry.Owner
    ) {
        precondition(tabs[tab.anyId] == nil, "Qt WindowTabGroup tab ownership must be unique within a root")
        tabs[tab.anyId] = tab
        tabOwnership.claim(tab.anyId, for: owner)
        tabRegistrationOrder.append(tab.anyId)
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
        tabs.removeValue(forKey: id)
        tabRegistrationOrder.removeAll { $0 == id }
    }
}

#endif
