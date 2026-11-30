#if os(Linux) && ULTRA_QT_BACKEND

import UltraCore

@MainActor
package func _qtWindowTabSourceHasUniqueIds<Item: Identable>(_ items: [Item]) -> Bool {
    let ids = items.map { AnyHashable($0[keyPath: Item.idKey]) }
    return Set(ids).count == ids.count
}

/// A state-backed source that retains one Qt WindowTab per stable item Id.
@MainActor
final class WindowTabForEach<Item: Identable>: AnyWindowTabCollection, WindowTabBuilderContent {
    typealias UpdateHandler = (Item, WindowTab<Item.Id>) -> Void
    typealias TabFactory = (Item) -> WindowTab<Item.Id>

    private let items: UState<[Item]>
    private let buildTab: TabFactory
    private let update: UpdateHandler?
    private let stateHolder = TempStatesHolder()
    private var tabs: [AnyHashable: WindowTab<Item.Id>] = [:]
    private weak var runtime: (any WindowTabGroupRuntime)?
    private var isInstalled = false
    private var suppressSourceCallback = false

    init(
        _ items: UState<[Item]>,
        buildTab: @escaping TabFactory,
        update: UpdateHandler? = nil
    ) {
        self.items = items
        self.buildTab = buildTab
        self.update = update
    }

    var currentTabs: [(AnyHashable, AnyWindowTab)] {
        validateUniqueIds(in: items.wrappedValue)
        return items.wrappedValue.map { item in
            let id = AnyHashable(item[keyPath: Item.idKey])
            return (id, makeTab(for: item))
        }
    }

    func install(into runtime: any WindowTabGroupRuntime) {
        if isInstalled {
            precondition(self.runtime === runtime, "Qt WindowTabForEach cannot be installed into another group")
            return
        }
        isInstalled = true
        self.runtime = runtime
        runtime.attach(collection: self)
        items.wrappedValue.forEach { item in
            update?(item, makeTab(for: item))
        }
        items.listen { [weak self] oldItems, newItems in
            guard let self, !self.suppressSourceCallback,
                  let runtime = self.runtime else { return }
            self.validateUniqueIds(in: oldItems)
            self.validateUniqueIds(in: newItems)

            let oldIds = oldItems.map { AnyHashable($0[keyPath: Item.idKey]) }
            let newIds = newItems.map { AnyHashable($0[keyPath: Item.idKey]) }
            newItems.forEach { item in
                self.update?(item, self.makeTab(for: item))
            }

            let oldIndexes = Dictionary(uniqueKeysWithValues: oldIds.enumerated().map {
                ($0.element, $0.offset)
            })
            let newIndexes = Dictionary(uniqueKeysWithValues: newIds.enumerated().map {
                ($0.element, $0.offset)
            })
            let moves = newIds.compactMap { id -> WindowTabMove? in
                guard let fromIndex = oldIndexes[id], let toIndex = newIndexes[id],
                      fromIndex != toIndex else { return nil }
                return WindowTabMove(id: id, fromIndex: fromIndex, toIndex: toIndex)
            }

            runtime.collectionDidChange(self, oldIds: oldIds, newIds: newIds, moves: moves)
            let newIdSet = Set(newIds)
            self.tabs = self.tabs.filter { newIdSet.contains($0.key) }
        }.hold(in: stateHolder)
    }

    func reorderSource(to ids: [AnyHashable]) {
        let currentItems = items.wrappedValue
        validateUniqueIds(in: currentItems)
        let itemsById = Dictionary(uniqueKeysWithValues: currentItems.map {
            (AnyHashable($0[keyPath: Item.idKey]), $0)
        })
        guard ids.count == currentItems.count, Set(ids) == Set(itemsById.keys) else { return }

        suppressSourceCallback = true
        defer { suppressSourceCallback = false }
        items.wrappedValue = ids.compactMap { itemsById[$0] }
    }

    func removeSourceItem(with id: AnyHashable) {
        guard let index = items.wrappedValue.firstIndex(where: {
            AnyHashable($0[keyPath: Item.idKey]) == id
        }) else { return }
        var nextItems = items.wrappedValue
        nextItems.remove(at: index)

        suppressSourceCallback = true
        defer { suppressSourceCallback = false }
        items.wrappedValue = nextItems
        tabs.removeValue(forKey: id)
    }

    var windowTabBuilderItem: WindowTabBuilderItem { .collection(self) }

    private func makeTab(for item: Item) -> WindowTab<Item.Id> {
        let id = item[keyPath: Item.idKey]
        let anyId = AnyHashable(id)
        if let retained = tabs[anyId] {
            return retained
        }

        let tab = buildTab(item)
        precondition(
            AnyHashable(tab.id) == anyId,
            "ForEach tab content must preserve the source item's Identable Id"
        )
        tabs[anyId] = tab
        return tab
    }

    private func validateUniqueIds(in items: [Item]) {
        precondition(
            _qtWindowTabSourceHasUniqueIds(items),
            "ForEach source items must have unique Identable Ids"
        )
    }
}

#endif
