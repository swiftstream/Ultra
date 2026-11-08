import Foundation
import XCTest
@testable import Ultra

private final class LayoutIdentityTestObject {}

final class LayoutConstraintSemanticTests: XCTestCase {
    func testNeutralRelationsAndRequestedRegionsRemainDistinct() {
        XCTAssertEqual(_LayoutRelation.equal, .equal)
        XCTAssertEqual(_LayoutRelation.lessThanOrEqual, .lessThanOrEqual)
        XCTAssertEqual(_LayoutRelation.greaterThanOrEqual, .greaterThanOrEqual)
        XCTAssertNotEqual(_LayoutRegion.bounds, .safeContent)
    }

    func testNeutralAttributesKeepDirectionalPhysicalMarginAndBaselineDistinctions() {
        let attributes: [_LayoutAttribute] = [
            .top, .topMargin, .bottom, .bottomMargin,
            .leading, .leadingMargin, .left, .leftMargin,
            .trailing, .trailingMargin, .right, .rightMargin,
            .centerX, .centerXWithinMargins, .centerY, .centerYWithinMargins,
            .firstBaseline, .lastBaseline,
            .width, .height, .notAnAttribute
        ]
        XCTAssertEqual(attributes.count, 21)
        for leftIndex in attributes.indices {
            for rightIndex in attributes.indices where leftIndex < rightIndex {
                XCTAssertNotEqual(attributes[leftIndex], attributes[rightIndex])
            }
        }
    }

    func testConstraintValueKeepsValueMultiplierAndNonDefaultStrength() {
        let expression = ConstraintValueType(.equal, 350, 1.5, 650)

        XCTAssertEqual(expression.semanticRelation, .equal)
        XCTAssertEqual(expression.value, 350)
        XCTAssertEqual(expression.multiplier, 1.5)
        XCTAssertEqual(expression.strength.rawValue, 650)
    }

    func testNumericConstraintValuesArePortable() {
        XCTAssertEqual(Int(12).constraintValue.value, 12)
        XCTAssertEqual(Double(12.5).constraintValue.value, 12.5)
        XCTAssertEqual(CGFloat(13.5).constraintValue.value, 13.5)
    }

    func testPortableConstraintOperatorsCompose() {
        let greater: ConstraintValueType = >=CGFloat(20)
        XCTAssertEqual(greater.semanticRelation, .greaterThanOrEqual)
        XCTAssertEqual(greater.value, 20)

        let negativeGreater: ConstraintValueType = >=-CGFloat(20)
        XCTAssertEqual(negativeGreater.semanticRelation, .greaterThanOrEqual)
        XCTAssertEqual(negativeGreater.value, -20)

        let less: ConstraintValueType = <=CGFloat(40)
        XCTAssertEqual(less.semanticRelation, .lessThanOrEqual)
        XCTAssertEqual(less.value, 40)

        let negativeLess: ConstraintValueType = <=-CGFloat(40)
        XCTAssertEqual(negativeLess.semanticRelation, .lessThanOrEqual)
        XCTAssertEqual(negativeLess.value, -40)

        let scaled = 350 ~ 1.5
        XCTAssertEqual(scaled.constraintValue.value, 350)
        XCTAssertEqual(scaled.constraintValue.multiplier, 1.5)

        let strengthened = scaled ! Float(725)
        XCTAssertEqual(strengthened.constraintValue.multiplier, 1.5)
        XCTAssertEqual(strengthened.constraintValue.strength.rawValue, 725)
    }

    func testSideEnumRawValuesAndNeutralMappingsRemainStable() {
        let cxCases: [DeclarativeConstraintCXSide] = [
            .x, .xMargin,
            .leading, .leadingMargin, .left, .leftMargin,
            .trailing, .trailingMargin, .right, .rightMargin
        ]
        XCTAssertEqual(cxCases.map(\.rawValue), Array(0..<10))

        let cyCases: [DeclarativeConstraintCYSide] = [
            .y, .yMargin,
            .top, .topMargin, .bottom, .bottomMargin
        ]
        XCTAssertEqual(cyCases.map(\.rawValue), Array(0..<6))

        let dCases: [DeclarativeConstraintDSide] = [
            .width, .height
        ]
        XCTAssertEqual(dCases.map(\.rawValue), Array(0..<2))

        let xCases: [DeclarativeConstraintXSide] = [
            .leading, .leadingMargin, .left, .leftMargin,
            .trailing, .trailingMargin, .right, .rightMargin,
            .centerX, .centerXMargin
        ]
        XCTAssertEqual(xCases.map(\.rawValue), Array(0..<10))

        let yCases: [DeclarativeConstraintYSide] = [
            .top, .topMargin, .bottom, .bottomMargin
        ]
        XCTAssertEqual(yCases.map(\.rawValue), Array(0..<4))

        XCTAssertEqual(DeclarativeConstraintCXSide.x.layoutAttribute, .centerX)
        XCTAssertEqual(DeclarativeConstraintCXSide.xMargin.layoutAttribute, .centerXWithinMargins)
        XCTAssertEqual(DeclarativeConstraintCXSide.leading.layoutAttribute, .leading)
        XCTAssertEqual(DeclarativeConstraintCXSide.leadingMargin.layoutAttribute, .leadingMargin)
        XCTAssertEqual(DeclarativeConstraintCXSide.left.layoutAttribute, .left)
        XCTAssertEqual(DeclarativeConstraintCXSide.leftMargin.layoutAttribute, .leftMargin)
        XCTAssertEqual(DeclarativeConstraintCXSide.trailing.layoutAttribute, .trailing)
        XCTAssertEqual(DeclarativeConstraintCXSide.trailingMargin.layoutAttribute, .trailingMargin)
        XCTAssertEqual(DeclarativeConstraintCXSide.right.layoutAttribute, .right)
        XCTAssertEqual(DeclarativeConstraintCXSide.rightMargin.layoutAttribute, .rightMargin)

        XCTAssertEqual(DeclarativeConstraintCYSide.y.layoutAttribute, .centerY)
        XCTAssertEqual(DeclarativeConstraintCYSide.yMargin.layoutAttribute, .centerYWithinMargins)
        XCTAssertEqual(DeclarativeConstraintCYSide.top.layoutAttribute, .top)
        XCTAssertEqual(DeclarativeConstraintCYSide.topMargin.layoutAttribute, .topMargin)
        XCTAssertEqual(DeclarativeConstraintCYSide.bottom.layoutAttribute, .bottom)
        XCTAssertEqual(DeclarativeConstraintCYSide.bottomMargin.layoutAttribute, .bottomMargin)
        XCTAssertEqual(DeclarativeConstraintDSide.width.layoutAttribute, .width)
        XCTAssertEqual(DeclarativeConstraintDSide.height.layoutAttribute, .height)
        XCTAssertEqual(DeclarativeConstraintXSide.centerXMargin.layoutAttribute, .centerXWithinMargins)
        XCTAssertEqual(DeclarativeConstraintYSide.bottomMargin.layoutAttribute, .bottomMargin)
    }

    func testWeakObjectIdentityIsWeakAndUsesInjectedToken() {
        let token = _LayoutObjectIdentityToken()
        var identity: _LayoutWeakObjectIdentity?
        weak var weakTarget: LayoutIdentityTestObject?

        do {
            let target = LayoutIdentityTestObject()
            weakTarget = target
            identity = _LayoutWeakObjectIdentity(object: target, token: token)
            XCTAssertTrue(identity?.object === target)
            XCTAssertTrue(identity?.token === token)
        }

        XCTAssertNil(weakTarget)
        XCTAssertNil(identity?.object)
        XCTAssertTrue(identity?.token === token)
    }

    func testWeakObjectIdentityEqualityAndHashRemainStableAfterDeallocation() {
        let token = _LayoutObjectIdentityToken()
        var first: _LayoutWeakObjectIdentity!
        var second: _LayoutWeakObjectIdentity!
        weak var firstTarget: LayoutIdentityTestObject?

        do {
            let target = LayoutIdentityTestObject()
            firstTarget = target
            first = _LayoutWeakObjectIdentity(object: target, token: token)
            second = _LayoutWeakObjectIdentity(object: LayoutIdentityTestObject(), token: token)
        }

        XCTAssertNil(firstTarget)
        XCTAssertNil(first.object)
        XCTAssertNil(second.object)
        XCTAssertEqual(first, second)
        XCTAssertEqual(Set([first, second]).count, 1)
        let identitiesByToken = [first: "survived"]
        XCTAssertEqual(identitiesByToken[second], "survived")
    }

    func testDifferentInjectedTokensRemainUnequalAfterTargetDeallocation() {
        let firstToken = _LayoutObjectIdentityToken()
        let secondToken = _LayoutObjectIdentityToken()
        var first: _LayoutWeakObjectIdentity!
        var second: _LayoutWeakObjectIdentity!

        do {
            first = _LayoutWeakObjectIdentity(object: LayoutIdentityTestObject(), token: firstToken)
            second = _LayoutWeakObjectIdentity(object: LayoutIdentityTestObject(), token: secondToken)
        }

        XCTAssertNil(first.object)
        XCTAssertNil(second.object)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set([first, second]).count, 2)
    }

    func testTagAndContextTargetIdentitiesRemainDistinct() {
        XCTAssertEqual(_LayoutTargetIdentity.tag(12), .tag(12))
        XCTAssertNotEqual(_LayoutTargetIdentity.tag(12), .tag(13))
        XCTAssertNotEqual(_LayoutTargetIdentity.tag(12), .parent)
        XCTAssertNotEqual(_LayoutTargetIdentity.parent, .selfTarget)
        XCTAssertNotEqual(_LayoutTargetIdentity.selfTarget, .noTarget)
        XCTAssertNotEqual(_LayoutTargetIdentity.parent, .noTarget)
    }

    func testIntentPreservesSemanticPayloadAndRetainsAuthoritativeState() {
        let source = _LayoutTargetIdentity.tag(1)
        let destination = _LayoutTargetIdentity.tag(2)
        let value = State<CGFloat>(wrappedValue: 17)
        let intentID = UUID()
        let intent = _LayoutConstraintIntent(
            id: intentID,
            kind: .relative,
            source: source,
            sourceAttribute: .leading,
            relation: .greaterThanOrEqual,
            destination: destination,
            destinationAttribute: .trailing,
            destinationRegion: .safeContent,
            multiplier: 1.25,
            constant: value,
            strength: _LayoutStrength(725)
        )

        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.kind, .relative)
        XCTAssertEqual(intent.source, source)
        XCTAssertEqual(intent.sourceAttribute, .leading)
        XCTAssertEqual(intent.relation, .greaterThanOrEqual)
        XCTAssertEqual(intent.destination, destination)
        XCTAssertEqual(intent.destinationAttribute, .trailing)
        XCTAssertEqual(intent.destinationRegion, .safeContent)
        XCTAssertEqual(intent.multiplier, 1.25)
        XCTAssertTrue(intent.constant === value)
        XCTAssertEqual(intent.constant.wrappedValue, 17)
        XCTAssertEqual(intent.strength.rawValue, 725)
        XCTAssertEqual(intent.lifecycle, .pendingContext)
        XCTAssertEqual(intent.semanticRevision, 0)
        XCTAssertEqual(intent.materializationGeneration, 0)

        value.wrappedValue = 23
        XCTAssertEqual(intent.constant.wrappedValue, 23)
    }

    func testReplacementKeysMatchFrozenSoloSuperAndRelativeSemantics() {
        let otherSource = _LayoutTargetIdentity.tag(3)
        let otherDestination = _LayoutTargetIdentity.tag(4)

        func key(
            _ kind: _LayoutConstraintKind,
            source: _LayoutTargetIdentity = .tag(1),
            sourceAttribute: _LayoutAttribute = .leading,
            relation: _LayoutRelation = .equal,
            destination: _LayoutTargetIdentity = .tag(2),
            destinationAttribute: _LayoutAttribute = .trailing
        ) -> _LayoutConstraintReplacementKey {
            _LayoutConstraintReplacementKey(
                kind: kind,
                source: source,
                sourceAttribute: sourceAttribute,
                relation: relation,
                destination: destination,
                destinationAttribute: destinationAttribute
            )
        }

        XCTAssertEqual(key(.solo), key(.solo, destination: otherDestination, destinationAttribute: .top))
        XCTAssertNotEqual(key(.solo), key(.solo, source: otherSource))
        XCTAssertNotEqual(key(.solo), key(.solo, sourceAttribute: .left))
        XCTAssertNotEqual(key(.solo), key(.solo, relation: .lessThanOrEqual))
        XCTAssertNotEqual(key(.solo), key(.super))

        XCTAssertEqual(key(.super), key(.super, destination: otherDestination, destinationAttribute: .top))
        XCTAssertNotEqual(key(.super), key(.super, source: otherSource))
        XCTAssertNotEqual(key(.super), key(.super, sourceAttribute: .left))
        XCTAssertNotEqual(key(.super), key(.super, relation: .greaterThanOrEqual))

        XCTAssertEqual(key(.relative), key(.relative))
        XCTAssertNotEqual(key(.relative), key(.relative, destination: otherDestination))
        XCTAssertNotEqual(key(.relative), key(.relative, destinationAttribute: .top))
        XCTAssertNotEqual(key(.relative), key(.relative, sourceAttribute: .left))
        XCTAssertNotEqual(key(.relative), key(.relative, relation: .lessThanOrEqual))
        XCTAssertNotEqual(key(.relative), key(.relative, source: otherSource))
        XCTAssertNotEqual(
            key(.relative, sourceAttribute: .firstBaseline, destinationAttribute: .firstBaseline),
            key(.relative, sourceAttribute: .lastBaseline, destinationAttribute: .lastBaseline)
        )
        XCTAssertNotEqual(
            key(.relative, sourceAttribute: .firstBaseline, destinationAttribute: .firstBaseline),
            key(.relative, sourceAttribute: .centerY, destinationAttribute: .centerY)
        )
    }

    func testIntentLifecycleTransitionsAdvanceMaterializationGeneration() {
        let intent = _LayoutConstraintIntent(
            kind: .solo,
            source: .tag(1),
            sourceAttribute: .width,
            relation: .equal,
            constant: State<CGFloat>(wrappedValue: 100),
            strength: _LayoutStrength(500)
        )

        XCTAssertEqual(intent.lifecycle, .pendingContext)
        XCTAssertEqual(intent.materializationGeneration, 0)

        intent.markPendingTarget()
        XCTAssertEqual(intent.lifecycle, .pendingTarget)
        XCTAssertEqual(intent.materializationGeneration, 0)

        intent.markMaterialized()
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(intent.materializationGeneration, 1)

        intent.deapply()
        XCTAssertEqual(intent.lifecycle, .deapplied)
        XCTAssertEqual(intent.materializationGeneration, 2)

        intent.markMaterialized()
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(intent.materializationGeneration, 3)

        intent.remove()
        XCTAssertEqual(intent.lifecycle, .removed)
        XCTAssertEqual(intent.materializationGeneration, 4)
        intent.markMaterialized()
        XCTAssertEqual(intent.lifecycle, .removed)
        XCTAssertEqual(intent.materializationGeneration, 4)
    }

    #if os(macOS) || os(iOS) || os(tvOS)
    func testAppleSemanticAdaptersPreserveLegacyNativeMappings() {
        XCTAssertEqual(_LayoutRelation(appleRelation: .equal), .equal)
        XCTAssertEqual(_LayoutRelation.lessThanOrEqual.appleRelation, .lessThanOrEqual)
        XCTAssertEqual(_LayoutRelation.greaterThanOrEqual.appleRelation, .greaterThanOrEqual)
        XCTAssertEqual(_LayoutAttribute(appleAttribute: .top), .top)
        XCTAssertEqual(_LayoutAttribute(appleAttribute: .centerX), .centerX)
        XCTAssertEqual(_LayoutAttribute.firstBaseline.appleAttribute, .firstBaseline)
        XCTAssertEqual(_LayoutAttribute.lastBaseline.appleAttribute, .lastBaseline)
        XCTAssertEqual(_LayoutAttribute(appleAttribute: .firstBaseline), .firstBaseline)
        XCTAssertEqual(_LayoutAttribute(appleAttribute: .lastBaseline), .lastBaseline)
        XCTAssertEqual(_LayoutAttribute(appleAttribute: .width), .width)
        XCTAssertEqual(_LayoutAttribute.notAnAttribute.appleAttribute, .notAnAttribute)

#if !os(macOS)
        XCTAssertEqual(_LayoutAttribute(appleAttribute: .topMargin), .topMargin)
        XCTAssertEqual(_LayoutAttribute(appleAttribute: .leadingMargin), .leadingMargin)
        XCTAssertEqual(_LayoutAttribute(appleAttribute: .centerXWithinMargins), .centerXWithinMargins)
#endif

        #if os(macOS)
        XCTAssertEqual(_LayoutAttribute.topMargin.appleAttribute, .top)
        XCTAssertEqual(_LayoutAttribute.leadingMargin.appleAttribute, .leading)
        XCTAssertEqual(_LayoutAttribute.centerXWithinMargins.appleAttribute, .centerX)
        #else
        XCTAssertEqual(_LayoutAttribute.topMargin.appleAttribute, .topMargin)
        XCTAssertEqual(_LayoutAttribute.leadingMargin.appleAttribute, .leadingMargin)
        XCTAssertEqual(_LayoutAttribute.centerXWithinMargins.appleAttribute, .centerXWithinMargins)
        #endif

        let requested = ConstraintValueType(.equal, 100, 1, 725)
        XCTAssertEqual(requested.relation, .equal)
        XCTAssertEqual(requested.priority.rawValue, 725)
    }
    #endif
}
