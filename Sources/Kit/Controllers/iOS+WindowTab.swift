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
    var anyID: AnyHashable { get }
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
        oldIDs: [AnyHashable],
        newIDs: [AnyHashable],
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
public final class WindowTab<ID: Hashable>: AnyWindowTab, WindowTabBuilderContent {
    public let id: ID
    public var anyID: AnyHashable { AnyHashable(id) }
    public private(set) var titleValue: String?
    public private(set) var isMaterialized = false
    public private(set) var closeAllowed = true
    var metadataDidChange: (() -> Void)?

    private var contentFactory: (() -> UIViewController)?
    private var retainedController: UIViewController?
    private let stateBindingHolder = TempStatesHolder()

    public init(id: ID, content: (() -> UIViewController)? = nil) {
        self.id = id
        self.contentFactory = content
    }

    /// Installs or replaces the lazy content factory before first selection.
    @discardableResult
    public func content(_ factory: @escaping () -> UIViewController) -> Self {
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
public final class WindowTabForEach<Item: Identable>: AnyWindowTabCollection, WindowTabBuilderContent {
    public typealias ConfigureHandler = (Item, WindowTab<Item.ID>) -> WindowTab<Item.ID>
    public typealias UpdateHandler = (Item, WindowTab<Item.ID>) -> Void

    private let items: UState<[Item]>
    private let configure: ConfigureHandler
    private let update: UpdateHandler?
    private let stateHolder = TempStatesHolder()
    private var tabs: [AnyHashable: WindowTab<Item.ID>] = [:]
    private var configuredIDs: Set<AnyHashable> = []
    private var suppressSourceCallback = false

    public convenience init(
        _ items: [Item],
        configure: @escaping ConfigureHandler,
        update: UpdateHandler? = nil
    ) {
        self.init(UState(wrappedValue: items), configure: configure, update: update)
    }

    public init(
        _ items: UState<[Item]>,
        configure: @escaping ConfigureHandler,
        update: UpdateHandler? = nil
    ) {
        self.items = items
        self.configure = configure
        self.update = update
    }

    public var currentTabs: [(AnyHashable, AnyWindowTab)] {
        validateUniqueIDs(in: items.wrappedValue)
        return items.wrappedValue.map { item in
            let tab = makeOrConfigureTab(for: item)
            return (AnyHashable(item[keyPath: Item.idKey]), tab)
        }
    }

    public func install(into runtime: any WindowTabGroupRuntime) {
        runtime.attach(collection: self)
        items.wrappedValue.forEach { item in
            update?(item, makeOrConfigureTab(for: item))
        }
        items.listen { [weak self] old, new in
            guard let self, !self.suppressSourceCallback else { return }
            self.validateUniqueIDs(in: old)
            self.validateUniqueIDs(in: new)
            let oldIDs = old.map { AnyHashable($0[keyPath: Item.idKey]) }
            let newIDs = new.map { AnyHashable($0[keyPath: Item.idKey]) }
            new.forEach { item in
                self.update?(item, self.makeOrConfigureTab(for: item))
            }
            let oldIndexes = Dictionary(uniqueKeysWithValues: oldIDs.enumerated().map { ($0.element, $0.offset) })
            let newIndexes = Dictionary(uniqueKeysWithValues: newIDs.enumerated().map { ($0.element, $0.offset) })
            let moves = newIDs.compactMap { id -> WindowTabMove? in
                guard let fromIndex = oldIndexes[id], let toIndex = newIndexes[id], fromIndex != toIndex else {
                    return nil
                }
                return WindowTabMove(id: id, fromIndex: fromIndex, toIndex: toIndex)
            }
            runtime.collectionDidChange(self, oldIDs: oldIDs, newIDs: newIDs, moves: moves)
            let newSet = Set(newIDs)
            self.tabs = self.tabs.filter { newSet.contains($0.key) }
            self.configuredIDs = self.configuredIDs.filter { newSet.contains($0) }
        }.hold(in: stateHolder)
    }

    public func reorderSource(to ids: [AnyHashable]) {
        let oldItems = items.wrappedValue
        validateUniqueIDs(in: oldItems)
        let byID = Dictionary(uniqueKeysWithValues: oldItems.map {
            (AnyHashable($0[keyPath: Item.idKey]), $0)
        })
        guard ids.count == oldItems.count, Set(ids) == Set(byID.keys) else { return }
        suppressSourceCallback = true
        items.wrappedValue = ids.compactMap { byID[$0] }
        suppressSourceCallback = false
    }

    public func removeSourceItem(with id: AnyHashable) {
        guard let index = items.wrappedValue.firstIndex(where: {
            AnyHashable($0[keyPath: Item.idKey]) == id
        }) else { return }
        var next = items.wrappedValue
        next.remove(at: index)
        suppressSourceCallback = true
        items.wrappedValue = next
        suppressSourceCallback = false
        tabs.removeValue(forKey: id)
        configuredIDs.remove(id)
    }

    public var windowTabBuilderItem: WindowTabBuilderItem { .collection(self) }

    private func makeOrConfigureTab(for item: Item) -> WindowTab<Item.ID> {
        let id = item[keyPath: Item.idKey]
        let key = AnyHashable(id)
        let tab = tabs[key] ?? WindowTab(id: id)
        if configuredIDs.insert(key).inserted {
            let configured = configure(item, tab)
            precondition(configured === tab, "WindowTabForEach configuration must preserve tab identity")
        }
        tabs[key] = tab
        return tab
    }

    private func validateUniqueIDs(in items: [Item]) {
        let ids = items.map { AnyHashable($0[keyPath: Item.idKey]) }
        precondition(
            Set(ids).count == ids.count,
            "WindowTabForEach source items must have unique Identable IDs"
        )
    }
}
#endif
#endif
