#if ULTRA_GTK_TESTS

import Dispatch
import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

private func runTextFieldGTKApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.textfield.product",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

private final class TextFieldCounter: @unchecked Sendable {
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

private final class TextFieldBackgroundStateMutation: @unchecked Sendable {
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
private func enqueueTextFieldBackgroundStateMutation(
    _ state: State<String>,
    value: String,
    runtime: GTKMainActorRuntime,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let mutation = TextFieldBackgroundStateMutation(state: state, runtime: runtime)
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
private func textFieldNativeIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

@MainActor
private func afterNextTextFieldPublicationCompletion(
    _ field: UTextField,
    runtime: GTKMainActorRuntime,
    _ body: @escaping @MainActor @Sendable () -> Void
) {
    field._observeNextGTKTextFieldPublicationCompletionForTesting {
        runtime.submit(body)
    }
}

/// Independent observer of the real `GtkEditable::changed` emissions of one entry.
///
/// The product suppresses its own programmatic feedback internally, so a product write
/// still emits native `changed`. This connection belongs to the test and counts every
/// real emission, which is what makes native-write and feedback absence observable.
@MainActor
private func observeTextFieldNativeEmissions(
    _ field: UTextField,
    runtime: GTKMainActorRuntime,
    counter: TextFieldCounter
) -> GTKSignalConnection {
    guard let connection = GTKSignalConnection.connectChanged(
        to: field,
        runtime: runtime,
        callback: { counter.increment() }
    ) else {
        preconditionFailure("Failed to connect test GTK text field observer")
    }
    return connection
}

private let textFieldUnicodeSample = "Жёлтый ÆØÅ — 日本語 🚀 café‍ß"
private let textFieldUnicodeOtherSample = "Ελληνικά ☕ привет 🐧 naïve"

@MainActor
private final class TextFieldWaylandApp: Ultra.App {
    let configuredWindow: Window

    init(window: Window) {
        configuredWindow = window
        super.init()
    }

    required init() {
        configuredWindow = Window()
        super.init()
    }

    override var body: AppBuilderContent { configuredWindow }
}

private final class TextFieldWaylandEvidence: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [String: Bool] = [:]
    private var notificationDeltas: [String: Int] = [:]

    func record(_ key: String, _ value: Bool) {
        lock.lock()
        results[key] = value
        lock.unlock()
    }

    func recordDelta(_ key: String, _ value: Int) {
        lock.lock()
        notificationDeltas[key] = value
        lock.unlock()
    }

    func value(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return results[key] ?? false
    }

    func delta(_ key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return notificationDeltas[key] ?? -1
    }
}

final class GTKTextFieldTests: XCTestCase {
    // Theme 1 — default construction is one real GtkEntry and empty.
    func testDefaultConstructionIsRealEntryAndEmpty() {
        MainActor.assumeIsolated {
            gtk_init()
            let field = UTextField()
            XCTAssertEqual(field.text, "")

            let asEntry: GTKEntry = field
            let identityBeforeWrite = textFieldNativeIdentity(field)

            asEntry.text = "native-boundary"
            XCTAssertEqual(field.text, "native-boundary")
            XCTAssertEqual(textFieldNativeIdentity(field), identityBeforeWrite)
        }
    }

    // Theme 2 — String initializer materializes scalar text.
    func testStringInitializerMaterializesText() {
        MainActor.assumeIsolated {
            gtk_init()
            let field = UTextField("seed")
            XCTAssertEqual(field.text, "seed")
        }
    }

    // Theme 3 — scalar fluent returns the same object and native identity.
    func testScalarFluentReturnsSameObjectAndNativeIdentity() {
        MainActor.assumeIsolated {
            gtk_init()
            let field = UTextField("before")
            let before = textFieldNativeIdentity(field)
            XCTAssertTrue(field.text("after") === field)
            XCTAssertEqual(field.text, "after")
            XCTAssertEqual(textFieldNativeIdentity(field), before)
        }
    }

    // Theme 4 — representative NUL-free Unicode round-trips.
    func testUnicodeRoundTripThroughProductAndNativeBoundary() {
        MainActor.assumeIsolated {
            gtk_init()
            let field = UTextField(textFieldUnicodeSample)
            XCTAssertEqual(field.text, textFieldUnicodeSample)
            _ = field.text(textFieldUnicodeOtherSample)
            XCTAssertEqual(field.text, textFieldUnicodeOtherSample)
            var nativeBoundaryRead = ""
            field.withNativeWidget { _ in
                let asEntry: GTKEntry = field
                nativeBoundaryRead = asEntry.text
            }
            XCTAssertEqual(nativeBoundaryRead, textFieldUnicodeOtherSample)
        }
    }

    // Theme 5 — BodyBuilder hierarchy participation preserves native identity.
    func testBodyBuilderHierarchyParticipationPreservesNativeIdentity() {
        let status = runTextFieldGTKApp { application in
            let field = UTextField("body")
            let before = textFieldNativeIdentity(field)
            let stack = UVStack {
                field
            }
            XCTAssertTrue(stack.children.first === field)
            XCTAssertEqual(stack.children.count, 1)

            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)
            XCTAssertEqual(textFieldNativeIdentity(field), before)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 6 — State initializer applies the initial value immediately.
    func testStateInitializerAppliesInitialValueImmediately() {
        MainActor.assumeIsolated {
            gtk_init()
            let state = State(wrappedValue: textFieldUnicodeSample)
            let field = UTextField(state)
            XCTAssertEqual(field.text, textFieldUnicodeSample)
        }
    }

    // Theme 7 — text(State) applies immediately and returns the same field.
    func testStateFluentAppliesImmediatelyAndReturnsSameField() {
        let status = runTextFieldGTKApp { application in
            let field = UTextField("initial")
            let state = State(wrappedValue: textFieldUnicodeOtherSample)
            let before = textFieldNativeIdentity(field)
            XCTAssertTrue(field.text(state) === field)
            XCTAssertEqual(field.text, textFieldUnicodeOtherSample)
            XCTAssertEqual(textFieldNativeIdentity(field), before)
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 8 — future attached State mutation updates native text.
    func testAttachedStateMutationUpdatesNativeText() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "one")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)
            XCTAssertEqual(field.text, "one")

            state.wrappedValue = "two"
            XCTAssertEqual(field.text, "two")

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 9 — same-value State mutation performs no native rewrite and no feedback.
    func testSameValueStateMutationRewritesNoNativeAndFeedsBackNothing() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "same")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            let emissions = TextFieldCounter()
            let observer = observeTextFieldNativeEmissions(
                field,
                runtime: application.runtime,
                counter: emissions
            )
            let notifications = TextFieldCounter()
            state.listen { _, _ in notifications.increment() }

            state.wrappedValue = "same"

            XCTAssertEqual(field.text, "same")
            XCTAssertEqual(emissions.value, 0, "Equal State value must not rewrite native text")
            XCTAssertEqual(notifications.value, 1, "Only the direct State assignment may notify")

            observer.disconnect()
            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 10 — scalar product write while State-bound updates native without publishing back.
    func testScalarProductWriteWhileStateBoundDoesNotPublishToState() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "bound")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            let notifications = TextFieldCounter()
            state.listen { _, _ in notifications.increment() }

            _ = field.text(textFieldUnicodeSample)

            XCTAssertEqual(field.text, textFieldUnicodeSample)
            XCTAssertEqual(state.wrappedValue, "bound")
            XCTAssertEqual(notifications.value, 0)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 11 — one unsuppressed empty -> non-empty native change updates State exactly once.
    func testUnsuppressedEmptyToNativeChangeUpdatesBoundStateExactlyOnce() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            let emissions = TextFieldCounter()
            let observer = observeTextFieldNativeEmissions(
                field,
                runtime: application.runtime,
                counter: emissions
            )
            let notifications = TextFieldCounter()
            state.listen { _, _ in notifications.increment() }

            field.text = textFieldUnicodeSample

            XCTAssertEqual(field.text, textFieldUnicodeSample)
            XCTAssertEqual(state.wrappedValue, textFieldUnicodeSample)
            XCTAssertEqual(emissions.value, 1)
            XCTAssertEqual(notifications.value, 1)

            observer.disconnect()
            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 12 — product scalar write does not feed back into a bound State.
    func testProductScalarWriteDoesNotFeedbackIntoBoundState() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            let emissions = TextFieldCounter()
            let observer = observeTextFieldNativeEmissions(
                field,
                runtime: application.runtime,
                counter: emissions
            )
            let notifications = TextFieldCounter()
            state.listen { _, _ in notifications.increment() }

            _ = field.text(textFieldUnicodeSample)

            XCTAssertGreaterThan(emissions.value, 0, "GTK set_text does emit changed")
            XCTAssertEqual(notifications.value, 0, "Product-owned write feedback must stay suppressed")
            XCTAssertEqual(state.wrappedValue, "")

            observer.disconnect()
            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 13 — State -> native write does not reassign the same State.
    func testStateDrivenNativeWriteDoesNotReassignSameState() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            let notifications = TextFieldCounter()
            state.listen { _, _ in notifications.increment() }

            state.wrappedValue = textFieldUnicodeSample

            XCTAssertEqual(field.text, textFieldUnicodeSample)
            XCTAssertEqual(notifications.value, 1, "Only the caller assignment may notify")

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 14 — a genuine native change updates both unequal bound States.
    func testGenuineNativeChangeUpdatesEveryUnequalBoundState() {
        let status = runTextFieldGTKApp { application in
            let first = State(wrappedValue: "")
            let second = State(wrappedValue: "")
            let field = UTextField(first)
            _ = field.text(second)
            field._attachGTKRuntime(application.runtime)

            let firstNotifications = TextFieldCounter()
            let secondNotifications = TextFieldCounter()
            first.listen { _, _ in firstNotifications.increment() }
            second.listen { _, _ in secondNotifications.increment() }

            field.text = textFieldUnicodeSample

            XCTAssertEqual(first.wrappedValue, textFieldUnicodeSample)
            XCTAssertEqual(second.wrappedValue, textFieldUnicodeSample)
            XCTAssertEqual(firstNotifications.value, 1)
            XCTAssertEqual(secondNotifications.value, 1)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 15 — one State's programmatic drive does not fan out to a peer State.
    func testStateDrivenWriteDoesNotFanOutToPeerState() {
        let status = runTextFieldGTKApp { application in
            let driver = State(wrappedValue: "")
            let peer = State(wrappedValue: "")
            let field = UTextField(driver)
            _ = field.text(peer)
            field._attachGTKRuntime(application.runtime)

            let emissions = TextFieldCounter()
            let observer = observeTextFieldNativeEmissions(
                field,
                runtime: application.runtime,
                counter: emissions
            )
            let peerNotifications = TextFieldCounter()
            peer.listen { _, _ in peerNotifications.increment() }

            driver.wrappedValue = textFieldUnicodeSample

            XCTAssertEqual(field.text, textFieldUnicodeSample)
            XCTAssertGreaterThan(emissions.value, 0)
            XCTAssertEqual(peer.wrappedValue, "", "Suppressed feedback must not fan out to a peer State")
            XCTAssertEqual(peerNotifications.value, 0)

            observer.disconnect()
            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 16 — attach enables native -> State.
    func testAttachEnablesNativeToStateSynchronization() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)

            field.text = "pre-attach"
            XCTAssertEqual(state.wrappedValue, "", "Detached native write must not publish")
            XCTAssertEqual(field.text, "pre-attach")

            field._attachGTKRuntime(application.runtime)
            XCTAssertEqual(field.text, "", "Reattach materializes declarative intent over a detached native write")

            field.text = textFieldUnicodeSample

            XCTAssertEqual(state.wrappedValue, textFieldUnicodeSample)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 17 — repeated attach to the same runtime does not duplicate delivery.
    func testRepeatedSameRuntimeAttachDoesNotDuplicateDelivery() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)
            field._attachGTKRuntime(application.runtime)

            let emissions = TextFieldCounter()
            let observer = observeTextFieldNativeEmissions(
                field,
                runtime: application.runtime,
                counter: emissions
            )
            let notifications = TextFieldCounter()
            state.listen { _, _ in notifications.increment() }

            field.text = textFieldUnicodeSample

            XCTAssertEqual(emissions.value, 1)
            XCTAssertEqual(notifications.value, 1)
            XCTAssertEqual(state.wrappedValue, textFieldUnicodeSample)

            observer.disconnect()
            field._detachGTKRuntime()

            // A duplicated connection from the second attach would still be connected
            // here and would deliver a second notification into the bound State.
            field.text = textFieldUnicodeOtherSample
            XCTAssertEqual(notifications.value, 1)

            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 18 — detach disables native -> State.
    func testDetachDisablesNativeToStateSynchronization() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)
            field._detachGTKRuntime()

            field.text = textFieldUnicodeSample

            XCTAssertEqual(field.text, textFieldUnicodeSample)
            XCTAssertEqual(state.wrappedValue, "")

            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 19 — State mutation after detach updates desired intent but not native text.
    func testStateMutationAfterDetachUpdatesDesiredButNotNative() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "attached")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)
            field._detachGTKRuntime()

            state.wrappedValue = textFieldUnicodeSample

            XCTAssertEqual(field.text, "attached")
            XCTAssertEqual(state.wrappedValue, textFieldUnicodeSample)

            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 20 — a queued pre-detach publication cannot mutate native after detach.
    func testQueuedPreDetachPublicationCannotMutateNativeAfterDetach() {
        let state = State(wrappedValue: "initial")
        let completionObserved = TextFieldCounter()
        let status = runTextFieldGTKApp { application in
            let field = UTextField(state)
            let before = textFieldNativeIdentity(field)
            field._attachGTKRuntime(application.runtime)

            afterNextTextFieldPublicationCompletion(
                field,
                runtime: application.runtime
            ) {
                XCTAssertEqual(field.text, "initial")
                field._attachGTKRuntime(application.runtime)
                XCTAssertEqual(field.text, "queued-detached")
                XCTAssertEqual(textFieldNativeIdentity(field), before)
                field._detachGTKRuntime()
                completionObserved.increment()
                application.quit()
            }

            enqueueTextFieldBackgroundStateMutation(
                state,
                value: "queued-detached",
                runtime: application.runtime
            )
            field._detachGTKRuntime()
            XCTAssertEqual(field.text, "initial")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    // Theme 21 — reattach applies the newest desired value.
    func testReattachAppliesNewestDesiredValue() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "first")
            let field = UTextField(state)
            let before = textFieldNativeIdentity(field)
            field._attachGTKRuntime(application.runtime)
            field._detachGTKRuntime()

            state.wrappedValue = textFieldUnicodeSample
            XCTAssertEqual(field.text, "first")

            field._attachGTKRuntime(application.runtime)
            XCTAssertEqual(field.text, textFieldUnicodeSample)
            XCTAssertEqual(textFieldNativeIdentity(field), before)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 22 — after reattach one native change has one current synchronization path.
    func testOneNativeChangeAfterReattachSynchronizesOnce() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)
            field._detachGTKRuntime()
            field._attachGTKRuntime(application.runtime)

            let emissions = TextFieldCounter()
            let observer = observeTextFieldNativeEmissions(
                field,
                runtime: application.runtime,
                counter: emissions
            )
            let notifications = TextFieldCounter()
            state.listen { _, _ in notifications.increment() }

            field.text = textFieldUnicodeSample

            XCTAssertEqual(emissions.value, 1)
            XCTAssertEqual(notifications.value, 1)
            XCTAssertEqual(state.wrappedValue, textFieldUnicodeSample)

            observer.disconnect()
            field._detachGTKRuntime()

            // The pre-reattach connection must be disconnected exactly once and must not
            // deliver, so a stale handler would show up as an extra notification here.
            field.text = textFieldUnicodeOtherSample
            XCTAssertEqual(notifications.value, 1)

            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 23 — UStackView removal detaches the field, reappend reattaches the same field.
    func testStackRemovalDetachesAndReappendReattachesSameField() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            let fieldIdentity = textFieldNativeIdentity(field)
            let stack = UVStack {
                UText("sibling")
            }
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            stack.append(field)
            XCTAssertEqual(textFieldNativeIdentity(field), fieldIdentity)

            field.text = textFieldUnicodeSample
            XCTAssertEqual(state.wrappedValue, textFieldUnicodeSample)

            stack.remove(field)

            state.wrappedValue = "detached-desired"
            XCTAssertEqual(field.text, textFieldUnicodeSample)

            field.text = ""
            stack.append(field)
            XCTAssertEqual(field.text, "detached-desired")
            XCTAssertEqual(textFieldNativeIdentity(field), fieldIdentity)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 24 — the runtime signal connection does not retain the field.
    func testAttachedConnectionDoesNotRetainField() {
        let status = runTextFieldGTKApp { application in
            weak var weakField: UTextField?
            var field: UTextField? = UTextField("released")
            let state = State(wrappedValue: "")
            let survivingNotifications = TextFieldCounter()
            state.listen { _, _ in survivingNotifications.increment() }
            _ = field?.text(state)
            field?._attachGTKRuntime(application.runtime)
            weakField = field
            XCTAssertNotNil(weakField)

            field = nil

            XCTAssertNil(weakField, "Changed connection and bindings must not retain UTextField")

            state.wrappedValue = "after-release"
            XCTAssertEqual(state.wrappedValue, "after-release")
            XCTAssertEqual(survivingNotifications.value, 1)

            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Theme 25 — attached direct inherited text assignment publishes to State.
    func testAttachedDirectInheritedTextAssignmentPublishesToState() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            let asEntry: GTKEntry = field
            asEntry.text = textFieldUnicodeSample

            XCTAssertEqual(state.wrappedValue, textFieldUnicodeSample)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Real logged-in Wayland product proof: published GTKApplication/GTKWindow through the
    // Ultra App/Window path, a real BodyBuilder UStackView hierarchy, runtime attach by the
    // existing hierarchy propagation, and one public Ultra State<String>.
    func testRealWaylandTextFieldProductScenario() throws {
        guard ProcessInfo.processInfo.environment["XDG_SESSION_TYPE"] == "wayland" else {
            throw XCTSkip("Requires the real logged-in Ubuntu Wayland session")
        }

        let evidence = TextFieldWaylandEvidence()
        let notifications = TextFieldCounter()

        MainActor.assumeIsolated {
            gtk_init()

            let state = State(wrappedValue: textFieldUnicodeSample)
            let field = UTextField(state)
            let identityBeforePresentation = textFieldNativeIdentity(field)
            state.listen { _, _ in notifications.increment() }

            let stack = UVStack {
                UText("Wayland text field proof")
                field
            }
            let window = Window { stack }
                .title("Ultra GTK UTextField Wayland Proof")
                .size(480, 180)
            let app = TextFieldWaylandApp(window: window)
            evidence.record(
                "singleEffectiveAppWindow",
                app.body.appBuilderContent._windows().count == 1
            )

            Task { @MainActor in
                await Task.yield()
                await Task.yield()

                // 5 — same native identity after real presentation.
                evidence.record(
                    "identityStableThroughPresentation",
                    textFieldNativeIdentity(field) == identityBeforePresentation
                )
                evidence.record("hierarchyHasFieldAsChild", stack.children.count == 2 && stack.children[1] === field)
                evidence.record("initialStateMaterialized", field.text == textFieldUnicodeSample)

                // 6 — State -> native through the real reactive path.
                state.wrappedValue = textFieldUnicodeOtherSample
                evidence.record("stateDrivesNative", field.text == textFieldUnicodeOtherSample)

                // 7/8 — deterministic unsuppressed native edit empty -> non-empty, and the
                // bound State must receive the exact native value.
                field.text = ""
                field.text = textFieldUnicodeSample
                evidence.record("nativeEditPublishedExactValue", state.wrappedValue == textFieldUnicodeSample)
                evidence.record("nativeIsAuthoritative", field.text == textFieldUnicodeSample)

                // 9 — remove the field through the real hierarchy lifecycle.
                stack.remove(field)
                evidence.record("fieldRemovedFromHierarchy", !stack.children.contains { $0 === field })

                // 10 — State mutation while detached must not change native text.
                let nativeWhileDetached = field.text
                state.wrappedValue = "detached-desired"
                evidence.record(
                    "detachedStateMutationLeavesNativeAlone",
                    field.text == nativeWhileDetached && nativeWhileDetached == textFieldUnicodeSample
                )

                // 11 — reattach must materialize the latest desired value.
                stack.append(field)
                evidence.record("reattachMaterializesLatestDesired", field.text == "detached-desired")
                evidence.record(
                    "identityStableThroughDetachReattach",
                    textFieldNativeIdentity(field) == identityBeforePresentation
                )

                // 12 — one more empty -> non-empty unsuppressed change must synchronize exactly
                // once: no duplicate path survived the detach/reattach cycle.
                field.text = ""
                let notificationsBeforeFinalEdit = notifications.value
                field.text = "final-native-edit"
                evidence.recordDelta(
                    "finalEditNotifications",
                    notifications.value - notificationsBeforeFinalEdit
                )
                evidence.record("finalEditPublished", state.wrappedValue == "final-native-edit")

                // 13 — tear the hierarchy down through the real App/window path while the
                // runtime is still active, so only the detach itself can stop publication.
                window._teardownGTKHierarchy()
                state.wrappedValue = "post-teardown-mutation"
                evidence.record(
                    "teardownDetachesRuntimeHierarchy",
                    field.text == "final-native-edit" && state.wrappedValue == "post-teardown-mutation"
                )
                evidence.record(
                    "identityStableThroughTeardown",
                    textFieldNativeIdentity(field) == identityBeforePresentation
                )

                app._quit()
            }

            let status = app.run()
            XCTAssertEqual(status, 0)
        }

        XCTAssertEqual(evidence.value("identityStableThroughPresentation"), true)
        XCTAssertEqual(evidence.value("hierarchyHasFieldAsChild"), true)
        XCTAssertEqual(evidence.value("initialStateMaterialized"), true)
        XCTAssertEqual(evidence.value("stateDrivesNative"), true)
        XCTAssertEqual(evidence.value("nativeEditPublishedExactValue"), true)
        XCTAssertEqual(evidence.value("nativeIsAuthoritative"), true)
        XCTAssertEqual(evidence.value("fieldRemovedFromHierarchy"), true)
        XCTAssertEqual(evidence.value("detachedStateMutationLeavesNativeAlone"), true)
        XCTAssertEqual(evidence.value("reattachMaterializesLatestDesired"), true)
        XCTAssertEqual(evidence.value("identityStableThroughDetachReattach"), true)
        XCTAssertEqual(evidence.value("finalEditPublished"), true)
        XCTAssertEqual(evidence.delta("finalEditNotifications"), 1)
        XCTAssertEqual(evidence.value("singleEffectiveAppWindow"), true)
        XCTAssertEqual(evidence.value("teardownDetachesRuntimeHierarchy"), true)
        XCTAssertEqual(evidence.value("identityStableThroughTeardown"), true)
    }

    // Theme 26 — detached direct inherited text mutation does not publish State.
    func testDetachedDirectInheritedTextMutationDoesNotPublishState() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "declarative")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)
            field._detachGTKRuntime()

            let asEntry: GTKEntry = field
            asEntry.text = textFieldUnicodeSample

            XCTAssertEqual(state.wrappedValue, "declarative")

            field._attachGTKRuntime(application.runtime)
            XCTAssertEqual(field.text, "declarative")

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Additional contract coverage — additive State bindings keep driving native text.
    func testAdditiveStateBindingsBothDriveNativeText() {
        let status = runTextFieldGTKApp { application in
            let first = State(wrappedValue: "")
            let second = State(wrappedValue: "")
            let field = UTextField(first)
            _ = field.text(second)
            field._attachGTKRuntime(application.runtime)

            second.wrappedValue = textFieldUnicodeOtherSample
            XCTAssertEqual(field.text, textFieldUnicodeOtherSample)

            first.wrappedValue = textFieldUnicodeSample
            XCTAssertEqual(field.text, textFieldUnicodeSample)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Additional contract coverage — native truth refreshes desired intent for reattach.
    func testUnsuppressedNativeChangeRefreshesDesiredIntent() {
        let status = runTextFieldGTKApp { application in
            let field = UTextField("")
            field._attachGTKRuntime(application.runtime)

            field.text = textFieldUnicodeSample
            field._detachGTKRuntime()
            field._attachGTKRuntime(application.runtime)

            XCTAssertEqual(field.text, textFieldUnicodeSample)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Wave 8.3 — an older queued State publication must not beat newer scalar intent.
    func testOlderQueuedStatePublicationCannotOverwriteNewerScalar() {
        let state = State(wrappedValue: "initial")
        let completionObserved = TextFieldCounter()
        let status = runTextFieldGTKApp { application in
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            afterNextTextFieldPublicationCompletion(
                field,
                runtime: application.runtime
            ) {
                XCTAssertEqual(field.text, "scalar-B")
                field._detachGTKRuntime()
                completionObserved.increment()
                application.quit()
            }

            enqueueTextFieldBackgroundStateMutation(
                state,
                value: "queued-A",
                runtime: application.runtime
            )
            _ = field.text("scalar-B")
            XCTAssertEqual(field.text, "scalar-B")
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    // Wave 8.3.5 — an off-thread publication really is marshalled and applied on the runtime.
    func testAttachedBackgroundPublicationMarshalsAndConvergesNative() {
        let state = State(wrappedValue: "initial")
        let completionObserved = TextFieldCounter()
        let status = runTextFieldGTKApp { application in
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            afterNextTextFieldPublicationCompletion(
                field,
                runtime: application.runtime
            ) {
                XCTAssertEqual(field.text, "background-queued")
                completionObserved.increment()
                field._detachGTKRuntime()
                application.quit()
            }

            enqueueTextFieldBackgroundStateMutation(
                state,
                value: "background-queued",
                runtime: application.runtime
            )
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(completionObserved.value, 1)
    }

    // Wave 8.2 — a repeated equal scalar product write performs no native write.
    func testRepeatedEqualScalarWritePerformsNoNativeWrite() {
        let status = runTextFieldGTKApp { application in
            let field = UTextField("")
            field._attachGTKRuntime(application.runtime)

            let emissions = TextFieldCounter()
            let observer = observeTextFieldNativeEmissions(
                field,
                runtime: application.runtime,
                counter: emissions
            )

            _ = field.text(textFieldUnicodeSample)
            let emissionsAfterFirstWrite = emissions.value
            XCTAssertGreaterThan(emissionsAfterFirstWrite, 0)

            _ = field.text(textFieldUnicodeSample)
            XCTAssertEqual(
                emissions.value,
                emissionsAfterFirstWrite,
                "Equal scalar product write must not touch native text"
            )
            XCTAssertEqual(field.text, textFieldUnicodeSample)

            observer.disconnect()
            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Wave 8.6 — a multi-emission native replacement still converges every unequal State.
    func testNonEmptyToNonEmptyNativeChangeConvergesEveryBoundState() {
        let status = runTextFieldGTKApp { application in
            let first = State(wrappedValue: "alpha")
            let second = State(wrappedValue: "beta")
            let field = UTextField(first)
            _ = field.text(second)
            field._attachGTKRuntime(application.runtime)

            // Non-empty -> non-empty may expose several native emissions; only the final
            // native truth may remain published into every bound State.
            field.text = textFieldUnicodeSample

            XCTAssertEqual(field.text, textFieldUnicodeSample)
            XCTAssertEqual(first.wrappedValue, textFieldUnicodeSample)
            XCTAssertEqual(second.wrappedValue, textFieldUnicodeSample)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Wave 8.5 — product writes must not leave the field permanently deaf to native edits.
    func testProductWritesLeaveFieldResponsiveToGenuineNativeChanges() {
        let status = runTextFieldGTKApp { application in
            let state = State(wrappedValue: "")
            let field = UTextField(state)
            field._attachGTKRuntime(application.runtime)

            _ = field.text("a")
            _ = field.text("b")
            state.wrappedValue = "c"
            _ = field.text("")

            XCTAssertEqual(state.wrappedValue, "c")

            field.text = textFieldUnicodeSample

            XCTAssertEqual(field.text, textFieldUnicodeSample)
            XCTAssertEqual(state.wrappedValue, textFieldUnicodeSample)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // Wave 8.6 — installing another binding during a native fan-out must stay safe.
    func testAdditiveBindingInstalledDuringNativeFanOutStaysSafe() {
        let status = runTextFieldGTKApp { application in
            let first = State(wrappedValue: "")
            let late = State(wrappedValue: "")
            let field = UTextField(first)
            field._attachGTKRuntime(application.runtime)

            let reentriesInstalled = TextFieldCounter()
            _ = first.listen { _, _ in
                guard reentriesInstalled.value == 0 else { return }
                reentriesInstalled.increment()
                _ = field.text(late)
            }

            field.text = textFieldUnicodeSample

            field.text = ""
            field.text = textFieldUnicodeOtherSample

            XCTAssertEqual(reentriesInstalled.value, 1)
            XCTAssertEqual(field.text, textFieldUnicodeOtherSample)
            XCTAssertEqual(first.wrappedValue, field.text)
            XCTAssertEqual(late.wrappedValue, field.text)

            field._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }
}

#endif
