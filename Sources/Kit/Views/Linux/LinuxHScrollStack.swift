#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore
import UltraGTK

@available(*, deprecated, renamed: "UHScrollStack")
public typealias HScrollStack = UHScrollStack

/// A first-class Linux/GTK horizontal scroll stack: one inherited native `GtkScrolledWindow`
/// whose single document is one inner ``UHStack``.
///
/// The inner stack is created and installed exactly once, from ``init()`` only, and is never
/// replaced. ``body(block:)`` and ``subviews(block:)`` therefore append into that stack instead
/// of replacing it, and the vertical axis is confined so the product scrolls horizontally alone.
///
/// Scroll position stays observed rather than driven: the horizontal axis publishes into
/// ``scrollPosition(_:)`` while the confined vertical axis never publishes and never reports a
/// non-zero component.
@MainActor
open class UHScrollStack: UScrollView {
    /// The one product document. It is installed once by ``init()`` and is never swapped, so its
    /// identity outlives every content, lifecycle, and spacing mutation.
    let innerStack = UHStack()

    /// Creates a horizontally confined scroll stack with its inner ``UHStack`` already installed as
    /// the native scroll document.
    public override init() {
        super.init()
        setPolicy(horizontal: .automatic, vertical: .never)
        setChild(innerStack)
    }

    /// Creates a scroll stack whose inner ``UHStack`` holds the flattened `BodyBuilder` roots in
    /// source order.
    ///
    /// - Parameter block: The content builder.
    public convenience init(@BodyBuilder block: BodyBuilder.SingleView) {
        self.init()
        innerStack._appendBodyBuilderItem(block())
    }

    /// Creates a scroll stack whose supplied view is the first child of the inner ``UHStack``.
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

    /// Appends the flattened `BodyBuilder` roots to the inner ``UHStack``.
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

    /// Appends the flattened `BodyBuilder` roots to the inner ``UHStack``.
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

    /// Appends `view` as the last child of the inner ``UHStack``.
    ///
    /// On this backend an arranged child is an inner stack child; the `UIStackView` distinction
    /// between arranged and plain subviews does not exist here.
    ///
    /// - Parameter view: The view to append.
    open func addArrangedSubview(_ view: BaseView) {
        innerStack.append(view)
    }

    /// Removes `view` from the inner ``UHStack``.
    ///
    /// - Parameter view: The view to remove.
    open func removeArrangedSubview(_ view: BaseView) {
        innerStack.remove(view)
    }

    /// Sets the inner ``UHStack`` spacing.
    ///
    /// - Parameter value: The spacing in device points.
    /// - Returns: The same scroll stack.
    @discardableResult
    public func spacing(_ value: CGFloat) -> Self {
        innerStack.spacing(value)
        return self
    }

    /// Binds the inner ``UHStack`` spacing to `state`.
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

    /// The effective horizontal scroll position, with the confined vertical component always `0`.
    ///
    /// A requested `y` is discarded rather than remembered; `x` stays subject to GTK clamping.
    public override var contentOffset: CGPoint {
        get { CGPoint(x: super.contentOffset.x, y: 0) }
        set { super.contentOffset = CGPoint(x: newValue.x, y: 0) }
    }

    /// Confines the vertical axis: a native vertical change is returned to its lower bound and
    /// denied publication, while the horizontal axis publishes unchanged.
    internal override func _prepareNativeScrollChange(for axis: _GTKScrollDirection) -> Bool {
        guard axis == .vertical else { return true }
        let adjustment = verticalAdjustment
        if adjustment.value != adjustment.lower {
            adjustment.value = adjustment.lower
        }
        return false
    }
}

#endif
