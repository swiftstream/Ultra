import Foundation
#if (os(macOS) || os(iOS) || os(tvOS)) && !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif
#endif

public struct ConstraintValueType: ConstraintValue {
    public var constraintValue: ConstraintValueType { self }

    let semanticRelation: _LayoutRelation
    let value, multiplier: CGFloat
    let strength: _LayoutStrength

    init(_ mode: _LayoutRelation = .equal,
         _ value: CGFloat,
         _ multiplier: CGFloat = 1,
         _ strength: Float = 1000) {
        self.semanticRelation = mode
        self.value = value
        self.multiplier = multiplier
        self.strength = _LayoutStrength(strength)
    }
}

#if (os(macOS) || os(iOS) || os(tvOS)) && !ULTRA_TUI_BACKEND
internal extension ConstraintValueType {
    var relation: NSLayoutConstraint.Relation { semanticRelation.appleRelation }
    var priority: UILayoutPriority { strength.applePriority }
}
#endif
