#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if !os(macOS)
import UIKit
import UltraCore

open class USecureTextField: UTextField {
    /// Creates a native secure text field. Secure entry is enabled before initialization returns.
    public init() {
        super.init(frame: .zero)
        isSecureTextEntry = true
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
#endif
#endif
#endif
