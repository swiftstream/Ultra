#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import UltraTUIRuntime

@MainActor
public final class UButton: UView {
    public let label: String
    public private(set) var isEnabled: Bool
    private var noArgumentAction: (() -> Void)?
    private var buttonAction: ((UButton) -> Void)?

    public init(_ label: String, isEnabled: Bool = true) {
        self.label = label
        self.isEnabled = isEnabled
        super.init()
    }

    @discardableResult
    public func enabled(_ value: Bool) -> Self {
        guard isEnabled != value else { return self }
        isEnabled = value
        retainedRuntime?.buttonAvailabilityDidChange(self)
        return self
    }

    @discardableResult
    public func onAction(_ action: @escaping () -> Void) -> Self {
        noArgumentAction = action
        buttonAction = nil
        return self
    }

    @discardableResult
    public func onAction(_ action: @escaping (UButton) -> Void) -> Self {
        buttonAction = action
        noArgumentAction = nil
        return self
    }

    package override var retainedText: String? { label }
    package override var retainedFocusable: Bool { true }
    package override var retainedEnabled: Bool { isEnabled }
    package override func retainedActivate() {
        guard isEnabled, !isDisposed else { return }
        buttonAction?(self)
        noArgumentAction?()
    }

    public override func dispose() {
        noArgumentAction = nil
        buttonAction = nil
        super.dispose()
    }
}
#endif
