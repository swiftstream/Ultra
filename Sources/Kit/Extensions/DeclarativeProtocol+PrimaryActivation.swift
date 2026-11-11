#if os(iOS) || (os(macOS) && !ULTRA_TUI_BACKEND)
#if os(iOS)
import UIKit
#else
import AppKit
#endif

@MainActor
private final class _PrimaryActivationDelegateMarker: NSObject, UGestureRecognizerDelegate {
    static let shared = _PrimaryActivationDelegateMarker()
}

extension DeclarativeProtocol where V: UView {
    /// Runs `action` when this view receives one native primary activation.
    ///
    /// Each call adds one native recognizer, and the handler runs only when
    /// that recognizer ends successfully.
    /// - Parameters:
    ///   - enabled: Whether the recognizer starts enabled. Defaults to `true`.
    ///   - action: The handler to run after a successful primary activation.
    @discardableResult
    public func onPrimaryActivation(
        enabled: Bool = true,
        _ action: @escaping () -> Void
    ) -> Self {
        installPrimaryActivation(enabled: enabled) { _ in action() }
    }

    /// Runs `action` with this declarative view after one native primary activation.
    ///
    /// Each call adds one native recognizer, and the handler runs only when
    /// that recognizer ends successfully.
    /// - Parameters:
    ///   - enabled: Whether the recognizer starts enabled. Defaults to `true`.
    ///   - action: The handler to run with this exact declarative object.
    @discardableResult
    public func onPrimaryActivation(
        enabled: Bool = true,
        _ action: @escaping (Self) -> Void
    ) -> Self {
        installPrimaryActivation(enabled: enabled, action: action)
    }

    /// Runs `action` when this view receives one native primary activation.
    ///
    /// Each call adds one native recognizer. The recognizer immediately adopts
    /// the State's current value, forwards later State changes to its enabled
    /// property, and owns the listener for its lifetime. The handler runs only
    /// when the recognizer ends successfully.
    /// - Parameters:
    ///   - enabled: The recognizer's initial and live enabled value.
    ///   - action: The handler to run after a successful primary activation.
    @discardableResult
    public func onPrimaryActivation(
        enabled: Ultra.State<Bool>,
        _ action: @escaping () -> Void
    ) -> Self {
        installPrimaryActivation(enabled: enabled) { _ in action() }
    }

    /// Runs `action` with this declarative view after one native primary activation.
    ///
    /// Each call adds one native recognizer. The recognizer immediately adopts
    /// the State's current value, forwards later State changes to its enabled
    /// property, and owns the listener for its lifetime. The handler runs only
    /// when the recognizer ends successfully.
    /// - Parameters:
    ///   - enabled: The recognizer's initial and live enabled value.
    ///   - action: The handler to run with this exact declarative object.
    @discardableResult
    public func onPrimaryActivation(
        enabled: Ultra.State<Bool>,
        _ action: @escaping (Self) -> Void
    ) -> Self {
        installPrimaryActivation(enabled: enabled, action: action)
    }

    @discardableResult
    private func installPrimaryActivation(
        enabled: Bool,
        action: @escaping (Self) -> Void
    ) -> Self {
        #if os(iOS)
        let recognizer = TapGestureRecognizer(taps: 1, touches: 1)
        #else
        let recognizer = ClickGestureRecognizer(clicks: 1, touches: 1, buttonMask: 0x1)
        #endif
        configureAdditivePrimaryRecognition(on: recognizer)
        recognizer.isEnabled = enabled
        let handler: (UGestureRecognizer.State) -> Void = { [weak self] state in
            guard let self = self, state == .ended else { return }
            action(self)
        }
        #if os(iOS)
        if #available(iOS 13.0, *) {
            recognizer.trackState(handler)
        } else {
            recognizer._tracker.change = handler
        }
        #else
        recognizer.trackState(handler)
        #endif
        declarativeView.addGestureRecognizer(recognizer)
        return self
    }

    @discardableResult
    private func installPrimaryActivation(
        enabled: Ultra.State<Bool>,
        action: @escaping (Self) -> Void
    ) -> Self {
        #if os(iOS)
        let recognizer = TapGestureRecognizer(taps: 1, touches: 1)
        #else
        let recognizer = ClickGestureRecognizer(clicks: 1, touches: 1, buttonMask: 0x1)
        #endif
        configureAdditivePrimaryRecognition(on: recognizer)

        if #available(iOS 13.0, *) {
            recognizer.enabled(enabled)
        } else {
            enabled.listen { [weak recognizer] in
                recognizer?.isEnabled = $0
            }
            .hold(in: recognizer._tracker)
            recognizer.isEnabled = enabled.wrappedValue
        }

        let handler: (UGestureRecognizer.State) -> Void = { [weak self] state in
            guard let self = self, state == .ended else { return }
            action(self)
        }
        #if os(iOS)
        if #available(iOS 13.0, *) {
            recognizer.trackState(handler)
        } else {
            recognizer._tracker.change = handler
        }
        #else
        recognizer.trackState(handler)
        #endif
        declarativeView.addGestureRecognizer(recognizer)
        return self
    }

    @MainActor
    private func configureAdditivePrimaryRecognition<Recognizer: UGestureRecognizer & _GestureDelegatorable>(
        on recognizer: Recognizer
    ) {
        let marker = _PrimaryActivationDelegateMarker.shared
        (recognizer as GestureDelegatorable).delegate(marker)
        recognizer.shouldRecognizeSimultaneouslyWithOtherGestureRecognizer { current, other in
            guard let otherPrimary = other as? _GestureDelegatorable,
                  otherPrimary._delegator._outerDelegate === marker
            else {
                return current._delegator._outerDelegate?.gestureRecognizer?(
                    current,
                    shouldRecognizeSimultaneouslyWith: other
                ) ?? false
            }

            return true
        }
    }
}
#endif
