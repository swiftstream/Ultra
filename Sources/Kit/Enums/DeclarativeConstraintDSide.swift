#if os(macOS) || os(iOS) || os(tvOS)
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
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

    #if os(macOS) || os(iOS) || os(tvOS)
    var side: NSLayoutConstraint.Attribute { layoutAttribute.appleAttribute }
    #endif
}
