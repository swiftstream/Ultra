#if os(Linux) && (ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND)

@MainActor
public protocol AppBuilderContent {
    var appBuilderContent: AppBuilderItem { get }
}

@MainActor
public enum AppBuilderItem {
    case none
    case windows([Window])
#if ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND
    case windowTabGroup(any AnyWindowTabGroup)
    case dynamicForEach(_AnyAppBuilderForEach)
#endif
    case items([AppBuilderItem])

    package func _windows() -> [Window] {
        switch self {
        case .none:
            return []
        case .windows(let windows):
            return windows
#if ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND
        case .windowTabGroup:
            return []
        case .dynamicForEach:
            return []
#endif
        case .items(let items):
            return items.flatMap { $0._windows() }
        }
    }

#if ULTRA_GTK_BACKEND
    @MainActor
    package func _gtkRoot() -> _GTKAppBuilderRoot {
        var windows: [Window] = []
        var windowTabGroups: [any AnyWindowTabGroup] = []
        var containsDynamicRoots = false

        func collect(_ item: AppBuilderItem) {
            switch item {
            case .none:
                break
            case .windows(let values):
                windows.append(contentsOf: values)
            case .windowTabGroup(let group):
                windowTabGroups.append(group)
            case .dynamicForEach:
                containsDynamicRoots = true
            case .items(let values):
                values.forEach(collect)
            }
        }

        collect(self)
        if containsDynamicRoots { return .dynamicRoots(self) }
        if !windows.isEmpty && !windowTabGroups.isEmpty {
            return .invalid("GTK AppBuilder cannot mix Window roots with WindowTabGroup roots")
        }
        if !windowTabGroups.isEmpty { return .windowTabGroups(windowTabGroups) }
        return .windows(windows)
    }
#endif

#if ULTRA_QT_BACKEND
    @MainActor
    package func _qtRoot() -> _QtAppBuilderRoot {
        var windows: [Window] = []
        var windowTabGroups: [any AnyWindowTabGroup] = []
        var containsDynamicRoots = false

        func collect(_ item: AppBuilderItem) {
            switch item {
            case .none:
                break
            case .windows(let values):
                windows.append(contentsOf: values)
            case .windowTabGroup(let group):
                windowTabGroups.append(group)
            case .dynamicForEach:
                containsDynamicRoots = true
            case .items(let values):
                values.forEach(collect)
            }
        }

        collect(self)
        if containsDynamicRoots { return .dynamicRoots(self) }
        if !windows.isEmpty && !windowTabGroups.isEmpty {
            return .invalid("Qt AppBuilder cannot mix Window roots with WindowTabGroup roots")
        }
        if !windowTabGroups.isEmpty { return .windowTabGroups(windowTabGroups) }
        return .windows(windows)
    }
#endif
}

#if ULTRA_GTK_BACKEND
@MainActor
package enum _GTKAppBuilderRoot {
    case windows([Window])
    case windowTabGroups([any AnyWindowTabGroup])
    case dynamicRoots(AppBuilderItem)
    case invalid(String)
}
#endif

#if ULTRA_QT_BACKEND
@MainActor
package enum _QtAppBuilderRoot {
    case windows([Window])
    case windowTabGroups([any AnyWindowTabGroup])
    case dynamicRoots(AppBuilderItem)
    case invalid(String)
}
#endif

#if ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND
@MainActor
public protocol _AnyAppBuilderForEach: AnyObject {}

@MainActor
protocol _AppBuilderForEachRuntime: _AnyAppBuilderForEach {
    func start(_ update: @escaping (_AppBuilderForEachSnapshot) -> Void)
    func stop()
}

@MainActor
struct _AppBuilderForEachEntry {
    let id: AnyHashable
    let root: AppBuilderItem
}

@MainActor
struct _AppBuilderForEachSnapshot {
    let entries: [_AppBuilderForEachEntry]
    let emptyRoot: AppBuilderItem?
}

@MainActor
private final class _AppBuilderForEachCollection<Item: Identable>: _AppBuilderForEachRuntime {
    private let items: State<[Item]>
    private let buildRoot: (Item) -> AppBuilderContent
    private let buildEmptyRoot: () -> AppBuilderContent
    private let stateHolder = TempStatesHolder()
    private var rootsById: [AnyHashable: AppBuilderItem] = [:]
    private var currentIds: [AnyHashable] = []
    private var emptyRoot: AppBuilderItem?
    private var updateHandler: ((_AppBuilderForEachSnapshot) -> Void)?
    private var isStarted = false

    init(
        items: State<[Item]>,
        buildRoot: @escaping (Item) -> AppBuilderContent,
        buildEmptyRoot: @escaping () -> AppBuilderContent
    ) {
        self.items = items
        self.buildRoot = buildRoot
        self.buildEmptyRoot = buildEmptyRoot
    }

    func start(_ update: @escaping (_AppBuilderForEachSnapshot) -> Void) {
        precondition(!isStarted, "AppBuilder ForEach can only be installed once at a time")
        isStarted = true
        updateHandler = update
        items.listen { [weak self] _, newItems in
            guard let self, self.isStarted else { return }
            self.updateHandler?(self.makeSnapshot(for: newItems))
        }.hold(in: stateHolder)
        update(makeSnapshot(for: items.wrappedValue))
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        updateHandler = nil
        stateHolder.invalidateStates()
        rootsById.removeAll(keepingCapacity: false)
        currentIds.removeAll(keepingCapacity: false)
        emptyRoot = nil
    }

    private func makeSnapshot(for items: [Item]) -> _AppBuilderForEachSnapshot {
        let ids = items.map { AnyHashable($0[keyPath: Item.idKey]) }
        precondition(Set(ids).count == ids.count, "AppBuilder ForEach source items must have unique Identable Ids")
        let nextIds = Set(ids)
        let entries = zip(items, ids).map { item, id in
            let root = rootsById[id] ?? buildRoot(item).appBuilderContent
            rootsById[id] = root
            return _AppBuilderForEachEntry(id: id, root: root)
        }
        rootsById = rootsById.filter { nextIds.contains($0.key) }
        if ids.isEmpty {
            if currentIds.isEmpty, let emptyRoot {
                self.emptyRoot = emptyRoot
            } else {
                emptyRoot = buildEmptyRoot().appBuilderContent
            }
        } else {
            emptyRoot = nil
        }
        currentIds = ids
        return _AppBuilderForEachSnapshot(entries: entries, emptyRoot: emptyRoot)
    }
}
#endif

@MainActor
struct _AppContent: AppBuilderContent {
    let appBuilderContent: AppBuilderItem
}

@resultBuilder
public struct AppBuilder {
    public typealias Block = @MainActor () -> AppBuilderContent

    @MainActor
    public static func buildBlock() -> AppBuilderContent {
        _AppContent(appBuilderContent: .none)
    }

    @MainActor
    public static func buildExpression(_ expression: AppBuilderContent) -> AppBuilderContent {
        expression
    }

#if ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND
    @MainActor
    public static func buildExpression<Item: Identable>(
        _ expression: ForEach<Item>
    ) -> AppBuilderContent {
        guard let collection = expression._appBuilderForEachCollection else {
            preconditionFailure("AppBuilder ForEach requires an AppBuilder root initializer")
        }
        return _AppContent(appBuilderContent: .dynamicForEach(collection))
    }
#endif

    @MainActor
    public static func buildBlock(_ attrs: AppBuilderContent...) -> AppBuilderContent {
        buildBlock(attrs)
    }

    @MainActor
    public static func buildBlock(_ attrs: [AppBuilderContent]) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items(attrs.map { $0.appBuilderContent }))
    }

    @MainActor
    public static func buildIf(_ content: AppBuilderContent?) -> AppBuilderContent {
        guard let content else { return _AppContent(appBuilderContent: .none) }
        return _AppContent(appBuilderContent: .items([content.appBuilderContent]))
    }

    @MainActor
    public static func buildEither(first content: AppBuilderContent) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items([content.appBuilderContent]))
    }

    @MainActor
    public static func buildEither(second content: AppBuilderContent) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items([content.appBuilderContent]))
    }
}

#if ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND
@MainActor
public final class ForEach<Item: Identable> {
    var _windowTabBuilderCollection: AnyWindowTabCollection?
    var _appBuilderForEachCollection: _AnyAppBuilderForEach?

    private init() {}

    public convenience init(
        _ items: [Item],
        update: ((Item, WindowTab<Item.Id>) -> Void)? = nil,
        @WindowTabBuilder content: @escaping (Item) -> WindowTabBuilderContent
    ) {
        self.init(State(wrappedValue: items), update: update, content: content)
    }

    public convenience init(
        _ items: State<[Item]>,
        update: ((Item, WindowTab<Item.Id>) -> Void)? = nil,
        @WindowTabBuilder content: @escaping (Item) -> WindowTabBuilderContent
    ) {
        self.init()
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

    public convenience init(
        _ items: State<[Item]>,
        @AppBuilder content: @escaping (Item) -> AppBuilderContent,
        @AppBuilder empty: @escaping AppBuilder.Block
    ) {
        self.init()
        _appBuilderForEachCollection = _AppBuilderForEachCollection(
            items: items,
            buildRoot: content,
            buildEmptyRoot: empty
        )
    }
}
#endif

#endif
