#if ULTRA_GTK_TESTS

import Dispatch
import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

private func runPublicGTKApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.stack.configuration.ordering",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

private final class GTKTestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }
}

private final class GTKBackgroundStateMutation<Value>: @unchecked Sendable {
    private let state: State<Value>
    private let value: Value
    private let runtime: GTKMainActorRuntime
    private let completion = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var processEntryThreadObservation: Bool?

    init(state: State<Value>, value: Value, runtime: GTKMainActorRuntime) {
        self.state = state
        self.value = value
        self.runtime = runtime
    }

    func start() {
        Thread.detachNewThread { [self] in
            lock.lock()
            processEntryThreadObservation = runtime.isProcessEntryThread
            lock.unlock()

            state.wrappedValue = value
            completion.signal()
        }
    }

    func waitForCompletion() -> Bool {
        completion.wait(timeout: .now() + 5) == .success
    }

    var usedNonProcessEntryThread: Bool {
        lock.lock()
        defer { lock.unlock() }
        return processEntryThreadObservation == false
    }
}

@MainActor
private func enqueueBackgroundStateMutation<Value>(
    _ state: State<Value>,
    value: Value,
    runtime: GTKMainActorRuntime,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let mutation = GTKBackgroundStateMutation(
        state: state,
        value: value,
        runtime: runtime
    )
    mutation.start()
    XCTAssertTrue(
        mutation.waitForCompletion(),
        "Background State mutation did not complete while MainActor was occupied",
        file: file,
        line: line
    )
    XCTAssertTrue(
        mutation.usedNonProcessEntryThread,
        "Expected State publication from the non-process-entry runtime.submit branch",
        file: file,
        line: line
    )
}

@MainActor
private func afterNextStackPublicationCompletion(
    _ stack: UStackView,
    runtime: GTKMainActorRuntime,
    _ body: @escaping @MainActor @Sendable () -> Void
) {
    stack._observeNextGTKStackPublicationCompletionForTesting {
        runtime.submit(body)
    }
}

@MainActor
private func nativeStackMargins(
    _ stack: UStackView
) -> (top: Int32, bottom: Int32, start: Int32, end: Int32) {
    var top: Int32 = 0
    var bottom: Int32 = 0
    var start: Int32 = 0
    var end: Int32 = 0
    stack.withNativeWidget { pointer in
        let widget = UnsafeMutablePointer<GtkWidget>(pointer)
        top = gtk_widget_get_margin_top(widget)
        bottom = gtk_widget_get_margin_bottom(widget)
        start = gtk_widget_get_margin_start(widget)
        end = gtk_widget_get_margin_end(widget)
    }
    return (top: top, bottom: bottom, start: start, end: end)
}

@MainActor
private func assertStackMargins(
    _ stack: UStackView,
    _ expected: Int32,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let margins = nativeStackMargins(stack)
    XCTAssertEqual(margins.top, expected, "native top margin", file: file, line: line)
    XCTAssertEqual(margins.bottom, expected, "native bottom margin", file: file, line: line)
    XCTAssertEqual(margins.start, expected, "native start margin", file: file, line: line)
    XCTAssertEqual(margins.end, expected, "native end margin", file: file, line: line)
}

@MainActor
private func nativeIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

final class GTKStackConfigurationOrderingTests: XCTestCase {
    func testSpacingOlderQueuedStateCannotOverwriteNewerScalar() {
        let state = State(wrappedValue: CGFloat(8))
        let completionObserved = GTKTestCounter()
        XCTAssertEqual(completionObserved.value, 0)
        let status = runPublicGTKApp { application in
            let stack = UVStack { UText("child") }
                .spacing(state)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            XCTAssertEqual(stack.spacing, 8)

            afterNextStackPublicationCompletion(
                stack,
                runtime: application.runtime
            ) {
                XCTAssertEqual(stack.spacing, 96)
                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }
            // The observer above is registered immediately before this exact
            // target State write; no other stack State publication may
            // intervene between the two statements.
            enqueueBackgroundStateMutation(
                state,
                value: CGFloat(40),
                runtime: application.runtime
            )
            XCTAssertEqual(stack.spacing, 8)
            stack.spacing(96)
            XCTAssertEqual(stack.spacing, 96)
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testSpacingOlderQueuedStateCannotOverwriteLaterStateCurrentValue() {
        let first = State(wrappedValue: CGFloat(8))
        let second = State(wrappedValue: CGFloat(120))
        let completionObserved = GTKTestCounter()
        XCTAssertEqual(completionObserved.value, 0)
        let status = runPublicGTKApp { application in
            let stack = UVStack { UText("child") }
                .spacing(first)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            XCTAssertEqual(stack.spacing, 8)

            afterNextStackPublicationCompletion(
                stack,
                runtime: application.runtime
            ) {
                XCTAssertEqual(stack.spacing, 120)

                first.wrappedValue = 144
                XCTAssertEqual(stack.spacing, 144)

                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }
            // The observer above is registered immediately before this exact
            // target State write; no other stack State publication may
            // intervene between the two statements.
            enqueueBackgroundStateMutation(
                first,
                value: CGFloat(40),
                runtime: application.runtime
            )
            XCTAssertEqual(stack.spacing, 8)
            stack.spacing(second)
            XCTAssertEqual(stack.spacing, 120)
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testMarginOlderQueuedStateCannotOverwriteNewerScalar() {
        let state = State(wrappedValue: CGFloat(4))
        let completionObserved = GTKTestCounter()
        XCTAssertEqual(completionObserved.value, 0)
        let status = runPublicGTKApp { application in
            let stack = UVStack { UText("child") }
                .layoutMargin(state)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            assertStackMargins(stack, 4)

            afterNextStackPublicationCompletion(
                stack,
                runtime: application.runtime
            ) {
                assertStackMargins(stack, 96)
                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }
            // The observer above is registered immediately before this exact
            // target State write; no other stack State publication may
            // intervene between the two statements.
            enqueueBackgroundStateMutation(
                state,
                value: CGFloat(40),
                runtime: application.runtime
            )
            assertStackMargins(stack, 4)
            stack.layoutMargin(96)
            assertStackMargins(stack, 96)
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testMarginOlderQueuedStateCannotOverwriteLaterStateCurrentValue() {
        let first = State(wrappedValue: CGFloat(4))
        let second = State(wrappedValue: CGFloat(120))
        let completionObserved = GTKTestCounter()
        XCTAssertEqual(completionObserved.value, 0)
        let status = runPublicGTKApp { application in
            let stack = UVStack { UText("child") }
                .layoutMargin(first)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            assertStackMargins(stack, 4)

            afterNextStackPublicationCompletion(
                stack,
                runtime: application.runtime
            ) {
                assertStackMargins(stack, 120)

                first.wrappedValue = 144
                assertStackMargins(stack, 144)

                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }
            // The observer above is registered immediately before this exact
            // target State write; no other stack State publication may
            // intervene between the two statements.
            enqueueBackgroundStateMutation(
                first,
                value: CGFloat(40),
                runtime: application.runtime
            )
            assertStackMargins(stack, 4)
            stack.layoutMargin(second)
            assertStackMargins(stack, 120)
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testInitialStateAndScalarConfigurationApplyImmediatelyPreservingNativeIdentity() {
        let spacing = State(wrappedValue: CGFloat(12))
        let margin = State(wrappedValue: CGFloat(6))
        let status = runPublicGTKApp { application in
            let stack = UVStack { UText("child") }
                .spacing(spacing)
                .layoutMargin(margin)
            let nativeWindow = application.makeWindow()
            let identity = nativeIdentity(stack)
            let window = Window { stack }
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )

            XCTAssertEqual(nativeIdentity(stack), identity)
            XCTAssertEqual(stack.spacing, 12)
            assertStackMargins(stack, 6)

            stack.spacing(28)
            stack.layoutMargin(14)
            XCTAssertEqual(stack.spacing, 28)
            assertStackMargins(stack, 14)
            XCTAssertEqual(nativeIdentity(stack), identity)

            spacing.wrappedValue = 34
            margin.wrappedValue = 18
            XCTAssertEqual(stack.spacing, 34)
            assertStackMargins(stack, 18)
            XCTAssertEqual(nativeIdentity(stack), identity)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }
}

#endif
