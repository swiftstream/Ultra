#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
/// A dynamic, identity-preserving collection of native tabs.
@MainActor
final class WindowTabForEach<Item: Identable>: AnyWindowTabCollection, WindowTabBuilderContent {
    /// The closure used once to configure each stable tab instance.
    ///
    /// Use the tab's explicit `UState` overloads for metadata that can change
    /// while the item keeps the same identity; this avoids duplicate listeners
    /// during source-array reorder and replacement updates.
    typealias ConfigureHandler = (Item, WindowTab<Item.Id>) -> WindowTab<Item.Id>

    /// Applies repeatable direct metadata updates to an existing tab.
    ///
    /// Ultra calls this after initial configuration and after each source
    /// state assignment. Keep this closure to scalar setters; state bindings
    /// belong in `ConfigureHandler`, which runs once per stable identity.
    typealias UpdateHandler = (Item, WindowTab<Item.Id>) -> Void
    typealias TabFactory = (Item) -> WindowTab<Item.Id>

    private let items: UState<[Item]>
    private let configure: ConfigureHandler?
    private let buildTab: TabFactory?
    private let update: UpdateHandler?
    private let stateHolder = TempStatesHolder()
    private var tabs: [AnyHashable: WindowTab<Item.Id>] = [:]
    private var configuredIds: Set<AnyHashable> = []
    private var suppressSourceCallback = false

    /// Creates a static tab collection.
    convenience init(
        _ items: [Item],
        configure: @escaping ConfigureHandler,
        update: UpdateHandler? = nil
    ) {
        self.init(UState(wrappedValue: items), configure: configure, update: update)
    }

    /// Creates a state-backed tab collection with targeted two-way updates.
    init(
        _ items: UState<[Item]>,
        configure: @escaping ConfigureHandler,
        update: UpdateHandler? = nil
    ) {
        self.items = items
        self.configure = configure
        self.buildTab = nil
        self.update = update
    }

    convenience init(
        _ items: [Item],
        buildTab: @escaping TabFactory,
        update: UpdateHandler? = nil
    ) {
        self.init(UState(wrappedValue: items), buildTab: buildTab, update: update)
    }

    init(
        _ items: UState<[Item]>,
        buildTab: @escaping TabFactory,
        update: UpdateHandler? = nil
    ) {
        self.items = items
        self.configure = nil
        self.buildTab = buildTab
        self.update = update
    }

    /// Current tabs in the same order as the bound source state.
    var currentTabs: [(AnyHashable, AnyWindowTab)] {
        validateUniqueIds(in: items.wrappedValue)
        return items.wrappedValue.map { item in
            let tab = makeOrConfigureTab(for: item)
            return (AnyHashable(item[keyPath: Item.idKey]), tab)
        }
    }

    /// Attaches the collection and starts two-way source/layout updates.
    func install(into runtime: any WindowTabGroupRuntime) {
        runtime.attach(collection: self)
        items.wrappedValue.forEach { item in
            update?(item, makeOrConfigureTab(for: item))
        }
        items.listen { [weak self] old, new in
            guard let self, !self.suppressSourceCallback else { return }
            self.validateUniqueIds(in: old)
            self.validateUniqueIds(in: new)
            let oldIds = old.map { AnyHashable($0[keyPath: Item.idKey]) }
            let newIds = new.map { AnyHashable($0[keyPath: Item.idKey]) }
            new.forEach { item in
                let tab = self.makeOrConfigureTab(for: item)
                self.update?(item, tab)
            }
            let oldIndexes = Dictionary(uniqueKeysWithValues: oldIds.enumerated().map { ($0.element, $0.offset) })
            let newIndexes = Dictionary(uniqueKeysWithValues: newIds.enumerated().map { ($0.element, $0.offset) })
            let moves = newIds.compactMap { id -> WindowTabMove? in
                guard let fromIndex = oldIndexes[id], let toIndex = newIndexes[id], fromIndex != toIndex else {
                    return nil
                }
                return WindowTabMove(id: id, fromIndex: fromIndex, toIndex: toIndex)
            }
            runtime.collectionDidChange(self, oldIds: oldIds, newIds: newIds, moves: moves)
            let newSet = Set(newIds)
            self.tabs = self.tabs.filter { newSet.contains($0.key) }
            self.configuredIds = self.configuredIds.filter { newSet.contains($0) }
        }.hold(in: stateHolder)
    }

    /// Applies native reorder to the source array using stable item Ids.
    func reorderSource(to ids: [AnyHashable]) {
        let oldItems = items.wrappedValue
        validateUniqueIds(in: oldItems)
        let byId = Dictionary(uniqueKeysWithValues: oldItems.map {
            (AnyHashable($0[keyPath: Item.idKey]), $0)
        })
        guard ids.count == oldItems.count,
              Set(ids) == Set(byId.keys),
              let reordered = Optional(ids.compactMap { byId[$0] }) else { return }
        suppressSourceCallback = true
        items.wrappedValue = reordered
        suppressSourceCallback = false
    }

    /// Removes an item from the source array after a native close.
    func removeSourceItem(with id: AnyHashable) {
        guard let index = items.wrappedValue.firstIndex(where: {
            AnyHashable($0[keyPath: Item.idKey]) == id
        }) else { return }
        var next = items.wrappedValue
        next.remove(at: index)
        suppressSourceCallback = true
        items.wrappedValue = next
        suppressSourceCallback = false
        tabs.removeValue(forKey: id)
        configuredIds.remove(id)
    }

    /// Erases this dynamic collection into a builder item.
    var windowTabBuilderItem: WindowTabBuilderItem { .collection(self) }

    private func makeOrConfigureTab(for item: Item) -> WindowTab<Item.Id> {
        let id = item[keyPath: Item.idKey]
        let anyId = AnyHashable(id)
        let tab: WindowTab<Item.Id>
        if let retained = tabs[anyId] {
            tab = retained
        } else if let buildTab {
            tab = buildTab(item)
            precondition(
                AnyHashable(tab.id) == anyId,
                "ForEach tab content must preserve the source item's Identable Id"
            )
        } else {
            tab = WindowTab(id: id)
        }
        if configuredIds.insert(anyId).inserted {
            if let configure {
                let configured = configure(item, tab)
                precondition(configured === tab, "WindowTabForEach configuration must preserve tab identity")
            }
        }
        tabs[anyId] = tab
        return tab
    }

    private func validateUniqueIds(in items: [Item]) {
        let ids = items.map { AnyHashable($0[keyPath: Item.idKey]) }
        precondition(
            Set(ids).count == ids.count,
            "WindowTabForEach source items must have unique Identable Ids"
        )
    }
}

extension WindowTabForEach: _WindowTabCollectionTeardown {
    func _teardownWindowTabCollection() {
        stateHolder.invalidateStates()
        tabs.removeAll(keepingCapacity: false)
        configuredIds.removeAll(keepingCapacity: false)
    }
}

@MainActor
public extension ForEach where Item: Identable {
    /// Builds one stable native tab for each source item.
    ///
    /// The builder runs once for each stable `Item.Id`. Use `update` for
    /// repeatable scalar metadata changes when an item is replaced with the
    /// same Id. Stateful tab bindings belong in the tab's initial builder.
    convenience init(
        _ items: [Item],
        update: ((Item, WindowTab<Item.Id>) -> Void)? = nil,
        @WindowTabBuilder content: @escaping (Item) -> WindowTabBuilderContent
    ) {
        self.init(State(wrappedValue: items), update: update, content: content)
    }

    /// Builds one stable native tab for each item in a reference-semantic source.
    convenience init(
        _ items: State<[Item]>,
        update: ((Item, WindowTab<Item.Id>) -> Void)? = nil,
        @WindowTabBuilder content: @escaping (Item) -> WindowTabBuilderContent
    ) {
        self.init(items, block: { _ in EmptyBodyBuilderItem() })
        _windowTabBuilderCollection = WindowTabForEach(
            items,
            buildTab: { item in
                var tabs: [AnyWindowTab] = []
                func collectTabs(from item: WindowTabBuilderItem) {
                    switch item {
                    case .none:
                        break
                    case .tab(let tab):
                        tabs.append(tab)
                    case .items(let items):
                        items.forEach(collectTabs)
                    case .collection:
                        break
                    }
                }
                collectTabs(from: content(item).windowTabBuilderItem)
                guard tabs.count == 1, let tab = tabs.first as? WindowTab<Item.Id> else {
                    preconditionFailure("ForEach in WindowTabBuilder must produce one WindowTab per item")
                }
                return tab
            },
            update: update
        )
    }
}
#endif
#endif
#endif
