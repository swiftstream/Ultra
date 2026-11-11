import XCTest
@testable import UltraTUIRuntime

private final class LifecycleNative: NativeAdapter {
    let hostProfile = "test-native"
    var columns: UInt16 = 12
    var rows: UInt16 = 4
    private var sequence = 0

    private func receipt(_ operation: String) -> NativeReceipt {
        sequence += 1
        return NativeReceipt(sequence: sequence, operation: operation, succeeded: true)
    }
    func classifyCapture() -> (CaptureClassification, NativeReceipt) { (.posixTTY, receipt("classify")) }
    func acquireRestorationDescriptor() -> (Int32?, NativeReceipt) { (0, receipt("acquire-fd")) }
    func captureTermios() -> (TermiosSnapshot?, NativeReceipt) { (TermiosSnapshot(digest: "termios", raw: [1]), receipt("capture-termios")) }
    func captureWindowSize() -> (WindowSizeSnapshot?, NativeReceipt) { (WindowSizeSnapshot(columns: columns, rows: rows), receipt("capture-window")) }
    func createSelfPipe() -> (SelfPipeEndpoints?, NativeReceipt) { (SelfPipeEndpoints(readFD: 10, writeFD: 11), receipt("self-pipe")) }
    func snapshotSignal(_ signal: SignalKind) -> (SigactionSnapshot?, NativeReceipt) {
        (SigactionSnapshot(signal: signal, digest: "inherited-\(signal.rawValue)", raw: [1], isDefaultDisposition: false), receipt("snapshot-\(signal.rawValue)"))
    }
    func installSignalBridge(_ signal: SignalKind) -> NativeReceipt { receipt("install-\(signal.rawValue)") }
    func restoreSignal(_ signal: SignalKind, snapshot: SigactionSnapshot) -> NativeReceipt { receipt("restore-\(signal.rawValue)") }
    func applyEpochTermios(baseline: TermiosSnapshot) -> NativeReceipt { receipt("apply-termios") }
    func restoreTermios(baseline: TermiosSnapshot) -> NativeReceipt { receipt("restore-termios") }
    func writeControlBytes(_ bytes: [UInt8], label: String) -> NativeReceipt { receipt("write-\(label)") }
    func closeDescriptor(_ descriptor: Int32, label: String) -> NativeReceipt { receipt("close-\(label)") }
    func latestWindowSize() -> (WindowSizeSnapshot?, NativeReceipt) { (WindowSizeSnapshot(columns: columns, rows: rows), receipt("latest-window")) }
    func drainNotifications() -> [SessionNotification] { [] }
    func selfSignal(_ signal: SignalKind) -> NativeReceipt { receipt("signal-\(signal.rawValue)") }
    func queryNativeEquality(termios baselineTermios: TermiosSnapshot, window baselineWindow: WindowSizeSnapshot) -> (TerminalEqualityQuery, NativeReceipt) {
        (.equal(true), receipt("native-equality"))
    }
    func recordSessionBookkeeping() -> (String, NativeReceipt) { ("test-session", receipt("bookkeeping")) }
}

@MainActor
private final class RuntimeTestNode: TUIRetainedNode {
    let tuiIdentity = TUIIdentity()
    var tuiChildren: [any TUIRetainedNode] = []
    weak var tuiParent: (any TUIRetainedNode)?
    var tuiFrame = TUIFrame()
    var tuiText: String?
    var tuiIntrinsicHeight = 1
    var tuiFocusable = false
    var tuiEnabled = true
    var tuiDisposed = false
    weak var retainedRuntime: TUIRuntime?
    var activated = 0

    init(_ text: String? = nil) { tuiText = text }
    func layout(in frame: TUIFrame) { tuiFrame = frame }
    func tuiSetRuntime(_ runtime: TUIRuntime?) {
        retainedRuntime = runtime
        tuiChildren.forEach { $0.tuiSetRuntime(runtime) }
    }
    func tuiActivate() { activated += 1 }
}

final class TUIRuntimeTests: XCTestCase {
    func testUnicodeDataAndWidthAreLoadedFromPackageResources() throws {
        let data = try Unicode17Data.bundled()
        let service = WidthService(data: data)
        XCTAssertEqual(service.width(of: [0x41]), 1)
        XCTAssertEqual(service.width(of: [0x1F600]), 2)
        XCTAssertGreaterThan(data.emoji17FullyQualified.count, 0)
    }

    func testParserPreservesCandidate09TextAndEnterEvents() {
        let parser = Parser()
        XCTAssertEqual(parser.feed(Array("hello".utf8)).events, [.text("h"), .text("e"), .text("l"), .text("l"), .text("o")])
        XCTAssertEqual(parser.feed([13]).events, [.key(.enter, modifiers: [], phase: .press)])
    }

    func testParserDecodesSGRPointerCellAndRelease() throws {
        let parser = Parser()
        let press = parser.feed(Array("\u{1B}[<0;3;2M".utf8)).events
        guard case .pointer(let down) = try XCTUnwrap(press.first) else { return XCTFail("expected pointer press") }
        XCTAssertEqual(down.button, .left)
        XCTAssertEqual(down.action, .press)
        XCTAssertEqual(down.cell, ParserCell(x: 2, y: 1))
        let release = parser.feed(Array("\u{1B}[<0;3;2m".utf8)).events
        guard case .pointer(let up) = try XCTUnwrap(release.first) else { return XCTFail("expected pointer release") }
        XCTAssertEqual(up.action, .release)
        XCTAssertEqual(up.cell, down.cell)
    }

    func testStateCallbackFencesFrameDrainAndCoalescesInvalidation() async throws {
        try await MainActor.run {
            let root = RuntimeTestNode("ready")
            let runtime = try XCTUnwrap(TUIRuntime(root: root, viewport: Viewport(cols: 12, rows: 4)))
            XCTAssertNotNil(try runtime.drain())
            let initialRequests = runtime.scheduledFrameRequests
            runtime.beginSynchronousStateCallback()
            runtime.applyStateValueChange { root.tuiText = "updated" }
            runtime.applyStateValueChange { root.tuiText = "latest" }
            XCTAssertNil(try runtime.drain())
            XCTAssertEqual(runtime.scheduledFrameRequests, initialRequests + 1)
            runtime.endSynchronousStateCallback()
            let frame = try XCTUnwrap(runtime.drain())
            XCTAssertFalse(frame.encodedFullRedrawBytes.isEmpty)
            XCTAssertTrue(runtime.hitTest(x: 0, y: 0) === root)
        }
    }

    func testFocusAndKeyboardActivationKeepExactNodeIdentity() async throws {
        try await MainActor.run {
            let root = RuntimeTestNode()
            let button = RuntimeTestNode("go")
            button.tuiFocusable = true
            root.tuiChildren = [button]
            button.tuiParent = root
            let runtime = try XCTUnwrap(TUIRuntime(root: root, viewport: Viewport(cols: 8, rows: 2)))
            XCTAssertNotNil(try runtime.drain())
            runtime.focus(button)
            runtime.send(.key(.enter, modifiers: [], phase: .press))
            XCTAssertEqual(button.activated, 1)
            XCTAssertEqual(runtime.focusedNodeIdentity, button.tuiIdentity)
        }
    }

    func testP06ClipsWideGlyphsAndReportsDamageAndEncodedRedraw() async throws {
        try await MainActor.run {
            let unicode = try Unicode17Data.bundled()
            let clippedScene = SceneObject(
                id: "clipped-wide",
                rect: Rect(0, 0, 3, 1),
                clips: [ClipSpec(id: "left-cell", rect: Rect(0, 0, 1, 1))],
                text: [0x754C]
            )
            let clippedComposition = P06Compositor.compose(
                objects: [clippedScene],
                viewport: Viewport(cols: 3, rows: 1),
                service: WidthService(data: unicode)
            )
            XCTAssertEqual(clippedComposition.cells[0][0].kind, .empty)
            XCTAssertEqual(clippedComposition.cells[0][1].kind, .empty)

            let root = RuntimeTestNode("界Z")
            let runtime = try XCTUnwrap(TUIRuntime(root: root, viewport: Viewport(cols: 1, rows: 1)))
            let clipped = try XCTUnwrap(runtime.drain())
            XCTAssertEqual(clipped.visibleHitMap, [[root.tuiIdentity.rawValue]])
            XCTAssertEqual(clipped.cellSnapshot[0][0].kind, .head)
            XCTAssertTrue(clipped.damage.isEmpty || clipped.damage == [Coord(row: 0, col: 0)])
            XCTAssertFalse(clipped.encodedFullRedrawBytes.isEmpty)

            runtime.resize(to: Viewport(cols: 4, rows: 1))
            root.tuiText = "界Z"
            runtime.viewTreeDidChange()
            let widened = try XCTUnwrap(runtime.drain())
            XCTAssertEqual(widened.cellSnapshot[0][0].kind, .head)
            XCTAssertEqual(widened.cellSnapshot[0][1].kind, .continuation)
            XCTAssertTrue(widened.damage.contains(Coord(row: 0, col: 0)))
            XCTAssertFalse(widened.encodedFullRedrawBytes.isEmpty)
        }
    }

    func testP04SuspendResumeRestoresThenReacquiresBeforeFinalTeardown() throws {
        let native = LifecycleNative()
        let session = TerminalSession(native: native)
        try session.start()
        XCTAssertEqual(session.state, .active)
        XCTAssertEqual(session.handleNotification(.sigtstp), .suspendRequested)
        XCTAssertEqual(session.state, .suspended)
        XCTAssertEqual(session.handleNotification(.sigcont), .resumeCompleted)
        XCTAssertEqual(session.state, .active)
        let result = session.finalTeardown(reason: .ownerClose)
        XCTAssertTrue(result.clean)
        XCTAssertEqual(result.evidence.finalState, .closed)
        XCTAssertTrue(result.evidence.transitions.contains { $0.action.contains("restore") })
    }
}
