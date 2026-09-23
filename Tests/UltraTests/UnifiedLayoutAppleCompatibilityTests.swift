#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class UnifiedLayoutAppleCompatibilityTests: XCTestCase {
    func testPreConstraintIntentRetainsRequestedPayloadAndCanonicalTokens() {
        let source = BaseView()
        let destination = BaseView()
        let value = State<CGFloat>(wrappedValue: 12)
        let preConstraint = PreConstraint(
            value: value,
            relation: .greaterThanOrEqual,
            multiplier: 1.5,
            priority: UILayoutPriority(725),
            attribute1: .leading,
            attribute2: .trailing,
            toSafe: true,
            fromView: source,
            destinationView: destination,
            intentKind: .relative
        )

        XCTAssertEqual(preConstraint.intent.kind, .relative)
        XCTAssertEqual(preConstraint.intent.sourceAttribute, .leading)
        XCTAssertEqual(preConstraint.intent.relation, .greaterThanOrEqual)
        XCTAssertEqual(preConstraint.intent.destinationAttribute, .trailing)
        XCTAssertEqual(preConstraint.intent.destinationRegion, .safeContent)
        XCTAssertEqual(preConstraint.intent.multiplier, 1.5)
        XCTAssertEqual(preConstraint.intent.strength.rawValue, 725)
        XCTAssertTrue(preConstraint.intent.constant === value)

        guard case .object(let sourceIdentity) = preConstraint.intent.source,
              case .object(let destinationIdentity) = preConstraint.intent.destination else {
            return XCTFail("View targets should be represented by weak object identities")
        }
        XCTAssertTrue(sourceIdentity.token === _AppleLayoutIdentityProvider.token(for: source))
        XCTAssertTrue(destinationIdentity.token === _AppleLayoutIdentityProvider.token(for: destination))
        XCTAssertTrue(sourceIdentity.object === source)
        XCTAssertTrue(destinationIdentity.object === destination)
    }

    func testAppleIdentityProviderReusesTokensWithoutRetainingViews() {
        let view = BaseView()
        let token = _AppleLayoutIdentityProvider.token(for: view)
        XCTAssertTrue(token === _AppleLayoutIdentityProvider.token(for: view))
        XCTAssertFalse(token === _AppleLayoutIdentityProvider.token(for: BaseView()))

        var identity: _LayoutTargetIdentity?
        weak var weakView: BaseView?
        do {
            let temporaryView = BaseView()
            weakView = temporaryView
            identity = _AppleLayoutIdentityProvider.identity(for: temporaryView)
        }

        XCTAssertNil(weakView)
        guard case .object(let weakIdentity) = identity else {
            return XCTFail("View identity should remain represented after target deallocation")
        }
        XCTAssertNil(weakIdentity.object)
        let retainedToken = weakIdentity.token
        XCTAssertEqual(weakIdentity, _LayoutWeakObjectIdentity(object: view, token: retainedToken))
        XCTAssertEqual(Set([weakIdentity, _LayoutWeakObjectIdentity(object: view, token: retainedToken)]).count, 1)
    }

    func testInvertedPreConstraintOwnsDistinctIntent() {
        let source = BaseView()
        let destination = BaseView()
        let original = PreConstraint(
            value: State<CGFloat>(wrappedValue: 4),
            relation: .equal,
            multiplier: 2,
            priority: UILayoutPriority(725),
            attribute1: .leading,
            attribute2: .trailing,
            toSafe: false,
            fromView: source,
            destinationView: destination,
            intentKind: .relative
        )
        let inverted = original.inverted()

        XCTAssertNotNil(inverted)
        XCTAssertFalse(original.intent === inverted?.intent)
        XCTAssertEqual(inverted?.intent.sourceAttribute, .trailing)
        XCTAssertEqual(inverted?.intent.destinationAttribute, .leading)
        XCTAssertEqual(inverted?.intent.multiplier, original.intent.multiplier)
        XCTAssertEqual(inverted?.intent.strength, original.intent.strength)
    }

    func testSafeAreaSuperAnchorKeepsLegacyMultiplierAndPriorityBehavior() {
        let parent = UView()
        let child = UView()
        parent.addSubview(child)
        let value = State<CGFloat>(wrappedValue: 8)

        child.topToSuperview(
            value,
            relation: .greaterThanOrEqual,
            multiplier: 2.5,
            priority: UILayoutPriority(725),
            safeArea: true
        )

        let preConstraint = try! XCTUnwrap(child._properties.appliedPreConstraintsSuper.first)
        let constraint = try! XCTUnwrap(preConstraint.constraint)
        XCTAssertEqual(preConstraint.intent.destinationRegion, .safeContent)
        XCTAssertEqual(preConstraint.intent.multiplier, 2.5)
        XCTAssertEqual(preConstraint.intent.strength.rawValue, 725)
        XCTAssertEqual(constraint.relation, .greaterThanOrEqual)
        XCTAssertEqual(constraint.constant, 8)
        XCTAssertEqual(constraint.multiplier, 1)
        XCTAssertEqual(constraint.priority, .required)
    }

    func testSafeAreaSuperCenterFallbackConsumesMultiplier() {
        let parent = UView()
        let child = UView()
        parent.addSubview(child)

        child.centerXInSuperview(
            State<CGFloat>(wrappedValue: 3),
            multiplier: 2,
            priority: UILayoutPriority(725),
            safeArea: true
        )

        let preConstraint = try! XCTUnwrap(child._properties.appliedPreConstraintsSuper.first)
        let constraint = try! XCTUnwrap(preConstraint.constraint)
        XCTAssertEqual(preConstraint.intent.destinationRegion, .safeContent)
        XCTAssertEqual(constraint.firstAttribute, .centerX)
        XCTAssertTrue(constraint.secondItem === parent)
        XCTAssertEqual(constraint.multiplier, 2)
        XCTAssertEqual(constraint.priority, .required)
    }

    func testRelativeSafeAreaHandledPairAndFallbackPreserveLegacyLowering() {
        let parent = UView()
        let destination = UView()
        let source = UView()
        parent.addSubview(destination)
        parent.addSubview(source)

        source.top(
            to: .bottom,
            of: destination,
            State<CGFloat>(wrappedValue: 9),
            relation: .lessThanOrEqual,
            multiplier: 2.5,
            priority: UILayoutPriority(725),
            safeArea: true
        )
        let handled = try! XCTUnwrap(source._properties.appliedPreConstraintsRelative.first)
        let handledConstraint = try! XCTUnwrap(handled.constraint)
        XCTAssertEqual(handled.intent.destinationRegion, .safeContent)
        XCTAssertEqual(handledConstraint.relation, .lessThanOrEqual)
        XCTAssertEqual(handledConstraint.constant, 9)
        XCTAssertEqual(handledConstraint.multiplier, 1)
        XCTAssertEqual(handledConstraint.priority, .required)

        let fallbackSource = UView()
        parent.addSubview(fallbackSource)
        let fallback = PreConstraint(
            value: State<CGFloat>(wrappedValue: 6),
            relation: .equal,
            multiplier: 3,
            priority: UILayoutPriority(725),
            attribute1: .top,
            attribute2: .centerY,
            toSafe: true,
            fromView: fallbackSource,
            destinationView: destination,
            intentKind: .relative
        )
        fallbackSource.activateRelative(fallback)
        let appliedFallback = try! XCTUnwrap(fallbackSource._properties.appliedPreConstraintsRelative.first)
        let fallbackConstraint = try! XCTUnwrap(appliedFallback.constraint)
        XCTAssertEqual(appliedFallback.intent.destinationRegion, .safeContent)
        XCTAssertEqual(appliedFallback.intent.multiplier, 3)
        XCTAssertEqual(appliedFallback.intent.strength.rawValue, 725)
        XCTAssertEqual(fallbackConstraint.firstAttribute, .top)
        XCTAssertEqual(fallbackConstraint.secondAttribute, .centerY)
        XCTAssertEqual(fallbackConstraint.relation, .equal)
        XCTAssertEqual(fallbackConstraint.constant, 6)
        XCTAssertEqual(fallbackConstraint.multiplier, 3)
        XCTAssertTrue(fallbackConstraint.secondItem === destination)
        XCTAssertEqual(fallbackConstraint.priority, .required)
    }

    func testPendingDeapplyAndRemovalUpdateIntentLifecycle() {
        let child = UView()
        child.width(State<CGFloat>(wrappedValue: 100))
        let pending = try! XCTUnwrap(child._properties.notAppliedPreConstraintsSolo.first)
        XCTAssertEqual(pending.intent.lifecycle, .pendingContext)

        let parent = UView()
        parent.addSubview(child)
        XCTAssertTrue(child._properties.appliedPreConstraintsSolo.contains { $0 === pending })
        XCTAssertFalse(child._properties.notAppliedPreConstraintsSolo.contains { $0 === pending })
        XCTAssertEqual(pending.intent.lifecycle, .materialized)
        XCTAssertEqual(pending.intent.materializationGeneration, 1)

        child.deapplyAllConstraints()
        XCTAssertTrue(child._properties.notAppliedPreConstraintsSolo.contains { $0 === pending })
        XCTAssertFalse(child._properties.appliedPreConstraintsSolo.contains { $0 === pending })
        XCTAssertEqual(pending.intent.lifecycle, .deapplied)
        XCTAssertEqual(pending.intent.materializationGeneration, 2)

        child.activateSolo(pending)
        XCTAssertTrue(child._properties.appliedPreConstraintsSolo.contains { $0 === pending })
        XCTAssertFalse(child._properties.notAppliedPreConstraintsSolo.contains { $0 === pending })
        XCTAssertEqual(pending.intent.lifecycle, .materialized)
        XCTAssertEqual(pending.intent.materializationGeneration, 3)

        child.removeAllConstraints()
        XCTAssertTrue(child._properties.appliedPreConstraintsSolo.isEmpty)
        XCTAssertTrue(child._properties.notAppliedPreConstraintsSolo.isEmpty)
        XCTAssertEqual(pending.intent.lifecycle, .removed)
        XCTAssertEqual(pending.intent.materializationGeneration, 4)
    }
}
#endif
