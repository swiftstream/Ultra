#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import UltraTUIRuntime

@MainActor
extension UView: TUIRetainedNode {
    package var tuiChildren: [any TUIRetainedNode] { children }
    package var tuiParent: (any TUIRetainedNode)? { parent }
    package var tuiText: String? { retainedText }
    package var tuiIntrinsicHeight: Int { retainedIntrinsicHeight }
    package var tuiFocusable: Bool { retainedFocusable }
    package var tuiEnabled: Bool { retainedEnabled }
    package var tuiDisposed: Bool { isDisposed }
    package var tuiLayoutCommands: [TUILayoutConstraintCommand] { _layoutCommandsForRuntime() }
    package var tuiLayoutBehavior: TUILayoutBehavior {
        if let stack = self as? UStackView { return .verticalStack(spacing: stack.spacing) }
        return .free
    }
    package var tuiLayoutPreferredWidth: Int? {
        retainedText == nil && children.isEmpty ? 1 : nil
    }
    package var tuiLayoutPreferredHeight: Int? {
        retainedText == nil && children.isEmpty ? retainedIntrinsicHeight : nil
    }

    package func tuiSetRuntime(_ runtime: TUIRuntime?) {
        if let runtime, let current = retainedRuntime {
            precondition(current === runtime, "a retained U* object cannot move between live runtimes")
        }
        retainedRuntime = runtime
        children.forEach { $0.tuiSetRuntime(runtime) }
    }

    package func tuiActivate() {
        retainedActivate()
    }
}

@MainActor
extension UView {
    package func beginStateMutation() {
        retainedRuntime?.beginSynchronousStateCallback()
    }

    package func endStateMutation() {
        retainedRuntime?.endSynchronousStateCallback()
    }

    package func applyStateMutation(_ body: () -> Void) {
        if let retainedRuntime {
            retainedRuntime.applyStateValueChange(body)
        } else {
            body()
        }
    }

    package func retainedHitTest(x: Int, y: Int) -> UView? {
        retainedRuntime?.hitTest(x: x, y: y) as? UView
    }

    package func attachRetainedRuntimeForTesting(cols: Int, rows: Int) -> Bool {
        guard retainedRuntime == nil,
              let runtime = TUIRuntime(root: self, viewport: Viewport(cols: cols, rows: rows)) else { return false }
        retainedRuntime = runtime
        guard (try? runtime.drain()) != nil else { return false }
        Task { @MainActor [runtime] in
            withExtendedLifetime(runtime) {}
        }
        return true
    }

    package func resizeRetainedRuntimeForTesting(cols: Int, rows: Int) {
        retainedRuntime?.resize(to: Viewport(cols: cols, rows: rows))
        _ = try? retainedRuntime?.drain()
    }

    package func feedRetainedRuntimeForTesting(_ bytes: [UInt8]) {
        let parser = Parser()
        var offset = 0
        while offset < bytes.count {
            let result = parser.feed(Array(bytes[offset...]))
            offset += result.consumed
            result.events.forEach { retainedRuntime?.send($0) }
            if result.consumed == 0 && result.events.isEmpty { break }
        }
        _ = try? retainedRuntime?.drain()
    }

    package func retainedRuntimeFocusesForTesting(_ target: UView) -> Bool {
        retainedRuntime?.focusedNodeIdentity == target.tuiIdentity
    }

    package var retainedRuntimeFrameRequestsForTesting: Int {
        retainedRuntime?.scheduledFrameRequests ?? 0
    }

    package var retainedRuntimeLastLayoutInspectionForTesting: TUILayoutInspection? {
        retainedRuntime?.lastLayoutInspection
    }

    package var retainedRuntimeLastFrameForTesting: HeadlessFrameRecord? {
        retainedRuntime?.frameSink.frames.last
    }

    package var retainedRuntimeFrameCountForTesting: Int {
        retainedRuntime?.frameSink.frames.count ?? 0
    }

    package var retainedRuntimeStateCallbackDepthForTesting: Int {
        retainedRuntime?.stateCallbackDepth ?? 0
    }

    package var retainedRuntimePendingInvalidationForTesting: Bool {
        retainedRuntime?.pendingInvalidation ?? false
    }

    package func drainRetainedRuntimeForTesting() {
        _ = try? retainedRuntime?.drain()
    }
}
#endif
