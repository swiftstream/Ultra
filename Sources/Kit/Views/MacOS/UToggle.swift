#if os(macOS)
#if !ULTRA_TUI_BACKEND
import AppKit
import UltraCore

open class UToggle: UButton {
    private var binding: State<Bool>?
    private var changeHandler: ((Bool) -> Void)?

    /// Creates a native AppKit switch backed by `state`. The current value is applied immediately, and later State changes update the switch one-way without invoking `onChange(_:)`. The listener is held by the control and released with it.
    public init(_ state: State<Bool>) {
        binding = state
        super.init("")
        type(.switch)
        allowsMixedState = false
        setOn(state.wrappedValue)

        state.listen { [weak self] value in
            self?.setOn(value)
        }
        .hold(in: stateBindingHolder)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Replaces the callback for native switch actions. The inherited UButton action callbacks run first; then State is written before this callback runs. Repeated calls replace the callback without adding listeners.
    @discardableResult
    public func onChange(_ handler: @escaping (Bool) -> Void) -> Self {
        changeHandler = handler
        return self
    }

    @objc
    override func pushHandler() {
        super.pushHandler()
        let value = state == .on
        binding?.wrappedValue = value
        changeHandler?(value)
    }

    private func setOn(_ value: Bool) {
        state = value ? .on : .off
    }
}
#endif
#endif
