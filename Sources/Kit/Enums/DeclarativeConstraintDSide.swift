#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
#endif
#endif

public enum DeclarativeConstraintDSide: Int {
    case width, height

    var layoutAttribute: _LayoutAttribute {
        switch self {
        case .width: return .width
        case .height: return .height
        }
    }

    #if (os(macOS) || os(iOS) || os(tvOS)) && !ULTRA_TUI_BACKEND
    var side: NSLayoutConstraint.Attribute { layoutAttribute.appleAttribute }
    #endif
}
