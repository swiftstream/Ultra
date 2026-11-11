#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import XCTest
import Ultra

final class TUIManifestSelectionTests: XCTestCase {
    func testOrdinaryImportUltraProvidesSelectedTUIViewTypes() async {
        await MainActor.run {
            let textState = State(wrappedValue: "before")
            let text = UText(textState)
            let button = UButton("increment")
            var receivedButtons: [UButton] = []
            let stack = UVStack(spacing: 0) {
                text
                button.onAction { receivedButtons.append($0) }
            }
            let root = UView { stack }
            XCTAssertTrue(root.children.first === stack)
            XCTAssertTrue(stack.children[0] === text)
            XCTAssertTrue(stack.children[1] === button)
            XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 16, rows: 4))
            XCTAssertTrue(root.retainedHitTest(x: 0, y: 0) === text)
            XCTAssertTrue(root.retainedHitTest(x: 0, y: 1) === button)
            root.feedRetainedRuntimeForTesting(Array("\u{1B}[<0;1;2M\u{1B}[<0;1;2m".utf8))
            XCTAssertTrue(root.retainedRuntimeFocusesForTesting(button))
            XCTAssertEqual(receivedButtons.count, 1)
            XCTAssertTrue(receivedButtons.first === button)

            let requestsBeforeStateChanges = root.retainedRuntimeFrameRequestsForTesting
            let framesBeforeStateChanges = root.retainedRuntimeFrameCountForTesting
            textState.wrappedValue = "intermediate"
            textState.wrappedValue = "latest"
            XCTAssertEqual(text.text, "latest")
            XCTAssertTrue(root.retainedRuntimePendingInvalidationForTesting)
            XCTAssertEqual(root.retainedRuntimeFrameRequestsForTesting, requestsBeforeStateChanges + 1)
            XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBeforeStateChanges)
            root.drainRetainedRuntimeForTesting()
            XCTAssertFalse(root.retainedRuntimePendingInvalidationForTesting)
            XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBeforeStateChanges + 1)
            XCTAssertEqual(text.text, textState.wrappedValue)

            root.resizeRetainedRuntimeForTesting(cols: 8, rows: 2)
            XCTAssertTrue(root.retainedHitTest(x: 0, y: 1) === button)
            root.feedRetainedRuntimeForTesting(Array("\u{1B}[<0;1;2M\u{1B}[<0;1;2m".utf8))
            XCTAssertEqual(receivedButtons.count, 2)
            XCTAssertTrue(receivedButtons.last === button)
            button.enabled(false)
            XCTAssertFalse(button.isEnabled)
            XCTAssertFalse(root.retainedRuntimeFocusesForTesting(button))
            button.enabled(true)
            XCTAssertTrue(button.isEnabled)
            XCTAssertFalse(root.retainedRuntimeFocusesForTesting(button))
            root.feedRetainedRuntimeForTesting([13])
            XCTAssertEqual(receivedButtons.count, 2)
            XCTAssertGreaterThan(text.statesValues.heldListeners.count, 0)
            root.dispose()
            XCTAssertEqual(text.statesValues.heldListeners.count, 0)
        }
    }

    func testWindowOwnsExactRootObject() async {
        await MainActor.run {
            let root = UView()
            let window = Window(root)
            XCTAssertTrue(window.root === root)
            XCTAssertEqual(window.appBuilderContent._windows().first === window, true)
        }
    }
}
#endif
