#if !os(macOS) && !os(iOS) && !os(tvOS)
import Foundation
import XCTest
@testable import Ultra

@MainActor
private final class PortableLayoutTestHost: _LayoutConstraintHost {
    let _layoutIdentityToken = _LayoutObjectIdentityToken()

    lazy var _layoutConstraintStore = _LayoutConstraintStore(host: self)

    weak var parent: PortableLayoutTestHost?
    var taggedHosts: [Int: PortableLayoutTestHost] = [:]
    var allowsMaterialization = true

    private(set) var materialized: [UUID] = []
    private(set) var disposed: [UUID] = []
    private(set) var destinationTokens: [UUID: UUID] = [:]

    var _layoutParentHost: (any _LayoutConstraintHost)? {
        parent
    }

    func _layoutResolveTag(_ tag: Int) -> (any _LayoutConstraintHost)? {
        taggedHosts[tag]
    }

    func _layoutTryMaterialize(
        _ intent: _LayoutConstraintIntent,
        destination: (any _LayoutConstraintHost)?
    ) -> Bool {
        guard allowsMaterialization else {
            return false
        }

        materialized.append(intent.id)
        if let token = destination?._layoutIdentityToken.id {
            destinationTokens[intent.id] = token
        }
        return true
    }

    func _layoutDisposeMaterialization(_ intent: _LayoutConstraintIntent) {
        disposed.append(intent.id)
    }
}

@MainActor
final class PortableLayoutConstraintStoreTests: XCTestCase {
    private func makeIntent(
        host: PortableLayoutTestHost,
        kind: _LayoutConstraintKind,
        sourceAttribute: _LayoutAttribute,
        relation: _LayoutRelation = .equal,
        destination: _LayoutTargetIdentity = .noTarget,
        destinationAttribute: _LayoutAttribute = .notAnAttribute,
        region: _LayoutRegion = .bounds,
        multiplier: CGFloat = 1,
        state: State<CGFloat> = State(wrappedValue: 0),
        strength: Float = 1000
    ) -> _LayoutConstraintIntent {
        _LayoutConstraintIntent(
            kind: kind,
            source: host._layoutTargetIdentity,
            sourceAttribute: sourceAttribute,
            relation: relation,
            destination: destination,
            destinationAttribute: destinationAttribute,
            destinationRegion: region,
            multiplier: multiplier,
            constant: state,
            strength: _LayoutStrength(strength)
        )
    }

    func testHostIdentityIsStableAndWeak() async {
        var identity: _LayoutTargetIdentity?
        weak var weakHost: PortableLayoutTestHost?
        var token: _LayoutObjectIdentityToken?

        do {
            let host = PortableLayoutTestHost()
            weakHost = host
            token = host._layoutIdentityToken
            identity = host._layoutTargetIdentity

            XCTAssertEqual(host._layoutTargetIdentity, identity)
        }

        XCTAssertNil(weakHost)

        guard case .object(let weakIdentity) = identity else {
            XCTFail("Expected object identity")
            return
        }

        XCTAssertNil(weakIdentity.object)
        XCTAssertTrue(weakIdentity.token === token)
    }

    func testIntTargetMapsToTagIdentity() async {
        let target: PreConstraintViewable = 42
        XCTAssertEqual(_layoutTargetIdentity(for: target), .tag(42))
    }

    func testDeclarationBeforeParentRemainsPendingUntilContextAppears() async {
        let host = PortableLayoutTestHost()
        let parent = PortableLayoutTestHost()
        let intent = makeIntent(
            host: host,
            kind: .super,
            sourceAttribute: .top,
            destination: .parent,
            destinationAttribute: .top
        )

        host._layoutConstraintStore.emit(intent)

        XCTAssertEqual(intent.lifecycle, .pendingContext)
        XCTAssertTrue(host.materialized.isEmpty)

        host.parent = parent
        host._layoutContextDidChange()

        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(host.materialized, [intent.id])
        XCTAssertEqual(
            host.destinationTokens[intent.id]!,
            parent._layoutIdentityToken.id
        )
    }

    func testUnresolvedTagIsPendingTargetAndRetriesInHostScope() async {
        let host = PortableLayoutTestHost()
        let parent = PortableLayoutTestHost()
        let target = PortableLayoutTestHost()
        host.parent = parent

        let intent = makeIntent(
            host: host,
            kind: .relative,
            sourceAttribute: .leading,
            destination: .tag(7),
            destinationAttribute: .trailing
        )

        host._layoutConstraintStore.emit(intent)

        XCTAssertEqual(intent.lifecycle, .pendingTarget)
        XCTAssertTrue(host.materialized.isEmpty)

        host.taggedHosts[7] = target
        host._layoutContextDidChange()

        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(host.materialized, [intent.id])
        XCTAssertEqual(
            host.destinationTokens[intent.id]!,
            target._layoutIdentityToken.id
        )
    }

    func testReplacementUsesAcceptedKeyAndRemovesOldIntent() async {
        let host = PortableLayoutTestHost()
        let first = makeIntent(
            host: host,
            kind: .solo,
            sourceAttribute: .width,
            state: State(wrappedValue: 100)
        )
        let second = makeIntent(
            host: host,
            kind: .solo,
            sourceAttribute: .width,
            state: State(wrappedValue: 200)
        )

        host._layoutConstraintStore.emit(first)
        host._layoutConstraintStore.emit(second)

        XCTAssertEqual(first.lifecycle, .removed)
        XCTAssertEqual(second.lifecycle, .materialized)
        XCTAssertEqual(host._layoutConstraintStore.count, 1)
        XCTAssertTrue(
            host._layoutConstraintStore.intent(
                for: second.replacementKey
            ) === second
        )
        XCTAssertEqual(host.disposed, [first.id])
        XCTAssertEqual(host.materialized, [first.id, second.id])
    }

    func testRemoveAllIsTerminalAndClearsSemanticRecords() async {
        let host = PortableLayoutTestHost()
        let intent = makeIntent(
            host: host,
            kind: .solo,
            sourceAttribute: .height,
            state: State(wrappedValue: 80)
        )

        host._layoutConstraintStore.emit(intent)
        XCTAssertEqual(intent.lifecycle, .materialized)

        host._layoutConstraintStore.removeAll()

        XCTAssertEqual(intent.lifecycle, .removed)
        XCTAssertEqual(host._layoutConstraintStore.count, 0)
        XCTAssertEqual(host.disposed, [intent.id])

        host._layoutRetryConstraints()
        XCTAssertEqual(intent.lifecycle, .removed)
        XCTAssertEqual(host.materialized, [intent.id])
    }

    func testExplicitDeapplyRetainsAndCanRebind() async {
        let host = PortableLayoutTestHost()
        let parent = PortableLayoutTestHost()
        host.parent = parent

        let intent = makeIntent(
            host: host,
            kind: .super,
            sourceAttribute: .bottom,
            destination: .parent,
            destinationAttribute: .bottom
        )

        host._layoutConstraintStore.emit(intent)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(intent.materializationGeneration, 1)

        host._layoutConstraintStore.deapplyAll()

        XCTAssertEqual(intent.lifecycle, .deapplied)
        XCTAssertEqual(intent.materializationGeneration, 2)
        XCTAssertEqual(host._layoutConstraintStore.count, 1)
        XCTAssertEqual(host.disposed, [intent.id])

        host._layoutRetryConstraints()

        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(intent.materializationGeneration, 3)
        XCTAssertEqual(host.materialized, [intent.id, intent.id])
    }

    func testOrdinarySuperReparentDoesNotAutomaticallyRebind() async {
        let host = PortableLayoutTestHost()
        let firstParent = PortableLayoutTestHost()
        let secondParent = PortableLayoutTestHost()
        host.parent = firstParent

        let intent = makeIntent(
            host: host,
            kind: .super,
            sourceAttribute: .top,
            destination: .parent,
            destinationAttribute: .top
        )

        host._layoutConstraintStore.emit(intent)
        XCTAssertEqual(intent.lifecycle, .materialized)

        host.parent = secondParent
        host._layoutContextDidChange()

        XCTAssertEqual(intent.lifecycle, .deapplied)
        XCTAssertEqual(host.disposed, [intent.id])
        XCTAssertEqual(host.materialized, [intent.id])

        host._layoutContextDidChange()

        XCTAssertEqual(intent.lifecycle, .deapplied)
        XCTAssertEqual(host.materialized, [intent.id])
    }

    func testSoloMaterializationSurvivesParentChange() async {
        let host = PortableLayoutTestHost()
        let firstParent = PortableLayoutTestHost()
        let secondParent = PortableLayoutTestHost()
        host.parent = firstParent

        let intent = makeIntent(
            host: host,
            kind: .solo,
            sourceAttribute: .width,
            state: State(wrappedValue: 50)
        )

        host._layoutConstraintStore.emit(intent)
        host.parent = secondParent
        host._layoutContextDidChange()

        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertTrue(host.disposed.isEmpty)
        XCTAssertEqual(host.materialized, [intent.id])
    }

    func testStateIdentityAndSemanticPayloadRemainAuthoritative() async {
        let host = PortableLayoutTestHost()
        let state = State<CGFloat>(wrappedValue: 17)
        let intent = makeIntent(
            host: host,
            kind: .solo,
            sourceAttribute: .width,
            relation: .greaterThanOrEqual,
            destination: .selfTarget,
            destinationAttribute: .height,
            region: .safeContent,
            multiplier: 1.25,
            state: state,
            strength: 725
        )

        host._layoutConstraintStore.emit(intent)

        XCTAssertTrue(intent.constant === state)
        XCTAssertEqual(intent.relation, .greaterThanOrEqual)
        XCTAssertEqual(intent.multiplier, 1.25)
        XCTAssertEqual(intent.destinationRegion, .safeContent)
        XCTAssertEqual(intent.strength.rawValue, 725)

        state.wrappedValue = 23
        XCTAssertEqual(intent.constant.wrappedValue, 23)
    }

    func testIndependentIntentOrderIsDeterministic() async {
        let host = PortableLayoutTestHost()
        let first = makeIntent(
            host: host,
            kind: .solo,
            sourceAttribute: .width,
            relation: .equal
        )
        let second = makeIntent(
            host: host,
            kind: .solo,
            sourceAttribute: .height,
            relation: .equal
        )
        let third = makeIntent(
            host: host,
            kind: .solo,
            sourceAttribute: .width,
            relation: .lessThanOrEqual
        )

        host._layoutConstraintStore.emit(first)
        host._layoutConstraintStore.emit(second)
        host._layoutConstraintStore.emit(third)

        XCTAssertEqual(
            host._layoutConstraintStore.intents.map(\.id),
            [first.id, second.id, third.id]
        )
    }
}
#endif
