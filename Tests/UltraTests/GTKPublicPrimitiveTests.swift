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
            applicationID: "com.swiftstream.ultra.waveb.public",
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

private final class GTKBackgroundStringStateMutation: @unchecked Sendable {
    private let state: State<String>
    private let runtime: GTKMainActorRuntime
    private let completion = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var processEntryThreadObservation: Bool?

    init(state: State<String>, runtime: GTKMainActorRuntime) {
        self.state = state
        self.runtime = runtime
    }

    func start(value: String) {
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
private func enqueueBackgroundStateMutation(
    _ state: State<String>,
    value: String,
    runtime: GTKMainActorRuntime,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let mutation = GTKBackgroundStringStateMutation(state: state, runtime: runtime)
    mutation.start(value: value)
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
private func afterNextTextPublicationCompletion(
    _ label: UText,
    runtime: GTKMainActorRuntime,
    _ body: @escaping @MainActor @Sendable () -> Void
) {
    label._observeNextGTKTextPublicationCompletionForTesting {
        runtime.submit(body)
    }
}

@MainActor
private func afterNextTitlePublicationCompletion(
    _ button: UButton,
    runtime: GTKMainActorRuntime,
    _ body: @escaping @MainActor @Sendable () -> Void
) {
    button._observeNextGTKTitlePublicationCompletionForTesting {
        runtime.submit(body)
    }
}

@MainActor
private func emitClicked(_ button: GTKButton) {
    button.withNativeButton { nativeButton in
        let signalID = "clicked".withCString { name in
            g_signal_lookup(name, gtk_button_get_type())
        }
        precondition(signalID != 0)
        var instance = GValue()
        g_value_init_from_instance(&instance, UnsafeMutableRawPointer(nativeButton))
        g_signal_emitv(&instance, signalID, 0, nil)
        g_value_unset(&instance)
    }
}

@MainActor
private func nativeIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

final class GTKPublicPrimitiveTests: XCTestCase {
    func testDirectNativeHierarchyAndRawExternalChild() {
        final class RawView: GTKView {}
        MainActor.assumeIsolated {
            gtk_init()
            let raw = RawView()
            let text = UText("hello")
            let button = UButton("press")
            let vertical = UVStack {
                raw
                text
                button
            }
            let horizontal = UHStack { UText("horizontal") }

            XCTAssertEqual(vertical.children.count, 3)
            XCTAssertTrue(vertical.children[0] === raw)
            XCTAssertTrue(vertical.children[1] === text)
            XCTAssertTrue(vertical.children[2] === button)
            XCTAssertNotEqual(nativeIdentity(vertical), nativeIdentity(horizontal))
        }
    }

    func testTextFluentStateLifecycleAndExactIdentity() {
        let first = State(wrappedValue: "first")
        let second = State(wrappedValue: "second")
        let status = runPublicGTKApp { application in
            let label = UText(first)
            let before = nativeIdentity(label)

            XCTAssertEqual(label.text, "first")
            XCTAssertTrue(label.text("scalar") === label)
            XCTAssertEqual(label.text, "scalar")
            XCTAssertTrue(label.text(second) === label)
            XCTAssertEqual(label.text, "second")

            label._attachGTKRuntime(application.runtime)
            XCTAssertEqual(nativeIdentity(label), before)

            first.wrappedValue = "first-live"
            XCTAssertEqual(label.text, "first-live")

            label._detachGTKRuntime()
            second.wrappedValue = "second-detached"
            XCTAssertEqual(label.text, "first-live")

            label._attachGTKRuntime(application.runtime)
            XCTAssertEqual(label.text, "second-detached")
            XCTAssertEqual(nativeIdentity(label), before)

            label._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testButtonStateFluentLifecycleActionAndExactIdentity() {
        let first = State(wrappedValue: "first")
        let second = State(wrappedValue: "second")
        let actionCount = GTKTestCounter()

        let status = runPublicGTKApp { application in
            let button = UButton(first)
            let before = nativeIdentity(button)

            XCTAssertEqual(button.label, "first")
            XCTAssertTrue(button.title("scalar") === button)
            XCTAssertEqual(button.label, "scalar")
            XCTAssertTrue(button.title(second) === button)
            XCTAssertEqual(button.label, "second")
            _ = button.onAction { actionCount.increment() }

            button._attachGTKRuntime(application.runtime)
            XCTAssertEqual(nativeIdentity(button), before)
            emitClicked(button)
            XCTAssertEqual(actionCount.value, 1)

            first.wrappedValue = "first-live"
            XCTAssertEqual(button.label, "first-live")

            button._detachGTKRuntime()
            second.wrappedValue = "second-detached"
            XCTAssertEqual(button.label, "first-live")

            button._attachGTKRuntime(application.runtime)
            XCTAssertEqual(button.label, "second-detached")
            XCTAssertEqual(nativeIdentity(button), before)
            emitClicked(button)
            XCTAssertEqual(actionCount.value, 2)

            button._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testTextQueuedBeforeDetachCannotMutateUntilReattach() {
        let state = State(wrappedValue: "initial")
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let label = UText(state)
            let before = nativeIdentity(label)
            label._attachGTKRuntime(application.runtime)

            afterNextTextPublicationCompletion(
                label,
                runtime: application.runtime
            ) {
                XCTAssertEqual(label.text, "initial")
                label._attachGTKRuntime(application.runtime)
                XCTAssertEqual(label.text, "queued-detached")
                XCTAssertEqual(nativeIdentity(label), before)
                label._detachGTKRuntime()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                state,
                value: "queued-detached",
                runtime: application.runtime
            )
            label._detachGTKRuntime()
            XCTAssertEqual(label.text, "initial")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testButtonQueuedBeforeDetachCannotMutateUntilReattach() {
        let state = State(wrappedValue: "initial")
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let button = UButton(state)
            let before = nativeIdentity(button)
            button._attachGTKRuntime(application.runtime)

            afterNextTitlePublicationCompletion(
                button,
                runtime: application.runtime
            ) {
                XCTAssertEqual(button.label, "initial")
                button._attachGTKRuntime(application.runtime)
                XCTAssertEqual(button.label, "queued-detached")
                XCTAssertEqual(nativeIdentity(button), before)
                button._detachGTKRuntime()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                state,
                value: "queued-detached",
                runtime: application.runtime
            )
            button._detachGTKRuntime()
            XCTAssertEqual(button.label, "initial")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testTextOlderQueuedStateCannotOverwriteNewerScalar() {
        let state = State(wrappedValue: "initial")
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let label = UText(state)
            label._attachGTKRuntime(application.runtime)

            afterNextTextPublicationCompletion(
                label,
                runtime: application.runtime
            ) {
                XCTAssertEqual(label.text, "scalar-B")
                label._detachGTKRuntime()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                state,
                value: "queued-A",
                runtime: application.runtime
            )
            _ = label.text("scalar-B")
            XCTAssertEqual(label.text, "scalar-B")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testButtonOlderQueuedStateCannotOverwriteNewerScalar() {
        let state = State(wrappedValue: "initial")
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let button = UButton(state)
            button._attachGTKRuntime(application.runtime)

            afterNextTitlePublicationCompletion(
                button,
                runtime: application.runtime
            ) {
                XCTAssertEqual(button.label, "scalar-B")
                button._detachGTKRuntime()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                state,
                value: "queued-A",
                runtime: application.runtime
            )
            _ = button.title("scalar-B")
            XCTAssertEqual(button.label, "scalar-B")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testTextOlderQueuedStateCannotOverwriteLaterStateCurrentValue() {
        let first = State(wrappedValue: "first")
        let second = State(wrappedValue: "state-B")
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let label = UText(first)
            label._attachGTKRuntime(application.runtime)

            afterNextTextPublicationCompletion(
                label,
                runtime: application.runtime
            ) {
                XCTAssertEqual(label.text, "state-B")

                first.wrappedValue = "later-C"
                XCTAssertEqual(label.text, "later-C")

                label._detachGTKRuntime()
                second.wrappedValue = "detached-D"
                XCTAssertEqual(label.text, "later-C")
                label._attachGTKRuntime(application.runtime)
                XCTAssertEqual(label.text, "detached-D")

                label._detachGTKRuntime()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                first,
                value: "queued-A",
                runtime: application.runtime
            )
            _ = label.text(second)
            XCTAssertEqual(label.text, "state-B")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testButtonOlderQueuedStateCannotOverwriteLaterStateCurrentValue() {
        let first = State(wrappedValue: "first")
        let second = State(wrappedValue: "state-B")
        let actionCount = GTKTestCounter()
        let completionObserved = GTKTestCounter()

        let status = runPublicGTKApp { application in
            let button = UButton(first)
            _ = button.onAction { actionCount.increment() }
            button._attachGTKRuntime(application.runtime)

            afterNextTitlePublicationCompletion(
                button,
                runtime: application.runtime
            ) {
                XCTAssertEqual(button.label, "state-B")

                first.wrappedValue = "later-C"
                XCTAssertEqual(button.label, "later-C")
                emitClicked(button)
                XCTAssertEqual(actionCount.value, 1)

                button._detachGTKRuntime()
                second.wrappedValue = "detached-D"
                XCTAssertEqual(button.label, "later-C")
                button._attachGTKRuntime(application.runtime)
                XCTAssertEqual(button.label, "detached-D")
                emitClicked(button)
                XCTAssertEqual(actionCount.value, 2)

                button._detachGTKRuntime()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                first,
                value: "queued-A",
                runtime: application.runtime
            )
            _ = button.title(second)
            XCTAssertEqual(button.label, "state-B")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testStackConcreteStateAdditiveConfigurationAndIdentity() {
        let spacing = State(wrappedValue: CGFloat(8))
        let margin = State(wrappedValue: CGFloat(4))
        let status = runPublicGTKApp { application in
            let stack = UVStack { UText("child") }
                .spacing(spacing)
                .spacing(12)
                .layoutMargin(margin)
                .centerInSuperview()
            let nativeWindow = application.makeWindow()
            let before = nativeIdentity(stack)
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)
            let after = nativeIdentity(stack)
            XCTAssertEqual(stack.spacing, 12)
            XCTAssertEqual(stack.children.count, 1)
            spacing.wrappedValue = 20
            margin.wrappedValue = 9
            XCTAssertEqual(stack.spacing, 20)
            XCTAssertEqual(before, after)
            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testButtonActionSignalLifecycleAndExactIdentity() {
        var noArgumentCount = 0
        var received: UButton?
        let status = runPublicGTKApp { application in
            let button = UButton("click")
            _ = button.onAction { noArgumentCount += 1 }
            let window = Window { button }
            let nativeWindow = application.makeWindow()
            let before = nativeIdentity(button)
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)
            let after = nativeIdentity(button)
            emitClicked(button)
            XCTAssertEqual(noArgumentCount, 1)
            _ = button.onAction { received = $0 }
            emitClicked(button)
            XCTAssertTrue(received === button)
            XCTAssertEqual(before, after)
            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testConversionValidationIsFiniteAndPositive() {
        MainActor.assumeIsolated {
            XCTAssertEqual(gtkPositiveInt32OrNil(12.4), 12)
            XCTAssertNil(gtkPositiveInt32OrNil(0))
            XCTAssertNil(gtkPositiveInt32OrNil(.infinity))
            XCTAssertEqual(gtkNonNegativeInt32OrNil(0), 0)
            XCTAssertNil(gtkNonNegativeInt32OrNil(-1))
        }
    }
}

#endif
