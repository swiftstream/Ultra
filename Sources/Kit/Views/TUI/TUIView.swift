#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import UltraTUIRuntime

@MainActor
open class UView: DeclarativeProtocol, BodyBuilderItemable {
    public let statesValues = StatesHolderValuesBox()
    public var declarativeView: UView { self }
    public var bodyBuilderItem: BodyBuilderItem { .single(self) }

    public private(set) var children: [UView] = []
    public private(set) weak var parent: UView?
    public private(set) var isDisposed = false

    package let tuiIdentity = TUIIdentity()
    package weak var retainedRuntime: TUIRuntime?
    package var tuiFrame = TUIFrame(x: 0, y: 0, width: 0, height: 0)
    package var retainedText: String? { nil }
    package var retainedIntrinsicHeight: Int { 1 }
    package var retainedFocusable: Bool { false }
    package var retainedEnabled: Bool { true }

    public init() {}

    public convenience init(@BodyBuilder _ content: BodyBuilder.SingleView) {
        self.init()
        for child in content().bodyBuilderItem._flatten() {
            _ = addChild(child)
        }
    }

    open var body: BodyBuilderItemable { EmptyBodyBuilderItem() }

    @discardableResult
    public func addChild(_ child: UView) -> Self {
        guard !isDisposed, !child.isDisposed, child !== self, child.parent == nil,
              child.retainedRuntime == nil || child.retainedRuntime === retainedRuntime else { return self }
        var ancestor: UView? = self
        while let current = ancestor {
            guard current !== child else { return self }
            ancestor = current.parent
        }
        children.append(child)
        child.parent = self
        child.tuiSetRuntime(retainedRuntime)
        retainedRuntime?.viewTreeDidChange()
        return self
    }

    public func body(@BodyBuilder _ content: BodyBuilder.SingleView) -> Self {
        for child in content().bodyBuilderItem._flatten() { _ = addChild(child) }
        return self
    }

    open func dispose() {
        guard !isDisposed else { return }
        isDisposed = true
        retainedRuntime?.viewWillDispose(self)
        invalidateStates()
        let ownedChildren = children
        ownedChildren.forEach { $0.dispose() }
        children.removeAll()
        parent?.children.removeAll { $0 === self }
        parent = nil
        retainedRuntime = nil
    }

    package func layout(in frame: TUIFrame) {
        tuiFrame = frame
        children.forEach { $0.layout(in: frame) }
    }
    package func retainedActivate() {}

    deinit { invalidateStates() }
}
#endif

#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
extension UView: @preconcurrency StatesHolder {}
#endif
