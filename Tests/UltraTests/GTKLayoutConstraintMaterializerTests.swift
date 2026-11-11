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

private func gtkLayoutTestSubstring(
    _ source: String,
    from startFragment: String,
    to endFragment: String
) -> String? {
    guard let start = source.range(of: startFragment),
          let end = source.range(of: endFragment, range: start.upperBound..<source.endIndex),
          start.lowerBound < end.lowerBound else {
        return nil
    }
    return String(source[start.lowerBound..<end.lowerBound])
}

private func gtkLayoutTestContainsInOrder(
    _ source: String,
    _ fragments: [String]
) -> Bool {
    var cursor = source.startIndex
    for fragment in fragments {
        guard let range = source.range(of: fragment, range: cursor..<source.endIndex) else {
            return false
        }
        cursor = range.upperBound
    }
    return true
}

private func gtkLayoutTestOccurrenceCount(of fragment: String, in source: String) -> Int {
    source.components(separatedBy: fragment).count - 1
}

@MainActor
private func gtkLayoutNativeConstraintEndpoints(
    in parent: UView
) -> [(target: OpaquePointer, source: OpaquePointer?)] {
    let manager = parent.withNativeWidget { widget in
        gtk_widget_get_layout_manager(UnsafeMutablePointer<GtkWidget>(widget))
    }
    guard let manager else { return [] }

    let constraintLayout = OpaquePointer(UnsafeMutableRawPointer(manager))
    let model = gtk_constraint_layout_observe_constraints(constraintLayout)
    defer { g_object_unref(UnsafeMutableRawPointer(model)) }

    var endpoints: [(target: OpaquePointer, source: OpaquePointer?)] = []
    let count = Int(g_list_model_get_n_items(model))
    for index in 0..<count {
        guard let item = g_list_model_get_item(model, UInt32(index)) else { continue }
        defer { g_object_unref(UnsafeMutableRawPointer(item)) }
        let constraint = OpaquePointer(UnsafeMutableRawPointer(item))
        if let target = gtk_constraint_get_target(constraint) {
            let source = gtk_constraint_get_source(constraint)
            endpoints.append((target: target, source: source))
        }
    }
    return endpoints
}

private func runGTKLayoutApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.layout.image.tests",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

@MainActor
private final class GTKLayoutWeakImageReference {
    weak var value: UImage?
}

@MainActor
final class GTKLayoutConstraintMaterializerTests: XCTestCase {
    private func initializeGTK() {
        gtk_init()
    }

    private func widgetPointer(_ view: GTKView) -> UnsafeMutablePointer<GtkWidget> {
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
        from target: any _GTKLayoutConstraintHost,
        to source: any _GTKLayoutConstraintHost,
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
        on view: any _GTKLayoutConstraintHost,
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
        on view: any _GTKLayoutConstraintHost,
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
        in view: any _GTKLayoutConstraintHost,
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

        for (strength, expectedNativeStrength) in [
            (Float(0.5), 1),
            (Float(500), 500),
            (Float(750), 750),
        ] {
            let view = UView().width(CGFloat(20) ! strength)
            guard let intent = view._layoutConstraintStore.intents.first,
                  let handle = handle(for: intent, on: view) else {
                return XCTFail("Expected normalized portable strength to materialize")
            }
            XCTAssertEqual(intent.lifecycle, .materialized)
            XCTAssertEqual(handle.nativeStrength, expectedNativeStrength)
            XCTAssertEqual(handle.strengthWasClamped, strength < 1)
        }

        for strength in [Float(1000), 1200, .infinity] {
            let view = UView().width(CGFloat(20) ! strength)
            guard let intent = view._layoutConstraintStore.intents.first,
                  let handle = handle(for: intent, on: view) else {
                return XCTFail("Expected portable maximum strength to materialize")
            }
            XCTAssertEqual(intent.lifecycle, .materialized)
            XCTAssertEqual(handle.nativeStrength, 1001001000)
            XCTAssertFalse(handle.strengthWasClamped)
            XCTAssertEqual(view.constraintCount, 1)
        }
    }

    func testPortableRequiredStrengthUsesTheExactGtkPictureHostAndParentOwner() async {
        initializeGTK()

        let image = UImage()
        let picturePointer = widgetPointer(image)
        let pictureIdentity = UInt(bitPattern: picturePointer)
        XCTAssertTrue(_GTKLayoutHostRegistry.shared.host(for: picturePointer) === image)

        image.width(CGFloat(20) ! Float(1000))
        guard let intent = soloIntent(in: image) else {
            return
        }
        XCTAssertEqual(intent.lifecycle, .pendingContext)
        XCTAssertTrue(image._layoutNativeHandles.isEmpty)
        XCTAssertTrue(image._layoutNativeOwnerTokens.isEmpty)

        let parent = UView()
        XCTAssertTrue(_GTKLayoutHostRegistry.shared.host(for: widgetPointer(parent)) === parent)
        parent.append(image)

        guard let handle = handle(for: intent, on: image),
              let owner = ownerToken(for: intent, on: image) else {
            return
        }
        XCTAssertTrue(intent === image._layoutConstraintStore.intents.first)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertTrue(handle.isActive)
        XCTAssertEqual(handle.nativeStrength, 1001001000)
        XCTAssertFalse(handle.strengthWasClamped)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertTrue(owner === parent._layoutIdentityToken)
        XCTAssertEqual(UInt(bitPattern: widgetPointer(image)), pictureIdentity)
        XCTAssertTrue(_GTKLayoutHostRegistry.shared.host(for: picturePointer) === image)
        let endpoints = gtkLayoutNativeConstraintEndpoints(in: parent)
        XCTAssertEqual(endpoints.count, 1)
        XCTAssertEqual(endpoints.first?.target, OpaquePointer(picturePointer))
        XCTAssertNil(endpoints.first?.source)
    }

    func testUImageScalarWidthAndHeightWaitForCompatibleParentAndTargetExactPicture() async {
        initializeGTK()

        let image = UImage()
        let picturePointer = widgetPointer(image)
        image.width(CGFloat(31) ! Float(1000))
        image.height(CGFloat(27) ! Float(1000))

        let intents = image._layoutConstraintStore.intents
        XCTAssertEqual(intents.count, 2)
        XCTAssertTrue(intents.allSatisfy { $0.kind == .solo })
        XCTAssertTrue(intents.allSatisfy { $0.lifecycle == .pendingContext })
        XCTAssertTrue(image._layoutNativeHandles.isEmpty)
        XCTAssertTrue(image._layoutNativeOwnerTokens.isEmpty)

        let parent = UView()
        parent.append(image)

        guard let widthIntent = intents.first(where: { $0.sourceAttribute == .width }),
              let heightIntent = intents.first(where: { $0.sourceAttribute == .height }),
              let widthHandle = handle(for: widthIntent, on: image),
              let heightHandle = handle(for: heightIntent, on: image),
              let widthOwner = ownerToken(for: widthIntent, on: image),
              let heightOwner = ownerToken(for: heightIntent, on: image) else {
            return XCTFail("Expected both UImage scalar dimensions to materialize")
        }

        XCTAssertTrue(intents.allSatisfy { $0.lifecycle == .materialized })
        XCTAssertTrue(widthHandle.isActive)
        XCTAssertTrue(heightHandle.isActive)
        XCTAssertEqual(widthHandle.nativeTargetAttribute, Int32(GTK_CONSTRAINT_ATTRIBUTE_WIDTH.rawValue))
        XCTAssertEqual(heightHandle.nativeTargetAttribute, Int32(GTK_CONSTRAINT_ATTRIBUTE_HEIGHT.rawValue))
        XCTAssertEqual(widthHandle.nativeSourceAttribute, GTKConstraintAttribute.none.rawValue)
        XCTAssertEqual(heightHandle.nativeSourceAttribute, GTKConstraintAttribute.none.rawValue)
        XCTAssertEqual(widthHandle.nativeConstant, 31)
        XCTAssertEqual(heightHandle.nativeConstant, 27)
        XCTAssertEqual(widthHandle.nativeStrength, 1001001000)
        XCTAssertEqual(heightHandle.nativeStrength, 1001001000)
        XCTAssertFalse(widthHandle.strengthWasClamped)
        XCTAssertFalse(heightHandle.strengthWasClamped)
        XCTAssertTrue(widthOwner === parent._layoutIdentityToken)
        XCTAssertTrue(heightOwner === parent._layoutIdentityToken)
        XCTAssertEqual(parent.constraintCount, 2)
        XCTAssertEqual(UInt(bitPattern: widgetPointer(image)), UInt(bitPattern: picturePointer))

        let endpoints = gtkLayoutNativeConstraintEndpoints(in: parent)
        XCTAssertEqual(endpoints.count, 2)
        XCTAssertTrue(endpoints.allSatisfy { $0.target == OpaquePointer(picturePointer) })
        XCTAssertTrue(endpoints.allSatisfy { $0.source == nil })
    }

    func testUImageRelativeAndSuperviewConstraintsTargetExactPicture() async {
        initializeGTK()

        let relativeParent = UView()
        let target = UView()
        let image = UImage()
        relativeParent.body {
            target
            image
        }
        image.leading(to: target, 11)

        guard let relativeIntent = image._layoutConstraintStore.intents.first,
              let relativeHandle = handle(for: relativeIntent, on: image) else {
            return XCTFail("Expected the UImage-to-UView relative constraint")
        }
        XCTAssertEqual(relativeIntent.kind, .relative)
        XCTAssertEqual(relativeIntent.lifecycle, .materialized)
        XCTAssertTrue(relativeHandle.isActive)
        XCTAssertEqual(relativeParent.constraintCount, 1)
        let relativeEndpoints = gtkLayoutNativeConstraintEndpoints(in: relativeParent)
        XCTAssertEqual(relativeEndpoints.count, 1)
        XCTAssertEqual(relativeEndpoints[0].target, OpaquePointer(widgetPointer(image)))
        XCTAssertEqual(relativeEndpoints[0].source, OpaquePointer(widgetPointer(target)))

        let edges = UImage().edgesToSuperview(6)
        XCTAssertEqual(edges._layoutConstraintStore.count, 4)
        XCTAssertTrue(edges._layoutConstraintStore.intents.allSatisfy { $0.lifecycle == .pendingContext })
        let edgeParent = UView()
        edgeParent.append(edges)
        XCTAssertEqual(edgeParent.constraintCount, 4)
        XCTAssertTrue(edges._layoutConstraintStore.intents.allSatisfy { $0.lifecycle == .materialized })
        let edgeEndpoints = gtkLayoutNativeConstraintEndpoints(in: edgeParent)
        XCTAssertEqual(edgeEndpoints.count, 4)
        XCTAssertTrue(edgeEndpoints.allSatisfy { $0.target == OpaquePointer(widgetPointer(edges)) })
        XCTAssertTrue(edgeEndpoints.allSatisfy { $0.source == OpaquePointer(widgetPointer(edgeParent)) })

        let centered = UImage().centerInSuperview()
        XCTAssertEqual(centered._layoutConstraintStore.count, 2)
        XCTAssertTrue(centered._layoutConstraintStore.intents.allSatisfy { $0.lifecycle == .pendingContext })
        let centerParent = UView()
        centerParent.append(centered)
        XCTAssertEqual(centerParent.constraintCount, 2)
        XCTAssertTrue(centered._layoutConstraintStore.intents.allSatisfy { $0.lifecycle == .materialized })
        let centerEndpoints = gtkLayoutNativeConstraintEndpoints(in: centerParent)
        XCTAssertEqual(centerEndpoints.count, 2)
        XCTAssertTrue(centerEndpoints.allSatisfy { $0.target == OpaquePointer(widgetPointer(centered)) })
        XCTAssertTrue(centerEndpoints.allSatisfy { $0.source == OpaquePointer(widgetPointer(centerParent)) })
    }

    func testUImageStateDimensionUses750AndSurvivesParentDetachAndReparent() async {
        initializeGTK()

        let state = State(wrappedValue: CGFloat(84))
        let image = UImage().height(state)
        guard let intent = image._layoutConstraintStore.intents.first else {
            return XCTFail("Expected the UImage State-backed height intent")
        }
        let intentID = intent.id
        let replacementKey = intent.replacementKey
        XCTAssertEqual(intent.sourceAttribute, .height)
        XCTAssertTrue(intent.constant === state)
        XCTAssertEqual(intent.strength.rawValue, 750)
        XCTAssertEqual(intent.lifecycle, .pendingContext)
        XCTAssertTrue(image._layoutNativeHandles.isEmpty)
        XCTAssertTrue(image._layoutNativeOwnerTokens.isEmpty)
        XCTAssertTrue(image._layoutStateListeners.isEmpty)

        let parentA = UView()
        parentA.append(image)
        guard let handleA = handle(for: intent, on: image),
              let ownerA = ownerToken(for: intent, on: image) else {
            return XCTFail("Expected State dimension to materialize under parent A")
        }
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(handleA.nativeConstant, 84)
        XCTAssertEqual(handleA.nativeStrength, 750)
        XCTAssertTrue(intent.constant === state)
        XCTAssertTrue(ownerA === parentA._layoutIdentityToken)
        XCTAssertEqual(image._layoutStateListeners.count, 1)
        XCTAssertEqual(parentA.constraintCount, 1)

        state.wrappedValue = 113
        XCTAssertTrue(handleA === image._layoutNativeHandles[replacementKey])
        XCTAssertEqual(handleA.nativeConstant, 113)
        XCTAssertEqual(handleA.nativeStrength, 750)
        XCTAssertEqual(image._layoutStateListeners.count, 1)

        parentA.remove(image)
        XCTAssertFalse(handleA.isActive)
        XCTAssertEqual(intent.lifecycle, .pendingContext)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.replacementKey, replacementKey)
        XCTAssertTrue(intent.constant === state)
        XCTAssertTrue(image._layoutNativeHandles.isEmpty)
        XCTAssertTrue(image._layoutNativeOwnerTokens.isEmpty)
        XCTAssertTrue(image._layoutStateListeners.isEmpty)
        XCTAssertEqual(parentA.constraintCount, 0)

        state.wrappedValue = 139
        XCTAssertTrue(image._layoutNativeHandles.isEmpty)

        let parentB = UView()
        parentB.append(image)
        guard let handleB = handle(for: intent, on: image),
              let ownerB = ownerToken(for: intent, on: image) else {
            return XCTFail("Expected the same State dimension to retry under parent B")
        }
        XCTAssertTrue(intent === image._layoutConstraintStore.intents.first)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.replacementKey, replacementKey)
        XCTAssertTrue(intent.constant === state)
        XCTAssertEqual(handleB.nativeConstant, 139)
        XCTAssertEqual(handleB.nativeStrength, 750)
        XCTAssertTrue(handleB.isActive)
        XCTAssertFalse(handleB === handleA)
        XCTAssertTrue(ownerB === parentB._layoutIdentityToken)
        XCTAssertEqual(image._layoutStateListeners.count, 1)
        XCTAssertEqual(parentB.constraintCount, 1)
    }

    func testWeakGtkLayoutHostRegistryCleansUpExactWidgetPointer() async {
        initializeGTK()

        let reference = GTKLayoutWeakImageReference()
        var pointer: UnsafeMutablePointer<GtkWidget>!
        do {
            let image = UImage()
            reference.value = image
            pointer = widgetPointer(image)
            XCTAssertTrue(_GTKLayoutHostRegistry.shared.host(for: pointer) === image)
        }

        XCTAssertNil(reference.value, "The registry must not retain a GTK host")
        XCTAssertNil(_GTKLayoutHostRegistry.shared.host(for: pointer))
    }

    func testRemovingUImageRelativeTargetDisposesAndPreservesTheSameIntent() async {
        initializeGTK()

        let state = State(wrappedValue: CGFloat(8))
        let parent = UView()
        let target = UImage()
        let dependent = UView()
        parent.body {
            target
            dependent
        }
        dependent.leading(to: target, state)

        guard let intent = dependent._layoutConstraintStore.intents.first,
              let oldHandle = dependent._layoutNativeHandles[intent.replacementKey]
        else {
            return XCTFail("Expected a materialized UImage-target constraint")
        }
        let intentID = intent.id
        let intentRelation = intent.relation
        let replacementKey = intent.replacementKey
        XCTAssertEqual(intent.destination, target._layoutTargetIdentity)
        XCTAssertTrue(_GTKLayoutHostRegistry.shared.host(for: widgetPointer(target)) === target)
        XCTAssertTrue(intent.constant === state)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertTrue(oldHandle.isActive)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertTrue(
            dependent._layoutNativeOwnerTokens[intent.replacementKey] === parent._layoutIdentityToken
        )
        XCTAssertEqual(dependent._layoutStateListeners.count, 1)
        let endpoints = gtkLayoutNativeConstraintEndpoints(in: parent)
        XCTAssertEqual(endpoints.count, 1)
        XCTAssertEqual(endpoints[0].target, OpaquePointer(widgetPointer(dependent)))
        XCTAssertEqual(endpoints[0].source, OpaquePointer(widgetPointer(target)))

        parent.remove(target)

        XCTAssertFalse(oldHandle.isActive)
        XCTAssertEqual(intent.lifecycle, .pendingTarget)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.relation, intentRelation)
        XCTAssertEqual(intent.replacementKey, replacementKey)
        XCTAssertTrue(intent === dependent._layoutConstraintStore.intents.first)
        XCTAssertTrue(intent.constant === state)
        XCTAssertTrue(dependent._layoutNativeHandles.isEmpty)
        XCTAssertTrue(dependent._layoutNativeOwnerTokens.isEmpty)
        XCTAssertTrue(dependent._layoutStateListeners.isEmpty)
        XCTAssertEqual(parent.constraintCount, 0)

        state.wrappedValue = 19
        XCTAssertTrue(dependent._layoutNativeHandles.isEmpty)

        parent.append(target)

        guard let newHandle = dependent._layoutNativeHandles[intent.replacementKey] else {
            return XCTFail("Expected the same object-target intent to retry")
        }
        XCTAssertFalse(newHandle === oldHandle)
        XCTAssertEqual(newHandle.nativeConstant, 19)
        XCTAssertTrue(newHandle.isActive)
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertEqual(intent.id, intentID)
        XCTAssertEqual(intent.relation, intentRelation)
        XCTAssertEqual(intent.replacementKey, replacementKey)
        XCTAssertTrue(intent.constant === state)
        XCTAssertEqual(dependent._layoutStateListeners.count, 1)
        XCTAssertEqual(dependent._layoutNativeOwnerTokens.count, 1)
        XCTAssertEqual(parent.constraintCount, 1)
    }

    func testTaggedUImageResolvesAsAGtkLayoutTarget() async {
        initializeGTK()

        let parent = UView()
        let dependent = UView().leading(to: 42, 5)
        let target = UImage().tag(42)
        parent.body {
            dependent
            target
        }

        guard let intent = dependent._layoutConstraintStore.intents.first,
              let handle = handle(for: intent, on: dependent) else {
            return XCTFail("Expected the tagged UImage target to materialize")
        }
        XCTAssertEqual(intent.lifecycle, .materialized)
        XCTAssertTrue(handle.isActive)
        XCTAssertEqual(parent.constraintCount, 1)
        XCTAssertEqual(dependent._layoutStateListeners.count, 1)
        let endpoints = gtkLayoutNativeConstraintEndpoints(in: parent)
        XCTAssertEqual(endpoints.count, 1)
        XCTAssertEqual(endpoints[0].target, OpaquePointer(widgetPointer(dependent)))
        XCTAssertEqual(endpoints[0].source, OpaquePointer(widgetPointer(target)))
    }

    func testUImageStructuralParentsDiagnoseAndCompatibleParentsRetry() async {
        initializeGTK()

        let stackImage = UImage().width(CGFloat(44) ! Float(1000))
        let stack = UVStack()
        stack.subviews { stackImage }
        let stackIntent = stackImage._layoutConstraintStore.intents[0]
        XCTAssertEqual(stackIntent.lifecycle, .pendingContext)
        XCTAssertEqual(stackImage._layoutLastMaterializationDiagnostic, .specializedParent)
        XCTAssertTrue(stackImage._layoutNativeHandles.isEmpty)
        XCTAssertTrue(stackImage._layoutNativeOwnerTokens.isEmpty)
        stack.remove(stackImage)
        XCTAssertEqual(stackIntent.lifecycle, .pendingContext)
        XCTAssertTrue(stackImage._layoutNativeHandles.isEmpty)
        XCTAssertTrue(stackImage._layoutNativeOwnerTokens.isEmpty)
        let stackRetryParent = UView()
        stackRetryParent.append(stackImage)
        XCTAssertEqual(stackIntent.lifecycle, .materialized)
        XCTAssertEqual(stackImage._layoutLastMaterializationDiagnostic, nil)
        XCTAssertEqual(stackRetryParent.constraintCount, 1)

        let scrollImage = UImage().width(CGFloat(45) ! Float(1000))
        let scroll = UScrollView()
        scroll.body { scrollImage }
        let scrollIntent = scrollImage._layoutConstraintStore.intents[0]
        XCTAssertEqual(scrollIntent.lifecycle, .pendingContext)
        XCTAssertEqual(scrollImage._layoutLastMaterializationDiagnostic, .nonFreeParent)
        XCTAssertTrue(scrollImage._layoutNativeHandles.isEmpty)
        XCTAssertTrue(scrollImage._layoutNativeOwnerTokens.isEmpty)
        scroll.body {
            // Removing the one document publishes the native detach before layout retry.
        }
        XCTAssertEqual(scrollIntent.lifecycle, .pendingContext)
        XCTAssertTrue(scrollImage._layoutNativeHandles.isEmpty)
        XCTAssertTrue(scrollImage._layoutNativeOwnerTokens.isEmpty)
        let scrollRetryParent = UView()
        scrollRetryParent.append(scrollImage)
        XCTAssertEqual(scrollIntent.lifecycle, .materialized)
        XCTAssertEqual(scrollImage._layoutLastMaterializationDiagnostic, nil)
        XCTAssertEqual(scrollRetryParent.constraintCount, 1)

        let windowImage = UImage().width(CGFloat(46) ! Float(1000))
        let status = runGTKLayoutApp { application in
            let window = Window { windowImage }
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            let windowIntent = windowImage._layoutConstraintStore.intents[0]
            XCTAssertEqual(windowIntent.lifecycle, .pendingContext)
            XCTAssertEqual(windowImage._layoutLastMaterializationDiagnostic, .nonFreeParent)
            XCTAssertTrue(windowImage._layoutNativeHandles.isEmpty)
            XCTAssertTrue(windowImage._layoutNativeOwnerTokens.isEmpty)

            window._teardownGTKHierarchy()
            XCTAssertEqual(windowIntent.lifecycle, .pendingContext)
            XCTAssertTrue(windowImage._layoutNativeHandles.isEmpty)
            XCTAssertTrue(windowImage._layoutNativeOwnerTokens.isEmpty)

            let windowRetryParent = UView()
            windowRetryParent.append(windowImage)
            XCTAssertEqual(windowIntent.lifecycle, .materialized)
            XCTAssertEqual(windowImage._layoutLastMaterializationDiagnostic, nil)
            XCTAssertEqual(windowRetryParent.constraintCount, 1)
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testHierarchyNotificationsPreserveRuntimeAttachAndDetachOrdering() throws {
        let primitives = try gtkLayoutTestSource(named: "Sources/Kit/Views/Linux/LinuxPrimitives.swift")
        let scroll = try gtkLayoutTestSource(named: "Sources/Kit/Views/Linux/LinuxScrollView.swift")
        let window = try gtkLayoutTestSource(named: "Sources/Kit/Controllers/LinuxWindow.swift")

        let stackSource = try XCTUnwrap(
            gtkLayoutTestSubstring(
                primitives,
                from: "open class UStackView: GTKBox {",
                to: "open class UVStack: UStackView {"
            )
        )
        let stackAppend = try XCTUnwrap(
            gtkLayoutTestSubstring(
                stackSource,
                from: "public override func _didAppendChild(_ child: GTKView) {",
                to: "public override func _didRemoveChild(_ child: GTKView) {"
            )
        )
        let stackRemove = try XCTUnwrap(
            gtkLayoutTestSubstring(
                stackSource,
                from: "public override func _didRemoveChild(_ child: GTKView) {",
                to: "private func applyDesiredConfiguration() {"
            )
        )
        XCTAssertTrue(
            gtkLayoutTestContainsInOrder(
                stackAppend,
                ["attachable._attachGTKRuntime(attachedRuntime)", "_layoutNotifyHierarchyChanged()"]
            ),
            "Stack insertion must retain runtime attach before layout notification"
        )
        XCTAssertEqual(gtkLayoutTestOccurrenceCount(of: "_attachGTKRuntime(", in: stackAppend), 1)
        XCTAssertTrue(
            gtkLayoutTestContainsInOrder(
                stackRemove,
                ["attachable._detachGTKRuntime()", "_layoutNotifyHierarchyChanged()"]
            ),
            "Stack removal must retain runtime detach before layout notification"
        )
        XCTAssertEqual(gtkLayoutTestOccurrenceCount(of: "_detachGTKRuntime()", in: stackRemove), 1)

        let scrollSet = try XCTUnwrap(
            gtkLayoutTestSubstring(
                scroll,
                from: "public override func _didSetChild(_ child: GTKView) {",
                to: "public override func _didRemoveChild(_ child: GTKView) {"
            )
        )
        let scrollRemove = try XCTUnwrap(
            gtkLayoutTestSubstring(
                scroll,
                from: "public override func _didRemoveChild(_ child: GTKView) {",
                to: "deinit {"
            )
        )
        XCTAssertTrue(
            gtkLayoutTestContainsInOrder(
                scrollSet,
                ["currentDocument = child", "_attachGTKRuntime(attachedRuntime)", "_layoutNotifyHierarchyChanged()"]
            ),
            "Scroll insertion must keep document publication and runtime attach before layout notification"
        )
        XCTAssertEqual(gtkLayoutTestOccurrenceCount(of: "_attachGTKRuntime(", in: scrollSet), 1)
        XCTAssertTrue(
            gtkLayoutTestContainsInOrder(
                scrollRemove,
                ["_detachGTKRuntime()", "currentDocument = nil", "_layoutNotifyHierarchyChanged()"]
            ),
            "Scroll removal must keep runtime detach and document clearing before layout notification"
        )
        XCTAssertEqual(gtkLayoutTestOccurrenceCount(of: "_detachGTKRuntime()", in: scrollRemove), 1)

        let windowInstall = try XCTUnwrap(
            gtkLayoutTestSubstring(
                window,
                from: "package func _installGTKHierarchy(",
                to: "package func _observeNextGTKConfigurationPublicationCompletionForTesting("
            )
        )
        let windowTeardown = try XCTUnwrap(
            gtkLayoutTestSubstring(
                window,
                from: "package func _teardownGTKHierarchy() {",
                to: "private func size("
            )
        )
        XCTAssertTrue(
            gtkLayoutTestContainsInOrder(
                windowInstall,
                ["nativeWindow.setChild(rootView)", "_layoutNotifyHierarchyChanged()", "_attachGTKRuntime(runtime)"]
            ),
            "Window installation must set the native child, notify layout, then attach runtime"
        )
        XCTAssertEqual(gtkLayoutTestOccurrenceCount(of: "_attachGTKRuntime(", in: windowInstall), 1)
        XCTAssertTrue(
            gtkLayoutTestContainsInOrder(
                windowTeardown,
                ["_detachGTKRuntime()", "nativeWindow?.setChild(nil)", "_layoutNotifyHierarchyChanged()", "retainedRoot = nil"]
            ),
            "Window teardown must detach runtime and native root before layout notification and release"
        )
        XCTAssertEqual(gtkLayoutTestOccurrenceCount(of: "_detachGTKRuntime()", in: windowTeardown), 1)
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
        XCTAssertEqual(handle.nativeStrength, 1001001000)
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
        XCTAssertEqual(parentOwnedHandle.nativeStrength, 1001001000)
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

    func testSourceInvariantsPinGeneralizedHostsStrengthAndTask01State() throws {
        initializeGTK()

        let primitivesPath = "Sources/Kit/Views/Linux/LinuxPrimitives.swift"
        let materializerPath = "Sources/Kit/Layout/GTKLayoutConstraintMaterializer.swift"
        let primitives = try gtkLayoutTestSource(named: primitivesPath)
        let materializer = try gtkLayoutTestSource(named: materializerPath)
        let imageSource = try gtkLayoutTestSource(named: "Sources/Kit/Views/Linux/LinuxImageView.swift")
        let primitiveLines = gtkLayoutTestTrimmedLines(of: primitives)
        let materializerLines = gtkLayoutTestTrimmedLines(of: materializer)

        // LinuxPrimitives keeps the layout-host fields and reconciles a target before removal.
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
                "guard let target = child as? any _GTKLayoutConstraintHost else { return }",
                "_layoutReconcileDependents(beforeRemoving: target)"
            ),
            "A GTK layout-host child must be reconciled before native removal"
        )

        // UView and UImage use the same internal role and exact native GTKView identity.
        XCTAssertTrue(
            materializer.contains("internal protocol _GTKLayoutConstraintHost: _LayoutConstraintHost")
        )
        XCTAssertTrue(materializer.contains("var _gtkLayoutView: GTKView { get }"))
        XCTAssertTrue(materializer.contains("weak var host: (any _GTKLayoutConstraintHost)?"))
        XCTAssertTrue(materializer.contains("entries[_nativeKey(host._gtkLayoutView)]"))
        XCTAssertTrue(materializer.contains("target: _gtkLayoutView"))
        XCTAssertTrue(imageSource.contains("extension UImage: _GTKLayoutConstraintHost"))
        XCTAssertTrue(
            materializer.contains(
                "func _layoutReconcileDependents(beforeRemoving target: any _GTKLayoutConstraintHost)"
            )
        )
        for unrelatedHost in ["UButton", "UText", "UTextField", "UStackView"] {
            XCTAssertFalse(
                materializer.contains("extension \(unrelatedHost): _GTKLayoutConstraintHost"),
                "\(unrelatedHost) must not be promoted to a GTK layout host"
            )
            XCTAssertFalse(
                imageSource.contains("extension \(unrelatedHost): _GTKLayoutConstraintHost"),
                "The UImage implementation must not promote \(unrelatedHost)"
            )
        }

        // UView solo owner reconciliation stays .solo-guarded and runs after retry.
        XCTAssertTrue(materializer.contains("lifecycle == .materialized && intent.kind == .solo"))
        XCTAssertTrue(materializer.contains("func _layoutReconcileSoloNativeOwnership()"))
        XCTAssertTrue(materializer.contains("let expectedOwner = _gtkSoloNativeOwner(for: self)"))
        XCTAssertTrue(
            gtkLayoutTestHasAdjacentLines(
                materializerLines,
                "host._layoutRetryConstraints()",
                "(host as? UView)?._layoutReconcileSoloNativeOwnership()"
            ),
            "Solo ownership reconciliation must follow retry during subtree refresh"
        )
        XCTAssertTrue(
            gtkLayoutTestHasAdjacentLines(
                materializerLines,
                "case .solo:",
                "parentHost = _gtkSoloNativeOwner(for: self)"
            ),
            "The solo branch must select the generalized native owner"
        )
        XCTAssertFalse(
            materializer.contains("parent = self"),
            "The solo owner must not be hard-coded to the declaring host"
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
                "_layoutNativeOwnerTokens[intent.replacementKey] = parentHost._layoutIdentityToken"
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

        // The portable ceiling maps to native REQUIRED, while sub-1000 stays normalized.
        XCTAssertTrue(materializer.contains("strength < 1000 ? .normalized(strength) : .required"))
        XCTAssertTrue(materializer.contains("nativeStrength: .required"))
        XCTAssertTrue(materializer.contains("!strength.isNaN, strength > 0"))
        XCTAssertFalse(materializer.contains("UImage"), "Strength lowering must not special-case UImage")
        XCTAssertTrue(materializer.contains("constant: Double(intent.constant.wrappedValue)"))

        let protectedGTKConstraint = gtkLayoutTestLaneRoot
            .deletingLastPathComponent()
            .appendingPathComponent("UltraGTK/Sources/UltraGTK/GTKConstraint.swift")
        XCTAssertEqual(
            try gtkLayoutTestSHA256(of: protectedGTKConstraint),
            "f6e2eecc8f8466ae1246a454021715e28a4f5e83294dc250dc1ee230e3d1272c",
            "Backend-direct GTKConstraint.swift must remain byte-identical to Plan 02"
        )

        // Task 01's reviewed parent-context capability and intent transition remain intact.
        XCTAssertEqual(
            try gtkLayoutTestSHA256(
                of: gtkLayoutTestLaneRoot.appendingPathComponent("Sources/Kit/Layout/PortableLayoutConstraintStore.swift")
            ),
            "c527f7af1fc7bc005d7636e68ae08068667982e4e1ca5df2ad31883fe7055c85",
            "PortableLayoutConstraintStore.swift must match the reviewed Task 01 postimage"
        )
        XCTAssertEqual(
            try gtkLayoutTestSHA256(
                of: gtkLayoutTestLaneRoot.appendingPathComponent("Sources/Kit/Layout/LayoutConstraintIntent.swift")
            ),
            "bc1000d80ea0a94eb8484d5a7e64ae693feb953604bda0a94c8d0d84e005afef",
            "LayoutConstraintIntent.swift must match the reviewed Task 01 postimage"
        )
        let store = try gtkLayoutTestSource(named: "Sources/Kit/Layout/PortableLayoutConstraintStore.swift")
        XCTAssertTrue(
            store.contains("intent.kind != .solo || host._layoutSoloMaterializationRequiresParentContext"),
            "Task 01 keeps parent-independent solo behavior while opting in contextual hosts"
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
