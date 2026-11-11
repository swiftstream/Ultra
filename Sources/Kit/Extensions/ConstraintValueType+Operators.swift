import Foundation
#if (os(macOS) || os(iOS) || os(tvOS)) && !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif
#endif

prefix operator >=
public prefix func >=(rhs: CGFloat) -> ConstraintValueType {
    .init(.greaterThanOrEqual, rhs)
}

prefix operator >=-
public prefix func >=-(rhs: CGFloat) -> ConstraintValueType {
    .init(.greaterThanOrEqual, -1 * rhs)
}

prefix operator <=
public prefix func <=(rhs: CGFloat) -> ConstraintValueType {
    .init(.lessThanOrEqual, rhs)
}

prefix operator <=-
public prefix func <=-(rhs: CGFloat) -> ConstraintValueType {
    .init(.lessThanOrEqual, -1 * rhs)
}

/// Operator for constraint + multiplier.
/// Example: `view.left(to: other, 350 ~ 1.5)` means 350 points with a 1.5 multiplier.
infix operator ~ : AdditionPrecedence
public func ~(lhs: ConstraintValue, rhs: CGFloat) -> ConstraintValue {
    ConstraintValueType(lhs.constraintValue.semanticRelation,
                        lhs.constraintValue.value,
                        rhs,
                        lhs.constraintValue.strength.rawValue)
}

/// Operator for constraint + layout priority/strength.
/// Example: `view.left(to: other, 350 ! 999)` means 350 points with priority 999.
infix operator ! : AdditionPrecedence
public func !(lhs: ConstraintValue, rhs: Float) -> ConstraintValue {
    ConstraintValueType(lhs.constraintValue.semanticRelation,
                        lhs.constraintValue.value,
                        lhs.constraintValue.multiplier,
                        rhs)
}

#if (os(macOS) || os(iOS) || os(tvOS)) && !ULTRA_TUI_BACKEND
public func !(lhs: ConstraintValue, rhs: UILayoutPriority) -> ConstraintValue {
    ConstraintValueType(lhs.constraintValue.semanticRelation,
                        lhs.constraintValue.value,
                        lhs.constraintValue.multiplier,
                        rhs.rawValue)
}
#endif
