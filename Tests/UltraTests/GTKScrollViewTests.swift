#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

// MARK: - Frozen surface reference

/// Plan §7 is falsified at runtime: this GTK4 (4.14.x) really does export
/// `gtk_scrolled_window_get_policy()`, and `GtkPolicyType` is importable through the published
/// `UltraCGTK` module (only the opaque `GtkScrolledWindow` *struct name* is not, and its pointer
/// parameters arrive as `OpaquePointer?`, which is what `withNativeWidget` already yields), so
/// `testDefaultPolicyReadsBackAutomaticFromNativeWidget` reads both axes back off the native widget
/// (observation only) and proves a non-automatic policy reads back differently. GTK additionally
/// *defaults* a fresh scrolled window to `AUTOMATIC`, so the readback alone cannot tell "the product
/// materialized the policy" from "GTK defaulted it"; the initializer readback rows therefore pair
/// native identity with the structural proof that every initializer calls
/// `setPolicy(horizontal: .automatic, vertical: .automatic)`.
///
/// A point no native adjustment can hold, so a publication is always distinguishable from the
/// starting value without racing GTK.
private let scrollSentinelPoint = CGPoint(x: -1, y: -1)

private let scrollWideRowText =
    "ultra-gtk-wide-row ------------------------------------------------------------------ end-of-wide-row"

// MARK: - Observation-only native helpers

@MainActor
private func scrollNativeIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

@MainActor
private func scrollNativeParent(_ view: GTKView) -> OpaquePointer? {
    view.withNativeWidget { pointer in
        gtk_widget_get_parent(UnsafeMutablePointer<GtkWidget>(pointer))
    }
    .map { OpaquePointer($0) }
}

/// The full native parent chain of a widget, outermost last.
@MainActor
private func scrollNativeAncestors(_ view: GTKView) -> [OpaquePointer] {
    var ancestors: [OpaquePointer] = []
    var next = scrollNativeParent(view)
    while let current = next {
        ancestors.append(current)
        next = gtk_widget_get_parent(UnsafeMutablePointer<GtkWidget>(current)).map { OpaquePointer($0) }
    }
    return ancestors
}

/// Observation only: whether `document` really sits inside `scroll`'s native hierarchy.
/// GTK4 inserts its own `GtkViewport` between a `GtkScrolledWindow` and a non-scrollable child,
/// so the chain is walked rather than compared to a direct parent. Every install and removal in
/// these rows still happens through public Ultra product API.
@MainActor
private func scrollHolds(_ scroll: UScrollView, _ document: GTKView) -> Bool {
    scrollNativeAncestors(document).contains(scrollNativeIdentity(scroll))
}

@MainActor
private func scrollRange(_ adjustment: GTKAdjustment) -> Double {
    adjustment.upper - adjustment.lower - adjustment.pageSize
}

/// Observation only: both scrollbar policies read back off the native widget through GTK4's own
/// `gtk_scrolled_window_get_policy()`. `GtkPolicyType` is importable through `UltraCGTK`, and GTK's
/// `GtkScrolledWindow *` parameters arrive in Swift as `OpaquePointer?` (the instance struct is
/// opaque), which is exactly what `withNativeWidget` already yields. Nothing here goes through
/// product surface, so a policy the product never materialized is distinguishable from a claim.
@MainActor
private func scrollNativePolicy(
    _ scroll: GTKScrolledWindow
) -> (horizontal: GtkPolicyType, vertical: GtkPolicyType) {
    var horizontal = GTK_POLICY_ALWAYS
    var vertical = GTK_POLICY_ALWAYS
    scroll.withNativeWidget { pointer in
        gtk_scrolled_window_get_policy(pointer, &horizontal, &vertical)
    }
    return (horizontal, vertical)
}

/// Observation only: the native `GtkAdjustment` pointers GTK reports for this scrolled window, so
/// the adjustments the product reads can be compared against an independent native readback.
@MainActor
private func scrollNativeAdjustmentPointers(
    _ scroll: GTKScrolledWindow
) -> (horizontal: OpaquePointer?, vertical: OpaquePointer?) {
    let native = scrollNativeIdentity(scroll)
    return (
        gtk_scrolled_window_get_hadjustment(native).map { OpaquePointer($0) },
        gtk_scrolled_window_get_vadjustment(native).map { OpaquePointer($0) }
    )
}

/// The product's own stored adjustment connections, read structurally. `GTKScrolledWindow`
/// exposes no API over signal lifetime, and a duplicated live connection is invisible to a
/// behavioral pin because the product's exact-point equality guard suppresses the second
/// assignment. Identity of the stored wrappers is therefore the only falsifiable observation.
@MainActor
private func scrollSignalConnections(_ scroll: UScrollView) -> [String: GTKSignalConnection] {
    var found: [String: GTKSignalConnection] = [:]
    for child in Mirror(reflecting: scroll).children {
        guard let label = child.label, let connection = child.value as? GTKSignalConnection else {
            continue
        }
        found[label] = connection
    }
    return found
}

/// Reads the active application's runtime for the real `Ultra.App` row. `Ultra.App` owns its
/// `GTKApplication` privately and exposes no runtime accessor, and adding one would be new
/// production surface, so the Wayland row observes the already-created runtime structurally.
/// `activeApplication` is declared on the `App` superclass, so the mirror chain is walked.
@MainActor
private func waylandAppRuntime(_ app: Ultra.App) -> GTKMainActorRuntime {
    var mirror: Mirror? = Mirror(reflecting: app)
    while let current = mirror {
        for child in current.children {
            if child.label == "activeApplication", let application = child.value as? GTKApplication {
                return application.runtime
            }
        }
        mirror = current.superclassMirror
    }
    preconditionFailure("Ultra GTK App exposes no active GTKApplication runtime")
}

// MARK: - Counters and publication recorder

private final class ScrollCounter: @unchecked Sendable {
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

/// Records every value a bound observation `State` is assigned, so a duplicated or partial
/// `(newX, oldY)` / `(oldX, newY)` publication is detectable as an extra entry rather than as a
/// silent final value.
private final class ScrollPublicationRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CGPoint] = []

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    func record(_ point: CGPoint) {
        lock.lock()
        storage.append(point)
        lock.unlock()
    }

    func snapshot() -> [CGPoint] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func point(at index: Int) -> CGPoint? {
        lock.lock()
        defer { lock.unlock() }
        return storage.indices.contains(index) ? storage[index] : nil
    }

    func entries(since index: Int) -> [CGPoint] {
        let all = snapshot()
        guard index < all.count else { return [] }
        return Array(all[index...])
    }
}

// MARK: - Evidence box

private final class ScrollEvidence: @unchecked Sendable {
    private let lock = NSLock()
    private var booleans: [String: Bool] = [:]
    private var numbers: [String: Int] = [:]
    private var points: [String: CGPoint] = [:]
    private var pointLists: [String: [CGPoint]] = [:]
    private var strings: [String: String] = [:]

    func record(_ key: String, _ value: Bool) {
        lock.lock()
        booleans[key] = value
        lock.unlock()
    }

    func record(_ key: String, _ value: Int) {
        lock.lock()
        numbers[key] = value
        lock.unlock()
    }

    func record(_ key: String, _ value: Double) {
        lock.lock()
        numbers[key] = Int(value)
        lock.unlock()
    }

    func record(_ key: String, _ value: CGPoint) {
        lock.lock()
        points[key] = value
        lock.unlock()
    }

    func record(_ key: String, _ values: [CGPoint]) {
        lock.lock()
        pointLists[key] = values
        lock.unlock()
    }

    func record(_ key: String, _ value: String) {
        lock.lock()
        strings[key] = value
        lock.unlock()
    }

    func flag(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return booleans[key] ?? false
    }

    func number(_ key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return numbers[key] ?? Int.min
    }

    func point(_ key: String) -> CGPoint {
        lock.lock()
        defer { lock.unlock() }
        return points[key] ?? scrollSentinelPoint
    }

    func pointList(_ key: String) -> [CGPoint] {
        lock.lock()
        defer { lock.unlock() }
        return pointLists[key] ?? []
    }

    func text(_ key: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return strings[key] ?? "<unset>"
    }
}

/// Machine-readable per-row evidence lines for the real Wayland scenario.
private final class ScrollWaylandReporter: @unchecked Sendable {
    private let evidence: ScrollEvidence

    init(evidence: ScrollEvidence) {
        self.evidence = evidence
    }

    func prove(_ row: String, _ key: String, _ condition: Bool, _ detail: String = "") {
        evidence.record(key, condition)
        let suffix = detail.isEmpty ? "" : " \(detail)"
        print("SCROLL_WAYLAND row=\(row) key=\(key) result=\(condition ? "PASS" : "FAIL")\(suffix)")
    }

    func measure(_ row: String, _ key: String, _ value: Int) {
        evidence.record(key, value)
        print("SCROLL_WAYLAND row=\(row) key=\(key) value=\(value)")
    }

    func measure(_ row: String, _ key: String, _ value: CGPoint) {
        evidence.record(key, value)
        print("SCROLL_WAYLAND row=\(row) key=\(key) value=(\(value.x),\(value.y))")
    }
}

// MARK: - Application harnesses

/// Synchronous in-loop harness. The body runs while `GTKApplication.run()` owns the process
/// entry thread and the runtime is active, so `connectValueChanged` registration succeeds.
private func runScrollViewGTKApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.scrollview.product",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

/// A runtime-attached scroll view inside a real presented `Window`, with one natural `UVStack`
/// document whose content is large enough to produce a genuine vertical range and one row wide
/// enough to produce a genuine horizontal range. No sizing API is applied to the document.
@MainActor
private final class ScrollScenario {
    let application: GTKApplication
    let scroll: UScrollView
    let document: UVStack
    let probe: UText
    let probeState: State<String>
    let window: Window
    let nativeWindow: GTKWindow
    let allocated: Bool

    init(
        application: GTKApplication,
        scroll: UScrollView,
        document: UVStack,
        probe: UText,
        probeState: State<String>,
        window: Window,
        nativeWindow: GTKWindow,
        allocated: Bool
    ) {
        self.application = application
        self.scroll = scroll
        self.document = document
        self.probe = probe
        self.probeState = probeState
        self.window = window
        self.nativeWindow = nativeWindow
        self.allocated = allocated
    }

    var runtime: GTKMainActorRuntime { application.runtime }
    var verticalRange: Double { scrollRange(scroll.verticalAdjustment) }
    var horizontalRange: Double { scrollRange(scroll.horizontalAdjustment) }
}

/// GTK allocates after presentation, so a real native range is polled rather than assumed. A
/// timeout is recorded as `allocated == false` and every row asserts it, so this never degrades
/// into a silently skipped scenario.
@MainActor
private func awaitNaturalScrollRanges(_ scroll: UScrollView, limit: Int = 250) async -> Bool {
    var attempts = 0
    while attempts < limit {
        if scrollRange(scroll.verticalAdjustment) > 0, scrollRange(scroll.horizontalAdjustment) > 0 {
            return true
        }
        try? await Task.sleep(for: .milliseconds(20))
        attempts += 1
    }
    return scrollRange(scroll.verticalAdjustment) > 0 && scrollRange(scroll.horizontalAdjustment) > 0
}

@MainActor
private func makeNaturalScrollDocument(
    rows: Int,
    probeState: State<String>
) -> (UVStack, UText) {
    let stack = UVStack()
    for index in 0..<rows {
        stack.append(UText("ultra-gtk-scroll-row-\(index)"))
    }
    stack.append(UText(scrollWideRowText))
    let probe = UText(probeState)
    stack.append(probe)
    return (stack, probe)
}

private func runPresentedScrollScenario(
    rows: Int = 60,
    width: CGFloat = 280,
    height: CGFloat = 200,
    _ body: @escaping @MainActor (ScrollScenario) async -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.scrollview.presented",
            nonUnique: true
        )
        _ = application.onActivate { application in
            // The window must be created and presented synchronously inside activation, exactly
            // like the product `App` path. Constructing a `GTKApplicationWindow` from a later
            // main-loop turn makes GTK emit
            // "New application windows must be added after the GApplication::startup signal has
            // been emitted", which would be a candidate-attributable Gtk-CRITICAL.
            MainActor.assumeIsolated {
                let probeState = State(wrappedValue: "probe-attached")
                let scroll = UScrollView()
                let (document, probe) = makeNaturalScrollDocument(rows: rows, probeState: probeState)
                scroll.body { document }
                let window = Window { scroll }
                    .title("Ultra GTK UScrollView presented scenario")
                    .size(width, height)
                let nativeWindow = application.makeWindow()
                window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)
                nativeWindow.present()

                Task { @MainActor in
                    let allocated = await awaitNaturalScrollRanges(scroll)
                    let scenario = ScrollScenario(
                        application: application,
                        scroll: scroll,
                        document: document,
                        probe: probe,
                        probeState: probeState,
                        window: window,
                        nativeWindow: nativeWindow,
                        allocated: allocated
                    )
                    await body(scenario)
                    window._teardownGTKHierarchy()
                    application.quit()
                }
            }
        }
        return application.run()
    }
}

// MARK: - Test-owned observable document

/// A document that counts the runtime attach/detach calls the product makes on it. The counting
/// view intentionally counts every invocation, so a duplicated product attach is visible as 2.
@MainActor
private final class GTKScrollLifecycleDocument: GTKView, _GTKRuntimeAttachable {
    private let log: ScrollLifecycleLog?
    private let name: String
    private(set) var attachInvocationCount = 0
    private(set) var detachInvocationCount = 0
    private(set) var attachedRuntimeIdentity: GTKMainActorRuntime?

    init(name: String, log: ScrollLifecycleLog? = nil) {
        self.name = name
        self.log = log
        super.init()
    }

    func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        attachInvocationCount += 1
        log?.append("attach:\(name)")
        if let attachedRuntimeIdentity {
            precondition(attachedRuntimeIdentity === runtime, "Counting document attached to a different runtime")
            return
        }
        attachedRuntimeIdentity = runtime
    }

    func _detachGTKRuntime() {
        detachInvocationCount += 1
        log?.append("detach:\(name)")
        attachedRuntimeIdentity = nil
    }
}

private final class ScrollLifecycleLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ event: String) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }

    var snapshot: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

/// A body root that is deliberately not a `GTKView`, so the one-document engine's
/// unsupported-root input can be measured without crashing the suite.
@MainActor
private final class GTKScrollNonViewBodyItem: BodyBuilderItemable {
    var bodyBuilderItem: BodyBuilderItem { .single(self) }
}

@MainActor
private func scrollBodyResult(@BodyBuilder _ block: BodyBuilder.SingleView) -> BodyBuilderItemable {
    block()
}

@MainActor
private func declarativeIdentity<V: DeclarativeProtocol>(_ subject: V) -> AnyObject {
    subject.declarativeView
}

@MainActor
private func observeAdjustmentEmissions(
    _ adjustment: GTKAdjustment,
    runtime: GTKMainActorRuntime,
    counter: ScrollCounter
) -> GTKSignalConnection {
    guard let connection = GTKSignalConnection.connectValueChanged(
        to: adjustment,
        runtime: runtime,
        callback: { counter.increment() }
    ) else {
        preconditionFailure("Failed to connect test GTK adjustment observer")
    }
    return connection
}

// MARK: - Production source hygiene input

private func scrollProductionSourcePath() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources/Kit/Views/Linux/LinuxScrollView.swift")
}

private func scrollProductionSource() throws -> String {
    let url = scrollProductionSourcePath()
    return try String(contentsOf: url, encoding: .utf8)
}

/// Source text with whole-line comments removed, so documentation wording about the retired
/// Apple surface (`animated`, `UIScrollView`, `GtkScrolledWindow`) is not mistaken for code.
private func scrollProductionCodeOnly() throws -> String {
    let lines = try scrollProductionSource().components(separatedBy: "\n")
    return lines
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined(separator: "\n")
}

/// Frozen public inventory of the Linux `UScrollView` product surface, exactly plan §8 plus the
/// two inherited-hook overrides and the declarative identity members.
private let scrollFrozenPublicDeclarations: Set<String> = [
    "open class UScrollView: GTKScrolledWindow, DeclarativeProtocol {",
    "public typealias V = UScrollView",
    "public var declarativeView: UScrollView { self }",
    "public override init() {",
    "public convenience init(@BodyBuilder block: BodyBuilder.SingleView) {",
    "public convenience init(_ innerView: BaseView) {",
    "public func body(@BodyBuilder block: BodyBuilder.SingleView) -> Self {",
    "public func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> Self {",
    "public static func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> UScrollView {",
    "public var contentOffset: CGPoint {",
    "public func scrollPosition(_ binding: State<CGPoint>) -> Self {",
    "public override func _didSetChild(_ child: GTKView) {",
    "public override func _didRemoveChild(_ child: GTKView) {",
]

private let scrollForbiddenProductionTokens: [String] = [
    "import UltraCGTK",
    "import UltraGTKBridge",
    "gtk_scrolled_window",
    "gtk_adjustment",
    "GtkScrolledWindow",
    "GtkAdjustment",
    "animated",
    "setContentOffset",
    "scrolling(",
    "isScrollEnabled",
    "hideIndicator",
    "showIndicator",
    "NSLayoutConstraint",
    "Axis",
    "UIScrollView",
    "NSScrollView",
    "UVScrollStack",
    "UHScrollStack",
    "contentInset",
    "refreshControl",
    "paging",
    "delegate",
    "GTKBox",
    "UView(",
    "StateListener",
    ".listen(",
    "Task.sleep",
    "Task {",
    "DispatchQueue",
    "async",
    "await",
]

// MARK: - Diagnostic capture (W19)

private final class ScrollDiagnosticSink: @unchecked Sendable {
    static let shared = ScrollDiagnosticSink()

    private let lock = NSLock()
    private var storage: [String] = []

    func record(_ line: String) {
        lock.lock()
        storage.append(line)
        lock.unlock()
    }

    var snapshot: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var count: Int { snapshot.count }

    func reset() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}

private let scrollDiagnosticDomains = ["Gtk", "Gdk", "GLib", "GLib-GObject", "GLib-GIO"]
private nonisolated(unsafe) var scrollDiagnosticHandlerIDs: [String: guint] = [:]

/// The `level=<raw>` field of a recorded sink line, so a liveness row can assert which GLib level
/// actually reached the sink rather than matching on message text alone.
private func scrollDiagnosticRecordedLevel(_ line: String) -> UInt64? {
    let prefix = "level="
    guard line.hasPrefix(prefix) else { return nil }
    let body = line.dropFirst(prefix.count)
    guard let colon = body.firstIndex(of: ":") else { return nil }
    return UInt64(body[..<colon])
}

/// The sink listens for `G_LOG_LEVEL_ERROR | G_LOG_LEVEL_CRITICAL | G_LOG_LEVEL_WARNING` only, and
/// the mask is ORed from the real GLib constants (`glib/gmessages.h`) rather than hand-computed bit
/// positions, so a `Gtk-WARNING`/`Gtk-CRITICAL`-class diagnostic is genuinely matched. The two
/// `G_LOG_FLAG_*` values are log *flags* rather than levels, and GLib's MESSAGE/INFO/DEBUG levels
/// plus GDK's informational `Gdk-Message` chatter are neither a warning nor a critical, so all of
/// those stay excluded. `testDiagnosticSinkLivenessCapturesWarningAndCritical` is the falsifier that
/// this mask really captures WARNING and CRITICAL.
private let scrollDiagnosticLevelMaskValue =
    G_LOG_LEVEL_ERROR.rawValue | G_LOG_LEVEL_CRITICAL.rawValue | G_LOG_LEVEL_WARNING.rawValue

@MainActor
private func installScrollDiagnosticCapture() {
    ScrollDiagnosticSink.shared.reset()
    scrollDiagnosticHandlerIDs.removeAll()
    for domain in scrollDiagnosticDomains {
        let handlerID = g_log_set_handler(
            domain,
            GLogLevelFlags(rawValue: scrollDiagnosticLevelMaskValue),
            { _, level, message, _ in
                let text = message.map { String(cString: $0) } ?? "<nil>"
                ScrollDiagnosticSink.shared.record("level=\(level.rawValue): \(text)")
            },
            nil
        )
        scrollDiagnosticHandlerIDs[domain] = guint(truncatingIfNeeded: handlerID)
    }
}

@MainActor
private func removeScrollDiagnosticCapture() {
    for (domain, handlerID) in scrollDiagnosticHandlerIDs {
        g_log_remove_handler(domain, handlerID)
    }
    scrollDiagnosticHandlerIDs.removeAll()
}

// MARK: - Tests

final class GTKScrollViewTests: XCTestCase {
    // T01 — default UScrollView is one real GTKScrolledWindow and native identity is stable.
    func testDefaultScrollViewIsOneNativeScrolledWindowWithStableIdentity() throws {
        MainActor.assumeIsolated {
            gtk_init()
            let scroll = UScrollView()
            let identity = scrollNativeIdentity(scroll)
            let asScrolledWindow: GTKScrolledWindow = scroll
            let asView: GTKView = scroll

            XCTAssertEqual(scrollNativeIdentity(asScrolledWindow), identity)
            XCTAssertEqual(scrollNativeIdentity(asView), identity)

            let document = UView()
            XCTAssertTrue(scrollNativeAncestors(document).isEmpty, "An uninstalled document has no native parent")
            scroll.body { document }
            XCTAssertEqual(scrollNativeIdentity(scroll), identity)
            XCTAssertTrue(scrollHolds(scroll, document))
        }

        // GTK4 also defaults to AUTOMATIC, so the runtime readback row below cannot by itself tell
        // the product's own materialization from a GTK default: structurally, `setPolicy` must
        // appear inside `init()` of the production file.
        let code = try scrollProductionCodeOnly()
        let initStart = try XCTUnwrap(
            code.range(of: "public override init() {"),
            "Linux UScrollView must keep the frozen designated initializer"
        )
        let nextDeclaration = try XCTUnwrap(
            code.range(of: "public convenience init(", range: initStart.upperBound..<code.endIndex),
            "Expected the frozen builder initializer after init()"
        )
        let initBody = code[initStart.lowerBound..<nextDeclaration.lowerBound]
        XCTAssertTrue(
            initBody.contains("setPolicy(horizontal: .automatic, vertical: .automatic)"),
            "init() must materialize the automatic/automatic policy (§7)"
        )
    }

    // §7 — external runtime falsifier: both scrollbar policies of a freshly constructed `UScrollView`
    // read back as `GTK_POLICY_AUTOMATIC` off the native widget through GTK4's own
    // `gtk_scrolled_window_get_policy()`, and the same observation distinguishes a non-automatic
    // policy, so the readback cannot be vacuous.
    func testDefaultPolicyReadsBackAutomaticFromNativeWidget() {
        MainActor.assumeIsolated {
            gtk_init()
            let scroll = UScrollView()
            let productPolicy = scrollNativePolicy(scroll)
            XCTAssertEqual(productPolicy.horizontal, GTK_POLICY_AUTOMATIC)
            XCTAssertEqual(productPolicy.vertical, GTK_POLICY_AUTOMATIC)

            let plain = GTKScrolledWindow()
            plain.setPolicy(horizontal: .external, vertical: .never)
            let otherPolicy = scrollNativePolicy(plain)
            XCTAssertEqual(otherPolicy.horizontal, GTK_POLICY_EXTERNAL)
            XCTAssertEqual(otherPolicy.vertical, GTK_POLICY_NEVER)
            XCTAssertNotEqual(productPolicy.horizontal, otherPolicy.horizontal)
            XCTAssertNotEqual(productPolicy.vertical, otherPolicy.vertical)
        }
    }

    // T02 — DeclarativeProtocol identity is the same scroll view.
    func testDeclarativeProtocolIdentityIsTheSameScrollView() {
        MainActor.assumeIsolated {
            gtk_init()
            let scroll = UScrollView()
            XCTAssertTrue(scroll.declarativeView === scroll)
            XCTAssertTrue(declarativeIdentity(scroll) === scroll)

            let stack = UVStack {
                scroll
            }
            XCTAssertTrue(stack.children.first === scroll)
        }
    }

    // T03 — one flattened body root becomes the exact document, through every frozen shape.
    func testBodyBuilderSingleRootInstallsExactlyThatDocument() {
        MainActor.assumeIsolated {
            gtk_init()

            let directDocument = UView()
            let directScroll = UScrollView(directDocument)
            XCTAssertTrue(scrollHolds(directScroll, directDocument))

            let builtDocument = UView()
            let builtScroll = UScrollView { builtDocument }
            XCTAssertTrue(scrollHolds(builtScroll, builtDocument))

            let staticDocument = UView()
            let staticScroll = UScrollView.subviews { staticDocument }
            XCTAssertTrue(scrollHolds(staticScroll, staticDocument))

            let replacedDocument = UView()
            let replacedIdentityBefore = scrollNativeIdentity(staticScroll)
            staticScroll.subviews { replacedDocument }
            XCTAssertTrue(scrollHolds(staticScroll, replacedDocument))
            XCTAssertEqual(scrollNativeIdentity(staticScroll), replacedIdentityBefore)
        }
    }

    // T04 — an empty body removes the exact document and installs no wrapper.
    func testEmptyBodyRemovesTheExactDocument() {
        MainActor.assumeIsolated {
            gtk_init()
            let scroll = UScrollView()
            let document = UView()
            scroll.body { document }
            XCTAssertTrue(scrollHolds(scroll, document))

            scroll.body {
                // empty
            }
            XCTAssertFalse(scrollHolds(scroll, document))
            XCTAssertNil(scrollNativeParent(document))

            // Repeated removal through the other frozen entry point stays a no-op.
            scroll.subviews {
                // empty
            }
            XCTAssertFalse(scrollHolds(scroll, document))
        }
    }

    // T05 — body replacement keeps the outer native identity and swaps only the document.
    func testBodyReplacementPreservesOuterNativeIdentity() {
        MainActor.assumeIsolated {
            gtk_init()
            let scroll = UScrollView()
            let outerIdentity = scrollNativeIdentity(scroll)
            let first = UView()
            let second = UView()

            scroll.body { first }
            XCTAssertEqual(scrollNativeIdentity(scroll), outerIdentity)
            XCTAssertTrue(scrollHolds(scroll, first))

            scroll.body { second }
            XCTAssertEqual(scrollNativeIdentity(scroll), outerIdentity)
            XCTAssertTrue(scrollHolds(scroll, second))
            XCTAssertNil(scrollNativeParent(first), "The replaced document leaves the native tree")
        }
    }

    // T06 — a document installed while detached attaches exactly once with the scroll runtime.
    func testDetachedDocumentAttachesOnceWhenScrollRuntimeAttaches() {
        let evidence = ScrollEvidence()
        let status = runScrollViewGTKApp { application in
            let document = GTKScrollLifecycleDocument(name: "detached-install")
            let scroll = UScrollView(document)
            evidence.record("documentAttachedBeforeScrollRuntime", document.attachInvocationCount == 0)
            evidence.record(
                "documentInstalledNativelyWhileDetached",
                scrollHolds(scroll, document)
            )

            scroll._attachGTKRuntime(application.runtime)

            evidence.record("documentAttachedOnce", document.attachInvocationCount == 1)
            evidence.record("documentRuntimeIsScrollRuntime", document.attachedRuntimeIdentity === application.runtime)
            XCTAssertNotNil(scrollNativeParent(document))

            scroll._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("documentAttachedBeforeScrollRuntime"))
        XCTAssertTrue(evidence.flag("documentInstalledNativelyWhileDetached"))
        XCTAssertTrue(evidence.flag("documentAttachedOnce"))
        XCTAssertTrue(evidence.flag("documentRuntimeIsScrollRuntime"))
    }

    // T07 — attached replacement detaches the old document, then attaches the new one.
    func testAttachedReplacementDetachesOldDocumentThenAttachesNew() {
        let evidence = ScrollEvidence()
        let status = runScrollViewGTKApp { application in
            let log = ScrollLifecycleLog()
            let first = GTKScrollLifecycleDocument(name: "first", log: log)
            let second = GTKScrollLifecycleDocument(name: "second", log: log)
            let scroll = UScrollView(first)
            scroll._attachGTKRuntime(application.runtime)
            XCTAssertEqual(log.snapshot, ["attach:first"])

            log.append("replace-begin")
            scroll.body { second }

            evidence.record("oldDetachedOnce", first.detachInvocationCount == 1)
            evidence.record("newAttachedOnce", second.attachInvocationCount == 1)
            evidence.record("oldRuntimeCleared", first.attachedRuntimeIdentity == nil)
            evidence.record("newRuntimeSet", second.attachedRuntimeIdentity === application.runtime)
            evidence.record(
                "orderIsDetachOldThenAttachNew",
                log.snapshot == ["attach:first", "replace-begin", "detach:first", "attach:second"]
            )
            XCTAssertTrue(scrollHolds(scroll, second))

            scroll._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("oldDetachedOnce"))
        XCTAssertTrue(evidence.flag("newAttachedOnce"))
        XCTAssertTrue(evidence.flag("oldRuntimeCleared"))
        XCTAssertTrue(evidence.flag("newRuntimeSet"))
        XCTAssertTrue(evidence.flag("orderIsDetachOldThenAttachNew"))
    }

    // T08 — attached removal detaches once and repeated nil stays idempotent.
    func testAttachedRemovalDetachesOnceAndRepeatedNilIsIdempotent() {
        let evidence = ScrollEvidence()
        let status = runScrollViewGTKApp { application in
            let document = GTKScrollLifecycleDocument(name: "removable")
            let scroll = UScrollView(document)
            scroll._attachGTKRuntime(application.runtime)
            XCTAssertEqual(document.attachInvocationCount, 1)

            scroll.body {
                // empty
            }
            evidence.record("detachedOnceAfterNil", document.detachInvocationCount == 1)
            XCTAssertFalse(scrollHolds(scroll, document))

            scroll.body {
                // empty
            }
            scroll.subviews {
                // empty
            }
            evidence.record("detachedStillOnceAfterRepeatedNil", document.detachInvocationCount == 1)
            XCTAssertFalse(scrollHolds(scroll, document))
            XCTAssertNil(document.attachedRuntimeIdentity)

            scroll._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("detachedOnceAfterNil"))
        XCTAssertTrue(evidence.flag("detachedStillOnceAfterRepeatedNil"))
    }

    // T09 — repeated same-runtime attach neither re-attaches the document nor adds a connection.
    func testRepeatedSameRuntimeAttachDoesNotDuplicateChildAttach() {
        let evidence = ScrollEvidence()
        let status = runScrollViewGTKApp { application in
            let document = GTKScrollLifecycleDocument(name: "stable")
            let scroll = UScrollView(document)
            scroll._attachGTKRuntime(application.runtime)
            let connections = scrollSignalConnections(scroll)
            scroll._attachGTKRuntime(application.runtime)
            scroll._attachGTKRuntime(application.runtime)

            evidence.record("documentAttachedOnce", document.attachInvocationCount == 1)
            evidence.record("stillExactlyTwoConnections", scrollSignalConnections(scroll).count == 2)
            evidence.record(
                "connectionsUnchanged",
                scrollSignalConnections(scroll)
                    .filter { key, value in connections[key] !== value }
                    .isEmpty
            )

            scroll._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("documentAttachedOnce"))
        XCTAssertTrue(evidence.flag("stillExactlyTwoConnections"))
        XCTAssertTrue(evidence.flag("connectionsUnchanged"))
    }

    // T10 — detach is idempotent and reattach attaches the current document once more.
    func testDetachIsIdempotentAndReattachAttachesCurrentDocumentOnce() {
        let evidence = ScrollEvidence()
        let status = runScrollViewGTKApp { application in
            let document = GTKScrollLifecycleDocument(name: "cycle")
            let scroll = UScrollView(document)
            scroll._attachGTKRuntime(application.runtime)
            scroll._detachGTKRuntime()
            scroll._detachGTKRuntime()

            evidence.record("detachInvocationOnce", document.detachInvocationCount == 1)
            evidence.record("connectionsDropped", scrollSignalConnections(scroll).isEmpty)

            scroll._attachGTKRuntime(application.runtime)
            evidence.record("reattachSecondInvocation", document.attachInvocationCount == 2)
            evidence.record("reattachConnectionsRestored", scrollSignalConnections(scroll).count == 2)

            scroll._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("detachInvocationOnce"))
        XCTAssertTrue(evidence.flag("connectionsDropped"))
        XCTAssertTrue(evidence.flag("reattachSecondInvocation"))
        XCTAssertTrue(evidence.flag("reattachConnectionsRestored"))
    }

    // T11 — the contentOffset getter reads both authoritative adjustments, with no cache.
    func testContentOffsetGetterReadsBothAuthoritativeAdjustments() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            evidence.record("allocated", scenario.allocated)
            XCTAssertTrue(scrollHolds(scroll, scenario.document))
            XCTAssertTrue(scrollRange(scenario.scroll.verticalAdjustment) > 0)
            XCTAssertTrue(scrollRange(scroll.horizontalAdjustment) > 0)

            let horizontal = Double(scrollRange(scroll.horizontalAdjustment) * 0.5)
            let vertical = Double(scrollRange(scroll.verticalAdjustment) * 0.5)
            scroll.horizontalAdjustment.value = horizontal
            scroll.verticalAdjustment.value = vertical

            let observed = scroll.contentOffset
            evidence.record("matchesHorizontalTruth", observed.x == CGFloat(horizontal))
            evidence.record("matchesVerticalTruth", observed.y == CGFloat(vertical))
            evidence.record("axesAreDistinct", observed.x != observed.y)
            // Not `x === x` on the same cached getter, which cannot fail: compare the adjustments
            // the product actually reads against GTK's independent native readback of this very
            // widget's pair, so "the product reads some other adjustment" is a real failure mode.
            let nativeAdjustments = scrollNativeAdjustmentPointers(scroll)
            evidence.record(
                "adjustmentsAreTheNativeScrolledWindowAdjustments",
                scroll.horizontalAdjustment.withNativeObject { $0 } == nativeAdjustments.horizontal
                    && scroll.verticalAdjustment.withNativeObject { $0 } == nativeAdjustments.vertical
            )

            // A shadow cache would keep reporting the first pair after the native truth moved.
            scroll.verticalAdjustment.value = vertical * 0.5
            evidence.record("tracksLaterNativeChange", scroll.contentOffset.y == CGFloat(vertical * 0.5))
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("allocated"))
        XCTAssertTrue(evidence.flag("matchesHorizontalTruth"))
        XCTAssertTrue(evidence.flag("matchesVerticalTruth"))
        XCTAssertTrue(evidence.flag("axesAreDistinct"))
        XCTAssertTrue(evidence.flag("adjustmentsAreTheNativeScrolledWindowAdjustments"))
        XCTAssertTrue(evidence.flag("tracksLaterNativeChange"))
    }

    // T12 — same/effectively clamped writes return native truth and publish nothing duplicate.
    func testClampedAndRepeatedWritesReturnEffectiveNativeTruth() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let state = State(wrappedValue: scrollSentinelPoint)
            let recorder = ScrollPublicationRecorder()
            state.listen { _, newValue in recorder.record(newValue) }
            scroll.scrollPosition(state)

            let huge = CGPoint(x: 100_000, y: 100_000)
            scroll.contentOffset = huge
            let effective = scroll.contentOffset
            evidence.record("effectiveIsBelowRequest", effective.x < huge.x && effective.y < huge.y)
            evidence.record("effectiveIsPositive", effective.x > 0 && effective.y > 0)
            evidence.record(
                "effectiveIsNativeTruth",
                effective.x == CGFloat(scroll.horizontalAdjustment.value)
                    && effective.y == CGFloat(scroll.verticalAdjustment.value)
            )
            evidence.record("stateReceivedEffectiveNotRequest", state.wrappedValue == effective)
            evidence.record("onePublicationForClampedWrite", recorder.count == 1)
            evidence.record("recordedEffectiveEqualsNative", recorder.point(at: 0) == effective)

            // Repeating the identical out-of-range request may reach GTK again, but the
            // observable State must stay idempotent because the effective point did not move.
            let publicationsBefore = recorder.count
            scroll.contentOffset = huge
            evidence.record("repeatedClampedRequestPublishesNothing", recorder.count == publicationsBefore)
            XCTAssertEqual(scroll.contentOffset, effective)
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("effectiveIsBelowRequest"))
        XCTAssertTrue(evidence.flag("effectiveIsPositive"))
        XCTAssertTrue(evidence.flag("effectiveIsNativeTruth"))
        XCTAssertTrue(evidence.flag("stateReceivedEffectiveNotRequest"))
        XCTAssertTrue(evidence.flag("onePublicationForClampedWrite"))
        XCTAssertTrue(evidence.flag("recordedEffectiveEqualsNative"))
        XCTAssertTrue(evidence.flag("repeatedClampedRequestPublishesNothing"))
    }

    // T13 — scrollPosition is a single last-target-wins observation State.
    func testScrollPositionBindingIsLastTargetWins() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let first = State(wrappedValue: scrollSentinelPoint)
            let second = State(wrappedValue: scrollSentinelPoint)
            let firstRecorder = ScrollPublicationRecorder()
            let secondRecorder = ScrollPublicationRecorder()
            first.listen { _, newValue in firstRecorder.record(newValue) }
            second.listen { _, newValue in secondRecorder.record(newValue) }

            XCTAssertTrue(scroll.scrollPosition(first) === scroll)
            XCTAssertTrue(scroll.scrollPosition(second) === scroll)

            let target = CGPoint(
                x: CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.5),
                y: CGFloat(scrollRange(scroll.verticalAdjustment) * 0.5)
            )
            scroll.contentOffset = target

            evidence.record("firstTargetNoLongerPublished", firstRecorder.count == 0)
            evidence.record("lastTargetPublishedOnce", secondRecorder.count == 1)
            evidence.record("lastTargetEqualsEffective", second.wrappedValue == scroll.contentOffset)

            // The replaced target is not additive: a later change reaches only the current one.
            scroll.verticalAdjustment.value = Double(target.y * 0.5)
            evidence.record("replacedTargetStillSilent", firstRecorder.count == 0)
            evidence.record("currentTargetGotSecondChange", secondRecorder.count == 2)
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("firstTargetNoLongerPublished"))
        XCTAssertTrue(evidence.flag("lastTargetPublishedOnce"))
        XCTAssertTrue(evidence.flag("lastTargetEqualsEffective"))
        XCTAssertTrue(evidence.flag("replacedTargetStillSilent"))
        XCTAssertTrue(evidence.flag("currentTargetGotSecondChange"))
    }

    // T14 — external State mutation never drives native contentOffset.
    func testExternalStateMutationDoesNotDriveNativeOffset() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let state = State(wrappedValue: scrollSentinelPoint)
            scroll.scrollPosition(state)

            let before = scroll.contentOffset
            state.wrappedValue = CGPoint(x: 1234, y: 5678)

            evidence.record("nativeUnchangedByStateWrite", scroll.contentOffset == before)
            evidence.record(
                "adjustmentsUnchanged",
                scroll.horizontalAdjustment.value == Double(before.x)
                    && scroll.verticalAdjustment.value == Double(before.y)
            )
            evidence.record("stateKeptItsOwnValue", state.wrappedValue == CGPoint(x: 1234, y: 5678))

            // A genuine native change afterwards still publishes, so the State is not merely
            // frozen: the silence above is one-directional, not a broken observation.
            scroll.horizontalAdjustment.value = Double(scrollRange(scroll.horizontalAdjustment) * 0.25)
            evidence.record(
                "nativeChangeStillPublishesAfterStateWrite",
                state.wrappedValue.x == scroll.contentOffset.x
            )
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("nativeUnchangedByStateWrite"))
        XCTAssertTrue(evidence.flag("adjustmentsUnchanged"))
        XCTAssertTrue(evidence.flag("stateKeptItsOwnValue"))
        XCTAssertTrue(evidence.flag("nativeChangeStillPublishesAfterStateWrite"))
    }

    // T15 — an attached two-axis write publishes one final effective pair, never a partial pair.
    func testProgrammaticTwoAxisWritePublishesOneFinalEffectivePair() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let state = State(wrappedValue: scrollSentinelPoint)
            let recorder = ScrollPublicationRecorder()
            state.listen { _, newValue in recorder.record(newValue) }
            scroll.scrollPosition(state)

            let emissions = ScrollCounter()
            let horizontalObserver = observeAdjustmentEmissions(
                scroll.horizontalAdjustment,
                runtime: scenario.runtime,
                counter: emissions
            )
            let verticalObserver = observeAdjustmentEmissions(
                scroll.verticalAdjustment,
                runtime: scenario.runtime,
                counter: emissions
            )

            let target = CGPoint(
                x: CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.6),
                y: CGFloat(scrollRange(scroll.verticalAdjustment) * 0.4)
            )
            scroll.contentOffset = target

            let published = recorder.entries(since: 0)
            evidence.record("bothAxesChanged", target.x > 0 && target.y > 0)
            evidence.record("exactlyOnePublication", published.count == 1)
            evidence.record("publicationIsFinalEffectivePair", published.first == target)
            evidence.record("stateEqualsEffective", state.wrappedValue == scroll.contentOffset)
            evidence.record("nativeDidEmitForBothAxes", emissions.value == 2)

            horizontalObserver.disconnect()
            verticalObserver.disconnect()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("bothAxesChanged"))
        XCTAssertTrue(evidence.flag("exactlyOnePublication"))
        XCTAssertTrue(evidence.flag("publicationIsFinalEffectivePair"))
        XCTAssertTrue(evidence.flag("stateEqualsEffective"))
        XCTAssertTrue(evidence.flag("nativeDidEmitForBothAxes"),
                      "The two-axis write must really emit twice natively while staying suppressed")
    }

    // T16 — an unchanged effective point never duplicates the State assignment.
    func testEqualEffectivePointDoesNotDuplicateStateAssignment() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let state = State(wrappedValue: scrollSentinelPoint)
            let recorder = ScrollPublicationRecorder()
            state.listen { _, newValue in recorder.record(newValue) }
            scroll.scrollPosition(state)

            let firstTarget = CGPoint(
                x: CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.5),
                y: CGFloat(scrollRange(scroll.verticalAdjustment) * 0.5)
            )
            scroll.contentOffset = firstTarget
            XCTAssertEqual(recorder.count, 1)

            scroll.contentOffset = firstTarget
            evidence.record("identicalWritePublishesNothing", recorder.count == 1)

            // An equivalent request expressed through the other API path (native readback) is
            // equally idempotent.
            scroll.contentOffset = scroll.contentOffset
            evidence.record("currentValueWritePublishesNothing", recorder.count == 1)

            let secondTarget = CGPoint(x: firstTarget.x * 0.5, y: firstTarget.y * 0.5)
            scroll.contentOffset = secondTarget
            evidence.record("genuineChangePublishesOnce", recorder.count == 2)
            evidence.record("secondPublicationValue", recorder.point(at: 1) == scroll.contentOffset)
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("identicalWritePublishesNothing"))
        XCTAssertTrue(evidence.flag("currentValueWritePublishesNothing"))
        XCTAssertTrue(evidence.flag("genuineChangePublishesOnce"))
        XCTAssertTrue(evidence.flag("secondPublicationValue"))
    }

    // T17 — a direct vertical adjustment change publishes the combined current point.
    func testDirectVerticalAdjustmentChangePublishesCombinedPoint() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let state = State(wrappedValue: scrollSentinelPoint)
            let recorder = ScrollPublicationRecorder()
            state.listen { _, newValue in recorder.record(newValue) }
            scroll.scrollPosition(state)

            let anchor = CGPoint(
                x: CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.5),
                y: CGFloat(scrollRange(scroll.verticalAdjustment) * 0.5)
            )
            scroll.contentOffset = anchor
            XCTAssertEqual(recorder.count, 1)

            let newY = CGFloat(scrollRange(scroll.verticalAdjustment) * 0.25)
            scroll.verticalAdjustment.value = Double(newY)

            let published = recorder.entries(since: 1)
            evidence.record("verticalChangePublishesOnce", published.count == 1)
            evidence.record("publicationKeepsCurrentHorizontal", published.first?.x == anchor.x)
            evidence.record("publicationCarriesNewVertical", published.first?.y == newY)
            evidence.record("stateEqualsCombinedPoint", state.wrappedValue == scroll.contentOffset)
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("verticalChangePublishesOnce"))
        XCTAssertTrue(evidence.flag("publicationKeepsCurrentHorizontal"))
        XCTAssertTrue(evidence.flag("publicationCarriesNewVertical"))
        XCTAssertTrue(evidence.flag("stateEqualsCombinedPoint"))
    }

    // T18 — a direct horizontal adjustment change publishes the combined current point.
    func testDirectHorizontalAdjustmentChangePublishesCombinedPoint() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let state = State(wrappedValue: scrollSentinelPoint)
            let recorder = ScrollPublicationRecorder()
            state.listen { _, newValue in recorder.record(newValue) }
            scroll.scrollPosition(state)

            let anchor = CGPoint(
                x: CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.5),
                y: CGFloat(scrollRange(scroll.verticalAdjustment) * 0.5)
            )
            scroll.contentOffset = anchor
            XCTAssertEqual(recorder.count, 1)

            let newX = CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.25)
            scroll.horizontalAdjustment.value = Double(newX)

            let published = recorder.entries(since: 1)
            evidence.record("horizontalChangePublishesOnce", published.count == 1)
            evidence.record("publicationCarriesNewHorizontal", published.first?.x == newX)
            evidence.record("publicationKeepsCurrentVertical", published.first?.y == anchor.y)
            evidence.record("stateEqualsCombinedPoint", state.wrappedValue == scroll.contentOffset)
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("horizontalChangePublishesOnce"))
        XCTAssertTrue(evidence.flag("publicationCarriesNewHorizontal"))
        XCTAssertTrue(evidence.flag("publicationKeepsCurrentVertical"))
        XCTAssertTrue(evidence.flag("stateEqualsCombinedPoint"))
    }

    // T19 — while detached neither a native change nor a product write publishes.
    func testDetachedNativeAdjustmentChangePublishesNothing() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let state = State(wrappedValue: scrollSentinelPoint)
            let recorder = ScrollPublicationRecorder()
            state.listen { _, newValue in recorder.record(newValue) }
            scroll.scrollPosition(state)

            let anchor = CGPoint(
                x: CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.5),
                y: CGFloat(scrollRange(scroll.verticalAdjustment) * 0.5)
            )
            scroll.contentOffset = anchor
            let publicationsAfterAttach = recorder.count
            XCTAssertEqual(publicationsAfterAttach, 1)

            scroll._detachGTKRuntime()

            let detachedTarget = CGPoint(
                x: CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.2),
                y: CGFloat(scrollRange(scroll.verticalAdjustment) * 0.2)
            )
            scroll.contentOffset = detachedTarget
            evidence.record("detachedWriteChangesNative", scroll.contentOffset == detachedTarget)
            evidence.record("detachedWritePublishesNothing", recorder.count == publicationsAfterAttach)

            scroll.verticalAdjustment.value = Double(scrollRange(scroll.verticalAdjustment) * 0.8)
            scroll.horizontalAdjustment.value = Double(scrollRange(scroll.horizontalAdjustment) * 0.8)
            evidence.record("detachedNativeChangesPublishNothing", recorder.count == publicationsAfterAttach)
            evidence.record(
                "detachedGetterStillReadsNative",
                scroll.contentOffset == CGPoint(
                    x: CGFloat(scroll.horizontalAdjustment.value),
                    y: CGFloat(scroll.verticalAdjustment.value)
                )
            )
            evidence.record("detachedStillHasNoLiveConnections", scrollSignalConnections(scroll).isEmpty)
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("detachedWriteChangesNative"))
        XCTAssertTrue(evidence.flag("detachedWritePublishesNothing"))
        XCTAssertTrue(evidence.flag("detachedNativeChangesPublishNothing"))
        XCTAssertTrue(evidence.flag("detachedGetterStillReadsNative"))
        XCTAssertTrue(evidence.flag("detachedStillHasNoLiveConnections"))
    }

    // T20 — reattach publishes nothing itself, then restores exactly one delivery per change.
    func testReattachRestoresExactlyOneDeliveryPerEffectiveChange() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)
            let state = State(wrappedValue: scrollSentinelPoint)
            let recorder = ScrollPublicationRecorder()
            state.listen { _, newValue in recorder.record(newValue) }
            scroll.scrollPosition(state)

            scroll.contentOffset = CGPoint(
                x: CGFloat(scrollRange(scroll.horizontalAdjustment) * 0.5),
                y: CGFloat(scrollRange(scroll.verticalAdjustment) * 0.5)
            )
            XCTAssertEqual(recorder.count, 1)

            scroll._detachGTKRuntime()
            scroll.verticalAdjustment.value = 0
            XCTAssertEqual(recorder.count, 1)

            scroll._attachGTKRuntime(scenario.runtime)
            evidence.record("reattachPublishesNothing", recorder.count == 1)
            evidence.record("reattachDoesNotOverwriteNativeFromState", scroll.verticalAdjustment.value == 0)

            let newY = CGFloat(scrollRange(scroll.verticalAdjustment) * 0.7)
            scroll.verticalAdjustment.value = Double(newY)
            let published = recorder.entries(since: 1)
            evidence.record("oneDeliveryAfterReattach", published.count == 1)
            evidence.record("deliveredValueIsCombinedEffective", published.first == scroll.contentOffset)

            scroll._detachGTKRuntime()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("reattachPublishesNothing"))
        XCTAssertTrue(evidence.flag("reattachDoesNotOverwriteNativeFromState"))
        XCTAssertTrue(evidence.flag("oneDeliveryAfterReattach"))
        XCTAssertTrue(evidence.flag("deliveredValueIsCombinedEffective"))
    }

    // T21 — the two axis connections are neither duplicated by a repeated attach nor left behind.
    func testAxisConnectionsAreExactlyOnePerAxisAndNotDuplicatedByRepeatAttach() {
        let evidence = ScrollEvidence()
        let status = runPresentedScrollScenario { scenario in
            let scroll = scenario.scroll
            XCTAssertTrue(scenario.allocated)

            let afterFirst = scrollSignalConnections(scroll)
            evidence.record("twoConnectionsAfterAttach", afterFirst.count == 2)
            evidence.record(
                "oneConnectionPerAxisName",
                afterFirst["horizontalPositionConnection"] != nil
                    && afterFirst["verticalPositionConnection"] != nil
            )

            scroll._attachGTKRuntime(scenario.runtime)
            scroll._attachGTKRuntime(scenario.runtime)
            let afterRepeat = scrollSignalConnections(scroll)
            evidence.record(
                "repeatAttachKeepsSameWrappers",
                afterRepeat.count == 2
                    && afterRepeat["horizontalPositionConnection"] === afterFirst["horizontalPositionConnection"]
                    && afterRepeat["verticalPositionConnection"] === afterFirst["verticalPositionConnection"]
            )

            scroll._detachGTKRuntime()
            evidence.record("detachDropsBoth", scrollSignalConnections(scroll).isEmpty)

            scroll._attachGTKRuntime(scenario.runtime)
            let afterReattach = scrollSignalConnections(scroll)
            evidence.record(
                "reattachCreatesFreshWrappers",
                afterReattach.count == 2
                    && afterReattach["horizontalPositionConnection"] !== afterFirst["horizontalPositionConnection"]
                    && afterReattach["verticalPositionConnection"] !== afterFirst["verticalPositionConnection"]
            )
            scroll._detachGTKRuntime()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("twoConnectionsAfterAttach"))
        XCTAssertTrue(evidence.flag("oneConnectionPerAxisName"))
        XCTAssertTrue(evidence.flag("repeatAttachKeepsSameWrappers"))
        XCTAssertTrue(evidence.flag("detachDropsBoth"))
        XCTAssertTrue(evidence.flag("reattachCreatesFreshWrappers"))
    }

    // T22 — product bookkeeping never becomes a second strong owner of the document.
    func testCurrentDocumentIsNotASecondStrongOwner() {
        MainActor.assumeIsolated {
            gtk_init()
            let scroll = UScrollView()
            weak var weakDocument: UView?

            do {
                let installed = UView()
                weakDocument = installed
                scroll.body { installed }
                XCTAssertTrue(scrollHolds(scroll, installed))
            }
            // Every caller-side strong reference is gone; only the native container and the
            // product's own bookkeeping can still be keeping this document alive.
            XCTAssertNotNil(weakDocument, "GTKScrolledWindow remains the strong document owner")

            scroll.body {
                // empty
            }
            XCTAssertNil(
                weakDocument,
                "After the native owner releases it, product bookkeeping must not keep the document alive"
            )
        }
    }

    // T23 — the adjustment callbacks do not retain the scroll view.
    func testAttachedConnectionsDoNotRetainScrollView() {
        let evidence = ScrollEvidence()
        let status = runScrollViewGTKApp { application in
            weak var weakScroll: UScrollView?
            var scroll: UScrollView? = UScrollView()
            let document = GTKScrollLifecycleDocument(name: "released")
            scroll?.body { document }
            let state = State(wrappedValue: scrollSentinelPoint)
            let survivingNotifications = ScrollCounter()
            state.listen { _, _ in survivingNotifications.increment() }
            scroll?.scrollPosition(state)
            scroll?._attachGTKRuntime(application.runtime)
            weakScroll = scroll
            XCTAssertNotNil(weakScroll)
            XCTAssertEqual(document.attachInvocationCount, 1)

            scroll = nil

            evidence.record("scrollViewReleasedWhileAttached", weakScroll == nil)
            // What this key measures: releasing the attached scroll view does not run the product's
            // detach hook on the document. It is not a deallocation claim — `document` is still
            // strongly held by the test here, and the real document-owner claim is T22.
            evidence.record("documentDetachHookNotRunByScrollRelease", document.detachInvocationCount == 0)

            state.wrappedValue = CGPoint(x: 1, y: 1)
            XCTAssertEqual(survivingNotifications.value, 1)
            application.quit()
        }
        XCTAssertEqual(status, 0)
        XCTAssertTrue(evidence.flag("scrollViewReleasedWhileAttached"))
        XCTAssertTrue(evidence.flag("documentDetachHookNotRunByScrollRelease"))
    }

    // T24 — source/public breadth hygiene: no listener, no animation, no raw GTK, no stacks.
    func testProductionSurfaceKeepsTheFrozenBreadth() throws {
        let code = try scrollProductionCodeOnly()

        for token in scrollForbiddenProductionTokens {
            XCTAssertFalse(
                code.contains(token),
                "Forbidden production breadth detected in LinuxScrollView.swift: '\(token)'"
            )
        }

        let declarationLines = Set(
            code.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("public ") || $0.hasPrefix("open ") }
        )
        XCTAssertEqual(
            declarationLines,
            scrollFrozenPublicDeclarations,
            "Linux UScrollView must expose exactly the frozen public surface"
        )

        let packageLines = code.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("package func ") }
        XCTAssertEqual(
            Set(packageLines),
            [
                "package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {",
                "package func _detachGTKRuntime() {",
            ],
            "Only the frozen runtime lifecycle hooks may be package-visible"
        )

        // Required mechanism pieces.
        XCTAssertTrue(code.contains("GTKSignalConnection.connectValueChanged"))
        XCTAssertTrue(code.contains("[weak self]"))
        XCTAssertTrue(code.contains("programmaticOffsetWriteDepth += 1"))
        XCTAssertTrue(code.contains("defer { programmaticOffsetWriteDepth -= 1 }"))
        XCTAssertTrue(code.contains("guard programmaticOffsetWriteDepth == 0 else { return }"))
        XCTAssertTrue(code.contains("guard attachedRuntime != nil else { return }"))
        XCTAssertTrue(code.contains("guard observedScrollPosition.wrappedValue != effective else { return }"))
        XCTAssertTrue(code.contains("private weak var currentDocument: GTKView?"))
        XCTAssertTrue(code.contains("disconnect()"))

        // Per-axis exact-equality skip: an equal `gtk_adjustment_set_value` emits nothing, so this
        // branch is behaviorally unobservable and can only be pinned structurally.
        XCTAssertTrue(code.contains("if horizontal.value != requestedX"))
        XCTAssertTrue(code.contains("if vertical.value != requestedY"))
    }

    // §8/§16 invariant — cardinality is resolved from one flatten before any child mutation.
    // A subprocess crash test is deliberately not used; plan §22 allows this as long as the
    // failure-before-mutation ordering and the engine inputs are proven.
    func testDocumentCardinalityIsResolvedBeforeAnyNativeMutation() throws {
        MainActor.assumeIsolated {
            gtk_init()
            let first = UView()
            let second = UView()

            XCTAssertEqual(scrollBodyResult { first }.bodyBuilderItem._flatten().count, 1)
            XCTAssertEqual(scrollBodyResult { first; second }.bodyBuilderItem._flatten().count, 2)
            XCTAssertEqual(scrollBodyResult { first; second; first }.bodyBuilderItem._flatten().count, 3)
            XCTAssertEqual(scrollBodyResult {}.bodyBuilderItem._flatten().count, 0)

            let nonViewRoot = GTKScrollNonViewBodyItem()
            let flattened = nonViewRoot.bodyBuilderItem._flatten()
            XCTAssertEqual(flattened.count, 1, "An unsupported root still reaches the engine as one root")
            XCTAssertNil(flattened.first as? GTKView, "So the only reachable branch is the failure branch")
        }

        let code = try scrollProductionCodeOnly()
        let engineStart = try XCTUnwrap(
            code.range(of: "private func _installDocument(from item: BodyBuilderItemable) {"),
            "The one-document engine must exist"
        )
        let engine = code[engineStart.lowerBound...]
        let brace = try XCTUnwrap(engine.range(of: "{"), "The engine must have a body")
        let engineBody = String(engine[brace.upperBound...])

        let flatten = try XCTUnwrap(engineBody.range(of: "._flatten()"))
        let countGuard = try XCTUnwrap(engineBody.range(of: "roots.count <= 1"))
        let firstSetChild = try XCTUnwrap(engineBody.range(of: "setChild("))
        let unsupportedGuard = try XCTUnwrap(
            engineBody.range(of: "preconditionFailure(\"Unsupported Ultra GTK scroll view document root\")")
        )
        let documentSetChild = try XCTUnwrap(engineBody.range(of: "setChild(document)"))

        XCTAssertTrue(
            engineBody[engineBody.startIndex..<countGuard.lowerBound].range(of: "setChild(") == nil,
            "No child mutation may precede the cardinality decision"
        )
        XCTAssertTrue(flatten.lowerBound < countGuard.lowerBound, "Exactly one flatten feeds the decision")
        XCTAssertTrue(countGuard.lowerBound < firstSetChild.lowerBound, "Multi-root fails before setChild")
        XCTAssertTrue(unsupportedGuard.lowerBound < documentSetChild.lowerBound, "Unsupported root fails before setChild")
        XCTAssertFalse(engineBody.contains("UView("), "No hidden wrapper may be synthesized")
        XCTAssertFalse(engineBody.contains("append("), "No shadow hierarchy may be built")
    }

    // W19 sink liveness — the falsification proof that the W19 capture is not vacuous. GLib's
    // `g_warning()`/`g_critical()` are variadic C macros, and the non-macro entry points they expand
    // to (`g_log()`, `g_log_structured_standard()`) are marked unavailable to Swift as variadic
    // functions, so the deliberate emissions use GLib's and GTK's own non-variadic emitters instead:
    // `g_warn_message()` — exactly what `g_warn_if_fail()` calls to log a WARNING in an explicitly
    // supplied domain — and a NULL-widget `gtk_widget_get_visible()` read, whose
    // `g_return_if_fail (GTK_IS_WIDGET (widget))` check logs a real Gtk-CRITICAL and returns before
    // touching anything. That is one `GLib`-domain warning plus one `Gtk`-domain critical, i.e. two
    // of the five captured domains and one of each of the two levels W19 exists to catch, and the
    // critical half is precisely the diagnostic class W19 must not miss. The row asserts the sink
    // really records both, at those level bits, then removes its own handlers and resets the sink;
    // the Wayland row additionally installs by resetting first, so a deliberate emission can never be
    // counted as a candidate-attributable diagnostic in either execution order. This row fails if the
    // capture mask loses `G_LOG_LEVEL_WARNING` or `G_LOG_LEVEL_CRITICAL`.
    func testDiagnosticSinkLivenessCapturesWarningAndCritical() {
        MainActor.assumeIsolated {
            gtk_init()
            installScrollDiagnosticCapture()
            defer {
                removeScrollDiagnosticCapture()
                ScrollDiagnosticSink.shared.reset()
            }

            XCTAssertEqual(ScrollDiagnosticSink.shared.count, 0, "Capture must start from an empty sink")

            g_warn_message(
                "GLib",
                "GTKScrollViewTests.swift",
                0,
                "testDiagnosticSinkLivenessCapturesWarningAndCritical",
                "ultra-gtk-scroll-sink-liveness-warning"
            )
            XCTAssertEqual(gtk_widget_get_visible(nil), 0, "The NULL widget must be rejected, not dereferenced")

            let captured = ScrollDiagnosticSink.shared.snapshot
            let warning = captured.filter { $0.contains("ultra-gtk-scroll-sink-liveness-warning") }
            let critical = captured.filter { $0.contains("GTK_IS_WIDGET") }
            XCTAssertEqual(captured.count, 2, "Both deliberate diagnostics must reach the sink: \(captured)")
            XCTAssertEqual(warning.count, 1, "The sink must record the deliberate warning: \(captured)")
            XCTAssertEqual(critical.count, 1, "The sink must record the deliberate critical: \(captured)")

            // The recorded level must really be WARNING / CRITICAL, not merely some matching line.
            let warningBit = UInt64(G_LOG_LEVEL_WARNING.rawValue)
            let criticalBit = UInt64(G_LOG_LEVEL_CRITICAL.rawValue)
            XCTAssertEqual(
                scrollDiagnosticRecordedLevel(warning.first ?? "").map { $0 & warningBit },
                warningBit,
                "Captured warning line was '\(warning.first ?? "<nil>")'"
            )
            XCTAssertEqual(
                scrollDiagnosticRecordedLevel(critical.first ?? "").map { $0 & criticalBit },
                criticalBit,
                "Captured critical line was '\(critical.first ?? "<nil>")'"
            )
        }
    }

    // Real logged-in Wayland product proof: W01-W19.
    func testRealWaylandScrollProductScenario() throws {
        guard ProcessInfo.processInfo.environment["XDG_SESSION_TYPE"] == "wayland" else {
            throw XCTSkip("Requires the real logged-in Ubuntu Wayland session")
        }

        let evidence = ScrollEvidence()
        let reporter = ScrollWaylandReporter(evidence: evidence)

        MainActor.assumeIsolated {
            gtk_init()
            installScrollDiagnosticCapture()

            let probeState = State(wrappedValue: "probe-attached")
            let scroll = UScrollView()
            let (document, probe) = makeNaturalScrollDocument(rows: 60, probeState: probeState)
            let identityBeforeInstall = scrollNativeIdentity(scroll)
            let positionState = State(wrappedValue: scrollSentinelPoint)
            let recorder = ScrollPublicationRecorder()
            positionState.listen { _, newValue in recorder.record(newValue) }
            scroll.body { document }
            scroll.scrollPosition(positionState)

            let window = Window { scroll }
                .title("Ultra GTK UScrollView Wayland Proof")
                .size(300, 200)
            let app = ScrollWaylandApp(window: window)
            reporter.prove("W01", "singleEffectiveAppWindow", app.body.appBuilderContent._windows().count == 1)

            Task { @MainActor in
                await Task.yield()

                let allocated = await awaitNaturalScrollRanges(scroll)
                reporter.prove("W01", "realAppWindowInstalledHierarchy", scrollNativeParent(document) != nil)
                reporter.prove("W01", "allocationProducedNativeLayout", allocated)

                // W02 — one authoritative native identity, before and after install.
                reporter.prove("W02", "identityStableAfterInstall", scrollNativeIdentity(scroll) == identityBeforeInstall)
                reporter.prove("W02", "documentInstalledUnderSameNativeScroll", scrollHolds(scroll, document))

                // W03/W04 — genuinely nonzero natural ranges.
                let verticalRange = scrollRange(scroll.verticalAdjustment)
                let horizontalRange = scrollRange(scroll.horizontalAdjustment)
                reporter.prove("W03", "verticalRangeGreaterThanZero", verticalRange > 0, "range=\(verticalRange)")
                reporter.prove("W04", "horizontalRangeGreaterThanZero", horizontalRange > 0, "range=\(horizontalRange)")
                reporter.measure("W03", "verticalPageSizeAllocated", Int(scroll.verticalAdjustment.pageSize))
                reporter.measure("W04", "horizontalPageSizeAllocated", Int(scroll.horizontalAdjustment.pageSize))

                // W05/W06/W07 — one programmatic two-axis write, one final publication.
                let before = scroll.contentOffset
                let target = CGPoint(x: CGFloat(horizontalRange * 0.6), y: CGFloat(verticalRange * 0.6))
                let publicationsBeforeWrite = recorder.count
                scroll.contentOffset = target
                let effective = scroll.contentOffset
                let publications = recorder.entries(since: publicationsBeforeWrite)
                reporter.prove(
                    "W05",
                    "programmaticWriteMovedBothAxes",
                    effective.x != before.x && effective.y != before.y && effective == target,
                    "from=(\(before.x),\(before.y)) to=(\(effective.x),\(effective.y))"
                )
                reporter.prove("W06", "exactlyOneFinalPublicationForTwoAxisWrite", publications.count == 1, "entries=\(publications.count)")
                reporter.prove("W07", "publishedStateEqualsEffectiveNative", positionState.wrappedValue == effective && publications.first == effective)

                // W08 — out-of-range request resolves to the native clamp and publishes that.
                let publicationsBeforeClamp = recorder.count
                scroll.contentOffset = CGPoint(x: 250_000, y: 250_000)
                let clamped = scroll.contentOffset
                let clampEntries = recorder.entries(since: publicationsBeforeClamp)
                reporter.prove(
                    "W08",
                    "outOfRangeRequestClampedByNative",
                    clamped.x < 250_000 && clamped.y < 250_000 && clamped.x > 0 && clamped.y > 0,
                    "effective=(\(clamped.x),\(clamped.y))"
                )
                reporter.prove(
                    "W08",
                    "clampPublicationEqualsNativeTruth",
                    clamped == positionState.wrappedValue
                        && clampEntries.count == 1
                        && clamped.x == CGFloat(scroll.horizontalAdjustment.value)
                        && clamped.y == CGFloat(scroll.verticalAdjustment.value)
                )

                // W09 — external State mutation must not move native.
                let beforeStateDriven = scroll.contentOffset
                positionState.wrappedValue = CGPoint(x: 7, y: 11)
                reporter.prove(
                    "W09",
                    "externalStateDoesNotDriveNative",
                    scroll.contentOffset == beforeStateDriven
                        && scroll.horizontalAdjustment.value == Double(beforeStateDriven.x)
                        && scroll.verticalAdjustment.value == Double(beforeStateDriven.y)
                )

                // W10/W11 — direct single-axis native mutation publishes once each.
                let directY = CGFloat(verticalRange * 0.3)
                let publicationsBeforeDirectY = recorder.count
                scroll.verticalAdjustment.value = Double(directY)
                let directYEntries = recorder.entries(since: publicationsBeforeDirectY)
                reporter.prove(
                    "W10",
                    "directVerticalMutationPublishesOnce",
                    directYEntries.count == 1 && directYEntries.first?.y == directY && scroll.contentOffset.y == directY
                )

                let directX = CGFloat(horizontalRange * 0.3)
                let publicationsBeforeDirectX = recorder.count
                scroll.horizontalAdjustment.value = Double(directX)
                let directXEntries = recorder.entries(since: publicationsBeforeDirectX)
                reporter.prove(
                    "W11",
                    "directHorizontalMutationPublishesOnce",
                    directXEntries.count == 1 && directXEntries.first?.x == directX && scroll.contentOffset.x == directX
                )

                // W12 — detach, then native change: nothing is published.
                scroll._detachGTKRuntime()
                let publicationsAfterDetach = recorder.count
                scroll.verticalAdjustment.value = 0
                scroll.horizontalAdjustment.value = 0
                reporter.prove(
                    "W12",
                    "detachedNativeChangePublishesNothing",
                    recorder.count == publicationsAfterDetach && scroll.contentOffset == .zero
                )

                // W13 — reattach, then a change: exactly one new publication.
                scroll._attachGTKRuntime(waylandAppRuntime(app))
                reporter.prove("W13", "reattachAlonePublishesNothing", recorder.count == publicationsAfterDetach)
                let reattachY = CGFloat(verticalRange * 0.45)
                scroll.verticalAdjustment.value = Double(reattachY)
                let reattachEntries = recorder.entries(since: publicationsAfterDetach)
                reporter.prove(
                    "W13",
                    "onePublicationAfterReattach",
                    reattachEntries.count == 1 && reattachEntries.first?.y == reattachY
                )

                // W14 — repeated same-runtime attach creates no duplicate delivery.
                let connectionsBeforeRepeat = scrollSignalConnections(scroll)
                scroll._attachGTKRuntime(waylandAppRuntime(app))
                scroll._attachGTKRuntime(waylandAppRuntime(app))
                reporter.prove(
                    "W14",
                    "repeatAttachKeepsOneConnectionPerAxis",
                    scrollSignalConnections(scroll).count == 2
                        && scrollSignalConnections(scroll)["horizontalPositionConnection"] === connectionsBeforeRepeat["horizontalPositionConnection"]
                        && scrollSignalConnections(scroll)["verticalPositionConnection"] === connectionsBeforeRepeat["verticalPositionConnection"]
                )
                let publicationsBeforeRepeat = recorder.count
                let repeatX = CGFloat(horizontalRange * 0.5)
                scroll.horizontalAdjustment.value = Double(repeatX)
                reporter.prove(
                    "W14",
                    "noDuplicatePublicationAfterRepeatAttach",
                    recorder.entries(since: publicationsBeforeRepeat).count == 1
                )

                // W15 — attached replacement detaches the old runtime and attaches once.
                let replacement = GTKScrollLifecycleDocument(name: "wayland-replacement")
                scroll.body { replacement }
                probeState.wrappedValue = "post-replacement-probe"
                reporter.prove(
                    "W15",
                    "replacementAttachedDocumentOnce",
                    replacement.attachInvocationCount == 1
                        && replacement.attachedRuntimeIdentity != nil
                        && scrollHolds(scroll, replacement)
                )
                reporter.prove(
                    "W15",
                    "oldDocumentRuntimeDetached",
                    probe.text != "post-replacement-probe"
                        && scrollNativeParent(document) == nil
                )

                // W16 — nil removal detaches once; repeated nil is idempotent.
                scroll.body {
                    // empty
                }
                reporter.prove(
                    "W16",
                    "nilRemovalDetachesOnce",
                    replacement.detachInvocationCount == 1 && !scrollHolds(scroll, replacement)
                )
                scroll.body {
                    // empty
                }
                reporter.prove(
                    "W16",
                    "repeatedNilStaysIdempotent",
                    replacement.detachInvocationCount == 1 && !scrollHolds(scroll, replacement)
                )

                // W17 — stable native identity through the whole lifecycle.
                reporter.prove("W17", "identityStableThroughLifecycle", scrollNativeIdentity(scroll) == identityBeforeInstall)
                reporter.measure("W17", "publicationEntriesTotal", recorder.count)

                // W19 — no candidate-attributable GTK/GLib/GDK warning or critical. The capture used
                // here is installed by the same helper whose WARNING/CRITICAL liveness is falsified
                // by `testDiagnosticSinkLivenessCapturesWarningAndCritical`, so an empty sink below
                // is a real measurement rather than a vacuous one.
                let diagnostics = ScrollDiagnosticSink.shared.snapshot
                reporter.prove("W19", "zeroCandidateGTKWarningsAndCriticals", diagnostics.isEmpty)
                for line in diagnostics {
                    print("SCROLL_WAYLAND diagnostic: \(line)")
                }

                app._quit()
            }

            let status = app.run()
            removeScrollDiagnosticCapture()
            reporter.prove("W18", "cleanApplicationTermination", status == 0, "status=\(status)")
            reporter.measure("W18", "terminationStatus", Int(status))
        }

        let requiredKeys = [
            "singleEffectiveAppWindow",
            "realAppWindowInstalledHierarchy",
            "allocationProducedNativeLayout",
            "identityStableAfterInstall",
            "documentInstalledUnderSameNativeScroll",
            "verticalRangeGreaterThanZero",
            "horizontalRangeGreaterThanZero",
            "programmaticWriteMovedBothAxes",
            "exactlyOneFinalPublicationForTwoAxisWrite",
            "publishedStateEqualsEffectiveNative",
            "outOfRangeRequestClampedByNative",
            "clampPublicationEqualsNativeTruth",
            "externalStateDoesNotDriveNative",
            "directVerticalMutationPublishesOnce",
            "directHorizontalMutationPublishesOnce",
            "detachedNativeChangePublishesNothing",
            "reattachAlonePublishesNothing",
            "onePublicationAfterReattach",
            "repeatAttachKeepsOneConnectionPerAxis",
            "noDuplicatePublicationAfterRepeatAttach",
            "replacementAttachedDocumentOnce",
            "oldDocumentRuntimeDetached",
            "nilRemovalDetachesOnce",
            "repeatedNilStaysIdempotent",
            "identityStableThroughLifecycle",
            "zeroCandidateGTKWarningsAndCriticals",
            "cleanApplicationTermination",
        ]
        for key in requiredKeys {
            XCTAssertTrue(evidence.flag(key), "Real Wayland row failed for key '\(key)'")
        }
        XCTAssertEqual(evidence.number("terminationStatus"), 0)
        XCTAssertGreaterThan(evidence.number("verticalPageSizeAllocated"), 0)
        XCTAssertGreaterThan(evidence.number("horizontalPageSizeAllocated"), 0)
        print("SCROLL_WAYLAND_SUMMARY rows=W01-W19 keys=\(requiredKeys.count)")
    }
}

// MARK: - Real application path

@MainActor
private final class ScrollWaylandApp: Ultra.App {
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

#endif
