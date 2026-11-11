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

enum DeclarativeConstraintAnySide {
    case cx(DeclarativeConstraintCXSide)
    case cy(DeclarativeConstraintCYSide)
    case d(DeclarativeConstraintDSide)
    case x(DeclarativeConstraintXSide)
    case y(DeclarativeConstraintYSide)

    var layoutAttribute: _LayoutAttribute {
        switch self {
        case .cx(let side): return side.layoutAttribute
        case .cy(let side): return side.layoutAttribute
        case .d(let side): return side.layoutAttribute
        case .x(let side): return side.layoutAttribute
        case .y(let side): return side.layoutAttribute
        }
    }
}

#if (os(macOS) || os(iOS) || os(tvOS)) && !ULTRA_TUI_BACKEND
internal extension DeclarativeConstraintAnySide {
    var attribute: NSLayoutConstraint.Attribute { layoutAttribute.appleAttribute }
}
#endif
