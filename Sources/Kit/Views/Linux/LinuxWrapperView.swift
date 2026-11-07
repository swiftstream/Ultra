#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraGTK

@available(*, deprecated, renamed: "UWrapperView")
public typealias WrapperView = UWrapperView

/// A Linux/GTK wrapper view with the same product surface as the Apple `UWrapperView`.
///
/// One `UWrapperView` is one `UView` and one native constraint-layout widget. The
/// caller-supplied `innerView` is appended exactly once with preserved Swift and native
/// identity, and the wrapper owns exactly four parent-owned `GTKConstraintHandle` edge
/// constraints installed with true native `REQUIRED` strength. Padding mutations update
/// the constants of those same four handles and never remove or reinstall them.
@MainActor
open class UWrapperView<V>: UView where V: BaseView {
    public override var declarativeView: UWrapperView { self }

    public let innerView: V

    var topConstraint: GTKConstraintHandle!
    var leadingConstraint: GTKConstraintHandle!
    var trailingConstraint: GTKConstraintHandle!
    var bottomConstraint: GTKConstraintHandle!

    public init(_ innerView: V) {
        self.innerView = innerView
        super.init()
        body { innerView }
        do {
            self.topConstraint = try GTKConstraint.install(
                in: self,
                target: innerView,
                targetAttribute: .top,
                relation: .equal,
                source: self,
                sourceAttribute: .top,
                multiplier: 1,
                constant: 0,
                nativeStrength: .required
            )
            self.leadingConstraint = try GTKConstraint.install(
                in: self,
                target: innerView,
                targetAttribute: .leading,
                relation: .equal,
                source: self,
                sourceAttribute: .leading,
                multiplier: 1,
                constant: 0,
                nativeStrength: .required
            )
            self.trailingConstraint = try GTKConstraint.install(
                in: self,
                target: innerView,
                targetAttribute: .trailing,
                relation: .equal,
                source: self,
                sourceAttribute: .trailing,
                multiplier: 1,
                constant: 0,
                nativeStrength: .required
            )
            self.bottomConstraint = try GTKConstraint.install(
                in: self,
                target: innerView,
                targetAttribute: .bottom,
                relation: .equal,
                source: self,
                sourceAttribute: .bottom,
                multiplier: 1,
                constant: 0,
                nativeStrength: .required
            )
        } catch {
            preconditionFailure("UWrapperView failed to install its four REQUIRED product edge constraints: \(error)")
        }
    }

    public convenience init(_ innerView: () -> V) {
        self.init(innerView())
    }

    @discardableResult
    public func padding(top: CGFloat? = nil, left: CGFloat? = nil, right: CGFloat? = nil, bottom: CGFloat? = nil) -> Self {
        guard top != nil || left != nil || right != nil || bottom != nil else {
            return padding(10)
        }
        if let top {
            _update(topConstraint, constant: top)
        }
        if let left {
            _update(leadingConstraint, constant: left)
        }
        if let right {
            _update(trailingConstraint, constant: -right)
        }
        if let bottom {
            _update(bottomConstraint, constant: -bottom)
        }
        return self
    }

    @discardableResult
    public func padding(x: CGFloat, y: CGFloat) -> Self {
        padding(x: x)
        padding(y: y)
        return self
    }

    @discardableResult
    public func padding(x: CGFloat) -> Self {
        _update(leadingConstraint, constant: x)
        _update(trailingConstraint, constant: -x)
        return self
    }

    @discardableResult
    public func padding(y: CGFloat) -> Self {
        _update(topConstraint, constant: y)
        _update(bottomConstraint, constant: -y)
        return self
    }

    @discardableResult
    public func padding(_ value: CGFloat) -> Self {
        _update(topConstraint, constant: value)
        _update(leadingConstraint, constant: value)
        _update(trailingConstraint, constant: -value)
        _update(bottomConstraint, constant: -value)
        return self
    }

    private func _update(_ handle: GTKConstraintHandle, constant: CGFloat) {
        do {
            try handle.update(constant: Double(constant))
        } catch {
            preconditionFailure("UWrapperView failed to update a REQUIRED product edge constraint constant: \(error)")
        }
    }
}

#endif
