#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

internal extension _LayoutRelation {
    var appleRelation: NSLayoutConstraint.Relation {
        switch self {
        case .equal: return .equal
        case .lessThanOrEqual: return .lessThanOrEqual
        case .greaterThanOrEqual: return .greaterThanOrEqual
        }
    }

    init(appleRelation: NSLayoutConstraint.Relation) {
        switch appleRelation {
        case .equal: self = .equal
        case .lessThanOrEqual: self = .lessThanOrEqual
        case .greaterThanOrEqual: self = .greaterThanOrEqual
        @unknown default: preconditionFailure("Unsupported NSLayoutConstraint.Relation: \(appleRelation)")
        }
    }
}

internal extension _LayoutAttribute {
    var appleAttribute: NSLayoutConstraint.Attribute {
        switch self {
        case .top: return .top
        case .topMargin:
            #if os(macOS)
            return .top
            #else
            return .topMargin
            #endif
        case .bottom: return .bottom
        case .bottomMargin:
            #if os(macOS)
            return .bottom
            #else
            return .bottomMargin
            #endif
        case .leading: return .leading
        case .leadingMargin:
            #if os(macOS)
            return .leading
            #else
            return .leadingMargin
            #endif
        case .left: return .left
        case .leftMargin:
            #if os(macOS)
            return .left
            #else
            return .leftMargin
            #endif
        case .trailing: return .trailing
        case .trailingMargin:
            #if os(macOS)
            return .trailing
            #else
            return .trailingMargin
            #endif
        case .right: return .right
        case .rightMargin:
            #if os(macOS)
            return .right
            #else
            return .rightMargin
            #endif
        case .centerX: return .centerX
        case .centerXWithinMargins:
            #if os(macOS)
            return .centerX
            #else
            return .centerXWithinMargins
            #endif
        case .centerY: return .centerY
        case .centerYWithinMargins:
            #if os(macOS)
            return .centerY
            #else
            return .centerYWithinMargins
            #endif
        case .firstBaseline: return .firstBaseline
        case .lastBaseline: return .lastBaseline
        case .width: return .width
        case .height: return .height
        case .notAnAttribute: return .notAnAttribute
        }
    }

    init(appleAttribute: NSLayoutConstraint.Attribute) {
        switch appleAttribute {
        case .top: self = .top
        case .bottom: self = .bottom
        case .leading: self = .leading
        case .left: self = .left
        case .trailing: self = .trailing
        case .right: self = .right
        case .centerX: self = .centerX
        case .centerY: self = .centerY
        case .firstBaseline: self = .firstBaseline
        case .lastBaseline: self = .lastBaseline
        case .width: self = .width
        case .height: self = .height
        case .notAnAttribute: self = .notAnAttribute
#if !os(macOS)
        case .topMargin: self = .topMargin
        case .bottomMargin: self = .bottomMargin
        case .leadingMargin: self = .leadingMargin
        case .leftMargin: self = .leftMargin
        case .trailingMargin: self = .trailingMargin
        case .rightMargin: self = .rightMargin
        case .centerXWithinMargins: self = .centerXWithinMargins
        case .centerYWithinMargins: self = .centerYWithinMargins
#endif
        @unknown default: preconditionFailure("Unsupported NSLayoutConstraint.Attribute: \(appleAttribute)")
        }
    }
}

internal extension _LayoutStrength {
    var applePriority: UILayoutPriority { UILayoutPriority(rawValue: rawValue) }
}

@MainActor
internal enum _AppleLayoutIdentityProvider {
    private static let tokens = NSMapTable<BaseView, _LayoutObjectIdentityToken>(
        keyOptions: [.weakMemory, .objectPointerPersonality],
        valueOptions: [.strongMemory]
    )

    static func token(for view: BaseView) -> _LayoutObjectIdentityToken {
        if let token = tokens.object(forKey: view) {
            return token
        }

        let token = _LayoutObjectIdentityToken()
        tokens.setObject(token, forKey: view)
        return token
    }

    static func identity(for view: BaseView) -> _LayoutTargetIdentity {
        .object(_LayoutWeakObjectIdentity(object: view, token: token(for: view)))
    }

    static func identity(for viewable: PreConstraintViewable?) -> _LayoutTargetIdentity {
        guard let viewable, let target = viewable.preConstraintView else { return .noTarget }
        switch target {
        case .view(let view):
            return identity(for: view)
        case .tag(let tag):
            return .tag(tag)
        }
    }
}
#endif
#endif
