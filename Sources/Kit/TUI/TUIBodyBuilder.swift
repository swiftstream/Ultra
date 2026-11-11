#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
@MainActor
public enum BodyBuilderItem {
    case none
    case single(UView)
    case multiple([UView])
    case nested([BodyBuilderItemable])

    package func _flatten() -> [UView] {
        switch self {
        case .none:
            return []
        case .single(let view):
            return [view]
        case .multiple(let views):
            return views
        case .nested(let items):
            return items.flatMap { $0.bodyBuilderItem._flatten() }
        }
    }
}

@MainActor
public protocol BodyBuilderItemable {
    var bodyBuilderItem: BodyBuilderItem { get }
}

@MainActor
public final class EmptyBodyBuilderItem: BodyBuilderItemable {
    public init() {}
    public var bodyBuilderItem: BodyBuilderItem { .none }
}

@MainActor
public struct BodyBuilderItems: BodyBuilderItemable {
    package let items: [BodyBuilderItemable]
    package init(items: [BodyBuilderItemable]) { self.items = items }
    public var bodyBuilderItem: BodyBuilderItem { .nested(items) }
}

@MainActor
private struct _BodyBuilderContent: BodyBuilderItemable {
    let bodyBuilderItem: BodyBuilderItem
}

@resultBuilder
public struct BodyBuilder {
    public typealias Result = BodyBuilderItemable
    public typealias SingleView = @MainActor () -> Result

    @MainActor public static func buildBlock() -> Result { EmptyBodyBuilderItem() }
    @MainActor public static func buildBlock(_ values: BodyBuilderItemable...) -> Result {
        buildBlock(values)
    }
    @MainActor public static func buildBlock(_ values: [BodyBuilderItemable]) -> Result {
        BodyBuilderItems(items: values)
    }
    @MainActor public static func buildIf(_ value: BodyBuilderItemable?) -> Result {
        value ?? EmptyBodyBuilderItem()
    }
    @MainActor public static func buildEither(first value: BodyBuilderItemable) -> Result { value }
    @MainActor public static func buildEither(second value: BodyBuilderItemable) -> Result { value }
}
#endif
