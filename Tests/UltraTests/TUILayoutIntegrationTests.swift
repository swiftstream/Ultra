#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import XCTest
@testable import Ultra
import UltraTUIRuntime

@MainActor
final class TUILayoutIntegrationTests: XCTestCase {
    func testCommonStoreAndRepresentativePortableDSL() async {
        let view = UView()
        let store = view._layoutConstraintStore

        _ = view.width(12).height(3)
        _ = view.centerXInSuperview()

        XCTAssertTrue(view._layoutConstraintStore === store)
        XCTAssertEqual(store.intents.count, 3)
        XCTAssertTrue(store.intents.allSatisfy { $0.source == view._layoutTargetIdentity })
    }

    func testDeclarationBeforeParentAndTagRetryThroughPublicTagAPI() async {
        let child = UView()
        _ = child.topToSuperview(4)
        let superIntent = tryUnwrap(child._layoutConstraintStore.intents.first)
        XCTAssertEqual(superIntent.lifecycle, .pendingContext)

        let root = UView()
        _ = root.addChild(child)
        XCTAssertEqual(superIntent.lifecycle, .materialized)
        XCTAssertNotNil(child._layoutMaterializedCommands[superIntent.id])

        let source = UView()
        _ = root.addChild(source)
        _ = source.left(to: .leading, of: 73, 2)
        let relativeIntent = tryUnwrap(source._layoutConstraintStore.intents.first)
        XCTAssertEqual(relativeIntent.lifecycle, .pendingTarget)

        let destination = UView()
        _ = destination.tag(73)
        _ = root.addChild(destination)
        XCTAssertEqual(relativeIntent.lifecycle, .materialized)
        XCTAssertTrue(destination.tag == 73)
        XCTAssertNotNil(source._layoutMaterializedCommands[relativeIntent.id])
    }

    func testSafeContentAndMarginProvenanceSurvivesInspection() async throws {
        let root = UView()
        let source = UView()
        let destination = UView()
        _ = root.addChild(source)
        _ = root.addChild(destination)

        _ = source.leadingToSuperview(4, safeArea: true)
        _ = source.left(to: .right, of: destination, 2, safeArea: true)
        _ = source.top(to: .bottomMargin, of: destination, 1)
        _ = source.trailingToSuperview(3)

        let commands = source._layoutCommandsForRuntime()
        XCTAssertEqual(commands.count, 4)
        XCTAssertEqual(commands[0].metadata?.destinationRegion, "safeContent")
        XCTAssertEqual(commands[0].metadata?.sourceAttribute, "leading")
        XCTAssertEqual(commands[0].metadata?.destinationAttribute, "leading")
        XCTAssertEqual(commands[1].metadata?.destinationRegion, "safeContent")
        XCTAssertEqual(commands[2].metadata?.destinationAttribute, "bottomMargin")
        XCTAssertEqual(commands[3].metadata?.sourceAttribute, "trailing")
        XCTAssertEqual(commands[3].metadata?.destinationAttribute, "trailing")

        let sourceLeft = TUILayoutVariableKey(identity: source.tuiIdentity.rawValue, edge: .left)
        let parentLeft = TUILayoutVariableKey(identity: root.tuiIdentity.rawValue, edge: .left)
        let destinationRight = TUILayoutVariableKey(identity: destination.tuiIdentity.rawValue, edge: .right)
        let sourceTop = TUILayoutVariableKey(identity: source.tuiIdentity.rawValue, edge: .top)
        let destinationBottom = TUILayoutVariableKey(identity: destination.tuiIdentity.rawValue, edge: .bottom)
        let sourceRight = TUILayoutVariableKey(identity: source.tuiIdentity.rawValue, edge: .right)
        let parentRight = TUILayoutVariableKey(identity: root.tuiIdentity.rawValue, edge: .right)
        XCTAssertEqual(commands[0].expression.terms[sourceLeft], 1)
        XCTAssertEqual(commands[0].expression.terms[parentLeft], -1)
        XCTAssertEqual(commands[0].expression.constant, -4)
        XCTAssertEqual(commands[1].expression.terms[sourceLeft], 1)
        XCTAssertEqual(commands[1].expression.terms[destinationRight], -1)
        XCTAssertEqual(commands[1].expression.constant, -2)
        XCTAssertEqual(commands[2].expression.terms[sourceTop], 1)
        XCTAssertEqual(commands[2].expression.terms[destinationBottom], -1)
        XCTAssertEqual(commands[2].expression.constant, -1)
        XCTAssertEqual(commands[3].expression.terms[sourceRight], 1)
        XCTAssertEqual(commands[3].expression.terms[parentRight], -1)
        XCTAssertEqual(commands[3].expression.constant, -3)

        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 18, rows: 5))
        let inspection = tryUnwrap(root.retainedRuntimeLastFrameForTesting?.layoutInspection)
        XCTAssertEqual(inspection.status, .solved)
        XCTAssertTrue(inspection.loweredConstraintMetadata.contains {
            $0.sourceAttribute == "leading"
                && $0.destinationAttribute == "leading"
                && $0.destinationRegion == "safeContent"
        })
        XCTAssertTrue(inspection.loweredConstraintMetadata.contains {
            $0.destinationAttribute == "bottomMargin"
        })
    }

    func testBaselineRelationsLowerToCellLineBoundaries() async {
        let root = UView()
        let source = UView()
        let destination = UView()
        _ = root.addChild(source)
        _ = root.addChild(destination)
        _ = source.firstBaseline(to: destination, 1)
        _ = source.lastBaseline(to: destination, 2)

        let intents = source._layoutConstraintStore.intents
        let first = tryUnwrap(source._layoutMaterializedCommands[intents[0].id])
        let last = tryUnwrap(source._layoutMaterializedCommands[intents[1].id])
        XCTAssertEqual(first.expression.terms.first {
            $0.key.identity == source.tuiIdentity.rawValue && String(describing: $0.key.edge) == "top"
        }?.value, 1)
        XCTAssertEqual(first.expression.terms.first {
            $0.key.identity == destination.tuiIdentity.rawValue && String(describing: $0.key.edge) == "top"
        }?.value, -1)
        XCTAssertEqual(last.expression.terms.first {
            $0.key.identity == source.tuiIdentity.rawValue && String(describing: $0.key.edge) == "bottom"
        }?.value, 1)
        XCTAssertEqual(last.expression.terms.first {
            $0.key.identity == destination.tuiIdentity.rawValue && String(describing: $0.key.edge) == "bottom"
        }?.value, -1)
        XCTAssertNil(source._layoutLastMaterializationDiagnostic)
        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 18, rows: 5))
        XCTAssertEqual(root.retainedRuntimeLastFrameForTesting?.layoutInspection.status, .solved)
    }

    func testRelativeSiblingConstraintsProduceExactRetainedFrames() async {
        let root = UView()
        let target = UText("base")
        let source = UText("next")
        _ = root.addChild(target)
        _ = root.addChild(source)
        _ = target.leadingToSuperview(2)
        _ = target.topToSuperview(1)
        _ = target.width(4)
        _ = target.height(1)
        _ = source.left(to: .trailing, of: target, 3)
        _ = source.topToSuperview(2)
        _ = source.width(2)
        _ = source.height(1)

        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 18, rows: 5))
        XCTAssertEqual(target.tuiFrame, TUIFrame(x: 2, y: 1, width: 4, height: 1))
        XCTAssertEqual(source.tuiFrame, TUIFrame(x: 9, y: 2, width: 2, height: 1))
    }

    func testCounterStackKeepsRowZeroAndRowTwoAtSpacingOne() async {
        let count = UText("Count: 0")
        let button = UButton("Count++")
        let stack = UVStack(spacing: 1) {
            count
            button
        }
        let root = UView { stack }

        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 20, rows: 5))
        XCTAssertEqual(count.tuiFrame.y, 0)
        XCTAssertEqual(button.tuiFrame.y, 2)
    }

    func testSolvedFrameDrivesP06HitMap() async {
        let root = UView()
        let button = UButton("hit")
        _ = root.addChild(button)
        _ = button.leadingToSuperview(4)
        _ = button.topToSuperview(2)

        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 14, rows: 4))
        XCTAssertTrue(root.retainedHitTest(x: 4, y: 2) === button)
        XCTAssertNil(root.retainedHitTest(x: 0, y: 0))
    }

    func testLayoutMovementProducesP06SurfaceDamage() async {
        let offset = State<CGFloat>(wrappedValue: 0)
        let root = UView()
        let text = UText("move")
        _ = root.addChild(text)
        _ = text.leadingToSuperview(offset)
        _ = text.topToSuperview(0)
        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 12, rows: 3))

        offset.wrappedValue = 5
        root.drainRetainedRuntimeForTesting()
        let frame = tryUnwrap(root.retainedRuntimeLastFrameForTesting)
        XCTAssertTrue(frame.damage.contains { $0.row == 0 && $0.col == 0 })
        XCTAssertTrue(frame.damage.contains { $0.row == 0 && $0.col == 5 })
    }

    func testRequiredConflictPreservesCommittedFrameAndHitTruth() async {
        let root = UView()
        let button = UButton("kept")
        _ = root.addChild(button)
        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 12, rows: 3))
        let committed = tryUnwrap(root.retainedRuntimeLastFrameForTesting)
        let committedFrame = button.tuiFrame
        XCTAssertTrue(root.retainedHitTest(x: 0, y: 0) === button)

        _ = button.width(>=CGFloat(10))
        _ = button.width(<=CGFloat(5))
        root.drainRetainedRuntimeForTesting()

        XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, 1)
        XCTAssertEqual(root.retainedRuntimeLastFrameForTesting?.cellSnapshot, committed.cellSnapshot)
        XCTAssertEqual(root.retainedRuntimeLastFrameForTesting?.visibleHitMap, committed.visibleHitMap)
        XCTAssertEqual(button.tuiFrame, committedFrame)
        XCTAssertTrue(root.retainedHitTest(x: 0, y: 0) === button)
        XCTAssertTrue(root.retainedRuntimePendingInvalidationForTesting)
        XCTAssertEqual(root.retainedRuntimeLastLayoutInspectionForTesting?.status, .requiredConflict)
        XCTAssertNotNil(root.retainedRuntimeLastLayoutInspectionForTesting?.requiredConflict)
    }

    func testOptionalConflictEmitsFrameAndInspectionViolation() async {
        let root = UView()
        let button = UButton("optional")
        _ = root.addChild(button)
        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 16, rows: 3))
        let framesBefore = root.retainedRuntimeFrameCountForTesting
        _ = button.width(>=CGFloat(10) ! Float(750))
        _ = button.width(<=CGFloat(5) ! Float(750))
        root.drainRetainedRuntimeForTesting()

        XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBefore + 1)
        let inspection = tryUnwrap(root.retainedRuntimeLastFrameForTesting?.layoutInspection)
        XCTAssertEqual(inspection.status, .solved)
        XCTAssertFalse(inspection.optionalViolations.isEmpty)
    }

    func testStateConstantPreservesIntentAndListenerIdentityAndCoalescesFrames() async {
        let offset = State<CGFloat>(wrappedValue: 2)
        let root = UView()
        let source = UText("source")
        _ = root.addChild(source)
        _ = source.leadingToSuperview(offset)
        _ = source.topToSuperview(0)

        XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 18, rows: 4))
        let intent = tryUnwrap(source._layoutConstraintStore.intents.first { $0.constant === offset })
        let initialID = intent.id
        let initialGeneration = intent.materializationGeneration
        let listener = tryUnwrap(source._layoutStateListeners[intent.id])
        let frameBefore = source.tuiFrame
        let framesBefore = root.retainedRuntimeFrameCountForTesting
        let requestsBefore = root.retainedRuntimeFrameRequestsForTesting

        offset.wrappedValue = 6
        offset.wrappedValue = 9

        XCTAssertEqual(intent.id, initialID)
        XCTAssertEqual(intent.materializationGeneration, initialGeneration)
        XCTAssertTrue(source._layoutStateListeners[intent.id] === listener)
        XCTAssertEqual(source.tuiFrame, frameBefore)
        XCTAssertEqual(root.retainedRuntimeFrameRequestsForTesting, requestsBefore + 1)
        XCTAssertTrue(root.retainedRuntimePendingInvalidationForTesting)
        XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBefore)

        root.drainRetainedRuntimeForTesting()
        XCTAssertEqual(source.tuiFrame.x, 9)
        XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBefore + 1)
    }

    func testRemoveDeapplyAndDisposeReconcileMaterializations() async {
        let offset = State<CGFloat>(wrappedValue: 3)
        let source = UView()
        _ = source.width(offset)
        let intent = tryUnwrap(source._layoutConstraintStore.intents.first)
        weak var weakListener = source._layoutStateListeners[intent.id]
        XCTAssertEqual(intent.lifecycle, .materialized)

        source.deapplyAllConstraints()
        XCTAssertEqual(intent.lifecycle, .deapplied)
        XCTAssertNil(source._layoutMaterializedCommands[intent.id])
        XCTAssertNil(source._layoutStateListeners[intent.id])
        source._layoutRetryConstraints()
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertNotNil(source._layoutMaterializedCommands[intent.id])

        source.removeAllConstraints()
        XCTAssertEqual(intent.lifecycle, .removed)
        XCTAssertNil(source._layoutMaterializedCommands[intent.id])
        XCTAssertNil(source._layoutStateListeners[intent.id])
        XCTAssertTrue(source._layoutConstraintStore.intents.isEmpty)
        offset.wrappedValue = 8
        XCTAssertTrue(source._layoutMaterializedCommands.isEmpty)
        XCTAssertNil(weakListener)

        let root = UView()
        let dependent = UView()
        let target = UView()
        _ = root.addChild(dependent)
        _ = root.addChild(target)
        _ = dependent.left(to: target, 2)
        let dependentIntent = tryUnwrap(dependent._layoutConstraintStore.intents.first)
        XCTAssertEqual(dependentIntent.lifecycle, .materialized)
        target.dispose()
        XCTAssertEqual(dependentIntent.lifecycle, .pendingTarget)
        XCTAssertNil(dependent._layoutMaterializedCommands[dependentIntent.id])

        let disposedSource = UView()
        let disposedOffset = State<CGFloat>(wrappedValue: 5)
        _ = disposedSource.width(disposedOffset)
        let disposedIntent = tryUnwrap(disposedSource._layoutConstraintStore.intents.first)
        weak var disposedListener = disposedSource._layoutStateListeners[disposedIntent.id]
        disposedSource.dispose()
        XCTAssertEqual(disposedIntent.lifecycle, .removed)
        XCTAssertNil(disposedListener)
    }

    private func tryUnwrap<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) -> T {
        guard let value else {
            XCTFail("Expected a value", file: file, line: line)
            fatalError("Expected a value")
        }
        return value
    }
}
#endif