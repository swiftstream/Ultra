#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension DeclarativeProtocol {
    /// Moves first-responder focus to the view tagged one greater than this view's tag, or releases focus when no next view accepts it. Uses `NSWindow` for AppKit transitions and UIKit's responder methods on iOS/tvOS. A macOS view without a window is left unchanged; no synthetic focus state is updated.
    public func focusToNextResponderOrResign() {
        if let nextResponder = declarativeView.viewWithTagInSuperview(tag + 1) {
            #if os(macOS)
            guard let window = declarativeView.window else { return }
            guard window.makeFirstResponder(nextResponder) else {
                window.makeFirstResponder(nil)
                return
            }
            #else
            guard nextResponder.becomeFirstResponder() else {
                declarativeView.resignFirstResponder()
                return
            }
            #endif
        } else {
            #if os(macOS)
            declarativeView.window?.makeFirstResponder(nil)
            #else
            declarativeView.resignFirstResponder()
            #endif
        }
    }
}
#endif
#endif
