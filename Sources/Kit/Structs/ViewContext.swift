#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
// Global context for any view

#if os(macOS)
import AppKit
#else
import UIKit
#endif

public struct ViewContext {
    
}
#endif
#endif
