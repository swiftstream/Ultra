#if (os(macOS) && !ULTRA_TUI_BACKEND) || os(iOS)
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
extension DeclarativeProtocol {
    /// Sets or clears the receiver's accessibility label. `nil` clears the label.
    /// This mutates and returns the same receiver for fluent chaining. The scalar
    /// setter is listener-free and maps to `accessibilityLabel` on iOS and
    /// `setAccessibilityLabel(_:)` on macOS. Repeating the same value is an
    /// idempotent direct value assignment where supported; a later different
    /// value overwrites the current native label.
    /// - Parameter value: The label to set, or `nil` to clear it.
    @discardableResult
    public func accessibilityLabel(_ value: String?) -> Self {
        #if os(macOS)
        declarativeView.setAccessibilityLabel(value)
        #else
        declarativeView.accessibilityLabel = value
        #endif
        return self
    }

    /// Binds the receiver's accessibility label to `state`. Its current
    /// `wrappedValue` is immediately applied through the scalar setter; later
    /// changes propagate one-way from State to the receiver, with no reverse
    /// synchronization. The listener weakly captures the receiver and its token
    /// is held by the receiver's existing State binding holder when available.
    /// When present, that holder's teardown cancels the registration;
    /// conformers without an existing holder do not get holder-scoped teardown.
    /// Registration is additive under ST6/FC7: every call creates a separate
    /// listener; earlier listeners are neither deduplicated nor replaced.
    /// Returns the same receiver. Native lowering follows the scalar setter on
    /// each platform.
    /// - Parameter state: The State supplying the accessibility label.
    @discardableResult
    public func accessibilityLabel(_ state: State<String>) -> Self {
        state.listen { [weak self] value in
            self?.accessibilityLabel(value)
        }
        .holdInStateBindingOwnerIfAvailable(self)
        return accessibilityLabel(state.wrappedValue)
    }

    /// Sets or clears the receiver's portable human-readable accessibility
    /// value. `nil` clears the portable value. This mutates and returns the
    /// same receiver for fluent chaining. The scalar setter is listener-free.
    /// On iOS it maps to `accessibilityValue`. On macOS ordinary views whose
    /// raw accessibility value is not control-owned, such as `NSView` or
    /// `NSButton` receivers, it maps to `setAccessibilityValue(_:)`. On macOS
    /// `NSTextField`-derived receivers, whose raw accessibility value AppKit
    /// owns as the intrinsic textual value of the control, it maps to
    /// `setAccessibilityValueDescription(_:)` instead, so the caller-supplied
    /// value is carried as value metadata while the raw native
    /// `accessibilityValue()` keeps reporting the control's own text.
    /// Repeating the same value is an idempotent direct value assignment on the
    /// selected native attribute where supported; a later different value
    /// overwrites the current portable value on that same attribute.
    /// - Parameter value: The value to set, or `nil` to clear it.
    @discardableResult
    public func accessibilityValue(_ value: String?) -> Self {
        #if os(macOS)
        if let textField = declarativeView as? NSTextField {
            textField.setAccessibilityValueDescription(value)
        } else {
            declarativeView.setAccessibilityValue(value)
        }
        #else
        declarativeView.accessibilityValue = value
        #endif
        return self
    }

    /// Binds the receiver's portable human-readable accessibility value to
    /// `state`. Its current `wrappedValue` is immediately applied through the
    /// scalar setter; later changes propagate one-way from State to the
    /// receiver, with no reverse synchronization. The listener weakly captures
    /// the receiver and its token is held by the receiver's existing State
    /// binding holder when available. When present, that holder's teardown
    /// cancels the registration; conformers without an existing holder do not
    /// get holder-scoped teardown. Registration is additive under ST6/FC7:
    /// every call creates a separate listener; earlier listeners are neither
    /// deduplicated nor replaced. Returns the same receiver. Every value,
    /// immediate and future, lowers through the scalar overload, so this
    /// function never selects a native setter itself. On macOS that means
    /// ordinary non-`NSTextField` views receive `setAccessibilityValue(_:)`,
    /// while `NSTextField`-derived receivers — `UText` and `UTextField` among
    /// them — receive `setAccessibilityValueDescription(_:)` and therefore keep
    /// their intrinsic raw `accessibilityValue()` unchanged as State advances.
    /// - Parameter state: The State supplying the accessibility value.
    @discardableResult
    public func accessibilityValue(_ state: State<String>) -> Self {
        state.listen { [weak self] value in
            self?.accessibilityValue(value)
        }
        .holdInStateBindingOwnerIfAvailable(self)
        return accessibilityValue(state.wrappedValue)
    }

    /// Sets or clears explanatory accessibility metadata. `nil` clears the
    /// metadata. This mutates and returns the same receiver for fluent chaining.
    /// The scalar setter is listener-free and maps to `accessibilityHint` on iOS
    /// and `setAccessibilityHelp(_:)` on macOS. Repeating the same value is an
    /// idempotent direct value assignment where supported; a later different
    /// value overwrites the current native metadata.
    /// - Parameter value: The hint to set, or `nil` to clear it.
    @discardableResult
    public func accessibilityHint(_ value: String?) -> Self {
        #if os(macOS)
        declarativeView.setAccessibilityHelp(value)
        #else
        declarativeView.accessibilityHint = value
        #endif
        return self
    }

    /// Binds explanatory accessibility metadata to `state`. Its current
    /// `wrappedValue` is immediately applied through the scalar setter; later
    /// changes propagate one-way from State to the receiver, with no reverse
    /// synchronization. The listener weakly captures the receiver and its token
    /// is held by the receiver's existing State binding holder when available.
    /// When present, that holder's teardown cancels the registration;
    /// conformers without an existing holder do not get holder-scoped teardown.
    /// Registration is additive under ST6/FC7: every call creates a separate
    /// listener; earlier listeners are neither deduplicated nor replaced.
    /// Returns the same receiver. Native lowering follows the scalar setter on
    /// each platform.
    /// - Parameter state: The State supplying the accessibility hint/help.
    @discardableResult
    public func accessibilityHint(_ state: State<String>) -> Self {
        state.listen { [weak self] value in
            self?.accessibilityHint(value)
        }
        .holdInStateBindingOwnerIfAvailable(self)
        return accessibilityHint(state.wrappedValue)
    }

    /// Controls whether the receiver participates as an accessibility element.
    /// `true` includes the receiver and `false` excludes it. Omitting `value`
    /// defaults to `true`, so `accessibilityElement()` enables receiver
    /// participation. This mutates and returns the same receiver. The scalar
    /// setter is listener-free and maps to `isAccessibilityElement` on iOS and
    /// `setAccessibilityElement(_:)` on macOS. Repeated same-value calls are
    /// idempotent where the native setter is idempotent; a later different call
    /// overwrites the current value. This does not suppress descendants.
    /// - Parameter value: Whether this receiver participates; defaults to `true`.
    @discardableResult
    public func accessibilityElement(_ value: Bool = true) -> Self {
        #if os(macOS)
        declarativeView.setAccessibilityElement(value)
        #else
        declarativeView.isAccessibilityElement = value
        #endif
        return self
    }

    /// Binds receiver accessibility-element participation to `state`. Its
    /// current `wrappedValue` is immediately applied through the scalar setter;
    /// `true` participates and `false` excludes the receiver. Future values use
    /// that same mapping and propagate one-way from State to receiver only, with
    /// no reverse synchronization. The listener weakly captures the receiver;
    /// its token is held in the existing State binding holder when available.
    /// When present, that holder's teardown cancels the registration; conformers
    /// without an existing holder do not get holder-scoped teardown.
    /// Registration is additive under ST6/FC7: every call creates a separate
    /// listener; earlier listeners are neither deduplicated nor replaced. Returns
    /// the same receiver.
    /// Native lowering follows the scalar setter on each platform.
    /// - Parameter state: The State whose `true` value enables participation.
    @discardableResult
    public func accessibilityElement(_ state: State<Bool>) -> Self {
        state.listen { [weak self] value in
            self?.accessibilityElement(value)
        }
        .holdInStateBindingOwnerIfAvailable(self)
        return accessibilityElement(state.wrappedValue)
    }

    /// Excludes or includes only this receiver's accessibility-element
    /// participation; this is the inverse of `accessibilityElement(_:)`.
    /// `true` means receiver participation is `false`; `false` means it is
    /// `true`. Omitting `value` defaults to `true`, so `accessibilityHidden()`
    /// excludes the receiver. This does not visually hide the receiver or
    /// suppress descendants. It does not map to UIKit
    /// `accessibilityElementsHidden` or AppKit `setAccessibilityHidden(_:)`.
    /// iOS lowers to `isAccessibilityElement = !hidden`; macOS lowers to
    /// `setAccessibilityElement(!hidden)`. The same receiver is mutated and
    /// returned. This scalar setter is listener-free. Repeated same-value calls
    /// are idempotent where the native setter is idempotent; a later different
    /// call overwrites the current value.
    /// - Parameter value: Whether receiver participation is excluded; defaults to `true`.
    @discardableResult
    public func accessibilityHidden(_ value: Bool = true) -> Self {
        #if os(macOS)
        declarativeView.setAccessibilityElement(!value)
        #else
        declarativeView.isAccessibilityElement = !value
        #endif
        return self
    }

    /// Binds inverse receiver accessibility participation to `state`. Its
    /// current `wrappedValue` is immediately applied through the scalar setter;
    /// future `true` values map to participation `false` and future `false`
    /// values map to participation `true`. “Hidden” means excluded from this
    /// receiver's participation, not descendant suppression. This does not use
    /// UIKit `accessibilityElementsHidden` or AppKit
    /// `setAccessibilityHidden(_:)`. Updates flow one-way from State to receiver
    /// only; no reverse synchronization is installed. The listener weakly
    /// captures the receiver and its token is held in the existing State binding
    /// holder when available. When present, that holder's teardown cancels the
    /// registration; conformers without an existing holder do not get
    /// holder-scoped teardown. Registration is additive under ST6/FC7: every
    /// call creates a separate listener; earlier listeners are neither
    /// deduplicated nor replaced. Returns the same receiver. Native lowering
    /// follows the scalar setter.
    /// - Parameter state: The State whose `true` value excludes receiver participation.
    @discardableResult
    public func accessibilityHidden(_ state: State<Bool>) -> Self {
        state.listen { [weak self] value in
            self?.accessibilityHidden(value)
        }
        .holdInStateBindingOwnerIfAvailable(self)
        return accessibilityHidden(state.wrappedValue)
    }
}
#endif
