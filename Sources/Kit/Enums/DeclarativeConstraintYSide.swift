#if os(macOS) || os(iOS) || os(tvOS)
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
#endif

public enum DeclarativeConstraintYSide: Int {
    case top, topMargin, bottom, bottomMargin

    var layoutAttribute: _LayoutAttribute {
        switch self {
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
