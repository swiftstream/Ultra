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
            applicationID: "com.swiftstream.ultra.window.configuration.ordering",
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
private func afterNextWindowConfigurationPublicationCompletion(
    _ window: Window,
    runtime: GTKMainActorRuntime,
    _ body: @escaping @MainActor @Sendable () -> Void
) {
    window._observeNextGTKConfigurationPublicationCompletionForTesting {
        runtime.submit(body)
    }
}

@MainActor
private func nativeDefaultSize(_ window: GTKWindow) -> (width: Int32, height: Int32) {
    var width: Int32 = 0
    var height: Int32 = 0
    window.withNativeWidget { pointer in
        gtk_window_get_default_size(
            UnsafeMutablePointer<GtkWindow>(pointer),
            &width,
            &height
        )
    }
    return (width: width, height: height)
}

final class GTKWindowConfigurationOrderingTests: XCTestCase {
    func testTitleOlderQueuedStateCannotOverwriteNewerScalar() {
        let state = State(wrappedValue: "initial")
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let window = Window().title(state)
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            nativeWindow.present()

            afterNextWindowConfigurationPublicationCompletion(
                window,
                runtime: application.runtime
            ) {
                XCTAssertEqual(nativeWindow.title, "scalar-B")
                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                state,
                value: "queued-A",
                runtime: application.runtime
            )
            window.title("scalar-B")
            XCTAssertEqual(nativeWindow.title, "scalar-B")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testTitleOlderQueuedStateCannotOverwriteLaterStateCurrentValue() {
        let first = State(wrappedValue: "first")
        let second = State(wrappedValue: "state-B")
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let window = Window().title(first)
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            nativeWindow.present()

            afterNextWindowConfigurationPublicationCompletion(
                window,
                runtime: application.runtime
            ) {
                XCTAssertEqual(nativeWindow.title, "state-B")
                first.wrappedValue = "genuine-C"
                XCTAssertEqual(nativeWindow.title, "genuine-C")
                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                first,
                value: "queued-A",
                runtime: application.runtime
            )
            window.title(second)
            XCTAssertEqual(nativeWindow.title, "state-B")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testSquareSizeOlderQueuedStateCannotOverwriteNewerScalar() {
        let state = State(wrappedValue: CGFloat(300))
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let window = Window().size(state)
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            nativeWindow.present()

            afterNextWindowConfigurationPublicationCompletion(
                window,
                runtime: application.runtime
            ) {
                let size = nativeDefaultSize(nativeWindow)
                XCTAssertEqual(size.width, 410)
                XCTAssertEqual(size.height, 220)
                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                state,
                value: CGFloat(500),
                runtime: application.runtime
            )
            window.size(410, 220)
            let immediate = nativeDefaultSize(nativeWindow)
            XCTAssertEqual(immediate.width, 410)
            XCTAssertEqual(immediate.height, 220)
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testSquareSizeOlderQueuedStateCannotOverwriteLaterStateCurrentValue() {
        let first = State(wrappedValue: CGFloat(300))
        let second = State(wrappedValue: CGFloat(330))
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let window = Window().size(first)
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            nativeWindow.present()

            afterNextWindowConfigurationPublicationCompletion(
                window,
                runtime: application.runtime
            ) {
                let size = nativeDefaultSize(nativeWindow)
                XCTAssertEqual(size.width, 330)
                XCTAssertEqual(size.height, 330)

                first.wrappedValue = 444
                let later = nativeDefaultSize(nativeWindow)
                XCTAssertEqual(later.width, 444)
                XCTAssertEqual(later.height, 444)

                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                first,
                value: CGFloat(500),
                runtime: application.runtime
            )
            window.size(second)
            let immediate = nativeDefaultSize(nativeWindow)
            XCTAssertEqual(immediate.width, 330)
            XCTAssertEqual(immediate.height, 330)
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testSplitOlderQueuedWidthCannotOverwriteNewerHeight() {
        let width = State(wrappedValue: CGFloat(320))
        let height = State(wrappedValue: CGFloat(240))
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let window = Window().size(width, height)
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            nativeWindow.present()

            afterNextWindowConfigurationPublicationCompletion(
                window,
                runtime: application.runtime
            ) {
                let size = nativeDefaultSize(nativeWindow)
                XCTAssertEqual(size.width, 400)
                XCTAssertEqual(size.height, 260)
                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                width,
                value: CGFloat(400),
                runtime: application.runtime
            )
            height.wrappedValue = 260
            let immediate = nativeDefaultSize(nativeWindow)
            XCTAssertEqual(immediate.width, 400)
            XCTAssertEqual(immediate.height, 260)
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testSplitOlderQueuedHeightCannotOverwriteNewerWidth() {
        let width = State(wrappedValue: CGFloat(320))
        let height = State(wrappedValue: CGFloat(240))
        let completionObserved = GTKTestCounter()
        let status = runPublicGTKApp { application in
            let window = Window().size(width, height)
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            nativeWindow.present()

            afterNextWindowConfigurationPublicationCompletion(
                window,
                runtime: application.runtime
            ) {
                let size = nativeDefaultSize(nativeWindow)
                XCTAssertEqual(size.width, 400)
                XCTAssertEqual(size.height, 260)
                window._teardownGTKHierarchy()
                completionObserved.increment()
                application.quit()
            }

            enqueueBackgroundStateMutation(
                height,
                value: CGFloat(260),
                runtime: application.runtime
            )
            width.wrappedValue = 400
            let immediate = nativeDefaultSize(nativeWindow)
            XCTAssertEqual(immediate.width, 400)
            XCTAssertEqual(immediate.height, 260)
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    func testInitialStateConfigurationAppliesOnInstall() {
        let title = State(wrappedValue: "initial-title")
        let width = State(wrappedValue: CGFloat(320))
        let height = State(wrappedValue: CGFloat(240))
        let status = runPublicGTKApp { application in
            let window = Window()
                .title(title)
                .size(width, height)
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            nativeWindow.present()

            XCTAssertEqual(nativeWindow.title, "initial-title")
            let size = nativeDefaultSize(nativeWindow)
            XCTAssertEqual(size.width, 320)
            XCTAssertEqual(size.height, 240)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testScalarSettersApplyImmediatelyAndPreserveNativeIdentity() {
        let title = State(wrappedValue: "initial-title")
        let width = State(wrappedValue: CGFloat(320))
        let height = State(wrappedValue: CGFloat(240))
        let status = runPublicGTKApp { application in
            let window = Window()
                .title(title)
                .size(width, height)
            let nativeWindow = application.makeWindow()
            window._installGTKHierarchy(
                into: nativeWindow,
                runtime: application.runtime
            )
            nativeWindow.present()

            let identity = nativeWindow.withNativeWidget { $0 }

            window.title("scalar-title")
            window.size(410, 220)
            XCTAssertEqual(nativeWindow.title, "scalar-title")
            var size = nativeDefaultSize(nativeWindow)
            XCTAssertEqual(size.width, 410)
            XCTAssertEqual(size.height, 220)
            XCTAssertEqual(nativeWindow.withNativeWidget { $0 }, identity)

            title.wrappedValue = "later-title"
            width.wrappedValue = 430
            height.wrappedValue = 250
            XCTAssertEqual(nativeWindow.title, "later-title")
            size = nativeDefaultSize(nativeWindow)
            XCTAssertEqual(size.width, 430)
            XCTAssertEqual(size.height, 250)
            XCTAssertEqual(nativeWindow.withNativeWidget { $0 }, identity)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }
}

#endif
