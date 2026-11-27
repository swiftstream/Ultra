#if ULTRA_GTK_TESTS

import Dispatch
import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

private func runActivityIndicatorGTKApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.activity-indicator.tests",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

private final class GTKActivityIndicatorCounter: @unchecked Sendable {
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

private final class GTKActivityIndicatorBackgroundStateMutation: @unchecked Sendable {
    private let state: State<Bool>
    private let runtime: GTKMainActorRuntime
    private let completion = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var processEntryThreadObservation: Bool?

    init(state: State<Bool>, runtime: GTKMainActorRuntime) {
        self.state = state
        self.runtime = runtime
    }

    func start(value: Bool) {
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
private func enqueueActivityIndicatorBackgroundStateMutation(
    _ state: State<Bool>,
    value: Bool,
    runtime: GTKMainActorRuntime,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let mutation = GTKActivityIndicatorBackgroundStateMutation(state: state, runtime: runtime)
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
private func afterNextActivityIndicatorPublicationCompletion(
    _ indicator: UActivityIndicator,
    runtime: GTKMainActorRuntime,
    _ body: @escaping @MainActor @Sendable () -> Void
) {
    indicator._observeNextGTKStartedPublicationCompletionForTesting {
        runtime.submit(body)
    }
}

@MainActor
private func activityIndicatorNativePointer(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

@MainActor
private func activityIndicatorNativeWidgetPointer(
    _ view: GTKView
) -> UnsafeMutablePointer<GtkWidget> {
    view.withNativeWidget {
        UnsafeMutableRawPointer($0).assumingMemoryBound(to: GtkWidget.self)
    }
}

/// Native GTK oracle over the same object returned by withNativeWidget. Production exposes no spinning getter.
@MainActor
private func activityIndicatorNativeSpinning(_ indicator: UActivityIndicator) -> Bool {
    gtk_spinner_get_spinning(activityIndicatorNativePointer(indicator)) != 0
}

@MainActor
private func activityIndicatorNativeVisible(_ indicator: UActivityIndicator) -> Bool {
    gtk_widget_get_visible(activityIndicatorNativeWidgetPointer(indicator)) != 0
}

@MainActor
private func activityIndicatorNativeTypeName(_ view: GTKView) -> String {
    let instance = UnsafeMutableRawPointer(activityIndicatorNativePointer(view))
        .assumingMemoryBound(to: GTypeInstance.self)
    guard let name = g_type_name_from_instance(instance) else { return "<nil>" }
    return String(cString: name)
}

private let activityIndicatorLaneRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

private func activityIndicatorSource(named relativePath: String) throws -> String {
    try String(
        contentsOf: activityIndicatorLaneRoot.appendingPathComponent(relativePath),
        encoding: .utf8
    )
}

/// Removes comments and string bodies before source census/order assertions. Nested Swift block comments
/// are tracked, so comments and diagnostic text cannot inflate or conceal the measured source surface.
private func activityIndicatorCodeOnlySource(_ source: String) -> String {
    let characters = Array(source)
    var output = ""
    output.reserveCapacity(characters.count)
    var index = 0
    var blockDepth = 0
    var inString = false
    var escaped = false

    func pairIs(_ first: Character, _ second: Character) -> Bool {
        index + 1 < characters.count && characters[index] == first && characters[index + 1] == second
    }

    while index < characters.count {
        let character = characters[index]
        if blockDepth > 0 {
            if pairIs("/", "*") { blockDepth += 1; index += 2; continue }
            if pairIs("*", "/") { blockDepth -= 1; index += 2; continue }
            if character == "\n" { output.append(character) }
            index += 1
            continue
        }
        if inString {
            if escaped { escaped = false; index += 1; continue }
            if character == "\\" { escaped = true; index += 1; continue }
            if character == "\"" { inString = false }
            index += 1
            continue
        }
        if pairIs("/", "/") {
            while index < characters.count && characters[index] != "\n" { index += 1 }
            continue
        }
        if pairIs("/", "*") { blockDepth = 1; index += 2; continue }
        if character == "\"" {
            inString = true
            output.append("\"\"")
            index += 1
            continue
        }
        output.append(character)
        index += 1
    }
    return output
}

private func activityIndicatorNormalized(_ source: String) -> String {
    source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

private func activityIndicatorFunctionBody(
    named name: String,
    in source: String
) throws -> String {
    let code = activityIndicatorCodeOnlySource(source)
    let escapedName = NSRegularExpression.escapedPattern(for: name)
    let regex = try NSRegularExpression(pattern: #"\bfunc\s+"# + escapedName + #"\s*\("#)
    guard let match = regex.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)),
          let matchEnd = Range(match.range, in: code)?.upperBound,
          let openingBrace = code[matchEnd...].firstIndex(of: "{") else {
        throw NSError(
            domain: "GTKActivityIndicatorTests.SourceProof",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Missing function body for \(name)"]
        )
    }

    var depth = 0
    var cursor = openingBrace
    while cursor < code.endIndex {
        if code[cursor] == "{" { depth += 1 }
        if code[cursor] == "}" {
            depth -= 1
            if depth == 0 {
                return String(code[code.index(after: openingBrace)..<cursor])
            }
        }
        cursor = code.index(after: cursor)
    }
    throw NSError(
        domain: "GTKActivityIndicatorTests.SourceProof",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "Unbalanced function body for \(name)"]
    )
}

private func activityIndicatorPortablePublicCensus(in source: String) throws -> [String: Int] {
    let code = activityIndicatorCodeOnlySource(source)
    let marker = "public extension DeclarativeProtocol"
    guard let markerRange = code.range(of: marker) else {
        throw NSError(
            domain: "GTKActivityIndicatorTests.SourceProof",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Missing public DeclarativeProtocol extension"]
        )
    }
    let publicExtension = code[markerRange.upperBound...]
    let regex = try NSRegularExpression(
        pattern: #"(?m)^\s*func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\("#
    )
    let string = String(publicExtension)
    let matches = regex.matches(in: string, range: NSRange(string.startIndex..., in: string))
    var result: [String: Int] = [:]
    for match in matches {
        guard let range = Range(match.range(at: 1), in: string) else { continue }
        result[String(string[range]), default: 0] += 1
    }
    return result
}

private func activityIndicatorPublicDeclarationLines(in source: String) throws -> [String] {
    let code = activityIndicatorCodeOnlySource(source)
    let accessModifier = try NSRegularExpression(pattern: #"\b(?:public|open)\b"#)
    let declarationKeyword = try NSRegularExpression(
        pattern: #"\b(?:class|struct|enum|protocol|typealias|let|var|func|subscript|init|operator|extension)\b"#
    )

    return code.components(separatedBy: "\n")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { line in
            let range = NSRange(line.startIndex..., in: line)
            return accessModifier.firstMatch(in: line, range: range) != nil
                && declarationKeyword.firstMatch(in: line, range: range) != nil
        }
}

private func activityIndicatorSHA256(of url: URL) throws -> String {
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
            domain: "GTKActivityIndicatorTests.SHA256",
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
            domain: "GTKActivityIndicatorTests.SHA256",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "sha256sum returned no digest for \(url.path)"]
        )
    }
    return String(digest)
}

private struct GTKActivityIndicatorWaylandDiagnostic: Sendable {
    let level: Int32
    let message: String
}

private final class GTKActivityIndicatorWaylandDiagnosticSink: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [GTKActivityIndicatorWaylandDiagnostic] = []

    var records: [GTKActivityIndicatorWaylandDiagnostic] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func record(level: Int32, message: String) {
        lock.lock()
        storage.append(GTKActivityIndicatorWaylandDiagnostic(level: level, message: message))
        lock.unlock()
    }

    func reset() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}

private let activityIndicatorWaylandDiagnosticDomains = ["Gtk", "Gdk", "GLib", "GLib-GObject", "GLib-GIO"]
private let activityIndicatorWaylandDiagnosticMaskValue =
    G_LOG_LEVEL_CRITICAL.rawValue | G_LOG_LEVEL_WARNING.rawValue

@MainActor
private final class GTKActivityIndicatorWaylandDiagnostics {
    let sink = GTKActivityIndicatorWaylandDiagnosticSink()
    private var handlerIDs: [String: guint] = [:]

    func install() {
        sink.reset()
        handlerIDs.removeAll()
        for domain in activityIndicatorWaylandDiagnosticDomains {
            let handlerID = g_log_set_handler(
                domain,
                GLogLevelFlags(rawValue: activityIndicatorWaylandDiagnosticMaskValue),
                { _, level, message, userData in
                    guard let userData else { return }
                    Unmanaged<GTKActivityIndicatorWaylandDiagnosticSink>
                        .fromOpaque(userData)
                        .takeUnretainedValue()
                        .record(
                            level: level.rawValue,
                            message: message.map { String(cString: $0) } ?? "<nil>"
                        )
                },
                Unmanaged.passUnretained(sink).toOpaque()
            )
            handlerIDs[domain] = guint(truncatingIfNeeded: handlerID)
        }
    }

    func remove() {
        for (domain, handlerID) in handlerIDs {
            g_log_remove_handler(domain, handlerID)
        }
        handlerIDs.removeAll()
        sink.reset()
    }
}

private final class GTKActivityIndicatorWaylandEvidence: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Bool] = [:]

    func record(_ key: String, _ value: Bool) {
        lock.lock()
        storage[key] = value
        lock.unlock()
    }

    func value(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage[key] ?? false
    }
}

@MainActor
private final class GTKActivityIndicatorWaylandApp: Ultra.App {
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

@MainActor
private func activityIndicatorWaylandActiveApplication(_ app: Ultra.App) -> GTKApplication {
    var current: Mirror? = Mirror(reflecting: app)
    while let level = current {
        for child in level.children where child.label == "activeApplication" {
            if let application = child.value as? GTKApplication { return application }
        }
        current = level.superclassMirror
    }
    preconditionFailure("Ultra GTK App exposes no active GTKApplication")
}

final class GTKActivityIndicatorTests: XCTestCase {
    // AI01 / AI02 — default construction is the canonical product over one real GtkSpinner, stopped and hidden.
    func testAI01AI02CanonicalDefaultIsStoppedAndHiddenGtkSpinner() {
        MainActor.assumeIsolated {
            gtk_init()
            let indicator: UActivityIndicator = UActivityIndicator()
            let identity = activityIndicatorNativePointer(indicator)

            XCTAssertEqual(activityIndicatorNativeTypeName(indicator), "GtkSpinner")
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
            XCTAssertFalse(indicator.isVisible)
            XCTAssertTrue(type(of: indicator) == UActivityIndicator.self)
            XCTAssertEqual(activityIndicatorNativePointer(indicator), identity)
        }
    }

    // AI03 — the deprecated legacy typealias resolves to the canonical product type.
    @available(*, deprecated, message: "The legacy spelling is exercised only for AI03.")
    func testAI03DeprecatedAliasResolvesToUActivityIndicator() {
        MainActor.assumeIsolated {
            gtk_init()
            let legacy: ActivityIndicator = ActivityIndicator()
            let canonical: UActivityIndicator = legacy
            XCTAssertTrue(legacy === canonical)
            XCTAssertTrue(type(of: legacy) == UActivityIndicator.self)
            XCTAssertEqual(activityIndicatorNativeTypeName(legacy), "GtkSpinner")
        }
    }

    // AI04 — declarativeView is the same product instance.
    func testAI04DeclarativeViewReturnsSelf() {
        MainActor.assumeIsolated {
            gtk_init()
            let indicator = UActivityIndicator()
            XCTAssertTrue(indicator.declarativeView === indicator)
        }
    }

    // AI05 — a BodyBuilder root passed through the real Window hierarchy keeps the native identity.
    func testAI05BodyBuilderRootPreservesNativeIdentity() {
        let status = runActivityIndicatorGTKApp { application in
            let indicator = UActivityIndicator()
            let identity = activityIndicatorNativePointer(indicator)
            let nativeWindow = application.makeWindow()
            let window = Window { indicator }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            XCTAssertEqual(activityIndicatorNativePointer(indicator), identity)
            XCTAssertTrue(indicator.declarativeView === indicator)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // AI06 — nested UStackView/UView BodyBuilder composition preserves the same spinner object.
    func testAI06NestedStackAndViewPreserveNativeIdentity() {
        let status = runActivityIndicatorGTKApp { application in
            let indicator = UActivityIndicator()
            let identity = activityIndicatorNativePointer(indicator)
            let wrapper = UView { indicator }
            let stack = UVStack { wrapper }
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            XCTAssertEqual(stack.children.count, 1)
            XCTAssertTrue(stack.children[0] === wrapper)
            XCTAssertEqual(wrapper.children.count, 1)
            XCTAssertTrue(wrapper.children[0] === indicator)
            XCTAssertEqual(activityIndicatorNativePointer(indicator), identity)
            XCTAssertEqual(activityIndicatorNativeTypeName(indicator), "GtkSpinner")

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    // AI07-AI09 — scalar started is fluent, synchronous, idempotently stable, and uses native spinning truth.
    func testAI07AI08AI09ScalarStartedTransitionsAreFluentAndStable() {
        MainActor.assumeIsolated {
            gtk_init()
            let indicator = UActivityIndicator()
            let identity = activityIndicatorNativePointer(indicator)

            XCTAssertTrue(indicator.started(true) === indicator)
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
            XCTAssertTrue(indicator.started(true) === indicator)
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))

            XCTAssertTrue(indicator.started(false) === indicator)
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
            XCTAssertTrue(indicator.started(false) === indicator)
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
            XCTAssertEqual(activityIndicatorNativePointer(indicator), identity)
        }
    }

    // AI10-AI12 — stopped policy changes update only visibility; running toggles preserve native state until the next stop.
    func testAI10AI11AI12HidePolicyUsesStoppedAndRunningSemantics() {
        MainActor.assumeIsolated {
            gtk_init()
            let indicator = UActivityIndicator()

            XCTAssertTrue(indicator.hidesWhenStopped(false) === indicator)
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))

            XCTAssertTrue(indicator.hidesWhenStopped(true) === indicator)
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))

            _ = indicator.started(true)
            let visibleWhileRunning = activityIndicatorNativeVisible(indicator)
            let spinningWhileRunning = activityIndicatorNativeSpinning(indicator)
            XCTAssertTrue(indicator.hidesWhenStopped(false) === indicator)
            XCTAssertEqual(activityIndicatorNativeVisible(indicator), visibleWhileRunning)
            XCTAssertEqual(activityIndicatorNativeSpinning(indicator), spinningWhileRunning)
            XCTAssertTrue(indicator.hidesWhenStopped(true) === indicator)
            XCTAssertEqual(activityIndicatorNativeVisible(indicator), visibleWhileRunning)
            XCTAssertEqual(activityIndicatorNativeSpinning(indicator), spinningWhileRunning)

            _ = indicator.started(false)
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator), "The latest stopped policy must hide on stop")
        }
    }

    // AI13 — hide=false preserves a direct inherited visibility override through product start and stop.
    func testAI13HideFalsePreservesDirectVisibilityAcrossStarted() {
        MainActor.assumeIsolated {
            gtk_init()
            let indicator = UActivityIndicator()
            _ = indicator.hidesWhenStopped(false)

            indicator.isVisible = false
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
            XCTAssertTrue(indicator.started(true) === indicator)
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))

            XCTAssertTrue(indicator.started(false) === indicator)
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))

            indicator.isVisible = true
            XCTAssertTrue(indicator.started(true) === indicator)
            XCTAssertTrue(indicator.started(false) === indicator)
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))
        }
    }

    // AI14 — animate returns the same object and produces started(true) behavior.
    func testAI14AnimateUsesTheProductStartedTrueBehavior() {
        MainActor.assumeIsolated {
            gtk_init()
            let indicator = UActivityIndicator()
            let identity = activityIndicatorNativePointer(indicator)

            XCTAssertTrue(indicator.animate() === indicator)
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
            XCTAssertEqual(activityIndicatorNativePointer(indicator), identity)
        }
    }

    // AI15 — an initially false State is synchronously reflected in the same native spinner.
    func testAI15InitialFalseStateAppliesImmediately() {
        MainActor.assumeIsolated {
            gtk_init()
            let state = State(wrappedValue: false)
            let indicator = UActivityIndicator().started(state)
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
        }
    }

    // AI16 — an initially true State is synchronously reflected in the same native spinner.
    func testAI16InitialTrueStateAppliesImmediately() {
        MainActor.assumeIsolated {
            gtk_init()
            let state = State(wrappedValue: true)
            let indicator = UActivityIndicator().started(state)
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))
        }
    }

    // AI17 — attached mutation on GTK's process-entry thread applies before the State setter returns.
    func testAI17AttachedProcessEntryStateMutationAppliesImmediately() {
        let immediateTransitions = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let state = State(wrappedValue: false)
            let indicator = UActivityIndicator().started(state)
            indicator._attachGTKRuntime(application.runtime)

            XCTAssertTrue(application.runtime.isProcessEntryThread)
            state.wrappedValue = true
            let startedImmediately = activityIndicatorNativeSpinning(indicator)
                && activityIndicatorNativeVisible(indicator)
            state.wrappedValue = false
            let stoppedImmediately = !activityIndicatorNativeSpinning(indicator)
                && !activityIndicatorNativeVisible(indicator)
            if startedImmediately && stoppedImmediately { immediateTransitions.increment() }

            indicator._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(immediateTransitions.value, 1)
    }

    // AI18 — a non-process-entry State mutation publishes through runtime.submit and completes deterministically.
    func testAI18BackgroundStateMutationUsesRuntimeSubmit() {
        let applied = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let state = State(wrappedValue: false)
            let indicator = UActivityIndicator().started(state)
            indicator._attachGTKRuntime(application.runtime)

            afterNextActivityIndicatorPublicationCompletion(indicator, runtime: application.runtime) {
                if activityIndicatorNativeSpinning(indicator) && activityIndicatorNativeVisible(indicator) {
                    applied.increment()
                }
                indicator._detachGTKRuntime()
                application.quit()
            }
            enqueueActivityIndicatorBackgroundStateMutation(
                state,
                value: true,
                runtime: application.runtime
            )
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator), "Background publication must queue to GTK")
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(applied.value, 1)
    }

    // AI19 — a detached State mutation updates declarative input without changing either native property.
    func testAI19DetachedStateMutationLeavesNativeSpinnerUnchanged() {
        let nativeUnchanged = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let state = State(wrappedValue: true)
            let indicator = UActivityIndicator().started(state)
            indicator._attachGTKRuntime(application.runtime)
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))

            indicator._detachGTKRuntime()
            state.wrappedValue = false
            if activityIndicatorNativeSpinning(indicator)
                && activityIndicatorNativeVisible(indicator)
                && !state.wrappedValue {
                nativeUnchanged.increment()
            }

            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(nativeUnchanged.value, 1)
    }

    // AI20 — reattach replays the latest detached State value on the same native object.
    func testAI20ReattachReplaysLatestDesiredValueOnSameSpinner() {
        let replayed = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let state = State(wrappedValue: false)
            let indicator = UActivityIndicator().started(state)
            let identity = activityIndicatorNativePointer(indicator)
            indicator._attachGTKRuntime(application.runtime)
            indicator._detachGTKRuntime()

            state.wrappedValue = true
            let unchangedWhileDetached = !activityIndicatorNativeSpinning(indicator)
                && !activityIndicatorNativeVisible(indicator)
            indicator._attachGTKRuntime(application.runtime)
            let latestApplied = activityIndicatorNativeSpinning(indicator)
                && activityIndicatorNativeVisible(indicator)
                && activityIndicatorNativePointer(indicator) == identity
            if unchangedWhileDetached && latestApplied { replayed.increment() }

            indicator._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(replayed.value, 1)
    }

    // AI21 — an already queued pre-detach publication cannot mutate GTK after detach.
    func testAI21QueuedPreDetachPublicationCannotMutateNativeAfterDetach() {
        let rejected = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let state = State(wrappedValue: false)
            let indicator = UActivityIndicator().started(state)
            indicator._attachGTKRuntime(application.runtime)

            afterNextActivityIndicatorPublicationCompletion(indicator, runtime: application.runtime) {
                let unchanged = !activityIndicatorNativeSpinning(indicator)
                    && !activityIndicatorNativeVisible(indicator)
                if unchanged { rejected.increment() }
                application.quit()
            }
            enqueueActivityIndicatorBackgroundStateMutation(
                state,
                value: true,
                runtime: application.runtime
            )
            indicator._detachGTKRuntime()
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(rejected.value, 1)
    }

    // AI22 — an old epoch cannot reconcile after reattach; a direct native override makes stale replay observable.
    func testAI22QueuedOldEpochCannotApplyAfterReattach() {
        let rejected = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let state = State(wrappedValue: false)
            let indicator = UActivityIndicator().started(state)
            let identity = activityIndicatorNativePointer(indicator)
            indicator._attachGTKRuntime(application.runtime)

            afterNextActivityIndicatorPublicationCompletion(indicator, runtime: application.runtime) {
                let oldEpochRejected = !activityIndicatorNativeSpinning(indicator)
                    && !activityIndicatorNativeVisible(indicator)
                    && activityIndicatorNativePointer(indicator) == identity
                if oldEpochRejected { rejected.increment() }
                application.quit()
            }
            enqueueActivityIndicatorBackgroundStateMutation(
                state,
                value: false,
                runtime: application.runtime
            )

            indicator._detachGTKRuntime()
            state.wrappedValue = true
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            indicator._attachGTKRuntime(application.runtime)
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))

            indicator.stop()
            indicator.isVisible = false
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(rejected.value, 1)
    }

    // AI23 — an older queued State item reads the latest desired snapshot after a newer scalar write.
    func testAI23OlderQueuedStateCannotOverwriteNewerScalar() {
        let latestScalarWon = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let state = State(wrappedValue: false)
            let indicator = UActivityIndicator().started(state)
            indicator._attachGTKRuntime(application.runtime)

            afterNextActivityIndicatorPublicationCompletion(indicator, runtime: application.runtime) {
                let stopped = !activityIndicatorNativeSpinning(indicator)
                    && !activityIndicatorNativeVisible(indicator)
                if stopped { latestScalarWon.increment() }
                application.quit()
            }
            enqueueActivityIndicatorBackgroundStateMutation(
                state,
                value: true,
                runtime: application.runtime
            )

            XCTAssertTrue(indicator.started(false) === indicator)
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(latestScalarWon.value, 1)
    }

    // AI24 — repeated State bindings are additive: either State can update the shared latest desired value.
    func testAI24RepeatedStateBindingsAreAdditive() throws {
        let source = activityIndicatorNormalized(
            activityIndicatorCodeOnlySource(
                try activityIndicatorSource(named: "Sources/Kit/Views/Linux/LinuxActivityIndicator.swift")
            )
        )
        XCTAssertTrue(source.contains("public func started(_ binding: State<Bool>) -> Self"))
        XCTAssertEqual(
            source.components(separatedBy: "LinuxGTKFluentPropertyBinding<GTKActivityIndicatorPublicationToken> {").count - 1,
            1,
            "Each started(State) call must create one fresh publication bridge"
        )
        XCTAssertTrue(source.contains("startedBindings.append(publicationBinding)"))
        XCTAssertTrue(source.contains("binding.listen { [desiredState, publicationBinding] _, newValue in"))
        XCTAssertTrue(source.contains(".hold(in: stateBindingHolder)"))

        let bothBindingsDroveSpinner = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let first = State(wrappedValue: false)
            let second = State(wrappedValue: false)
            let indicator = UActivityIndicator()
            XCTAssertTrue(indicator.started(first) === indicator)
            XCTAssertTrue(indicator.started(second) === indicator)
            indicator._attachGTKRuntime(application.runtime)

            first.wrappedValue = true
            let firstDrove = activityIndicatorNativeSpinning(indicator)
            second.wrappedValue = false
            let secondDroveStopped = !activityIndicatorNativeSpinning(indicator)
                && !activityIndicatorNativeVisible(indicator)
            second.wrappedValue = true
            let secondDroveStarted = activityIndicatorNativeSpinning(indicator)
                && activityIndicatorNativeVisible(indicator)
            first.wrappedValue = false
            let firstDroveStopped = !activityIndicatorNativeSpinning(indicator)
                && !activityIndicatorNativeVisible(indicator)

            if firstDrove && secondDroveStopped && secondDroveStarted && firstDroveStopped {
                bothBindingsDroveSpinner.increment()
            }
            indicator._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(bothBindingsDroveSpinner.value, 1)
    }

    // AI25 — installing a second binding applies its current value immediately as the latest desired state.
    func testAI25SecondBindingCurrentValueAppliesImmediately() {
        MainActor.assumeIsolated {
            gtk_init()
            let first = State(wrappedValue: false)
            let second = State(wrappedValue: true)
            let indicator = UActivityIndicator().started(first)
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))

            XCTAssertTrue(indicator.started(second) === indicator)
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))
        }
    }

    // AI26 — owner teardown cancels its listener while an unrelated listener on that State remains live.
    func testAI26TeardownCancelsOwnedListenerAndPreservesUnrelatedListener() {
        MainActor.assumeIsolated {
            gtk_init()
            let state = State(wrappedValue: false)
            let unrelatedNotifications = GTKActivityIndicatorCounter()
            let ownedPublicationCompletions = GTKActivityIndicatorCounter()
            let unrelatedListener = state.listen { _, _ in unrelatedNotifications.increment() }
            var indicator: UActivityIndicator? = UActivityIndicator().started(state)
            weak let weakIndicator = indicator
            indicator?._observeNextGTKStartedPublicationCompletionForTesting {
                ownedPublicationCompletions.increment()
            }

            indicator = nil
            XCTAssertNil(weakIndicator)
            state.wrappedValue = true

            XCTAssertEqual(unrelatedNotifications.value, 1)
            XCTAssertEqual(ownedPublicationCompletions.value, 0)
            _ = unrelatedListener
        }
    }

    // AI27 — a queued publication after deinit drains safely without retaining or touching the dead indicator.
    func testAI27QueuedPublicationAfterTeardownCannotReachDeallocatedIndicator() throws {
        let production = try activityIndicatorSource(
            named: "Sources/Kit/Views/Linux/LinuxActivityIndicator.swift"
        )
        let productCode = activityIndicatorNormalized(activityIndicatorCodeOnlySource(production))
        XCTAssertTrue(
            productCode.contains(
                "deinit { startedBindings.forEach { $0.invalidate() } attachedRuntime = nil }"
            ),
            "F12 must detect removal of binding invalidation during product teardown"
        )

        let completion = GTKActivityIndicatorCounter()
        let releasedBeforeQueueDrain = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let state = State(wrappedValue: false)
            var indicator: UActivityIndicator? = UActivityIndicator().started(state)
            weak let weakIndicator = indicator
            indicator?._attachGTKRuntime(application.runtime)
            afterNextActivityIndicatorPublicationCompletion(
                indicator!,
                runtime: application.runtime
            ) {
                completion.increment()
                application.quit()
            }

            enqueueActivityIndicatorBackgroundStateMutation(
                state,
                value: true,
                runtime: application.runtime
            )
            indicator = nil
            if weakIndicator == nil { releasedBeforeQueueDrain.increment() }
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(releasedBeforeQueueDrain.value, 1)
        XCTAssertEqual(completion.value, 1)
    }

    // AI28 — direct isVisible is a native-only override; product reconciliation still uses the frozen policy.
    func testAI28DirectVisibilityOverrideDoesNotBecomeProductState() {
        MainActor.assumeIsolated {
            gtk_init()
            let indicator = UActivityIndicator()
            indicator.isVisible = true
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))

            _ = indicator.started(false)
            XCTAssertFalse(activityIndicatorNativeVisible(indicator))
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            _ = indicator.started(true)
            XCTAssertTrue(activityIndicatorNativeVisible(indicator))
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
        }
    }

    // AI29 — inherited start/stop operate on the same native object and do not replace desired product state.
    func testAI29InheritedStartStopRemainLowLevelOnSameSpinner() {
        let restored = GTKActivityIndicatorCounter()
        let status = runActivityIndicatorGTKApp { application in
            let indicator = UActivityIndicator()
            let identity = activityIndicatorNativePointer(indicator)

            indicator.start()
            XCTAssertTrue(activityIndicatorNativeSpinning(indicator))
            indicator._attachGTKRuntime(application.runtime)
            let desiredStoppedReplayed = !activityIndicatorNativeSpinning(indicator)
                && !activityIndicatorNativeVisible(indicator)
            indicator._detachGTKRuntime()

            _ = indicator.started(true)
            indicator.stop()
            XCTAssertFalse(activityIndicatorNativeSpinning(indicator))
            indicator._detachGTKRuntime()
            indicator._attachGTKRuntime(application.runtime)

            let desiredStartedReplayed = activityIndicatorNativeSpinning(indicator)
                && activityIndicatorNativeVisible(indicator)
                && activityIndicatorNativePointer(indicator) == identity
            if desiredStoppedReplayed && desiredStartedReplayed { restored.increment() }

            _ = indicator.started(false)
            indicator._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(restored.value, 1)
    }

    // ORDER01-ORDER05 — source proof binds required ordering and the latest-snapshot publication rule to code.
    func testORDER01ToORDER05ProductionSourceOrderAndSnapshotProof() throws {
        let production = try activityIndicatorSource(named: "Sources/Kit/Views/Linux/LinuxActivityIndicator.swift")
        let reconcile = activityIndicatorNormalized(
            try activityIndicatorFunctionBody(named: "reconcile", in: production)
        )
        let outerElse = try XCTUnwrap(reconcile.range(of: "} else {"))
        let startedBranch = String(reconcile[..<outerElse.lowerBound])
        let stoppedBranch = String(reconcile[outerElse.upperBound...])

        // ORDER01: reveal the native widget before starting the native spinner.
        let showIndex = try XCTUnwrap(startedBranch.range(of: "isVisible = true")).lowerBound
        let startIndex = try XCTUnwrap(startedBranch.range(of: "start()")).lowerBound
        XCTAssertLessThan(showIndex, startIndex, "ORDER01 requires isVisible=true before start()")

        // ORDER02: stop native animation before hiding the widget.
        let stopIndex = try XCTUnwrap(stoppedBranch.range(of: "stop()")).lowerBound
        let hideIndex = try XCTUnwrap(stoppedBranch.range(of: "isVisible = false")).lowerBound
        XCTAssertLessThan(stopIndex, hideIndex, "ORDER02 requires stop() before isVisible=false")

        // ORDER03: animate is the started(true) route, with no separate native start call.
        let animate = activityIndicatorNormalized(
            try activityIndicatorFunctionBody(named: "animate", in: production)
        )
        XCTAssertEqual(animate, "started(true)")
        XCTAssertFalse(animate.contains("start()"))

        // ORDER04: changing hide policy while running has no visibility/start/stop reconciliation path.
        let hidePolicy = activityIndicatorNormalized(
            try activityIndicatorFunctionBody(named: "hidesWhenStopped", in: production)
        )
        XCTAssertTrue(hidePolicy.contains("desiredState.setHidesWhenStopped(value)"))
        XCTAssertTrue(hidePolicy.contains("guard !snapshot.started else { return self }"))
        XCTAssertTrue(hidePolicy.contains("isVisible = !snapshot.hidesWhenStopped"))
        XCTAssertFalse(hidePolicy.contains("start()"))
        XCTAssertFalse(hidePolicy.contains("stop()"))

        // ORDER05: the queued payload is ignored; apply reads the current desired snapshot.
        let code = activityIndicatorNormalized(activityIndicatorCodeOnlySource(production))
        XCTAssertTrue(code.contains(
            "LinuxGTKFluentPropertyBinding<GTKActivityIndicatorPublicationToken> { [weak self, desiredState] _ in self?.reconcile(desiredState.snapshot) }"
        ))
        XCTAssertTrue(code.contains("desiredState.setStartedAndMakePublicationToken(newValue)"))
        XCTAssertTrue(code.contains("publicationBinding.publish(publication)"))
    }

    // AI30 — product declarations, inherited provenance, exhaustive portable census, and protected identities.
    func testAI30PublicSurfaceCensusAndProtectedSourceIdentities() throws {
        let productionURL = activityIndicatorLaneRoot
            .appendingPathComponent("Sources/Kit/Views/Linux/LinuxActivityIndicator.swift")
        let production = try String(contentsOf: productionURL, encoding: .utf8)
        let code = activityIndicatorCodeOnlySource(production)
        let declarationLines = try activityIndicatorPublicDeclarationLines(in: production)
        let reorderedAccessProbe = "nonisolated open func _sourceCensusProbe() {}"
        XCTAssertEqual(
            try activityIndicatorPublicDeclarationLines(in: reorderedAccessProbe),
            [reorderedAccessProbe],
            "AI30 must detect open access after another declaration modifier"
        )

        let expectedProductDeclarations: Set<String> = [
            "open class UActivityIndicator: GTKSpinner, DeclarativeProtocol {",
            "public typealias V = UActivityIndicator",
            "public var declarativeView: UActivityIndicator { self }",
            "public override init() {",
            "public func started(_ value: Bool) -> Self {",
            "public func started(_ binding: State<Bool>) -> Self {",
            "public func hidesWhenStopped(_ value: Bool = true) -> Self {",
            "public func animate() -> Self {",
            "public typealias ActivityIndicator = UActivityIndicator",
        ]
        XCTAssertEqual(declarationLines.count, expectedProductDeclarations.count)
        XCTAssertEqual(Set(declarationLines), expectedProductDeclarations)

        // Compile-time provenance acknowledgements: all are inherited/ambient and absent from the product file.
        MainActor.assumeIsolated {
            gtk_init()
            let indicator = UActivityIndicator()
            let spinner: GTKSpinner = indicator
            spinner.start()
            spinner.stop()
            _ = spinner.isVisible
            _ = indicator.withNativeWidget { $0 }
            _ = indicator.withNativeObject { $0 }
            _ = indicator.bodyBuilderItem
        }
        for inheritedDeclarationPrefix in [
            "public func start(",
            "public func stop(",
            "public var isVisible",
            "public func withNativeWidget(",
            "public func withNativeObject(",
            "public var bodyBuilderItem",
        ] {
            XCTAssertFalse(
                declarationLines.contains { $0.hasPrefix(inheritedDeclarationPrefix) },
                "Inherited/ambient declaration \(inheritedDeclarationPrefix) must not be copied into the product file"
            )
        }
        XCTAssertFalse(code.contains("_LayoutConstraintHost"))
        XCTAssertFalse(code.contains("widthToSuperview"))
        XCTAssertFalse(code.contains("gtk_spinner_get_spinning"))
        XCTAssertFalse(code.contains("public var isSpinning"))
        XCTAssertFalse(code.contains("public var spinning"))
        XCTAssertFalse(code.contains("public var state"))
        XCTAssertFalse(code.contains("public extension UActivityIndicator"))
        let extraNativeConstructionRegex = try NSRegularExpression(
            pattern: #"\b(?:GTKSpinner|GTKView|GTKFreeView)\s*\("#
        )
        XCTAssertEqual(
            extraNativeConstructionRegex.matches(
                in: code,
                range: NSRange(code.startIndex..., in: code)
            ).count,
            0,
            "The product file must not create a second spinner/view wrapper"
        )

        let portableRelativePath = "Sources/Kit/Layout/PortableDeclarativeConstraints.swift"
        let portableURL = activityIndicatorLaneRoot.appendingPathComponent(portableRelativePath)
        let portableSource = try String(contentsOf: portableURL, encoding: .utf8)
        XCTAssertEqual(
            try activityIndicatorSHA256(of: portableURL),
            "0f6e04f8e6f2c02b040456b97cb3e3901c01a9136acf5b158b290b3fdb44ac7f"
        )
        XCTAssertTrue(activityIndicatorCodeOnlySource(portableSource)
            .contains("#if (!os(macOS) && !os(iOS) && !os(tvOS)) || ULTRA_TUI_BACKEND"))
        let portableDistribution = try activityIndicatorPortablePublicCensus(in: portableSource)
        let expectedPortableDistribution: [String: Int] = [
            "removeAllConstraints": 1,
            "deapplyAllConstraints": 1,
            "aspectRatio": 1,
            "width": 6,
            "height": 6,
            "size": 4,
            "edgesToSuperview": 10,
            "topToSuperview": 2,
            "leadingToSuperview": 2,
            "trailingToSuperview": 2,
            "bottomToSuperview": 2,
            "centerXInSuperview": 2,
            "centerYInSuperview": 2,
            "centerInSuperview": 4,
            "widthToSuperview": 1,
            "heightToSuperview": 1,
            "top": 4,
            "leading": 4,
            "left": 4,
            "trailing": 4,
            "right": 4,
            "bottom": 4,
            "firstBaseline": 2,
            "lastBaseline": 2,
            "centerX": 4,
            "centerY": 4,
            "center": 6,
            "equalSize": 2,
        ]
        XCTAssertEqual(portableDistribution, expectedPortableDistribution)
        XCTAssertEqual(portableDistribution.values.reduce(0, +), 91)
        XCTAssertEqual(portableDistribution.count, 28)
        // Portable members are counted from their frozen source only; none is invoked on UActivityIndicator.

        let externalRoot = activityIndicatorLaneRoot.deletingLastPathComponent()
        let canonicalUltraGTK = externalRoot.appendingPathComponent("UltraGTK")
        // Exact alpha.17 remote release manifest. A different manifest identity
        // requires a separately reviewed baseline.
        let packageSHA = try activityIndicatorSHA256(
            of: activityIndicatorLaneRoot.appendingPathComponent("Package.swift")
        )
        XCTAssertEqual(
            packageSHA,
            "6bf8c4a7b4fbfc485343c752821313a9224a9f50bce9d33bc881897a626bcbef",
            "Package.swift: unapproved exact identity \(packageSHA)"
        )
        let protectedFiles: [(String, URL, String)] = [
            (
                "Apple ActivityIndicator.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Kit/Views/Universal/ActivityIndicator.swift"),
                "4d4f746b5c90f9f50e536e01d7035b87b2c767b6f2a75f1f60dcacb5401077b9"
            ),
            (
                "Apple ActivityIndicatorBindingRoutingTests.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Tests/UltraTests/ActivityIndicatorBindingRoutingTests.swift"),
                "578214c5ed1c2f6048d26518b97bdf4182d9f0bcedd37899b6bb0ebc262ac46e"
            ),
            (
                "LinuxGTKFluentPropertyBinding.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Kit/Structs/LinuxGTKFluentPropertyBinding.swift"),
                "75105481f56bda45844e0be10f74a617a7d874860ca19e763a425891fc7b806a"
            ),
            (
                "LinuxBodyBuilder.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Kit/Structs/LinuxBodyBuilder.swift"),
                "57e08716251bf9ff3fd5921615b386e2c81075bf504e2809954620c8ae2811de"
            ),
            (
                "LinuxPrimitives.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Kit/Views/Linux/LinuxPrimitives.swift"),
                "794ee0310d5754dc9b2bb53d6c8e91d3b1a632e50ec787868b302d9a2cdc3ddb"
            ),
            (
                "LinuxWindow.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Kit/Controllers/LinuxWindow.swift"),
                "6852eefbbf9e415546533487255943ef9f7c0838408867eff832102fc3d88756"
            ),
            (
                "DeclarativeProtocol.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Kit/Protocols/DeclarativeProtocol.swift"),
                "bffc2f0feaf3c283f7c6f6c7e7330525e084ae81e6f8788e184b09d18facde0d"
            ),
            (
                "PortableDeclarativeConstraints.swift",
                portableURL,
                "0f6e04f8e6f2c02b040456b97cb3e3901c01a9136acf5b158b290b3fdb44ac7f"
            ),
            (
                "StatesHolder.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Core/StatesHolder.swift"),
                "ac5b04ded35744f61e8a30fbcc43290e39cea7be049784c2f48bf88f97125fc4"
            ),
            (
                "State.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Core/State.swift"),
                "0875ef4957f4ca98dd466abbe4982f67caa3004f45015f0e31038fccf3d86c53"
            ),
            (
                "StateListener.swift",
                activityIndicatorLaneRoot.appendingPathComponent("Sources/Core/StateListener.swift"),
                "21d3d4efb74ff2ec93f7dd5c865670f47b1dcbcc6120bd77805caf3c3b553106"
            ),
            (
                "published GTKSpinner.swift",
                canonicalUltraGTK.appendingPathComponent("Sources/UltraGTK/GTKSpinner.swift"),
                "9b0a0ae65e09153a1d7b101ae363a1d8dcc4b3edd36dd5e0abcaf147c98cd626"
            ),
            (
                "published GTKObject.swift",
                canonicalUltraGTK.appendingPathComponent("Sources/UltraGTK/GTKObject.swift"),
                "40e0cb1e2fe191bd0054eaced637939521e43efee6a67a47ad666f445473fd5a"
            ),
            (
                "accepted G1 GTKNativeHierarchy.swift",
                canonicalUltraGTK.appendingPathComponent("Sources/UltraGTK/GTKNativeHierarchy.swift"),
                "6232c5f094242c1913f2929ffa8c685e8e6d234ab7a7af627901852eb4715664"
            ),
        ]
        for (name, url, expectedSHA) in protectedFiles {
            XCTAssertEqual(try activityIndicatorSHA256(of: url), expectedSHA, name)
        }
    }

    // Real logged-in Wayland qualification scenario; it skips unless XDG_SESSION_TYPE explicitly says Wayland.
    func testRealWaylandActivityIndicatorProductScenario() throws {
        let sessionType = ProcessInfo.processInfo.environment["XDG_SESSION_TYPE"] ?? "<unset>"
        guard sessionType == "wayland" else {
            throw XCTSkip("GTK activity-indicator product rows require the real logged-in Wayland session")
        }

        let evidence = GTKActivityIndicatorWaylandEvidence()
        MainActor.assumeIsolated {
            gtk_init()
            let diagnostics = GTKActivityIndicatorWaylandDiagnostics()
            diagnostics.install()

            let state = State(wrappedValue: false)
            let indicator = UActivityIndicator().started(state)
            let identityBeforePresentation = activityIndicatorNativePointer(indicator)
            let defaultStoppedAndHidden = !activityIndicatorNativeSpinning(indicator)
                && !activityIndicatorNativeVisible(indicator)
                && activityIndicatorNativeTypeName(indicator) == "GtkSpinner"
            evidence.record("defaultStoppedAndHiddenGtkSpinner", defaultStoppedAndHidden)

            let stack = UVStack { indicator }
            let window = Window { stack }
                .title("Ultra GTK activity indicator Wayland proof")
                .size(360, 180)
            let app = GTKActivityIndicatorWaylandApp(window: window)
            evidence.record("oneEffectiveAppWindow", app.body.appBuilderContent._windows().count == 1)

            Task { @MainActor in
                await Task.yield()
                await Task.yield()

                let application = activityIndicatorWaylandActiveApplication(app)
                var displayClass = "<nil display>"
                if let display = gdk_display_get_default() {
                    let instance = UnsafeMutableRawPointer(display).assumingMemoryBound(to: GTypeInstance.self)
                    displayClass = g_type_name_from_instance(instance).map { String(cString: $0) } ?? "<nil type>"
                }
                evidence.record(
                    "realWaylandDisplay",
                    sessionType == "wayland" && displayClass == "GdkWaylandDisplay"
                )
                evidence.record(
                    "realWindowBodyBuilderDescendant",
                    stack.children.count == 1
                        && stack.children[0] === indicator
                        && activityIndicatorNativePointer(indicator) == identityBeforePresentation
                )

                _ = indicator.started(true)
                evidence.record(
                    "startedTrueShowsAndSpins",
                    activityIndicatorNativeVisible(indicator) && activityIndicatorNativeSpinning(indicator)
                )
                _ = indicator.started(false)
                evidence.record(
                    "startedFalseStopsAndHides",
                    !activityIndicatorNativeSpinning(indicator) && !activityIndicatorNativeVisible(indicator)
                )

                _ = indicator.hidesWhenStopped(false)
                evidence.record(
                    "hideFalseStoppedRemainsVisible",
                    activityIndicatorNativeVisible(indicator) && !activityIndicatorNativeSpinning(indicator)
                )
                _ = indicator.started(true)
                _ = indicator.started(false)
                evidence.record(
                    "hideFalseStartStopPreservesVisibility",
                    activityIndicatorNativeVisible(indicator) && !activityIndicatorNativeSpinning(indicator)
                )

                _ = indicator.hidesWhenStopped(true)
                state.wrappedValue = true
                let stateStartedSameSpinner = activityIndicatorNativeSpinning(indicator)
                    && activityIndicatorNativeVisible(indicator)
                    && activityIndicatorNativePointer(indicator) == identityBeforePresentation
                state.wrappedValue = false
                let stateStoppedSameSpinner = !activityIndicatorNativeSpinning(indicator)
                    && !activityIndicatorNativeVisible(indicator)
                    && activityIndicatorNativePointer(indicator) == identityBeforePresentation
                evidence.record("attachedStateDrivesSameSpinner", stateStartedSameSpinner && stateStoppedSameSpinner)

                stack.remove(indicator)
                let detachedSpinning = activityIndicatorNativeSpinning(indicator)
                let detachedVisible = activityIndicatorNativeVisible(indicator)
                state.wrappedValue = true
                evidence.record(
                    "detachedStateLeavesNativeUnchanged",
                    activityIndicatorNativeSpinning(indicator) == detachedSpinning
                        && activityIndicatorNativeVisible(indicator) == detachedVisible
                )
                stack.append(indicator)
                evidence.record(
                    "reattachAppliesLatestStateAndPreservesIdentity",
                    activityIndicatorNativeSpinning(indicator)
                        && activityIndicatorNativeVisible(indicator)
                        && activityIndicatorNativePointer(indicator) == identityBeforePresentation
                )

                afterNextActivityIndicatorPublicationCompletion(indicator, runtime: application.runtime) {
                    evidence.record(
                        "queuedPublicationRejectedAfterTeardown",
                        activityIndicatorNativeSpinning(indicator)
                            && activityIndicatorNativeVisible(indicator)
                            && activityIndicatorNativePointer(indicator) == identityBeforePresentation
                    )
                    app._quit()
                }
                enqueueActivityIndicatorBackgroundStateMutation(
                    state,
                    value: false,
                    runtime: application.runtime
                )
                window._teardownGTKHierarchy()
                evidence.record(
                    "teardownDetachesWithoutChangingNativeState",
                    activityIndicatorNativeSpinning(indicator) && activityIndicatorNativeVisible(indicator)
                )
            }

            let status = app.run()
            evidence.record("cleanAppTermination", status == 0)

            let candidateDiagnostics = diagnostics.sink.records
            let candidateWarningCriticalCount = candidateDiagnostics.filter {
                $0.level & (G_LOG_LEVEL_WARNING.rawValue | G_LOG_LEVEL_CRITICAL.rawValue) != 0
            }.count
            evidence.record("candidateWarningCriticalCountIsZero", candidateWarningCriticalCount == 0)

            // Prove the diagnostic sink sees both levels after taking the candidate-only snapshot.
            diagnostics.sink.reset()
            g_warn_message(
                "GLib",
                "GTKActivityIndicatorTests.swift",
                0,
                "testRealWaylandActivityIndicatorProductScenario",
                "ultra-gtk-activity-indicator-wayland-sink-liveness-warning"
            )
            _ = gtk_widget_get_visible(nil)
            let liveness = diagnostics.sink.records
            evidence.record(
                "diagnosticSinkLiveness",
                liveness.contains {
                    $0.level & G_LOG_LEVEL_WARNING.rawValue != 0
                        && $0.message.contains("ultra-gtk-activity-indicator-wayland-sink-liveness-warning")
                } && liveness.contains {
                    $0.level & G_LOG_LEVEL_CRITICAL.rawValue != 0 && $0.message.contains("GTK_IS_WIDGET")
                }
            )
            diagnostics.remove()
        }

        XCTAssertTrue(evidence.value("realWaylandDisplay"), "W01 requires a live GdkWaylandDisplay")
        XCTAssertTrue(evidence.value("realWindowBodyBuilderDescendant"), "W02-W04 require one GtkSpinner in a real Ultra hierarchy")
        XCTAssertTrue(evidence.value("defaultStoppedAndHiddenGtkSpinner"), "W05 default state")
        XCTAssertTrue(evidence.value("startedTrueShowsAndSpins"), "W06 started(true)")
        XCTAssertTrue(evidence.value("startedFalseStopsAndHides"), "W07 started(false)")
        XCTAssertTrue(evidence.value("hideFalseStoppedRemainsVisible"), "W08 stopped hide=false")
        XCTAssertTrue(evidence.value("hideFalseStartStopPreservesVisibility"), "W08 hide=false start/stop")
        XCTAssertTrue(evidence.value("attachedStateDrivesSameSpinner"), "W09 attached State")
        XCTAssertTrue(evidence.value("detachedStateLeavesNativeUnchanged"), "W10 detached State")
        XCTAssertTrue(evidence.value("reattachAppliesLatestStateAndPreservesIdentity"), "W10 latest replay and stable identity")
        XCTAssertTrue(evidence.value("queuedPublicationRejectedAfterTeardown"), "W12 queued publication after teardown")
        XCTAssertTrue(evidence.value("teardownDetachesWithoutChangingNativeState"), "W12 teardown")
        XCTAssertTrue(evidence.value("cleanAppTermination"), "W12 clean termination")
        XCTAssertTrue(evidence.value("candidateWarningCriticalCountIsZero"), "W11 candidate diagnostics")
        XCTAssertTrue(evidence.value("diagnosticSinkLiveness"), "W11 diagnostic sink liveness")
        XCTAssertTrue(evidence.value("oneEffectiveAppWindow"), "The real Ultra App must present exactly one window")
    }
}

#endif
