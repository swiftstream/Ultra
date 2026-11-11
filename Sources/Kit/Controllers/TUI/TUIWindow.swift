#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
@MainActor
public final class Window: AppBuilderContent {
    public let root: UView
    public var appBuilderContent: AppBuilderItem { .windows([self]) }

    public init(_ root: UView) { self.root = root }

    public convenience init() { self.init(UView()) }

    public convenience init(@BodyBuilder _ content: BodyBuilder.SingleView) {
        self.init(UView(content))
    }

    @discardableResult
    public func body(@BodyBuilder _ content: BodyBuilder.SingleView) -> Self {
        root.body(content)
        return self
    }
}
#endif
