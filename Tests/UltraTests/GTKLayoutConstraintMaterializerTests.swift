#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

/// Package root resolved from this file's own path, mirroring `GTKActivityIndicatorTests`.
private let gtkLayoutTestLaneRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

private func gtkLayoutTestSource(
    named relativePath: String,
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> String {
    try String(
        contentsOf: gtkLayoutTestLaneRoot.appendingPathComponent(relativePath),
        encoding: .utf8
    )
}

/// Minimal local SHA-256-by-process helper; the `activityIndicatorSHA256(of:)` helper is file-private
/// to `GTKActivityIndicatorTests.swift` and therefore cannot be extracted from this file.
private func gtkLayoutTestSHA256(of url: URL) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/sha256sum")
    process.arguments = [url.path]
    let output = Pipe()
    let error = Pipe()
    process.standardOutput = output
    process.standardError = error
    try process.run()
    let outputData = output.fileHandleForReading.readDataToEndOfFile()
    let errorData = error.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(
            domain: "GTKLayoutConstraintMaterializerTests.SHA256",
            code: Int(process.terminationStatus),
            userInfo: [
                NSLocalizedDescriptionKey: String(decoding: errorData, as: UTF8.self)
            ]
        )
    }
    guard let digest = String(decoding: outputData, as: UTF8.self)
        .split(whereSeparator: \.isWhitespace)
        .first else {
        throw NSError(
            domain: "GTKLayoutConstraintMaterializerTests.SHA256",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "sha256sum returned no digest for \(url.path)"]
        )
    }
    return String(digest)
}

/// Whitespace-insensitive lines, so adjacency assertions survive re-indentation.
private func gtkLayoutTestTrimmedLines(of source: String) -> [String] {
    source
        .split(separator: "\n", omittingEmptySubsequences: false)
        .map { String($0).trimmingCharacters(in: .whitespaces) }
}

private func gtkLayoutTestHasAdjacentLines(
    _ lines: [String],
    _ firstFragment: String,
    _ secondFragment: String
) -> Bool {
    guard lines.count > 1 else { return false }
    for index in 0..<(lines.count - 1) where lines[index].contains(firstFragment) {
        if lines[index + 1].contains(secondFragment) {
            return true
        }
    }
    return false
}

private func gtkLayoutTestOccurrences(
    _ haystack: String,
    _ needle: String
) -> Int {
    guard !needle.isEmpty else { return 0 }
    var count = 0
    var searchRange = haystack.startIndex..<haystack.endIndex
    while let found = haystack.range(of: needle, range: searchRange) {
        count += 1
        searchRange = found.upperBound..<haystack.endIndex
    }
    return count
}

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

    private func ownerToken(
        for intent: _LayoutConstraintIntent,
        on view: UView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> _LayoutObjectIdentityToken? {
        guard let token = view._layoutNativeOwnerTokens[intent.replacementKey] else {
            XCTFail("Expected a native GTK owner token", file: file, line: line)
            return nil
        }
        return token
    }

    private func soloIntent(
        in view: UView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> _LayoutConstraintIntent? {
        guard let intent = view._layoutConstraintStore.intents.first else {
            XCTFail("Expected the solo declaration in the portable store", file: file, line: line)
            return nil
        }
        XCTAssertEqual(intent.kind, .solo, "Expected a .solo intent", file: file, line: line)
        return intent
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

    func testBaselineAttributesFailClosedWithoutNativeHandles() async {
        initializeGTK()

        let parent = UView()
        let destination = UView()
        let source = UView()
        parent.body {
            destination
            source
        }

        for attribute in [_LayoutAttribute.firstBaseline, .lastBaseline] {
            let sourceIntent = emitRelativeIntent(
                from: source,
                to: destination,
                targetAttribute: attribute,
                sourceAttribute: attribute
            )
            XCTAssertEqual(sourceIntent.lifecycle, .pendingContext)
            XCTAssertEqual(source._layoutLastMaterializationDiagnostic, .unsupportedAttribute(attribute))
            XCTAssertTrue(source._layoutNativeHandles.isEmpty)
            XCTAssertEqual(parent.constraintCount, 0)

            let destinationIntent = emitRelativeIntent(
                from: source,
                to: destination,
                targetAttribute: .leading,
                sourceAttribute: attribute
            )
            XCTAssertEqual(destinationIntent.lifecycle, .pendingContext)
            XCTAssertEqual(source._layoutLastMaterializationDiagnostic, .unsupportedAttribute(attribute))
            XCTAssertTrue(source._layoutNativeHandles.isEmpty)
            XCTAssertEqual(parent.constraintCount, 0)
        }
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

    // MARK: - Parent-owned solo materialization

    func testDetachedSoloConstraintRemainsSelfOwned() async {
        initializeGTK()

        let child = UView().width(CGFloat(96))

        guard let intent = soloIntent(in: child),
              let handle = handle(for: intent, on: child) else {
            return
        }
        XCTAssertEqual(intent.destination, .noTarget)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(intent.strength.rawValue, 1000)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
        XCTAssertTrue(handle.isActive)
        XCTAssertEqual(handle.nativeConstant, 96)
        XCTAssertEqual(handle.nativeStrength, 1000)
        XCTAssertNil(child._layoutParentHost)
        XCTAssertEqual(child.constraintCount, 1)
        guard let ownerToken = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(
            ownerToken === child._layoutIdentityToken,
            "A solo constraint declared without a native parent must be self-owned"
        )
        XCTAssertNil(child._layoutLastMaterializationDiagnostic)
    }

    func testAppendingNativeParentTransitionsSoloOwnershipToTheParent() async {
        initializeGTK()

        let parent = UView()
        let child = UView().width(CGFloat(96))

        guard let intent = soloIntent(in: child),
              let selfOwnedHandle = handle(for: intent, on: child) else {
            return
        }
        let intentID = intent.id
        XCTAssertEqual(child.constraintCount, 1)
        XCTAssertEqual(parent.constraintCount, 0)

        parent.append(child)

        XCTAssertEqual(intent.id, intentID, "Ownership transfer must reuse the same intent object")
        XCTAssertTrue(intent === child._layoutConstraintStore.intents.first)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertFalse(selfOwnedHandle.isActive, "The self-owned native constraint must be disposed")
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
        guard let parentOwnedHandle = handle(for: intent, on: child) else { return }
        XCTAssertFalse(parentOwnedHandle === selfOwnedHandle, "Expected a newly installed handle")
        XCTAssertTrue(parentOwnedHandle.isActive)
        XCTAssertEqual(parentOwnedHandle.nativeConstant, 96)
        XCTAssertEqual(parentOwnedHandle.nativeStrength, 1000)
        XCTAssertEqual(parent.constraintCount, 1, "The parent must own exactly one native constraint")
        XCTAssertEqual(child.constraintCount, 0, "No stale self-owned width constraint may remain")
        guard let ownerToken = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(ownerToken === parent._layoutIdentityToken)
        XCTAssertNil(child._layoutLastMaterializationDiagnostic)
    }

    func testSelfTargetAspectRatioSoloMovesToParentWithoutLosingChildTargeting() async {
        initializeGTK()

        let parent = UView()
        let child = UView().aspectRatio(1.5)

        guard let intent = soloIntent(in: child),
              let detachedHandle = handle(for: intent, on: child) else {
            return
        }
        let detachedTargetAttribute = detachedHandle.nativeTargetAttribute
        let detachedSourceAttribute = detachedHandle.nativeSourceAttribute
        XCTAssertEqual(intent.source, child._layoutTargetIdentity)
        XCTAssertEqual(intent.destination, .selfTarget)
        XCTAssertEqual(intent.sourceAttribute, .width)
        XCTAssertEqual(intent.destinationAttribute, .height)
        XCTAssertEqual(intent.multiplier, 1.5)
        XCTAssertEqual(intent.strength.rawValue, 750)
        XCTAssertEqual(child.constraintCount, 1)
        guard let detachedToken = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(detachedToken === child._layoutIdentityToken)

        parent.append(child)

        XCTAssertEqual(intent.source, child._layoutTargetIdentity, "Target must stay the declaring child")
        XCTAssertEqual(intent.destination, .selfTarget, "Source resolution must stay self-targeted")
        XCTAssertEqual(intent.multiplier, 1.5, "The multiplier must survive the owner transition")
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child.constraintCount, 0)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
        guard let parentOwnedHandle = handle(for: intent, on: child) else { return }
        XCTAssertTrue(parentOwnedHandle.isActive)
        XCTAssertEqual(parentOwnedHandle.nativeTargetAttribute, detachedTargetAttribute)
        XCTAssertEqual(parentOwnedHandle.nativeSourceAttribute, detachedSourceAttribute)
        guard let ownerToken = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(ownerToken === parent._layoutIdentityToken)
        XCTAssertEqual(child._layoutStateListeners.count, 1)
        XCTAssertNil(child._layoutLastMaterializationDiagnostic)
    }

    func testRemovingChildReturnsSoloOwnershipToTheChild() async {
        initializeGTK()

        let parent = UView()
        let child = UView().width(CGFloat(96))

        guard let intent = soloIntent(in: child), let selfOwnedHandle = handle(for: intent, on: child) else {
            return
        }
        let intentID = intent.id
        parent.append(child)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child.constraintCount, 0)
        guard let parentOwnedHandle = handle(for: intent, on: child) else { return }
        XCTAssertTrue(parentOwnedHandle.isActive)

        parent.remove(child)

        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.lifecycle, .materialized, "Detaching must not deapply the solo intent")
        XCTAssertFalse(parentOwnedHandle.isActive)
        XCTAssertEqual(parent.constraintCount, 0)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
        guard let restoredHandle = handle(for: intent, on: child) else { return }
        XCTAssertFalse(restoredHandle === parentOwnedHandle)
        XCTAssertTrue(restoredHandle.isActive)
        XCTAssertEqual(restoredHandle.nativeConstant, 96)
        XCTAssertEqual(child.constraintCount, 1)
        guard let ownerToken = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(ownerToken === child._layoutIdentityToken)
        XCTAssertEqual(child._layoutStateListeners.count, 1)
        XCTAssertTrue(selfOwnedHandle !== restoredHandle)
    }

    func testReparentingThroughDetachedStateMovesSoloOwnershipToTheNewParent() async {
        initializeGTK()

        let parentA = UView()
        let parentB = UView()
        let child = UView().width(CGFloat(96))

        guard let intent = soloIntent(in: child) else { return }
        let intentID = intent.id

        parentA.append(child)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(parentA.constraintCount, 1)
        XCTAssertEqual(child.constraintCount, 0)
        guard let ownerAfterFirstAttach = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(ownerAfterFirstAttach === parentA._layoutIdentityToken)

        parentA.remove(child)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(parentA.constraintCount, 0)
        XCTAssertEqual(child.constraintCount, 1)
        guard let ownerWhileDetached = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(ownerWhileDetached === child._layoutIdentityToken)

        parentB.append(child)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(parentA.constraintCount, 0)
        XCTAssertEqual(parentB.constraintCount, 1)
        XCTAssertEqual(child.constraintCount, 0)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
        guard let finalHandle = handle(for: intent, on: child),
              let ownerToken = ownerToken(for: intent, on: child) else {
            return
        }
        XCTAssertTrue(finalHandle.isActive)
        XCTAssertEqual(finalHandle.nativeConstant, 96)
        XCTAssertTrue(ownerToken === parentB._layoutIdentityToken)
        XCTAssertEqual(child._layoutStateListeners.count, 1, "Reparenting must never duplicate listeners")
    }

    func testStateBackedSoloConstantSurvivesEveryOwnershipTransition() async {
        initializeGTK()

        let state = State(wrappedValue: CGFloat(80))
        let parentA = UView()
        let parentB = UView()
        let child = UView().width(state)

        guard let intent = soloIntent(in: child),
              let detachedHandle = handle(for: intent, on: child) else {
            return
        }
        let intentID = intent.id
        XCTAssertTrue(intent.constant === state)
        XCTAssertEqual(intent.strength.rawValue, 750)
        XCTAssertEqual(detachedHandle.nativeConstant, 80)
        XCTAssertEqual(child.constraintCount, 1)
        XCTAssertEqual(child._layoutStateListeners.count, 1)

        parentA.append(child)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(child._layoutStateListeners.count, 1)
        guard let parentAHandle = handle(for: intent, on: child),
              let ownerAfterAttach = ownerToken(for: intent, on: child) else {
            return
        }
        XCTAssertTrue(ownerAfterAttach === parentA._layoutIdentityToken)
        XCTAssertEqual(parentAHandle.nativeConstant, 80)
        XCTAssertEqual(parentA.constraintCount, 1)
        XCTAssertEqual(child.constraintCount, 0)

        state.wrappedValue = 132
        XCTAssertEqual(parentAHandle.nativeConstant, 132, "Parent-owned updates use the in-place path")
        XCTAssertTrue(
            parentAHandle === child._layoutNativeHandles[intent.replacementKey],
            "The State listener must not recreate the handle"
        )
        XCTAssertEqual(child._layoutStateListeners.count, 1)

        parentA.remove(child)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(child._layoutStateListeners.count, 1)
        XCTAssertEqual(parentA.constraintCount, 0)
        XCTAssertEqual(child.constraintCount, 1)
        guard let detachedAgainHandle = handle(for: intent, on: child),
              let ownerWhileDetached = ownerToken(for: intent, on: child) else {
            return
        }
        XCTAssertTrue(ownerWhileDetached === child._layoutIdentityToken)
        XCTAssertEqual(detachedAgainHandle.nativeConstant, 132, "The latest value must ride the transition")

        state.wrappedValue = 44
        XCTAssertEqual(detachedAgainHandle.nativeConstant, 44)

        parentB.append(child)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertTrue(intent.constant === state)
        XCTAssertEqual(child._layoutStateListeners.count, 1)
        XCTAssertEqual(parentB.constraintCount, 1)
        XCTAssertEqual(child.constraintCount, 0)
        guard let parentBHandle = handle(for: intent, on: child),
              let ownerToken = ownerToken(for: intent, on: child) else {
            return
        }
        XCTAssertEqual(parentBHandle.nativeConstant, 44, "The re-installed constraint must read the latest value")
        XCTAssertTrue(ownerToken === parentB._layoutIdentityToken)
    }

    func testSoloReconciliationLeavesRelativeMaterializationUntouched() async {
        initializeGTK()

        let parent = UView()
        let target = UView()
        let child = UView()
        parent.body {
            target
            child
        }
        child.leading(to: target, 12)

        guard let intent = child._layoutConstraintStore.intents.first,
              let relativeHandle = handle(for: intent, on: child) else {
            return
        }
        XCTAssertEqual(intent.kind, .relative)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutStateListeners.count, 1)
        XCTAssertEqual(child._layoutNativeOwnerTokens.count, 1)

        let sibling = UView().width(CGFloat(7))
        parent.append(sibling)
        XCTAssertEqual(parent.constraintCount, 2)
        parent.remove(sibling)

        XCTAssertTrue(
            relativeHandle === child._layoutNativeHandles[intent.replacementKey],
            "Solo reconciliation must not recreate a relative materialization"
        )
        XCTAssertTrue(relativeHandle.isActive)
        XCTAssertEqual(relativeHandle.nativeConstant, 12)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
        XCTAssertEqual(child._layoutStateListeners.count, 1)
        guard let ownerToken = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(
            ownerToken === parent._layoutIdentityToken,
            "The recorded owner token must still name the shared parent"
        )
    }

    func testRepeatedHierarchyNotificationsDoNotReinstallAParentOwnedSolo() async {
        initializeGTK()

        let parent = UView()
        let child = UView().width(CGFloat(96))
        parent.append(child)

        guard let intent = soloIntent(in: child),
              let installedHandle = handle(for: intent, on: child) else {
            return
        }
        let nativeCountAfterAttach = parent.constraintCount
        XCTAssertEqual(nativeCountAfterAttach, 1)

        parent._layoutNotifyHierarchyChanged()
        parent._layoutNotifyHierarchyChanged()
        child._layoutNotifyHierarchyChanged()

        XCTAssertTrue(
            installedHandle === child._layoutNativeHandles[intent.replacementKey],
            "A same-owner refresh must be a complete no-op"
        )
        XCTAssertTrue(installedHandle.isActive)
        XCTAssertEqual(parent.constraintCount, nativeCountAfterAttach)
        XCTAssertEqual(child.constraintCount, 0)
        XCTAssertEqual(child._layoutNativeHandles.count, 1)
        XCTAssertEqual(child._layoutNativeOwnerTokens.count, 1)
        XCTAssertEqual(child._layoutStateListeners.count, 1)
        XCTAssertEqual(intent.lifecycle, .materialized)
        guard let ownerToken = ownerToken(for: intent, on: child) else { return }
        XCTAssertTrue(ownerToken === parent._layoutIdentityToken)
    }

    func testRemoveAllAndDeapplyClearSoloOwnerTokenBookkeeping() async {
        initializeGTK()

        let parent = UView()
        let child = UView().width(CGFloat(64))
        parent.append(child)
        guard let intent = soloIntent(in: child) else { return }
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(child._layoutNativeOwnerTokens.count, 1)

        child.removeAllConstraints()

        XCTAssertEqual(intent.lifecycle, .removed)
        XCTAssertEqual(child._layoutConstraintStore.count, 0)
        XCTAssertTrue(child._layoutNativeHandles.isEmpty)
        XCTAssertTrue(child._layoutNativeOwnerTokens.isEmpty)
        XCTAssertTrue(child._layoutStateListeners.isEmpty)
        XCTAssertEqual(parent.constraintCount, 0)
        XCTAssertEqual(child.constraintCount, 0)

        let secondParent = UView()
        let secondChild = UView().height(CGFloat(33))
        secondParent.append(secondChild)
        guard let secondIntent = soloIntent(in: secondChild) else { return }
        XCTAssertEqual(secondParent.constraintCount, 1)
        XCTAssertEqual(secondChild._layoutNativeOwnerTokens.count, 1)

        secondChild.deapplyAllConstraints()

        XCTAssertEqual(secondIntent.lifecycle, .deapplied)
        XCTAssertEqual(secondChild._layoutConstraintStore.count, 1)
        XCTAssertTrue(secondChild._layoutNativeHandles.isEmpty)
        XCTAssertTrue(secondChild._layoutNativeOwnerTokens.isEmpty)
        XCTAssertTrue(secondChild._layoutStateListeners.isEmpty)
        XCTAssertEqual(secondParent.constraintCount, 0)
        XCTAssertEqual(secondChild.constraintCount, 0)

        XCTAssertTrue(
            intent.lifecycle == .removed && secondIntent.lifecycle == .deapplied,
            "removeAll must erase the record while deapply must retain deapplied semantic state"
        )
    }

    func testAbsentNativeParentAndSpecializedBoxParentBothKeepSoloSelfOwned() async {
        initializeGTK()

        // (a) True absence: no native parent at all.
        let detached = UView().width(CGFloat(96))
        guard let detachedIntent = soloIntent(in: detached),
              let detachedHandle = handle(for: detachedIntent, on: detached) else {
            return
        }
        XCTAssertNil(detached._layoutParentHost)
        XCTAssertEqual(detached.constraintCount, 1)
        XCTAssertTrue(detachedHandle.isActive)
        guard let detachedOwnerToken = ownerToken(for: detachedIntent, on: detached) else { return }
        XCTAssertTrue(detachedOwnerToken === detached._layoutIdentityToken)
        XCTAssertNil(detached._layoutLastMaterializationDiagnostic)

        // (b) A native parent exists but is a specialized GtkBox container: nil `_layoutParentHost`
        // is not synonymous with "detached". UltraGTK exposes no read-only constraint census for a
        // GtkBox (only GTKFreeView owns `constraintCount`), so non-injection is proven by the owner
        // token plus the child's own GtkConstraintLayout count.
        let stack = UVStack()
        let soloChild = UView().width(CGFloat(50))
        let superviewEdgeChild = UView().topToSuperview(2)
        stack.subviews {
            soloChild
            superviewEdgeChild
        }
        XCTAssertEqual(stack.children.count, 2, "Both views must really be native box children")

        guard let soloIntent = soloIntent(in: soloChild),
              let soloHandle = handle(for: soloIntent, on: soloChild) else {
            return
        }
        XCTAssertNil(soloChild._layoutParentHost, "The box must not resolve as a layout host")
        XCTAssertEqual(soloIntent.lifecycle, .materialized)
        XCTAssertTrue(soloHandle.isActive)
        XCTAssertEqual(soloHandle.nativeConstant, 50)
        XCTAssertEqual(soloChild.constraintCount, 1, "The solo must stay in the child's own layout")
        XCTAssertEqual(soloChild._layoutNativeHandles.count, 1)
        guard let soloOwnerToken = ownerToken(for: soloIntent, on: soloChild) else { return }
        XCTAssertTrue(
            soloOwnerToken === soloChild._layoutIdentityToken,
            "No owner token may claim the specialized container owns the solo constraint"
        )

        let superIntent = superviewEdgeChild._layoutConstraintStore.intents.first
        XCTAssertNotNil(superIntent)
        XCTAssertEqual(
            superIntent?.lifecycle,
            .pendingContext,
            "A .super edge under a box must stay pending exactly as before the correction"
        )
        XCTAssertEqual(
            superviewEdgeChild._layoutLastMaterializationDiagnostic,
            .specializedParent,
            "The specialized-parent diagnostic must still be recorded for the incompatible container"
        )
        XCTAssertTrue(superviewEdgeChild._layoutNativeHandles.isEmpty)
        XCTAssertTrue(superviewEdgeChild._layoutNativeOwnerTokens.isEmpty)
        XCTAssertEqual(superviewEdgeChild.constraintCount, 0)
    }

    func testSourceInvariantsPinParentOwnedSoloAndProtectedIdentities() throws {
        initializeGTK()

        let primitivesPath = "Sources/Kit/Views/Linux/LinuxPrimitives.swift"
        let materializerPath = "Sources/Kit/Layout/GTKLayoutConstraintMaterializer.swift"
        let primitives = try gtkLayoutTestSource(named: primitivesPath)
        let materializer = try gtkLayoutTestSource(named: materializerPath)
        let primitiveLines = gtkLayoutTestTrimmedLines(of: primitives)
        let materializerLines = gtkLayoutTestTrimmedLines(of: materializer)

        // No runtime-attachment solo refresh helper may come back.
        XCTAssertFalse(
            primitives.contains("RefreshMaterializedSoloConstraintsForRuntimeAttachment"),
            "The rejected runtime-activation refresh helper must not exist"
        )
        XCTAssertTrue(
            primitives.contains(
                "_layoutNativeOwnerTokens: [_LayoutConstraintReplacementKey: _LayoutObjectIdentityToken]"
            ),
            "The owner-token map must be declared with the exact key/value types"
        )
        // The layout-attachment path must not call any solo refresh: the protected file has no
        // solo/refresh vocabulary at all.
        XCTAssertFalse(primitives.contains("Solo"), "\(primitivesPath) must contain no solo helper")
        XCTAssertFalse(primitives.contains("solo"), "\(primitivesPath) must contain no solo helper")
        XCTAssertFalse(primitives.contains("Refresh"), "\(primitivesPath) must contain no refresh call")
        XCTAssertFalse(primitives.contains("refresh"), "\(primitivesPath) must contain no refresh call")
        XCTAssertTrue(
            gtkLayoutTestHasAdjacentLines(
                primitiveLines,
                "_layoutNativeHandles.removeAll()",
                "_layoutNativeOwnerTokens.removeAll()"
            ),
            "The deinit purge must evict owner tokens beside handles"
        )

        // Reconciliation is .solo-guarded and runs from the hierarchy refresh.
        XCTAssertTrue(materializer.contains("lifecycle == .materialized && intent.kind == .solo"))
        XCTAssertTrue(materializer.contains("func _layoutReconcileSoloNativeOwnership()"))
        XCTAssertTrue(materializer.contains("let expectedOwner = _gtkSoloNativeOwner()"))
        XCTAssertTrue(
            gtkLayoutTestHasAdjacentLines(
                materializerLines,
                "_layoutRetryConstraints()",
                "_layoutReconcileSoloNativeOwnership()"
            ),
            "Solo ownership reconciliation must run from _layoutRefreshSubtree()"
        )
        XCTAssertTrue(
            gtkLayoutTestHasAdjacentLines(
                materializerLines,
                "case .solo:",
                "parent = _gtkSoloNativeOwner()"
            ),
            "The solo branch must select the native owner instead of hard-coding self"
        )
        XCTAssertFalse(
            materializer.contains("parent = self"),
            "The frozen HEAD solo owner hard-coding must be gone"
        )

        // Owner-token bookkeeping stays beside handle bookkeeping.
        XCTAssertTrue(
            gtkLayoutTestHasAdjacentLines(
                materializerLines,
                "_layoutNativeHandles.removeValue(forKey: intent.replacementKey)",
                "_layoutNativeOwnerTokens.removeValue(forKey: intent.replacementKey)"
            ),
            "Pre-install eviction must drop the owner token beside the handle"
        )
        XCTAssertTrue(
            gtkLayoutTestHasAdjacentLines(
                materializerLines,
                "_layoutNativeHandles[intent.replacementKey] = handle",
                "_layoutNativeOwnerTokens[intent.replacementKey] = parent._layoutIdentityToken"
            ),
            "The owner token must be written only on the successful install path"
        )
        XCTAssertTrue(
            gtkLayoutTestHasAdjacentLines(
                materializerLines,
                "_layoutNativeHandles.removeValue(forKey: intent.replacementKey)?.remove()",
                "_layoutNativeOwnerTokens.removeValue(forKey: intent.replacementKey)"
            ),
            "Disposal must evict the owner token beside the handle"
        )

        // No strength transform was introduced into the GTK materializer.
        XCTAssertTrue(materializer.contains("strength: intent.strength.rawValue"))
        XCTAssertEqual(gtkLayoutTestOccurrences(materializer, "intent.strength"), 1)
        XCTAssertFalse(materializer.contains("* strength"))
        XCTAssertFalse(materializer.contains("strength *"))
        XCTAssertFalse(materializer.lowercased().contains("remap"))
        XCTAssertFalse(materializer.lowercased().contains("clamp"))
        XCTAssertTrue(materializer.contains("constant: Double(intent.constant.wrappedValue)"))

        // Protected layout files remain byte-identical to HEAD.
        XCTAssertEqual(
            try gtkLayoutTestSHA256(
                of: gtkLayoutTestLaneRoot.appendingPathComponent("Sources/Kit/Layout/PortableLayoutConstraintStore.swift")
            ),
            "2012c926248eee2e450ea49682c91a449090b781dd62053ec28721053e41ec5a",
            "PortableLayoutConstraintStore.swift must stay byte-identical to HEAD"
        )
        XCTAssertEqual(
            try gtkLayoutTestSHA256(
                of: gtkLayoutTestLaneRoot.appendingPathComponent("Sources/Kit/Layout/LayoutConstraintIntent.swift")
            ),
            "43e1bd3292b576f90829879927d471249f5b817ad9264bbd6dc42f94791c8504",
            "LayoutConstraintIntent.swift must stay byte-identical to HEAD"
        )
        let store = try gtkLayoutTestSource(named: "Sources/Kit/Layout/PortableLayoutConstraintStore.swift")
        XCTAssertTrue(
            store.contains("intent.kind != .solo"),
            "Only .solo may skip context-driven rebind, so only .solo participates in owner transition"
        )

        // Semantic strengths remain literal 750/1000.
        let portable = try gtkLayoutTestSource(named: "Sources/Kit/Layout/PortableDeclarativeConstraints.swift")
        XCTAssertTrue(portable.contains("strength: 750"))
        XCTAssertTrue(portable.contains("strength: Float = 750"))
        XCTAssertTrue(portable.contains("strength: 1000"))
        let valueType = try gtkLayoutTestSource(named: "Sources/Kit/Structs/ConstraintValueType.swift")
        XCTAssertTrue(valueType.contains("strength: Float = 1000"))
    }
}

#endif
