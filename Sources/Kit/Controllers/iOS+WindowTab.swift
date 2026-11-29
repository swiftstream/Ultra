#if os(iOS) || os(tvOS)
#if !ULTRA_TUI_BACKEND
import UIKit
import UltraCore

@MainActor
private struct _IOSWindowTabContent: WindowTabBuilderContent {
    let item: WindowTabBuilderItem
    var windowTabBuilderItem: WindowTabBuilderItem { item }
}

/// A type-erased lazy UIKit controller owned by one logical tab.
@MainActor
public protocol AnyWindowTab: AnyObject {
    var anyId: AnyHashable { get }
    var titleValue: String? { get }
    var isMaterialized: Bool { get }
    var closeAllowed: Bool { get }
    func materialize() -> UIViewController?
}

/// A stable source collection installed into an iOS WindowTabGroup.
@MainActor
public protocol AnyWindowTabCollection: AnyObject {
    var currentTabs: [(AnyHashable, AnyWindowTab)] { get }
    func install(into runtime: any WindowTabGroupRuntime)
    func reorderSource(to ids: [AnyHashable])
    func removeSourceItem(with id: AnyHashable)
}

/// Runtime callbacks used by identity-preserving tab collections.
@MainActor
public protocol WindowTabGroupRuntime: AnyObject {
    func register(tab: AnyWindowTab)
    func attach(collection: AnyWindowTabCollection)
    func collectionDidChange(
        _ collection: AnyWindowTabCollection,
        oldIds: [AnyHashable],
        newIds: [AnyHashable],
        moves: [WindowTabMove]
    )
}

/// The content protocol used by the UIKit WindowTabBuilder.
@MainActor
public protocol WindowTabBuilderContent {
    var windowTabBuilderItem: WindowTabBuilderItem { get }
}

/// A type-erased expression in the UIKit WindowTabBuilder.
@MainActor
public enum WindowTabBuilderItem {
    case none
    case tab(AnyWindowTab)
    case collection(AnyWindowTabCollection)
    case items([WindowTabBuilderItem])
}

/// Builds tabs and dynamic tab collections for one logical presentation group.
@resultBuilder
@MainActor
public struct WindowTabBuilder {
    public typealias Block = () -> WindowTabBuilderContent

    public static func buildExpression(
        _ expression: WindowTabBuilderContent
    ) -> WindowTabBuilderContent {
        expression
    }

    public static func buildExpression<Item: Identable>(
        _ expression: ForEach<Item>
    ) -> WindowTabBuilderContent {
        guard let collection = expression._windowTabBuilderCollection else {
            preconditionFailure("ForEach in WindowTabBuilder must use WindowTab content")
        }
        return _IOSWindowTabContent(item: .collection(collection))
    }

    public static func buildBlock() -> WindowTabBuilderContent {
        _IOSWindowTabContent(item: .none)
    }

    public static func buildBlock(_ values: WindowTabBuilderContent...) -> WindowTabBuilderContent {
        _IOSWindowTabContent(item: .items(values.map(\.windowTabBuilderItem)))
    }

    public static func buildIf(_ value: WindowTabBuilderContent?) -> WindowTabBuilderContent {
        _IOSWindowTabContent(item: value.map { .items([$0.windowTabBuilderItem]) } ?? .none)
    }

    public static func buildEither(first value: WindowTabBuilderContent) -> WindowTabBuilderContent {
        _IOSWindowTabContent(item: .items([value.windowTabBuilderItem]))
    }

    public static func buildEither(second value: WindowTabBuilderContent) -> WindowTabBuilderContent {
        _IOSWindowTabContent(item: .items([value.windowTabBuilderItem]))
    }
}

/// A lazy UIKit content controller with stable logical identity.
@MainActor
public final class WindowTab<Id: Hashable>: AnyWindowTab, WindowTabBuilderContent {
    public let id: Id
    public var anyId: AnyHashable { AnyHashable(id) }
    public private(set) var titleValue: String?
    public private(set) var isMaterialized = false
    public private(set) var closeAllowed = true
    var metadataDidChange: (() -> Void)?

    private var contentFactory: (() -> UIViewController)?
    private var retainedController: UIViewController?
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()

    public init(id: Id) {
        self.id = id
        self.contentFactory = nil
    }

    /// Creates a tab with lazy portable Ultra content.
    public convenience init(
        id: Id,
        @BodyBuilder content: @escaping BodyBuilder.SingleView
    ) {
        self.init(id: id)
        _ = self.content(content)
    }

    /// Creates a tab with a UIKit-native controller factory.
    ///
    /// This overload is backend-specific. Prefer the BodyBuilder initializer
    /// for source that must compile unchanged on every Ultra backend.
    public convenience init(
        id: Id,
        nativeContent: @escaping () -> UIViewController
    ) {
        self.init(id: id)
        _ = self.nativeContent(nativeContent)
    }

    /// Installs or replaces portable lazy Ultra content before first selection.
    @discardableResult
    public func content(@BodyBuilder _ factory: @escaping BodyBuilder.SingleView) -> Self {
        nativeContent {
            ViewController {
                factory()
            }
        }
    }

    /// Installs or replaces a UIKit-native controller factory before first selection.
    ///
    /// This is a backend-specific escape hatch. Portable application code should
    /// use `content { ... }`.
    @discardableResult
    public func nativeContent(_ factory: @escaping () -> UIViewController) -> Self {
        if !isMaterialized {
            contentFactory = factory
        }
        return self
    }

    /// Creates the content controller once and retains its native identity.
    public func materialize() -> UIViewController? {
        if let retainedController { return retainedController }
        guard let contentFactory else { return nil }
        let controller = contentFactory()
        retainedController = controller
        self.contentFactory = nil
        isMaterialized = true
        return controller
    }

    /// Sets the common tab label.
    @discardableResult
    public func title(_ value: String?) -> Self {
        titleValue = value
        metadataDidChange?()
        return self
    }

    /// Binds the common tab label to an optional string state.
    @discardableResult
    public func title(_ state: UState<String?>) -> Self {
        _ = title(state.wrappedValue)
        state.listen { [weak self] in _ = self?.title($0) }
            .hold(in: stateBindingHolder)
        return self
    }

    /// Binds the common tab label to a required string state.
    @discardableResult
    public func title(_ state: UState<String>) -> Self {
        _ = title(state.wrappedValue)
        state.listen { [weak self] in _ = self?.title($0) }
            .hold(in: stateBindingHolder)
        return self
    }

    /// Sets whether an explicit close request is permitted.
    @discardableResult
    public func canClose(_ value: Bool) -> Self {
        closeAllowed = value
        return self
    }

    /// Binds close permission one way to a Boolean state.
    @discardableResult
    public func canClose(_ state: UState<Bool>) -> Self {
        _ = canClose(state.wrappedValue)
        state.listen { [weak self] in _ = self?.canClose($0) }
            .hold(in: stateBindingHolder)
        return self
    }

    public var windowTabBuilderItem: WindowTabBuilderItem { .tab(self) }
}

@MainActor
protocol _IOSWindowTabMetadataOwner: AnyObject {
    var metadataDidChange: (() -> Void)? { get set }
}

extension WindowTab: _IOSWindowTabMetadataOwner {}

/// A state-backed collection that preserves one tab per stable item identity.
@MainActor
final class WindowTabForEach<Item: Identable>: AnyWindowTabCollection, WindowTabBuilderContent {
    typealias ConfigureHandler = (Item, WindowTab<Item.Id>) -> WindowTab<Item.Id>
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

    convenience init(
        _ items: [Item],
        configure: @escaping ConfigureHandler,
        update: UpdateHandler? = nil
    ) {
        self.init(UState(wrappedValue: items), configure: configure, update: update)
    }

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

    var currentTabs: [(AnyHashable, AnyWindowTab)] {
        validateUniqueIds(in: items.wrappedValue)
        return items.wrappedValue.map { item in
            let tab = makeOrConfigureTab(for: item)
            return (AnyHashable(item[keyPath: Item.idKey]), tab)
        }
    }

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
                self.update?(item, self.makeOrConfigureTab(for: item))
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

    func reorderSource(to ids: [AnyHashable]) {
        let oldItems = items.wrappedValue
        validateUniqueIds(in: oldItems)
        let byId = Dictionary(uniqueKeysWithValues: oldItems.map {
            (AnyHashable($0[keyPath: Item.idKey]), $0)
        })
        guard ids.count == oldItems.count, Set(ids) == Set(byId.keys) else { return }
        suppressSourceCallback = true
        items.wrappedValue = ids.compactMap { byId[$0] }
        suppressSourceCallback = false
    }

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

    var windowTabBuilderItem: WindowTabBuilderItem { .collection(self) }

    private func makeOrConfigureTab(for item: Item) -> WindowTab<Item.Id> {
        let id = item[keyPath: Item.idKey]
        let key = AnyHashable(id)
        let tab: WindowTab<Item.Id>
        if let retained = tabs[key] {
            tab = retained
        } else if let buildTab {
            tab = buildTab(item)
            precondition(
                AnyHashable(tab.id) == key,
                "ForEach tab content must preserve the source item's Identable Id"
            )
        } else {
            tab = WindowTab(id: id)
        }
        if configuredIds.insert(key).inserted {
            if let configure {
                let configured = configure(item, tab)
                precondition(configured === tab, "WindowTabForEach configuration must preserve tab identity")
            }
        }
        tabs[key] = tab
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
