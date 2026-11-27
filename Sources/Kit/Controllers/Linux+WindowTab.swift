#if os(Linux) && ULTRA_GTK_BACKEND

import UltraCore
import UltraGTK

@MainActor
private struct _GTKWindowTabContent: WindowTabBuilderContent {
    let item: WindowTabBuilderItem
    var windowTabBuilderItem: WindowTabBuilderItem { item }
}

/// A lazy GTK tab with stable logical identity and stable native page metadata.
@MainActor
public protocol AnyWindowTab: AnyObject {
    var anyID: AnyHashable { get }
    var titleValue: String? { get }
    var isMaterialized: Bool { get }
    var closeAllowed: Bool { get }
    func materialize()
}

/// A stable source collection installed into a GTK WindowTabGroup.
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

/// Content erased by the GTK WindowTabBuilder.
@MainActor
public protocol WindowTabBuilderContent {
    var windowTabBuilderItem: WindowTabBuilderItem { get }
}

@MainActor
func _gtkWindowTabSourceHasUniqueIDs<Item: Identable>(_ items: [Item]) -> Bool {
    let ids = items.map { AnyHashable($0[keyPath: Item.idKey]) }
    return Set(ids).count == ids.count
}

/// A type-erased expression in the GTK WindowTabBuilder.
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
        _GTKWindowTabContent(item: .none)
    }

    public static func buildBlock(_ values: WindowTabBuilderContent...) -> WindowTabBuilderContent {
        _GTKWindowTabContent(item: .items(values.map(\.windowTabBuilderItem)))
    }

    public static func buildIf(_ value: WindowTabBuilderContent?) -> WindowTabBuilderContent {
        _GTKWindowTabContent(item: value.map { .items([$0.windowTabBuilderItem]) } ?? .none)
    }

    public static func buildEither(first value: WindowTabBuilderContent) -> WindowTabBuilderContent {
        _GTKWindowTabContent(item: .items([value.windowTabBuilderItem]))
    }

    public static func buildEither(second value: WindowTabBuilderContent) -> WindowTabBuilderContent {
        _GTKWindowTabContent(item: .items([value.windowTabBuilderItem]))
    }
}

@MainActor
protocol _GTKWindowTab: AnyWindowTab {
    var pageHost: GTKBox { get }
    var tabLabel: GTKLabel { get }
    func _attachGTKRuntime(_ runtime: GTKMainActorRuntime)
    func _detachGTKRuntime()
    func _teardownGTKWindowTab()
}

/// A lazy GTK content page with stable identity, host, and tab label.
@MainActor
public final class WindowTab<ID: Hashable>: _GTKWindowTab, WindowTabBuilderContent {
    public let id: ID
    public var anyID: AnyHashable { AnyHashable(id) }
    public private(set) var titleValue: String?
    public private(set) var isMaterialized = false
    public private(set) var closeAllowed = true

    let pageHost = GTKBox()
    let tabLabel = GTKLabel("")

    private var contentFactory: BodyBuilder.SingleView?
    private var retainedRoot: BodyBuilderItemable?
    private var runtime: GTKMainActorRuntime?
    private let stateBindingHolder = TempStatesHolder()
    private var attachBindings: [(GTKMainActorRuntime) -> Void] = []
    private var detachBindings: [() -> Void] = []
    private var isReleased = false

    public init(id: ID) {
        self.id = id
    }

    public init(id: ID, @BodyBuilder content: @escaping BodyBuilder.SingleView) {
        self.id = id
        self.contentFactory = content
    }

    /// Installs or replaces lazy content until the first materialization.
    @discardableResult
    public func content(@BodyBuilder factory: @escaping BodyBuilder.SingleView) -> Self {
        if !isMaterialized && !isReleased {
            contentFactory = factory
        }
        return self
    }

    /// Materializes the retained GTK root once under the stable page host.
    public func materialize() {
        _ = materializeGTKContent()
    }

    /// Sets the portable tab label.
    @discardableResult
    public func title(_ value: String?) -> Self {
        guard !isReleased else { return self }
        titleValue = value
        if runtime != nil {
            tabLabel.text = value ?? ""
        }
        return self
    }

    /// Binds the tab label to an optional string state.
    @discardableResult
    public func title(_ state: UState<String?>) -> Self {
        guard !isReleased else { return self }
        _ = title(state.wrappedValue)
        let binding = LinuxGTKFluentPropertyBinding<String?> { [weak self] value in
            _ = self?.title(value)
        }
        retain(binding, currentValue: { state.wrappedValue })
        state.listen { _, newValue in binding.publish(newValue) }
            .hold(in: stateBindingHolder)
        return self
    }

    /// Binds the tab label to a required string state.
    @discardableResult
    public func title(_ state: UState<String>) -> Self {
        guard !isReleased else { return self }
        _ = title(state.wrappedValue)
        let binding = LinuxGTKFluentPropertyBinding<String> { [weak self] value in
            _ = self?.title(value)
        }
        retain(binding, currentValue: { state.wrappedValue })
        state.listen { _, newValue in binding.publish(newValue) }
            .hold(in: stateBindingHolder)
        return self
    }

    /// Sets whether explicit close requests are allowed.
    @discardableResult
    public func canClose(_ value: Bool) -> Self {
        if !isReleased { closeAllowed = value }
        return self
    }

    /// Binds close permission one way to a Boolean state.
    @discardableResult
    public func canClose(_ state: UState<Bool>) -> Self {
        guard !isReleased else { return self }
        _ = canClose(state.wrappedValue)
        let binding = LinuxGTKFluentPropertyBinding<Bool> { [weak self] value in
            _ = self?.canClose(value)
        }
        retain(binding, currentValue: { state.wrappedValue })
        state.listen { _, newValue in binding.publish(newValue) }
            .hold(in: stateBindingHolder)
        return self
    }

    public var windowTabBuilderItem: WindowTabBuilderItem { .tab(self) }

    func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        guard !isReleased else { return }
        if let current = self.runtime {
            precondition(current === runtime, "GTK WindowTab attached to a different runtime")
            return
        }
        self.runtime = runtime
        attachBindings.forEach { $0(runtime) }
        if let titleValue { tabLabel.text = titleValue }
        if let retainedRoot = retainedRoot as? GTKView {
            (retainedRoot as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
            (retainedRoot as? _GTKRuntimeAttachable)?._attachGTKRuntime(runtime)
        }
    }

    func _detachGTKRuntime() {
        guard self.runtime != nil else { return }
        (retainedRoot as? _GTKRuntimeAttachable)?._detachGTKRuntime()
        detachBindings.forEach { $0() }
        self.runtime = nil
        (retainedRoot as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
    }

    func _teardownGTKWindowTab() {
        guard !isReleased else { return }
        isReleased = true
        _detachGTKRuntime()
        if let rootView = retainedRoot as? GTKView {
            pageHost.remove(rootView)
            (rootView as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
        }
        retainedRoot = nil
        contentFactory = nil
        attachBindings.removeAll(keepingCapacity: false)
        detachBindings.removeAll(keepingCapacity: false)
        stateBindingHolder.invalidateStates()
    }

    @discardableResult
    private func materializeGTKContent() -> GTKView? {
        if let retainedRoot { return retainedRoot as? GTKView }
        guard !isReleased, let contentFactory else { return nil }

        let built = contentFactory()
        self.contentFactory = nil
        let roots = built.bodyBuilderItem._flatten()
        precondition(roots.count <= 1, "Ultra GTK WindowTab requires at most one effective root view")
        guard let root = roots.first else {
            isMaterialized = true
            return nil
        }
        guard let rootView = root as? GTKView else {
            preconditionFailure("Unsupported Ultra GTK WindowTab root view")
        }

        retainedRoot = root
        pageHost.append(rootView)
        precondition(
            pageHost.children.contains(where: { $0 === rootView }),
            "Ultra GTK WindowTab root must be detached before materialization"
        )
        (rootView as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
        if let runtime {
            (rootView as? _GTKRuntimeAttachable)?._attachGTKRuntime(runtime)
        }
        isMaterialized = true
        return rootView
    }

    private func retain<Value: Sendable>(
        _ binding: LinuxGTKFluentPropertyBinding<Value>,
        currentValue: @escaping () -> Value
    ) {
        attachBindings.append { runtime in
            binding.attach(to: runtime)
            binding.publish(currentValue())
        }
        detachBindings.append { binding.detach() }
        stateBindingHolder.awaitRelease { binding.invalidate() }
        if let runtime {
            binding.attach(to: runtime)
            binding.publish(currentValue())
        }
    }
}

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
    private weak var runtime: (any WindowTabGroupRuntime)?
    private var isInstalled = false
    private var isTerminal = false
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
            let id = AnyHashable(item[keyPath: Item.idKey])
            return (id, makeOrConfigureTab(for: item))
        }
    }

    public func install(into runtime: any WindowTabGroupRuntime) {
        precondition(!isTerminal, "A released GTK WindowTabForEach cannot be installed again")
        guard !isInstalled else {
            precondition(self.runtime === runtime, "GTK WindowTabForEach installed into a different runtime")
            return
        }
        isInstalled = true
        self.runtime = runtime
        runtime.attach(collection: self)
        items.wrappedValue.forEach { item in
            update?(item, makeOrConfigureTab(for: item))
        }
        items.listen { [weak self] old, new in
            guard let self, !self.isTerminal, !self.suppressSourceCallback,
                  let runtime = self.runtime else { return }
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
        guard !isTerminal else { return }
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
        guard !isTerminal,
              let index = items.wrappedValue.firstIndex(where: {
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

    func _teardownGTKWindowTabCollection() {
        guard !isTerminal else { return }
        isTerminal = true
        isInstalled = false
        runtime = nil
        stateHolder.invalidateStates()
        tabs.removeAll(keepingCapacity: false)
        configuredIDs.removeAll(keepingCapacity: false)
    }

    private func makeOrConfigureTab(for item: Item) -> WindowTab<Item.ID> {
        let id = item[keyPath: Item.idKey]
        let anyID = AnyHashable(id)
        let tab = tabs[anyID] ?? WindowTab(id: id)
        if configuredIDs.insert(anyID).inserted {
            let configured = configure(item, tab)
            precondition(configured === tab, "WindowTabForEach configuration must preserve tab identity")
        }
        tabs[anyID] = tab
        return tab
    }

    private func validateUniqueIDs(in items: [Item]) {
        precondition(
            _gtkWindowTabSourceHasUniqueIDs(items),
            "WindowTabForEach source items must have unique Identable IDs"
        )
    }
}

#endif
