#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class UnifiedLayoutSourceCompatibilityTests: XCTestCase {
    func testRepresentativeConstraintExpressionsRemainSourceCompatible() {
        let a = UView()
        let b = UView()
        let state = State<CGFloat>(wrappedValue: 24)
        let nativePriority: ConstraintValue = 100 ! UILayoutPriority(725)

        _ = UView().width(100)
        _ = UView().width(>=100)
        _ = UView().width(<=400)
        _ = UView().width(100 ! 999)
        _ = a.left(to: b, 350 ~ 1.5)
        _ = a.centerInSuperview()
        _ = a.edgesToSuperview(16)

        _ = a.width(state)
        _ = a.height(state)
        _ = a.size(state)
        _ = a.size(120)
        _ = a.size(state, State<CGFloat>(wrappedValue: 48))
        _ = a.size(120, 48)
        _ = a.width(nativePriority)
        _ = a.center(to: b, state)
        _ = a.width(to: b, state, multiplier: 1.25)
        _ = a.height(to: b, State<CGFloat>(wrappedValue: 36), multiplier: 1.5)
        _ = a.width(to: DeclarativeConstraintDSide.width, of: b, 12)
        _ = a.centerX(to: DeclarativeConstraintCXSide.x, of: b, 8)
    }
}
#endif
