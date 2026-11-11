#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public class Borders {
    public enum Side {
        case top, left, right, bottom
    }
    
    var views: [Side: UView] = [:]
}
#endif
#endif
