#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import Foundation
import XCTest
import Ultra

@MainActor
private final class TUITextBindingLifetimeProbe {
    weak var text: UText?
    weak var root: UView?
    var nestedDepthAtDispose: Int?
    var depthsAfterEnd: [Int] = []
}

final class TUIManifestSelectionTests: XCTestCase {
    func testOrdinaryImportUltraProvidesSelectedTUIViewTypes() async {
        await MainActor.run {
            let textSource = State(wrappedValue: "before")
            weak var weakMappedTextState: State<String>?
            var text: UText!
            autoreleasepool {
                let textState = textSource.map { $0 }
                weakMappedTextState = textState
                text = UText(textState)
            }
            let button = UButton("increment")
            let textView = text!
            var receivedButtons: [UButton] = []
            let stack = UVStack(spacing: 0) {
                textView
                button.onAction { receivedButtons.append($0) }
            }
            let root = UView { stack }
            XCTAssertTrue(root.children.first === stack)
            XCTAssertTrue(stack.children[0] === textView)
            XCTAssertTrue(stack.children[1] === button)
            XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 16, rows: 4))
            XCTAssertTrue(root.retainedHitTest(x: 0, y: 0) === textView)
            XCTAssertTrue(root.retainedHitTest(x: 0, y: 1) === button)
            root.feedRetainedRuntimeForTesting(Array("\u{1B}[<0;1;2M\u{1B}[<0;1;2m".utf8))
            XCTAssertTrue(root.retainedRuntimeFocusesForTesting(button))
            XCTAssertEqual(receivedButtons.count, 1)
            XCTAssertTrue(receivedButtons.first === button)

            let requestsBeforeStateChanges = root.retainedRuntimeFrameRequestsForTesting
            let framesBeforeStateChanges = root.retainedRuntimeFrameCountForTesting
            textSource.wrappedValue = "intermediate"
            textSource.wrappedValue = "latest"
            XCTAssertEqual(textView.text, "latest")
            XCTAssertTrue(root.retainedRuntimePendingInvalidationForTesting)
            XCTAssertEqual(root.retainedRuntimeFrameRequestsForTesting, requestsBeforeStateChanges + 1)
            XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBeforeStateChanges)
            root.drainRetainedRuntimeForTesting()
            XCTAssertFalse(root.retainedRuntimePendingInvalidationForTesting)
            XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBeforeStateChanges + 1)
            XCTAssertEqual(textView.text, textSource.wrappedValue)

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
            XCTAssertEqual(textView.statesValues.heldListeners.count, 0)
            root.dispose()
            XCTAssertTrue(textView.isDisposed)
            XCTAssertEqual(textView.statesValues.heldListeners.count, 0)
            XCTAssertNil(weakMappedTextState)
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

    func testInlineMappedStateSurvivesScopeAndReleasesAtExplicitDispose() async {
        await MainActor.run {
            let source = State(wrappedValue: 0)
            weak var weakMappedState: State<String>?
            var text: UText!

            autoreleasepool {
                let mappedState = source.map { "value=\($0)" }
                weakMappedState = mappedState
                text = UText(mappedState)
            }

            XCTAssertNotNil(weakMappedState)
            XCTAssertEqual(text.text, "value=0")

            source.wrappedValue = 1

            XCTAssertEqual(text.text, "value=1")
            XCTAssertNotNil(weakMappedState)

            text.dispose()

            XCTAssertTrue(text.isDisposed)
            XCTAssertNil(weakMappedState)

            source.wrappedValue = 2

            XCTAssertEqual(text.text, "value=1")
        }
    }

    func testDisposalDuringMutationEndsTheRuntimeLeaseAndAllowsLaterDrain() async {
        await MainActor.run {
            let source = State(wrappedValue: 0)
            let probe = TUITextBindingLifetimeProbe()
            weak var weakMappedState: State<String>?
            var text: UText!

            autoreleasepool {
                let mappedState = source.map { "value=\($0)" }
                weakMappedState = mappedState
                mappedState.listen { [probe] _, newValue in
                    guard newValue == "value=1" else { return }
                    MainActor.assumeIsolated {
                        probe.text?.dispose()
                    }
                }
                text = UText(mappedState)
                probe.text = text
            }

            let liveState = State(wrappedValue: "live-before")
            let liveText = UText(liveState)
            let textView = text!
            let stack = UVStack {
                textView
                liveText
            }
            let root = UView { stack }
            probe.root = root

            XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 16, rows: 4))

            source.wrappedValue = 1

            XCTAssertTrue(textView.isDisposed)
            XCTAssertEqual(textView.text, "value=0")
            XCTAssertEqual(root.retainedRuntimeStateCallbackDepthForTesting, 0)
            XCTAssertNil(weakMappedState)

            source.wrappedValue = 2
            XCTAssertEqual(textView.text, "value=0")

            root.drainRetainedRuntimeForTesting()
            XCTAssertFalse(root.retainedRuntimePendingInvalidationForTesting)

            let framesBeforeLiveChange = root.retainedRuntimeFrameCountForTesting
            liveState.wrappedValue = "live-after"

            XCTAssertEqual(liveText.text, "live-after")
            XCTAssertTrue(root.retainedRuntimePendingInvalidationForTesting)

            root.drainRetainedRuntimeForTesting()

            XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBeforeLiveChange + 1)
            XCTAssertFalse(root.retainedRuntimePendingInvalidationForTesting)
        }
    }

    func testNestedMutationPairsDisposalLeasesInLIFOOrder() async {
        await MainActor.run {
            let source = State(wrappedValue: 0)
            let probe = TUITextBindingLifetimeProbe()
            weak var weakMappedState: State<String>?
            var text: UText!

            autoreleasepool {
                let mappedState = source.map { value in
                    switch value {
                    case 0: "before"
                    case 1: "outer"
                    default: "inner"
                    }
                }
                weakMappedState = mappedState

                mappedState.listen { [probe, source] _, newValue in
                    MainActor.assumeIsolated {
                        switch newValue {
                        case "outer":
                            source.wrappedValue = 2
                        case "inner":
                            probe.nestedDepthAtDispose = probe.root?.retainedRuntimeStateCallbackDepthForTesting
                            probe.text?.dispose()
                        default:
                            break
                        }
                    }
                }

                text = UText(mappedState)
                probe.text = text

                mappedState.endTrigger { [probe] in
                    MainActor.assumeIsolated {
                        probe.depthsAfterEnd.append(
                            probe.root?.retainedRuntimeStateCallbackDepthForTesting ?? -1
                        )
                    }
                }
            }

            let liveState = State(wrappedValue: "live-before")
            let liveText = UText(liveState)
            let textView = text!
            let stack = UVStack {
                textView
                liveText
            }
            let root = UView { stack }
            probe.root = root

            XCTAssertTrue(root.attachRetainedRuntimeForTesting(cols: 16, rows: 4))

            source.wrappedValue = 1

            XCTAssertEqual(probe.nestedDepthAtDispose, 2)
            XCTAssertEqual(probe.depthsAfterEnd, [1, 0])
            XCTAssertEqual(root.retainedRuntimeStateCallbackDepthForTesting, 0)
            XCTAssertTrue(textView.isDisposed)
            XCTAssertEqual(textView.text, "before")
            XCTAssertNil(weakMappedState)

            root.drainRetainedRuntimeForTesting()
            let framesBeforeLiveChange = root.retainedRuntimeFrameCountForTesting
            liveState.wrappedValue = "live-after"
            root.drainRetainedRuntimeForTesting()

            XCTAssertEqual(root.retainedRuntimeFrameCountForTesting, framesBeforeLiveChange + 1)
            XCTAssertFalse(root.retainedRuntimePendingInvalidationForTesting)
        }
    }
}
#endif
