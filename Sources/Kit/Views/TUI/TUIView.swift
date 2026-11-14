#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import Foundation
import UltraTUIRuntime

@MainActor
open class UView: DeclarativeProtocol, BodyBuilderItemable {
    public let statesValues = StatesHolderValuesBox()
    public var declarativeView: UView { self }
    public var bodyBuilderItem: BodyBuilderItem { .single(self) }

    public private(set) var children: [UView] = []
    public private(set) weak var parent: UView?
    public private(set) var isDisposed = false
    public var tag: Int = 0 {
        didSet {
            guard oldValue != tag, !isDisposed else { return }
            _layoutNotifyHierarchyChanged()
        }
    }

    package let tuiIdentity = TUIIdentity()
    package weak var retainedRuntime: TUIRuntime?
    package var tuiFrame = TUIFrame(x: 0, y: 0, width: 0, height: 0)
    package var retainedText: String? { nil }
    package var retainedIntrinsicHeight: Int { 1 }
    package var retainedFocusable: Bool { false }
    package var retainedEnabled: Bool { true }
    internal let _layoutIdentityToken = _LayoutObjectIdentityToken()
    internal lazy var _layoutConstraintStore = _LayoutConstraintStore(host: self)
    package var _layoutMaterializedCommands: [UUID: TUILayoutConstraintCommand] = [:]
    package var _layoutStateListeners: [UUID: StateListener] = [:]
    internal var _layoutLastMaterializationDiagnostic: TUILayoutMaterializationDiagnostic?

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
        _layoutNotifyHierarchyChanged()
        return self
    }

    @discardableResult
    public func tag(_ value: Int) -> Self {
        tag = value
        return self
    }

    public func body(@BodyBuilder _ content: BodyBuilder.SingleView) -> Self {
        for child in content().bodyBuilderItem._flatten() { _ = addChild(child) }
        return self
    }

    open func dispose() {
        guard !isDisposed else { return }
        _layoutReconcileDependentsBeforeRemoval()
        _layoutConstraintStore.removeAll()
        isDisposed = true
        retainedRuntime?.viewWillDispose(self)
        invalidateStates()
        let ownedChildren = children
        ownedChildren.forEach { $0.dispose() }
        children.removeAll()
        let oldParent = parent
        oldParent?.children.removeAll { $0 === self }
        parent = nil
        retainedRuntime = nil
        oldParent?._layoutNotifyHierarchyChanged()
    }

    package func retainedActivate() {}

    deinit { invalidateStates() }
}
#endif

#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
extension UView: @preconcurrency StatesHolder {}
#endif
