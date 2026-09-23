#if os(macOS) || os(iOS) || os(tvOS)
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
#endif

public enum DeclarativeConstraintCXSide: Int {
    case x, xMargin
    case leading, leadingMargin, left, leftMargin
    case trailing, trailingMargin, right, rightMargin

    var layoutAttribute: _LayoutAttribute {
        switch self {
        case .x: return .centerX
        case .xMargin: return .centerXWithinMargins
        case .leading: return .leading
        case .leadingMargin: return .leadingMargin
        case .left: return .left
        case .leftMargin: return .leftMargin
        case .trailing: return .trailing
        case .trailingMargin: return .trailingMargin
        case .right: return .right
        case .rightMargin: return .rightMargin
        }
    }

    #if os(macOS) || os(iOS) || os(tvOS)
    var side: NSLayoutConstraint.Attribute { layoutAttribute.appleAttribute }
    #endif
}

public enum DeclarativeConstraintCYSide: Int {
    case y, yMargin
    case top, topMargin, bottom, bottomMargin

    var layoutAttribute: _LayoutAttribute {
        switch self {
        case .y: return .centerY
        case .yMargin: return .centerYWithinMargins
        case .top: return .top
        case .topMargin: return .topMargin
        case .bottom: return .bottom
        case .bottomMargin: return .bottomMargin
        }
    }

    #if os(macOS) || os(iOS) || os(tvOS)
    var side: NSLayoutConstraint.Attribute { layoutAttribute.appleAttribute }
    #endif
}
