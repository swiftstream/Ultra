#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore
import UltraGTK

@available(*, deprecated, renamed: "UVScrollStack")
public typealias VScrollStack = UVScrollStack

/// A first-class Linux/GTK vertical scroll stack: one inherited native `GtkScrolledWindow`
/// whose single document is one inner ``UVStack``.
///
/// The inner stack is created and installed exactly once, from ``init()`` only, and is never
/// replaced. ``body(block:)`` and ``subviews(block:)`` therefore append into that stack instead
/// of replacing it, and the horizontal axis is confined so the product scrolls vertically alone.
///
/// Scroll position stays observed rather than driven: the vertical axis publishes into
/// ``scrollPosition(_:)`` while the confined horizontal axis never publishes and never reports a
/// non-zero component.
@MainActor
open class UVScrollStack: UScrollView {
    /// The one product document. It is installed once by ``init()`` and is never swapped, so its
    /// identity outlives every content, lifecycle, and spacing mutation.
    let innerStack = UVStack()

    /// Creates a vertically confined scroll stack with its inner ``UVStack`` already installed as
    /// the native scroll document.
    public override init() {
        super.init()
        setPolicy(horizontal: .never, vertical: .automatic)
        setChild(innerStack)
    }

    /// Creates a scroll stack whose inner ``UVStack`` holds the flattened `BodyBuilder` roots in
    /// source order.
    ///
    /// - Parameter block: The content builder.
    public convenience init(@BodyBuilder block: BodyBuilder.SingleView) {
        self.init()
        innerStack._appendBodyBuilderItem(block())
    }

    /// Creates a scroll stack whose supplied view is the first child of the inner ``UVStack``.
    ///
    /// Deliberately not an `override`: declaring this exact signature is what stops Swift from
    /// inheriting `UScrollView.init(_:)`, which would install `innerView` as the scroll document
    /// and so replace the inner stack.
    ///
    /// - Parameter innerView: The first content view.
    public convenience init(_ innerView: BaseView) {
        self.init()
        addArrangedSubview(innerView)
    }

    /// Appends the flattened `BodyBuilder` roots to the inner ``UVStack``.
    ///
    /// Content never replaces the installed document, and an empty builder leaves it installed with
    /// no children.
    ///
    /// - Parameter block: The content builder.
    /// - Returns: The same scroll stack.
    @discardableResult
    public override func body(@BodyBuilder block: BodyBuilder.SingleView) -> Self {
        innerStack._appendBodyBuilderItem(block())
        return self
    }

    /// Appends the flattened `BodyBuilder` roots to the inner ``UVStack``.
    ///
    /// Equivalent to ``body(block:)``: this Linux surface appends, unlike the base one-document
    /// replacement it overrides.
    ///
    /// - Parameter block: The content builder.
    /// - Returns: The same scroll stack.
    @discardableResult
    public override func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> Self {
        innerStack._appendBodyBuilderItem(block())
        return self
    }

    /// Appends `view` as the last child of the inner ``UVStack``.
    ///
    /// On this backend an arranged child is an inner stack child; the `UIStackView` distinction
    /// between arranged and plain subviews does not exist here.
    ///
    /// - Parameter view: The view to append.
    open func addArrangedSubview(_ view: BaseView) {
        innerStack.append(view)
    }

    /// Removes `view` from the inner ``UVStack``.
    ///
    /// - Parameter view: The view to remove.
    open func removeArrangedSubview(_ view: BaseView) {
        innerStack.remove(view)
    }

    /// Sets the inner ``UVStack`` spacing.
    ///
    /// - Parameter value: The spacing in device points.
    /// - Returns: The same scroll stack.
    @discardableResult
    public func spacing(_ value: CGFloat) -> Self {
        innerStack.spacing(value)
        return self
    }

    /// Binds the inner ``UVStack`` spacing to `state`.
    ///
    /// The forwarding creates no listener of its own; the inner stack owns the one binding, so
    /// repeated calls stay additive on the stack rather than stacking on this wrapper.
    ///
    /// - Parameter state: The spacing source.
    /// - Returns: The same scroll stack.
    @discardableResult
    public func spacing(_ state: State<CGFloat>) -> Self {
        innerStack.spacing(state)
        return self
    }

    /// The effective vertical scroll position, with the confined horizontal component always `0`.
    ///
    /// A requested `x` is discarded rather than remembered; `y` stays subject to GTK clamping.
    public override var contentOffset: CGPoint {
        get { CGPoint(x: 0, y: super.contentOffset.y) }
        set { super.contentOffset = CGPoint(x: 0, y: newValue.y) }
    }

    /// Confines the horizontal axis: a native horizontal change is returned to its lower bound and
    /// denied publication, while the vertical axis publishes unchanged.
    internal override func _prepareNativeScrollChange(for axis: _GTKScrollDirection) -> Bool {
        guard axis == .horizontal else { return true }
        let adjustment = horizontalAdjustment
        if adjustment.value != adjustment.lower {
            adjustment.value = adjustment.lower
        }
        return false
    }
}

#endif
