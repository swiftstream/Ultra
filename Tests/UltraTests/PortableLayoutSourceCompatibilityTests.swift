#if !os(macOS) && !os(iOS) && !os(tvOS)
import Foundation
import XCTest
@testable import Ultra

@MainActor
private final class PortableLayoutSourceHost: DeclarativeProtocol, _LayoutConstraintHost {
    typealias V = PortableLayoutSourceHost

    let _layoutIdentityToken = _LayoutObjectIdentityToken()
    lazy var _layoutConstraintStore = _LayoutConstraintStore(host: self)

    weak var parent: PortableLayoutSourceHost?
    var tags: [Int: PortableLayoutSourceHost] = [:]
    var allowsMaterialization = false

    var declarativeView: PortableLayoutSourceHost {
        self
    }

    var _layoutParentHost: (any _LayoutConstraintHost)? {
        parent
    }

    func _layoutResolveTag(_ tag: Int) -> (any _LayoutConstraintHost)? {
        tags[tag]
    }

    func _layoutTryMaterialize(
        _ intent: _LayoutConstraintIntent,
        destination: (any _LayoutConstraintHost)?
    ) -> Bool {
        allowsMaterialization
    }

    func _layoutDisposeMaterialization(_ intent: _LayoutConstraintIntent) {}
}

@MainActor
final class PortableLayoutSourceCompatibilityTests: XCTestCase {
    func testRepresentativePortableConstraintExpressionsCompile() async {
        let host = PortableLayoutSourceHost()
        let other = PortableLayoutSourceHost()
        let widthState = State<CGFloat>(wrappedValue: 24)
        let heightState = State<CGFloat>(wrappedValue: 48)
        let sizeState = State<CGFloat>(wrappedValue: 64)
        let topState = State<CGFloat>(wrappedValue: 8)
        let xState = State<CGFloat>(wrappedValue: 12)
        let yState = State<CGFloat>(wrappedValue: 16)

        _ = host.width(100)
        _ = host.width(>=100)
        _ = host.width(<=400)
        _ = host.width(100 ! Float(999))
        _ = host.left(to: other, 350 ~ 1.5)
        _ = host.centerInSuperview()
        _ = host.edgesToSuperview(16)

        _ = host.aspectRatio(1.5)

        _ = host.width(widthState)
        _ = host.width(widthState, multiplier: 2)
        _ = host.height(heightState, multiplier: 0.5)
        _ = host.size(sizeState, multiplier: 2)
        _ = host.size(widthState, heightState, multiplier: 0.75)

        _ = host.topToSuperview(
            topState,
            multiplier: 1,
            safeArea: true
        )
        _ = host.centerXInSuperview(
            xState,
            multiplier: 1.25,
            safeArea: true
        )
        _ = host.centerInSuperview(
            x: xState,
            y: yState,
            multiplier: 1.5,
            safeArea: true
        )

        _ = host.widthToSuperview()
        _ = host.widthToSuperview(multipliedBy: 0.5)
        _ = host.heightToSuperview(multipliedBy: 2)

        _ = host.top(
            to: other,
            topState,
            multiplier: 1.5,
            safeArea: true
        )
        _ = host.leading(
            to: .trailing,
            of: other,
            xState,
            multiplier: 1.25,
            safeArea: false
        )
        _ = host.centerX(
            to: other,
            xState,
            multiplier: 0.5
        )
        _ = host.center(
            to: other,
            x: xState,
            y: CGFloat(8),
            multiplier: 2
        )
        _ = host.width(
            to: .height,
            of: other,
            widthState,
            multiplier: 0.5
        )
        _ = host.equalSize(
            to: other,
            sizeState,
            multiplier: 1.25
        )

        _ = host.removeAllConstraints()
        _ = host.deapplyAllConstraints()
    }

    func testStateReductionInjectsEqualAndDefaultHighStrength() async throws {
        let host = PortableLayoutSourceHost()
        let state = State<CGFloat>(wrappedValue: 44)

        _ = host.width(state, multiplier: 2)

        let intent = try XCTUnwrap(host._layoutConstraintStore.intents.last)
        XCTAssertTrue(intent.constant === state)
        XCTAssertEqual(intent.kind, .solo)
        XCTAssertEqual(intent.sourceAttribute, .width)
        XCTAssertEqual(intent.relation, .equal)
        XCTAssertEqual(intent.multiplier, 2)
        XCTAssertEqual(intent.strength.rawValue, 750)
    }

    func testConstraintValueKeepsPortableRelationMultiplierAndStrength() async throws {
        let host = PortableLayoutSourceHost()

        let expression = (>=CGFloat(100) ~ 1.5) ! Float(725)
        _ = host.width(expression)

        let intent = try XCTUnwrap(host._layoutConstraintStore.intents.last)
        XCTAssertEqual(intent.relation, .greaterThanOrEqual)
        XCTAssertEqual(intent.constant.wrappedValue, 100)
        XCTAssertEqual(intent.multiplier, 1.5)
        XCTAssertEqual(intent.strength.rawValue, 725)
    }

    func testSafeAreaRemainsSemanticSafeContent() async throws {
        let host = PortableLayoutSourceHost()
        let state = State<CGFloat>(wrappedValue: 10)

        _ = host.topToSuperview(
            state,
            multiplier: 1.25,
            safeArea: true
        )

        let intent = try XCTUnwrap(host._layoutConstraintStore.intents.last)
        XCTAssertEqual(intent.kind, .super)
        XCTAssertEqual(intent.destination, .parent)
        XCTAssertEqual(intent.destinationRegion, .safeContent)
        XCTAssertEqual(intent.multiplier, 1.25)
        XCTAssertEqual(intent.strength.rawValue, 750)
    }

    func testSuperviewDimensionHelpersInjectRequiredStrength() async {
        let host = PortableLayoutSourceHost()

        _ = host.widthToSuperview(multipliedBy: 0.5)
        _ = host.heightToSuperview(multipliedBy: 2)

        let intents = host._layoutConstraintStore.intents
        XCTAssertEqual(intents.count, 2)

        XCTAssertEqual(intents[0].sourceAttribute, .width)
        XCTAssertEqual(intents[0].destinationAttribute, .width)
        XCTAssertEqual(intents[0].relation, .equal)
        XCTAssertEqual(intents[0].multiplier, 0.5)
        XCTAssertEqual(intents[0].strength.rawValue, 1000)

        XCTAssertEqual(intents[1].sourceAttribute, .height)
        XCTAssertEqual(intents[1].destinationAttribute, .height)
        XCTAssertEqual(intents[1].relation, .equal)
        XCTAssertEqual(intents[1].multiplier, 2)
        XCTAssertEqual(intents[1].strength.rawValue, 1000)
    }

    func testMixedCenterPreservesStateAndConstraintValueAxisSemantics() async {
        let host = PortableLayoutSourceHost()
        let other = PortableLayoutSourceHost()
        let xState = State<CGFloat>(wrappedValue: 12)

        _ = host.center(
            to: other,
            x: xState,
            y: CGFloat(8),
            multiplier: 2
        )

        let intents = host._layoutConstraintStore.intents
        XCTAssertEqual(intents.count, 2)

        let x = intents[0]
        XCTAssertEqual(x.sourceAttribute, .centerX)
        XCTAssertTrue(x.constant === xState)
        XCTAssertEqual(x.relation, .equal)
        XCTAssertEqual(x.multiplier, 2)
        XCTAssertEqual(x.strength.rawValue, 750)

        let y = intents[1]
        XCTAssertEqual(y.sourceAttribute, .centerY)
        XCTAssertEqual(y.constant.wrappedValue, 8)
        XCTAssertEqual(y.relation, .equal)
        XCTAssertEqual(y.multiplier, 1)
        XCTAssertEqual(y.strength.rawValue, 1000)
    }
}
#endif
