#if ULTRA_GTK_TESTS

import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

@MainActor
final class GTKLayoutConstraintMaterializerTests: XCTestCase {
    private func initializeGTK() {
        gtk_init()
    }

    private func widgetPointer(_ view: UView) -> UnsafeMutablePointer<GtkWidget> {
        view.withNativeWidget { pointer in
            UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: GtkWidget.self)
        }
    }

    private func setMargins(
        _ view: UView,
        top: Int32 = 0,
        bottom: Int32 = 0,
        start: Int32 = 0,
        end: Int32 = 0,
        direction: GtkTextDirection = GTK_TEXT_DIR_LTR
    ) {
        let pointer = widgetPointer(view)
        gtk_widget_set_margin_top(pointer, top)
        gtk_widget_set_margin_bottom(pointer, bottom)
        gtk_widget_set_margin_start(pointer, start)
        gtk_widget_set_margin_end(pointer, end)
        gtk_widget_set_direction(pointer, direction)
    }

    private func emitRelativeIntent(
        from target: UView,
        to source: UView,
        targetAttribute: _LayoutAttribute,
        sourceAttribute: _LayoutAttribute,
        multiplier: CGFloat = 1,
        constant: CGFloat = 0,
        strength: Float = 750
    ) -> _LayoutConstraintIntent {
        let intent = _LayoutConstraintIntent(
            kind: .relative,
            source: target._layoutTargetIdentity,
            sourceAttribute: targetAttribute,
            relation: .equal,
            destination: source._layoutTargetIdentity,
            destinationAttribute: sourceAttribute,
            multiplier: multiplier,
            constant: State(wrappedValue: constant),
            strength: _LayoutStrength(strength)
        )
        target._layoutConstraintStore.emit(intent)
        return intent
    }

    private func handle(
        for intent: _LayoutConstraintIntent,
        on view: UView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> GTKConstraintHandle? {
        guard let handle = view._layoutNativeHandles[intent.replacementKey] else {
            XCTFail("Expected a native GTK handle", file: file, line: line)
            return nil
        }
        return handle
    }

    func testFreeParentLowersRelativeEdgeCenterAndDimensionRelations() async {
        initializeGTK()

        let parent = UView()
        let target = UView()
        let child = UView()
        parent.body {
            target
            child
        }

        child.leading(to: target, 12)
        child.centerX(to: target, (<=CGFloat(4)))
        let halfWidth = (CGFloat(0) ~ CGFloat(0.5))
        child.width(to: target, halfWidth)

        XCTAssertEqual(parent.constraintCount, 3)
        XCTAssertEqual(child._layoutConstraintStore.count, 3)
        XCTAssertEqual(child._layoutNativeHandles.count, 3)
        XCTAssertTrue(
            child._layoutConstraintStore.intents.allSatisfy {
                $0.lifecycle == .materialized
            }
        )
        XCTAssertTrue(child._layoutNativeHandles.values.allSatisfy(\.isActive))
    }

    func testSuperConstraintsAreOwnedByTheFreeParent() async {
        initializeGTK()

        let parent = UView()
        let child = UView().edgesToSuperview(6)
        parent.body { child }

        XCTAssertEqual(parent.constraintCount, 4)
        XCTAssertEqual(child._layoutConstraintStore.count, 4)
        XCTAssertEqual(child._layoutNativeHandles.count, 4)
        XCTAssertTrue(child._layoutNativeHandles.values.allSatisfy(\.isActive))
    }

    func testMultiplierConstantAndStrengthReachNativeHandle() async {
        initializeGTK()

        let parent = UView()
        let target = UView()
        let child = UView()
        parent.body {
            target
            child
        }

        let tunedValue: ConstraintValue =
            (CGFloat(30) ~ CGFloat(1.5)) ! Float(500)
        child.width(to: target, tunedValue)

        guard let intent = child._layoutConstraintStore.intents.first,
              let handle = child._layoutNativeHandles.values.first
        else {
            return XCTFail("Expected a materialized GTK constraint")
        }

        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(intent.multiplier, 1.5)
        XCTAssertEqual(intent.constant.wrappedValue, 30)
        XCTAssertEqual(intent.strength.rawValue, 500)
        XCTAssertEqual(handle.nativeConstant, 30)
        XCTAssertEqual(handle.nativeStrength, 500)
        XCTAssertTrue(handle.isActive)
    }

    func testInvalidStrengthIsAnExplicitConflictWithNoNativeHandle() async {
        initializeGTK()

        let invalidValue: ConstraintValue = CGFloat(20) ! Float(0)
        let view = UView().width(invalidValue)

        guard let intent = view._layoutConstraintStore.intents.first else {
            return XCTFail("Expected the invalid declaration to remain semantic state")
        }

        XCTAssertEqual(intent.lifecycle, .pendingContext)
        XCTAssertEqual(view.constraintCount, 0)
        XCTAssertTrue(view._layoutNativeHandles.isEmpty)
        XCTAssertEqual(
            view._layoutLastMaterializationDiagnostic,
            .nativeConflict(.invalidStrength)
        )
    }

    func testStateUpdateReplacesTheNativeConstantInPlace() async {
        initializeGTK()

        let state = State(wrappedValue: CGFloat(14))
        let view = UView().width(state)

        guard let handle = view._layoutNativeHandles.values.first else {
            return XCTFail("Expected a materialized State-backed constraint")
        }

        XCTAssertEqual(handle.nativeConstant, 14)
        state.wrappedValue = 29
        XCTAssertEqual(handle.nativeConstant, 29)
        XCTAssertEqual(view.constraintCount, 1)
        XCTAssertTrue(handle.isActive)
    }

    func testDeclarationBeforeParentMaterializesAfterAttachment() async {
        initializeGTK()

        let child = UView().topToSuperview(8)
        XCTAssertEqual(child._layoutConstraintStore.intents.first?.lifecycle, .pendingContext)
        XCTAssertTrue(child._layoutNativeHandles.isEmpty)

        let parent = UView()
        parent.body { child }

        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutConstraintStore.intents.first?.lifecycle, .materialized)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
    }

    func testDirectAppendRetriesPendingSuperConstraintOnce() async {
        initializeGTK()

        let child = UView().topToSuperview(8)
        let parent = UView()

        parent.append(child)

        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutConstraintStore.intents.first?.lifecycle, .materialized)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
    }

    func testDirectRemoveDisposesStateListenerAndDoesNotRebindOnReattach() async {
        initializeGTK()

        let state = State(wrappedValue: CGFloat(8))
        let child = UView().topToSuperview(state)
        let parent = UView()
        parent.append(child)

        guard let intent = child._layoutConstraintStore.intents.first else {
            return XCTFail("Expected a materialized declaration")
        }
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutStateListeners.count, 1)

        parent.remove(child)

        XCTAssertEqual(parent.constraintCount, 0)
        XCTAssertTrue(child._layoutNativeHandles.isEmpty)
        XCTAssertTrue(child._layoutStateListeners.isEmpty)
        XCTAssertEqual(intent.lifecycle, .deapplied)

        let otherParent = UView()
        otherParent.append(child)

        XCTAssertEqual(otherParent.constraintCount, 0)
        XCTAssertTrue(child._layoutNativeHandles.isEmpty)
        XCTAssertEqual(intent.lifecycle, .deapplied)
    }

    func testRemovingRelativeSiblingTargetDisposesAndRetriesObjectIntent() async {
        initializeGTK()

        let state = State(wrappedValue: CGFloat(8))
        let parent = UView()
        let target = UView()
        let dependent = UView()
        parent.body {
            target
            dependent
        }
        dependent.leading(to: target, state)

        guard let intent = dependent._layoutConstraintStore.intents.first,
              let oldHandle = dependent._layoutNativeHandles[intent.replacementKey]
        else {
            return XCTFail("Expected a materialized sibling constraint")
        }
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(dependent._layoutStateListeners.count, 1)

        parent.remove(target)

        XCTAssertFalse(oldHandle.isActive)
        XCTAssertTrue(dependent._layoutNativeHandles.isEmpty)
        XCTAssertTrue(dependent._layoutStateListeners.isEmpty)
        XCTAssertEqual(intent.lifecycle, .pendingTarget)
        XCTAssertEqual(parent.constraintCount, 0)

        state.wrappedValue = 19
        XCTAssertTrue(dependent._layoutNativeHandles.isEmpty)
        XCTAssertTrue(dependent._layoutStateListeners.isEmpty)

        parent.append(target)

        guard let newHandle = dependent._layoutNativeHandles[intent.replacementKey] else {
            return XCTFail("Expected the object-target intent to rematerialize")
        }
        XCTAssertFalse(newHandle === oldHandle)
        XCTAssertEqual(newHandle.nativeConstant, 19)
        XCTAssertTrue(newHandle.isActive)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(dependent._layoutStateListeners.count, 1)
        XCTAssertEqual(parent.constraintCount, 1)

        parent._layoutRetryConstraints()
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(dependent._layoutNativeHandles.count, 1)
    }

    func testRemovingTaggedSiblingTargetRestoresRetryEligibility() async {
        initializeGTK()

        let parent = UView()
        let dependent = UView().leading(to: 42, 5)
        let target = UView().tag(42)
        parent.body {
            dependent
            target
        }

        guard let intent = dependent._layoutConstraintStore.intents.first else {
            return XCTFail("Expected a tag-target intent")
        }
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(dependent._layoutStateListeners.count, 1)

        parent.remove(target)

        XCTAssertEqual(intent.lifecycle, .pendingTarget)
        XCTAssertTrue(dependent._layoutNativeHandles.isEmpty)
        XCTAssertTrue(dependent._layoutStateListeners.isEmpty)
        XCTAssertEqual(parent.constraintCount, 0)

        parent.append(target)

        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(dependent._layoutNativeHandles.count, 1)
        XCTAssertEqual(dependent._layoutStateListeners.count, 1)
        XCTAssertEqual(parent.constraintCount, 1)

        target.tag = 42
        parent._layoutRetryConstraints()
        parent._layoutRetryConstraints()
        XCTAssertEqual(dependent._layoutNativeHandles.count, 1)
        XCTAssertEqual(parent.constraintCount, 1)
    }

    func testBodyBuilderAttachmentStillRetriesPendingConstraintOnce() async {
        initializeGTK()

        let child = UView().topToSuperview(8)
        let parent = UView()
        parent.body { child }

        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutConstraintStore.intents.first?.lifecycle, .materialized)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
    }


    func testUnresolvedTagRetriesOnceWhenTargetRegisters() async {
        initializeGTK()

        let parent = UView()
        let child = UView().leading(to: 42, 5)
        let target = UView()
        parent.body {
            child
            target
        }

        XCTAssertEqual(child._layoutConstraintStore.intents.first?.lifecycle, .pendingTarget)
        XCTAssertEqual(parent.constraintCount, 0)

        target.tag = 42
        XCTAssertEqual(child._layoutConstraintStore.intents.first?.lifecycle, .materialized)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)

        target.tag = 42
        parent._layoutRetryConstraints()
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
    }

    func testRemoveAllDiffersFromDeapplyAndCleansListenersAndHandles() async {
        initializeGTK()

        let parent = UView()
        let child = UView().topToSuperview(3)
        parent.body { child }

        guard let intent = child._layoutConstraintStore.intents.first else {
            return XCTFail("Expected a materialized declaration")
        }
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutStateListeners.count, 1)

        child.deapplyAllConstraints()
        XCTAssertEqual(intent.lifecycle, .deapplied)
        XCTAssertEqual(child._layoutConstraintStore.count, 1)
        XCTAssertEqual(parent.constraintCount, 0)
        XCTAssertTrue(child._layoutNativeHandles.isEmpty)
        XCTAssertTrue(child._layoutStateListeners.isEmpty)

        child._layoutRetryConstraints()
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutStateListeners.count, 1)

        child.removeAllConstraints()
        XCTAssertEqual(intent.lifecycle, .removed)
        XCTAssertEqual(child._layoutConstraintStore.count, 0)
        XCTAssertEqual(parent.constraintCount, 0)
        XCTAssertTrue(child._layoutNativeHandles.isEmpty)
        XCTAssertTrue(child._layoutStateListeners.isEmpty)
    }

    func testSpecializedStackRecordsStructuralConflictInsteadOfDropping() async {
        initializeGTK()

        let stack = UVStack()
        let child = UView().topToSuperview(2)
        stack.subviews { child }

        XCTAssertEqual(child._layoutConstraintStore.count, 1)
        XCTAssertEqual(child._layoutConstraintStore.intents.first?.lifecycle, .pendingContext)
        XCTAssertEqual(child._layoutLastMaterializationDiagnostic, .specializedParent)
        XCTAssertTrue(child._layoutNativeHandles.isEmpty)
        XCTAssertEqual(child.constraintCount, 0)
    }

    func testMaterializesBottomTrailingAndPhysicalLeftRightEdgesInLTRAndRTL() async {
        initializeGTK()

        for direction in [GTK_TEXT_DIR_LTR, GTK_TEXT_DIR_RTL] {
            let parent = UView()
            let target = UView()
            let child = UView()
            parent.body {
                target
                child
            }
            setMargins(target, direction: direction)
            setMargins(child, direction: direction)

            child.bottom(to: .bottom, of: target, 1)
            child.trailing(to: .trailing, of: target, 2)
            child.left(to: .right, of: target, 3)
            child.right(to: .left, of: target, 4)

            let expected: [(_LayoutAttribute, Int32, Int32, CGFloat)] = [
                (.bottom, Int32(GTK_CONSTRAINT_ATTRIBUTE_BOTTOM.rawValue), Int32(GTK_CONSTRAINT_ATTRIBUTE_BOTTOM.rawValue), 1),
                (.trailing, Int32(GTK_CONSTRAINT_ATTRIBUTE_END.rawValue), Int32(GTK_CONSTRAINT_ATTRIBUTE_END.rawValue), 2),
                (.left, Int32(GTK_CONSTRAINT_ATTRIBUTE_LEFT.rawValue), Int32(GTK_CONSTRAINT_ATTRIBUTE_RIGHT.rawValue), 3),
                (.right, Int32(GTK_CONSTRAINT_ATTRIBUTE_RIGHT.rawValue), Int32(GTK_CONSTRAINT_ATTRIBUTE_LEFT.rawValue), 4),
            ]
            for (attribute, nativeTargetAttribute, nativeSourceAttribute, constant) in expected {
                guard let intent = child._layoutConstraintStore.intents.first(where: {
                    $0.sourceAttribute == attribute
                }), let handle = handle(for: intent, on: child) else {
                    return XCTFail("Expected materialized \(attribute) constraint")
                }
                XCTAssertEqual(intent.lifecycle, .materialized)
                XCTAssertEqual(handle.nativeTargetAttribute, nativeTargetAttribute)
                XCTAssertEqual(handle.nativeSourceAttribute, nativeSourceAttribute)
                XCTAssertEqual(handle.nativeConstant, Double(constant))
            }
            XCTAssertEqual(parent.constraintCount, 4)
            XCTAssertEqual(child._layoutNativeHandles.count, 4)
        }
    }

    func testMaterializesHeightDimensionThroughPortableEmitter() async {
        initializeGTK()

        let child = UView().height(CGFloat(23))

        guard let intent = child._layoutConstraintStore.intents.first,
              let handle = handle(for: intent, on: child) else {
            return XCTFail("Expected a materialized height constraint")
        }
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(handle.nativeTargetAttribute, Int32(GTK_CONSTRAINT_ATTRIBUTE_HEIGHT.rawValue))
        XCTAssertEqual(handle.nativeSourceAttribute, GTKConstraintAttribute.none.rawValue)
        XCTAssertEqual(handle.nativeConstant, 23)
        XCTAssertEqual(child.constraintCount, 1)
    }

    func testSafeContentRemainsAnExplicitMaterializationConflict() async {
        initializeGTK()

        let parent = UView()
        let target = UView()
        let child = UView()
        parent.body {
            target
            child
        }

        child.top(to: .top, of: target, 5, safeArea: true)

        XCTAssertEqual(child._layoutConstraintStore.intents.first?.lifecycle, .pendingContext)
        XCTAssertTrue(child._layoutNativeHandles.isEmpty)
        XCTAssertEqual(parent.constraintCount, 0)
        XCTAssertEqual(child._layoutLastMaterializationDiagnostic, .unsupportedRegion(.safeContent))
    }

    func testCorrection02SignedMarginFoldsThroughPortableStoreAndGTKMaterializer() async {
        initializeGTK()

        let parent = UView()
        let cases: [(
            targetAttribute: _LayoutAttribute,
            sourceAttribute: _LayoutAttribute,
            targetMargins: (top: Int32, bottom: Int32, start: Int32, end: Int32, direction: GtkTextDirection),
            sourceMargins: (top: Int32, bottom: Int32, start: Int32, end: Int32, direction: GtkTextDirection),
            multiplier: CGFloat,
            constant: CGFloat,
            expected: Double
        )] = [
            (.topMargin, .topMargin, (2, 0, 0, 0, GTK_TEXT_DIR_LTR), (7, 0, 0, 0, GTK_TEXT_DIR_LTR), 1.5, 10, 18.5),
            (.bottomMargin, .bottom, (0, 5, 0, 0, GTK_TEXT_DIR_LTR), (0, 4, 0, 0, GTK_TEXT_DIR_LTR), 1, 10, 15),
            (.leading, .leadingMargin, (0, 0, 0, 0, GTK_TEXT_DIR_LTR), (0, 0, 6, 0, GTK_TEXT_DIR_LTR), 2, 10, 22),
            (.trailingMargin, .left, (0, 0, 0, 4, GTK_TEXT_DIR_LTR), (0, 0, 6, 0, GTK_TEXT_DIR_LTR), 1, 10, 14),
            (.rightMargin, .leftMargin, (0, 0, 0, 3, GTK_TEXT_DIR_LTR), (0, 0, 8, 0, GTK_TEXT_DIR_LTR), 1, 10, 21),
            (.leftMargin, .rightMargin, (0, 0, 5, 0, GTK_TEXT_DIR_LTR), (0, 0, 0, 7, GTK_TEXT_DIR_LTR), 1, 10, -2),
            (.leadingMargin, .trailingMargin, (0, 0, 5, 0, GTK_TEXT_DIR_RTL), (0, 0, 0, 4, GTK_TEXT_DIR_RTL), 1, 10, 1),
        ]

        for item in cases {
            let target = UView()
            let source = UView()
            parent.append(target)
            parent.append(source)
            setMargins(
                target,
                top: item.targetMargins.top,
                bottom: item.targetMargins.bottom,
                start: item.targetMargins.start,
                end: item.targetMargins.end,
                direction: item.targetMargins.direction
            )
            setMargins(
                source,
                top: item.sourceMargins.top,
                bottom: item.sourceMargins.bottom,
                start: item.sourceMargins.start,
                end: item.sourceMargins.end,
                direction: item.sourceMargins.direction
            )

            let intent = emitRelativeIntent(
                from: target,
                to: source,
                targetAttribute: item.targetAttribute,
                sourceAttribute: item.sourceAttribute,
                multiplier: item.multiplier,
                constant: item.constant
            )
            guard let handle = handle(for: intent, on: target) else {
                return
            }
            XCTAssertEqual(intent.lifecycle, .materialized)
            XCTAssertEqual(handle.nativeConstant, item.expected)
        }

        XCTAssertEqual(parent.constraintCount, cases.count)
    }

    func testMaterializerStrengthPartitionAndClamping() async {
        initializeGTK()

        let rejected: [Float] = [.nan, -.infinity, 0, -1]
        for strength in rejected {
            let view = UView().width(CGFloat(20) ! strength)
            XCTAssertEqual(view._layoutConstraintStore.intents.first?.lifecycle, .pendingContext)
            XCTAssertTrue(view._layoutNativeHandles.isEmpty)
            XCTAssertEqual(view.constraintCount, 0)
            XCTAssertEqual(view._layoutLastMaterializationDiagnostic, .nativeConflict(.invalidStrength))
        }

        for strength in [Float.infinity, 1200] {
            let view = UView().width(CGFloat(20) ! strength)
            guard let intent = view._layoutConstraintStore.intents.first,
                  let handle = handle(for: intent, on: view) else {
                return XCTFail("Expected clamped strength to materialize")
            }
            XCTAssertEqual(intent.lifecycle, .materialized)
            XCTAssertEqual(handle.nativeStrength, 1000)
            XCTAssertTrue(handle.strengthWasClamped)
            XCTAssertEqual(view.constraintCount, 1)
        }
    }
}

#endif
