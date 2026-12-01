#if os(Linux) && ULTRA_QT_BACKEND

import Foundation
import UltraCore

package typealias _QtWindowTabMetadataCallback = @MainActor () -> Void

@MainActor
package protocol _QtWindowTabMetadataObserver: AnyObject {
    func _qtAddMetadataObserver(_ observer: @escaping _QtWindowTabMetadataCallback) -> UUID
    func _qtRemoveMetadataObserver(_ id: UUID)
}

@MainActor
public protocol AnyWindowTab: AnyObject {
    var anyId: AnyHashable { get }
    var titleValue: String? { get }
    var isMaterialized: Bool { get }
    var closeAllowed: Bool { get }
    func materialize()
}

@MainActor
public protocol AnyWindowTabCollection: AnyObject {
    var currentTabs: [(AnyHashable, AnyWindowTab)] { get }
    func install(into runtime: any WindowTabGroupRuntime)
    func reorderSource(to ids: [AnyHashable])
    func removeSourceItem(with id: AnyHashable)
}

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

@MainActor
public protocol WindowTabBuilderContent {
    var windowTabBuilderItem: WindowTabBuilderItem { get }
}

@MainActor
private struct _QtWindowTabContent: WindowTabBuilderContent {
    let item: WindowTabBuilderItem

    var windowTabBuilderItem: WindowTabBuilderItem { item }
}

@MainActor
public enum WindowTabBuilderItem {
    case none
    case tab(AnyWindowTab)
    case collection(AnyWindowTabCollection)
    case items([WindowTabBuilderItem])
}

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
        return _QtWindowTabContent(item: .collection(collection))
    }

    public static func buildBlock() -> WindowTabBuilderContent {
        _QtWindowTabContent(item: .none)
    }

    public static func buildBlock(
        _ values: WindowTabBuilderContent...
    ) -> WindowTabBuilderContent {
        _QtWindowTabContent(item: .items(values.map(\.windowTabBuilderItem)))
    }

    public static func buildIf(
        _ value: WindowTabBuilderContent?
    ) -> WindowTabBuilderContent {
        _QtWindowTabContent(
            item: value.map { .items([$0.windowTabBuilderItem]) } ?? .none
        )
    }

    public static func buildEither(
        first value: WindowTabBuilderContent
    ) -> WindowTabBuilderContent {
        _QtWindowTabContent(item: .items([value.windowTabBuilderItem]))
    }

    public static func buildEither(
        second value: WindowTabBuilderContent
    ) -> WindowTabBuilderContent {
        _QtWindowTabContent(item: .items([value.windowTabBuilderItem]))
    }
}

/// A lazy Qt tab model with stable identity and portable metadata.
@MainActor
public final class WindowTab<Id: Hashable>: AnyWindowTab, WindowTabBuilderContent,
    _QtWindowTabMetadataObserver {
    public let id: Id
    public var anyId: AnyHashable { AnyHashable(id) }
    public private(set) var titleValue: String?
    /// Whether `materialize()` retained the structural result, not a native Qt page.
    public private(set) var isMaterialized = false
    public private(set) var closeAllowed = true

    private var contentFactory: BodyBuilder.SingleView?
    private var retainedContent: BodyBuilder.Result?
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var metadataObservers: [UUID: _QtWindowTabMetadataCallback] = [:]

    /// Creates a tab without evaluating or materializing its content.
    public init(id: Id) {
        self.id = id
    }

    /// Creates a tab and retains its portable content factory lazily.
    public init(id: Id, @BodyBuilder content: @escaping BodyBuilder.SingleView) {
        self.id = id
        self.contentFactory = content
    }

    /// Replaces lazy content until `materialize()` evaluates the structural result.
    @discardableResult
    public func content(@BodyBuilder _ factory: @escaping BodyBuilder.SingleView) -> Self {
        if !isMaterialized {
            contentFactory = factory
        }
        return self
    }

    /// Evaluates and retains the structural BodyBuilder result once.
    ///
    /// QWT-01 does not render this result into a native Qt page.
    public func materialize() {
        guard !isMaterialized, let contentFactory else { return }
        retainedContent = contentFactory()
        self.contentFactory = nil
        isMaterialized = true
    }

    /// Sets the portable tab title metadata.
    @discardableResult
    public func title(_ value: String?) -> Self {
        titleValue = value
        notifyMetadataObservers()
        return self
    }

    /// Applies the current title and observes future state assignments.
    ///
    /// Each call adds a listener retained for this tab's lifetime.
    @discardableResult
    public func title(_ state: UState<String?>) -> Self {
        _ = title(state.wrappedValue)
        state.listen { [weak self] _, newValue in
            _ = self?.title(newValue)
        }.hold(in: stateBindingHolder)
        return self
    }

    /// Applies the current title and observes future non-optional string assignments.
    ///
    /// Each call adds a listener retained for this tab's lifetime.
    @discardableResult
    public func title(_ state: UState<String>) -> Self {
        _ = title(state.wrappedValue)
        state.listen { [weak self] _, newValue in
            _ = self?.title(newValue)
        }.hold(in: stateBindingHolder)
        return self
    }

    /// Sets whether an explicit close request is allowed by policy metadata.
    @discardableResult
    public func canClose(_ value: Bool) -> Self {
        closeAllowed = value
        notifyMetadataObservers()
        return self
    }

    /// Applies the current close permission and observes future state assignments.
    ///
    /// Each call adds a listener retained for this tab's lifetime.
    @discardableResult
    public func canClose(_ state: UState<Bool>) -> Self {
        _ = canClose(state.wrappedValue)
        state.listen { [weak self] _, newValue in
            _ = self?.canClose(newValue)
        }.hold(in: stateBindingHolder)
        return self
    }

    public var windowTabBuilderItem: WindowTabBuilderItem { .tab(self) }

    package func _qtAddMetadataObserver(_ observer: @escaping _QtWindowTabMetadataCallback) -> UUID {
        let id = UUID()
        metadataObservers[id] = observer
        return id
    }

    package func _qtRemoveMetadataObserver(_ id: UUID) {
        metadataObservers.removeValue(forKey: id)
    }

    private func notifyMetadataObservers() {
        Array(metadataObservers.values).forEach { $0() }
    }
}

#endif
