#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
#if os(Linux)
    import Glibc
#endif
@testable import Ultra

@MainActor
private func gtkWrapperNativeIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

@MainActor
private func gtkWrapperNativeWidget(_ view: GTKView) -> UnsafeMutablePointer<GtkWidget> {
    UnsafeMutablePointer<GtkWidget>(gtkWrapperNativeIdentity(view))
}

/// Content-box census only. `gtk_widget_get_width()`/`gtk_widget_get_height()` report the widget
/// content after CSS border and padding are removed, so they are recorded for diagnostics and are
/// never the pass/fail oracle for constraint-edge geometry.
@MainActor
private func gtkWrapperAllocation(_ view: GTKView) -> (width: Int32, height: Int32) {
    let widget = gtkWrapperNativeWidget(view)
    return (gtk_widget_get_width(widget), gtk_widget_get_height(widget))
}

/// Border area of a widget, expressed in another widget's coordinate space.
private struct GTKWrapperBorderBounds: Sendable {
    let x: Float
    let y: Float
    let width: Float
    let height: Float
}

/// The material geometry oracle.
///
/// `gtk_widget_compute_bounds()` documents its result as the widget border area in the target
/// widget's coordinate space, which is the box `GtkConstraintLayout` solves for. GLib `gboolean`
/// arrives as `Int32`, so the result is compared explicitly and the helper fails closed.
@MainActor
private func gtkWrapperBorderBounds(
    _ view: GTKView,
    in target: GTKView
) -> GTKWrapperBorderBounds? {
    var rect = graphene_rect_t()
    guard gtk_widget_compute_bounds(
        gtkWrapperNativeWidget(view),
        gtkWrapperNativeWidget(target),
        &rect
    ) != 0 else {
        return nil
    }
    return GTKWrapperBorderBounds(
        x: rect.origin.x,
        y: rect.origin.y,
        width: rect.size.width,
        height: rect.size.height
    )
}

private func gtkWrapperDescribe(_ bounds: GTKWrapperBorderBounds?) -> String {
    guard let bounds else { return "compute-bounds=false" }
    return "(\(bounds.x),\(bounds.y),\(bounds.width),\(bounds.height))"
}

/// Border bounds are only meaningful once GTK can compute them, so an absent result is a miss,
/// never a pass. `nil` expectations are not asserted.
@MainActor
private func gtkWrapperWithin(_ bounds: GTKWrapperBorderBounds?, x: Float?, y: Float?, width: Float?, height: Float?) -> Bool {
    guard let bounds else { return false }
    if let x, abs(bounds.x - x) > 1 { return false }
    if let y, abs(bounds.y - y) > 1 { return false }
    if let width, abs(bounds.width - width) > 1 { return false }
    if let height, abs(bounds.height - height) > 1 { return false }
    return true
}

@MainActor
private func gtkWrapperButtonNativeTitle(_ button: GTKView) -> String {
    let widget = UnsafeMutableRawPointer(gtkWrapperNativeIdentity(button))
        .assumingMemoryBound(to: GtkButton.self)
    return gtk_button_get_label(widget).map { String(cString: $0) } ?? "<nil>"
}

@MainActor
private func gtkWrapperConstants(_ wrapper: UWrapperView<some BaseView>) -> (top: Double, leading: Double, trailing: Double, bottom: Double)? {
    guard let top = wrapper.topConstraint?.nativeConstant,
          let leading = wrapper.leadingConstraint?.nativeConstant,
          let trailing = wrapper.trailingConstraint?.nativeConstant,
          let bottom = wrapper.bottomConstraint?.nativeConstant else {
        return nil
    }
    return (top, leading, trailing, bottom)
}

@MainActor
private func gtkWrapperHandles(_ wrapper: UWrapperView<some BaseView>) -> [GTKConstraintHandle]? {
    guard let top = wrapper.topConstraint,
          let leading = wrapper.leadingConstraint,
          let trailing = wrapper.trailingConstraint,
          let bottom = wrapper.bottomConstraint else {
        return nil
    }
    return [top, leading, trailing, bottom]
}

private let gtkWrapperRequiredRawStrength = 1001001000

private final class GTKWrapperWaylandEvidence: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func record(_ row: String, _ fact: String, _ passed: Bool, _ detail: String = "") {
        lock.lock()
        let result = passed ? "PASS" : "FAIL"
        let suffix = detail.isEmpty ? "" : " \(detail.replacingOccurrences(of: "\n", with: " "))"
        storage.append("\(row) \(fact)=\(result)\(suffix)")
        lock.unlock()
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var failures: [String] {
        lines.filter { $0.contains("=FAIL") }
    }

    /// Fail closed on a missing row: a required proof that never ran is not a pass.
    func passed(_ row: String, _ fact: String) -> Bool {
        lines.contains { $0.hasPrefix("\(row) \(fact)=PASS") }
    }
}

// MARK: - Dual-route diagnostics (classic log handler plus descriptor-2 witness)
//
// GLib routes structured emissions (`g_warning()` inside GTK, which is what the recurring
// `Gtk-WARNING` lines are) to the log writer, not to the classic `g_log_set_handler()` chain. A
// handler-only census is therefore structurally blind to them. Acceptance requires both routes.

private struct GTKWrapperDiagnosticRecord: Sendable {
    let domain: String
    let level: Int32
    let message: String

    var isWarning: Bool { level & G_LOG_LEVEL_WARNING.rawValue != 0 }
    var isCritical: Bool { level & G_LOG_LEVEL_CRITICAL.rawValue != 0 }
}

/// Callback writes and test-thread reads/resets are serialized by `lock`: a GLib log handler may run
/// on any thread, so the array is never touched outside the lock. Test-only.
private final class GTKWrapperDiagnosticSink: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [GTKWrapperDiagnosticRecord] = []

    var records: [GTKWrapperDiagnosticRecord] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func record(_ record: GTKWrapperDiagnosticRecord) {
        lock.lock()
        storage.append(record)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }

    var warningCount: Int { records.filter(\.isWarning).count }
    var criticalCount: Int { records.filter(\.isCritical).count }
}

/// `G_LOG_LEVEL_ERROR` is absent on purpose: GLib treats it as fatal, so a handler installed without
/// `G_LOG_FLAG_FATAL` can never observe it.
private let gtkWrapperDiagnosticLevelMaskValue =
    G_LOG_LEVEL_CRITICAL.rawValue | G_LOG_LEVEL_WARNING.rawValue

private let gtkWrapperDiagnosticLevelMask =
    GLogLevelFlags(rawValue: gtkWrapperDiagnosticLevelMaskValue)

/// The default (nil) domain is included because GLib routes writer output through it; message text
/// is never filtered.
private let gtkWrapperDiagnosticDomains: [String?] = [
    nil, "GLib", "Gtk", "Gdk", "GLib-GObject", "GLib-GIO"
]

private let gtkWrapperDiagnosticLogHandler: GLogFunc = { domain, level, message, userData in
    guard let userData else { return }
    guard level.rawValue & gtkWrapperDiagnosticLevelMaskValue != 0 else { return }
    Unmanaged<GTKWrapperDiagnosticSink>.fromOpaque(userData).takeUnretainedValue().record(
        GTKWrapperDiagnosticRecord(
            domain: domain.map { String(cString: $0) } ?? "<default>",
            level: level.rawValue,
            message: message.map { String(cString: $0) } ?? "<nil>"
        )
    )
}

@MainActor
private final class GTKWrapperClassicRoute {
    let sink = GTKWrapperDiagnosticSink()
    private var handlers: [(domain: String?, id: guint)] = []

    func install() {
        guard handlers.isEmpty else { return }
        for domain in gtkWrapperDiagnosticDomains {
            handlers.append(
                (
                    domain,
                    g_log_set_handler(
                        domain,
                        gtkWrapperDiagnosticLevelMask,
                        gtkWrapperDiagnosticLogHandler,
                        Unmanaged.passUnretained(sink).toOpaque()
                    )
                )
            )
        }
    }

    func remove() {
        for entry in handlers {
            g_log_remove_handler(entry.domain, entry.id)
        }
        handlers.removeAll()
    }
}

/// Structured-route witness. This file never installs `g_log_set_writer_func()`: GLib permits one
/// writer per process and traps on a second installation. Flushes use `fflush(nil)` because the C
/// `stderr` global is rejected under Swift 6 strict concurrency.
private final class GTKWrapperStderrRoute {
    let label: String
    private let path = NSTemporaryDirectory() + "ultra-gtk-wrapper-stderr-\(UUID().uuidString).log"
    private var savedDescriptor: Int32 = -1
    private var isActive = false
    private var segmentMark: Int?

    init(label: String) {
        self.label = label
    }

    func start() {
        guard !isActive else { return }
        fflush(nil)
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, mode_t(0o644))
        guard descriptor >= 0 else { return }
        savedDescriptor = dup(2)
        _ = dup2(descriptor, 2)
        close(descriptor)
        isActive = true
    }

    func stop() {
        guard isActive else { return }
        fflush(nil)
        if savedDescriptor >= 0 {
            _ = dup2(savedDescriptor, 2)
            close(savedDescriptor)
        }
        savedDescriptor = -1
        isActive = false
    }

    deinit {
        stop()
        try? FileManager.default.removeItem(atPath: path)
    }

    func mark() -> Int {
        fflush(nil)
        let length = (try? Data(contentsOf: URL(fileURLWithPath: path)).count) ?? 0
        segmentMark = length
        return length
    }

    func text(after offset: Int) -> String {
        fflush(nil)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return "" }
        guard data.count > offset else { return "" }
        return String(decoding: data.dropFirst(offset), as: UTF8.self)
    }

    /// Prints both segments so the authoritative run log itself carries the route evidence.
    func surfaceSegments() {
        let data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
        let split = min(segmentMark ?? data.count, data.count)
        let liveness = String(decoding: data.prefix(split), as: UTF8.self)
        let candidate = String(decoding: data.dropFirst(split), as: UTF8.self)
        for segment in [(name: "liveness", text: liveness), (name: "candidate", text: candidate)] {
            print("ULTRA_GTK_WRAPPER_STDERR_BEGIN label=\(label) segment=\(segment.name) bytes=\(segment.text.utf8.count)")
            print(segment.text.isEmpty ? "<none captured>" : segment.text)
            print("ULTRA_GTK_WRAPPER_STDERR_END label=\(label) segment=\(segment.name)")
        }
    }
}

private func gtkWrapperHasWarningMarker(_ text: String) -> Bool {
    text.contains("WARNING")
}

private func gtkWrapperHasCriticalMarker(_ text: String) -> Bool {
    text.contains("CRITICAL")
}

/// `g_log` is variadic and therefore unavailable to Swift, so both probes go through real entry
/// points: a GTK CSS parse failure produces a structured warning, a `g_return_if_fail` inside GTK a
/// classic critical.
@MainActor
private func gtkWrapperEmitStructuredWarningLiveness() {
    let provider = gtk_css_provider_new()
    gtk_css_provider_load_from_string(
        provider,
        "ultra-gtk-wrapper-liveness { this-is-not-a-gtk-property: 1px; }"
    )
    g_object_unref(provider)
}

@MainActor
private func gtkWrapperEmitClassicCriticalLiveness() {
    _ = gtk_widget_get_parent(nil)
}

/// With `JOURNAL_STREAM` set, GLib's default writer may send structured records to the journal
/// instead of descriptor 2, which would make the witness silently vacuous.
@MainActor
private func gtkWrapperExpectNoJournaldEnvironment(_ row: String) -> Bool {
    let value = ProcessInfo.processInfo.environment["JOURNAL_STREAM"]
    if let value {
        XCTFail("\(row) must execute with JOURNAL_STREAM unset so the structured route stays on descriptor 2, value=\(value)")
    }
    return value == nil
}

@MainActor
private func gtkWrapperNativeDisplayFacts() -> (name: String, className: String) {
    guard let display = gdk_display_get_default() else {
        return ("<nil display>", "<nil display>")
    }
    let name = gdk_display_get_name(display).map { String(cString: $0) } ?? "<nil name>"
    let raw = UnsafeMutableRawPointer(display)
    let className = raw.withMemoryRebound(to: GTypeInstance.self, capacity: 1) { instance in
        g_type_name_from_instance(instance).map { String(cString: $0) } ?? "<nil class>"
    }
    return (name, className)
}

@MainActor
private func gtkWrapperAwaitBorderBounds(
    _ view: GTKView,
    in target: GTKView,
    x: Float? = nil,
    y: Float? = nil,
    width: Float? = nil,
    height: Float? = nil
) async -> (ok: Bool, observed: GTKWrapperBorderBounds?) {
    var observed: GTKWrapperBorderBounds?
    for _ in 0..<250 {
        observed = gtkWrapperBorderBounds(view, in: target)
        if gtkWrapperWithin(observed, x: x, y: y, width: width, height: height) {
            return (true, observed)
        }
        do {
            try await Task.sleep(for: .milliseconds(20))
        } catch {
            break
        }
    }
    return (gtkWrapperWithin(observed, x: x, y: y, width: width, height: height), observed)
}

/// Natural-size relation: wrapper and inner border bounds are sampled together, the wrapper is
/// compared in its own parent's space and the inner in the wrapper's space, and all four conditions
/// must hold in the same sample.
@MainActor
private func gtkWrapperAwaitBorderPairRelation(
    outer: GTKView,
    outerTarget: GTKView,
    inner: GTKView,
    insetX: Float,
    insetY: Float,
    deltaWidth: Float,
    deltaHeight: Float
) async -> (ok: Bool, outer: GTKWrapperBorderBounds?, inner: GTKWrapperBorderBounds?) {
    var outerBounds: GTKWrapperBorderBounds?
    var innerBounds: GTKWrapperBorderBounds?
    for _ in 0..<250 {
        let a = gtkWrapperBorderBounds(outer, in: outerTarget)
        let b = gtkWrapperBorderBounds(inner, in: outer)
        outerBounds = a
        innerBounds = b
        if let a, let b, gtkWrapperBorderRelationHolds(a: a, b: b, insetX: insetX, insetY: insetY, deltaWidth: deltaWidth, deltaHeight: deltaHeight) {
            return (true, a, b)
        }
        do {
            try await Task.sleep(for: .milliseconds(20))
        } catch {
            break
        }
    }
    return (
        gtkWrapperBorderRelationHolds(
            a: outerBounds, b: innerBounds,
            insetX: insetX, insetY: insetY, deltaWidth: deltaWidth, deltaHeight: deltaHeight
        ),
        outerBounds,
        innerBounds
    )
}

private func gtkWrapperBorderRelationHolds(
    a: GTKWrapperBorderBounds?,
    b: GTKWrapperBorderBounds?,
    insetX: Float,
    insetY: Float,
    deltaWidth: Float,
    deltaHeight: Float
) -> Bool {
    guard let a, let b else { return false }
    return a.width >= b.width
        && a.height >= b.height
        && abs(a.width - b.width - deltaWidth) <= 1
        && abs(a.height - b.height - deltaHeight) <= 1
        && abs(b.x - insetX) <= 1
        && abs(b.y - insetY) <= 1
}

@MainActor
private func gtkWrapperAwaitButtonNativeTitle(
    _ button: GTKView,
    expected: String
) async -> Bool {
    for _ in 0..<250 {
        if gtkWrapperButtonNativeTitle(button) == expected {
            return true
        }
        do {
            try await Task.sleep(for: .milliseconds(20))
        } catch {
            return false
        }
    }
    return gtkWrapperButtonNativeTitle(button) == expected
}

@MainActor
private final class GTKWrapperWaylandApp: Ultra.App {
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

/// Witnesses that the material task reached its own termination call, so W14 cannot be satisfied by
/// an external window close.
private final class GTKWrapperQuitFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var executed = false

    func markQuitCalled() {
        lock.lock()
        executed = true
        lock.unlock()
    }

    var quitCalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return executed
    }
}

private let gtkWrapperLaneRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

private func gtkWrapperProductSource() throws -> String {
    try String(
        contentsOf: gtkWrapperLaneRoot.appendingPathComponent(
            "Sources/Kit/Views/Linux/LinuxWrapperView.swift"
        ),
        encoding: .utf8
    )
}

private func gtkWrapperCount(_ needle: String, in source: String) -> Int {
    source.components(separatedBy: needle).count - 1
}

private final class GTKWrapperEvaluationBox {
    var evaluations = 0
    var produced: UButton?
}

final class GTKWrapperViewTests: XCTestCase {
    // S01 — exact generic product object type and UView wrapper identity.
    func testS01ExactGenericObjectAndViewWrapperIdentity() {
        MainActor.assumeIsolated {
            gtk_init()
            let button = UButton("s01")
            let wrapper = UWrapperView(button)
            XCTAssertTrue(type(of: wrapper) == UWrapperView<UButton>.self)
            let asView: UView = wrapper
            XCTAssertTrue(asView === wrapper)
            XCTAssertTrue(wrapper.declarativeView === wrapper)
            XCTAssertTrue(type(of: wrapper.declarativeView) == UWrapperView<UButton>.self)

            let text = UText("s01-text")
            let textWrapper = UWrapperView(text)
            XCTAssertTrue(type(of: textWrapper) == UWrapperView<UText>.self)
        }
    }

    // S01b — the deprecated alias resolves to the canonical generic product type.
    @available(*, deprecated, message: "The legacy spelling is exercised only for the S01 alias row.")
    func testS01bDeprecatedAliasResolvesToUWrapperView() {
        MainActor.assumeIsolated {
            gtk_init()
            let button = UButton("s01b")
            let legacy = WrapperView(button)
            XCTAssertTrue(legacy.innerView === button)
            XCTAssertTrue(type(of: legacy) == UWrapperView<UButton>.self)
        }
    }

    // S02 — the caller-supplied inner view is retained as the exact same Swift object.
    func testS02InnerSwiftIdentityPreserved() {
        MainActor.assumeIsolated {
            gtk_init()
            let button = UButton("s02")
            let wrapper = UWrapperView(button)
            XCTAssertTrue(wrapper.innerView === button)
        }
    }

    // S03 — the inner native widget is the exact same native object, never a copy or proxy.
    func testS03InnerNativeIdentityPreserved() {
        MainActor.assumeIsolated {
            gtk_init()
            let button = UButton("s03")
            let identityBefore = gtkWrapperNativeIdentity(button)
            let wrapper = UWrapperView(button)
            XCTAssertEqual(gtkWrapperNativeIdentity(wrapper.innerView), identityBefore)
            XCTAssertEqual(gtkWrapperNativeIdentity(button), identityBefore)
        }
    }

    // S04 — the wrapper holds exactly one direct child and it is the exact inner view.
    func testS04ExactlyOneDirectChild() {
        MainActor.assumeIsolated {
            gtk_init()
            let button = UButton("s04")
            let wrapper = UWrapperView(button)
            XCTAssertEqual(wrapper.children.count, 1)
            XCTAssertTrue(wrapper.children[0] === button)
            XCTAssertEqual(
                gtk_widget_get_parent(gtkWrapperNativeWidget(button)),
                gtkWrapperNativeWidget(wrapper)
            )
        }
    }

    // S05 — construction owns exactly four distinct GTKConstraintHandle objects.
    func testS05ConstructionOwnsExactlyFourHandles() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s05"))
            guard let handles = gtkWrapperHandles(wrapper) else {
                XCTFail("All four wrapper handle references must be non-nil after construction")
                return
            }
            XCTAssertEqual(Set(handles.map { ObjectIdentifier($0) }).count, 4)
        }
    }

    // S06 — every product edge is active with true native REQUIRED strength and was never clamped.
    func testS06AllHandlesActiveTrueRequiredUnclamped() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s06"))
            guard let handles = gtkWrapperHandles(wrapper) else {
                XCTFail("All four wrapper handle references must be non-nil after construction")
                return
            }
            for handle in handles {
                XCTAssertTrue(handle.isActive)
                XCTAssertEqual(handle.nativeStrength, gtkWrapperRequiredRawStrength)
                XCTAssertFalse(handle.strengthWasClamped)
            }
        }
    }

    // S07 — target/source native attributes and initial native constants are exact.
    func testS07ExactAttributesAndInitialConstants() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s07"))
            let expected: [(GTKConstraintAttribute, GTKConstraintHandle?)] = [
                (.top, wrapper.topConstraint),
                (.leading, wrapper.leadingConstraint),
                (.trailing, wrapper.trailingConstraint),
                (.bottom, wrapper.bottomConstraint)
            ]
            for (attribute, handle) in expected {
                guard let handle else {
                    XCTFail("Expected a live handle for \(attribute)")
                    continue
                }
                XCTAssertEqual(handle.nativeTargetAttribute, attribute.rawValue)
                XCTAssertEqual(handle.nativeSourceAttribute, attribute.rawValue)
                XCTAssertEqual(handle.nativeConstant, 0)
            }
        }
    }

    // S08 — wrapper.constraintCount is exactly four after construction.
    func testS08ConstraintCountFourAfterConstruction() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s08"))
            XCTAssertEqual(wrapper.constraintCount, 4)
        }
    }

    // S09 — the four product edges are internal native constraints and emit no portable layout intent.
    func testS09ProductConstraintsEmitNoPortableIntent() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s09"))
            XCTAssertTrue(wrapper._layoutConstraintStore.intents.isEmpty)
            XCTAssertTrue(wrapper._layoutNativeHandles.isEmpty)
            _ = wrapper.padding(9)
            _ = wrapper.padding(x: 3, y: 5)
            XCTAssertTrue(wrapper._layoutConstraintStore.intents.isEmpty)
            XCTAssertTrue(wrapper._layoutNativeHandles.isEmpty)
        }
    }

    // S10 — padding() with all-nil optionals is equivalent to padding(10) with +,+,-,- signs.
    func testS10AllNilPaddingDefaultsToTen() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s10"))
            XCTAssertTrue(wrapper.padding() === wrapper)
            guard let constants = gtkWrapperConstants(wrapper) else {
                XCTFail("Expected four live handles")
                return
            }
            XCTAssertEqual(constants.top, 10)
            XCTAssertEqual(constants.leading, 10)
            XCTAssertEqual(constants.trailing, -10)
            XCTAssertEqual(constants.bottom, -10)
        }
    }

    // S11 — partial optional padding updates only the specified sides.
    func testS11PartialPaddingPreservesUnspecifiedSides() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s11"))
            _ = wrapper.padding(top: 10, left: 20, right: 30, bottom: 40)
            guard var constants = gtkWrapperConstants(wrapper) else {
                XCTFail("Expected four live handles")
                return
            }
            XCTAssertEqual(constants.top, 10)
            XCTAssertEqual(constants.leading, 20)
            XCTAssertEqual(constants.trailing, -30)
            XCTAssertEqual(constants.bottom, -40)

            _ = wrapper.padding(top: 7)
            constants = try! XCTUnwrap(gtkWrapperConstants(wrapper))
            XCTAssertEqual(constants.top, 7)
            XCTAssertEqual(constants.leading, 20)
            XCTAssertEqual(constants.trailing, -30)
            XCTAssertEqual(constants.bottom, -40)
        }
    }

    // S12 — padding(x:y:) applies the exact axis constants.
    func testS12PaddingXYExactConstants() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s12"))
            _ = wrapper.padding(x: 8, y: 4)
            guard let constants = gtkWrapperConstants(wrapper) else {
                XCTFail("Expected four live handles")
                return
            }
            XCTAssertEqual(constants.top, 4)
            XCTAssertEqual(constants.leading, 8)
            XCTAssertEqual(constants.trailing, -8)
            XCTAssertEqual(constants.bottom, -4)
        }
    }

    // S13 — padding(x:) changes only horizontal constants.
    func testS13PaddingXPreservesVertical() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s13"))
            _ = wrapper.padding(top: 10, left: 20, right: 30, bottom: 40)
            _ = wrapper.padding(x: 5)
            guard let constants = gtkWrapperConstants(wrapper) else {
                XCTFail("Expected four live handles")
                return
            }
            XCTAssertEqual(constants.top, 10)
            XCTAssertEqual(constants.leading, 5)
            XCTAssertEqual(constants.trailing, -5)
            XCTAssertEqual(constants.bottom, -40)
        }
    }

    // S14 — padding(y:) changes only vertical constants.
    func testS14PaddingYPreservesHorizontal() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s14"))
            _ = wrapper.padding(top: 10, left: 20, right: 30, bottom: 40)
            _ = wrapper.padding(y: 6)
            guard let constants = gtkWrapperConstants(wrapper) else {
                XCTFail("Expected four live handles")
                return
            }
            XCTAssertEqual(constants.top, 6)
            XCTAssertEqual(constants.leading, 20)
            XCTAssertEqual(constants.trailing, -30)
            XCTAssertEqual(constants.bottom, -6)
        }
    }

    // S15 — padding(value) updates all four constants with the sign convention.
    func testS15ScalarPaddingUpdatesAllSides() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s15"))
            XCTAssertTrue(wrapper.padding(12) === wrapper)
            guard let constants = gtkWrapperConstants(wrapper) else {
                XCTFail("Expected four live handles")
                return
            }
            XCTAssertEqual(constants.top, 12)
            XCTAssertEqual(constants.leading, 12)
            XCTAssertEqual(constants.trailing, -12)
            XCTAssertEqual(constants.bottom, -12)
        }
    }

    // S16 — the same four Swift handle object identities survive every padding update, remain active and REQUIRED.
    func testS16SameFourSwiftHandlesSurviveAllUpdates() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s16"))
            guard let handlesBefore = gtkWrapperHandles(wrapper) else {
                XCTFail("Expected four live handles")
                return
            }
            _ = wrapper.padding(10)
            _ = wrapper.padding(x: 3)
            _ = wrapper.padding(y: 4)
            _ = wrapper.padding(top: 1, right: 2)
            _ = wrapper.padding()
            guard let handlesAfter = gtkWrapperHandles(wrapper) else {
                XCTFail("Expected four live handles after updates")
                return
            }
            for index in 0..<4 {
                XCTAssertTrue(handlesBefore[index] === handlesAfter[index])
            }
            for handle in handlesAfter {
                XCTAssertTrue(handle.isActive)
                XCTAssertEqual(handle.nativeStrength, gtkWrapperRequiredRawStrength)
                XCTAssertFalse(handle.strengthWasClamped)
            }
        }
    }

    // S17 — wrapper.constraintCount remains exactly four across padding updates.
    func testS17ConstraintCountStableAcrossUpdates() {
        MainActor.assumeIsolated {
            gtk_init()
            let wrapper = UWrapperView(UButton("s17"))
            XCTAssertEqual(wrapper.constraintCount, 4)
            _ = wrapper.padding(10)
            XCTAssertEqual(wrapper.constraintCount, 4)
            _ = wrapper.padding(x: 3, y: 5)
            XCTAssertEqual(wrapper.constraintCount, 4)
            _ = wrapper.padding(left: 1, bottom: 2)
            XCTAssertEqual(wrapper.constraintCount, 4)
            XCTAssertTrue(wrapper._layoutConstraintStore.intents.isEmpty)
        }
    }

    // S18 — the closure initializer evaluates exactly once and forwards the exact returned object.
    func testS18ClosureInitializerEvaluatesExactlyOnce() {
        MainActor.assumeIsolated {
            gtk_init()
            let box = GTKWrapperEvaluationBox()
            let wrapper = UWrapperView {
                box.evaluations += 1
                let button = UButton("s18")
                box.produced = button
                return button
            }
            XCTAssertEqual(box.evaluations, 1)
            XCTAssertTrue(wrapper.innerView === box.produced)
            XCTAssertEqual(gtkWrapperNativeIdentity(wrapper.innerView), gtkWrapperNativeIdentity(box.produced!))
        }
    }

    // S19 — an arbitrary GTKView that does not conform to DeclarativeProtocol can be wrapped.
    func testS19ArbitraryNonDeclarativeGTKView() {
        MainActor.assumeIsolated {
            gtk_init()
            XCTAssertFalse(GTKView() is any DeclarativeProtocol)
            let plain = GTKView()
            let plainIdentity = gtkWrapperNativeIdentity(plain)
            let wrapper = UWrapperView(plain)
            XCTAssertTrue(wrapper.innerView === plain)
            XCTAssertEqual(gtkWrapperNativeIdentity(wrapper.innerView), plainIdentity)
            XCTAssertEqual(wrapper.constraintCount, 4)
            guard let handles = gtkWrapperHandles(wrapper) else {
                XCTFail("Expected four live handles")
                return
            }
            XCTAssertEqual(Set(handles.map { ObjectIdentifier($0) }).count, 4)
            for handle in handles {
                XCTAssertEqual(handle.nativeStrength, gtkWrapperRequiredRawStrength)
            }
        }
    }

    // S20 — source/public census proves the exact product API and forbids State/focus/raw-bridge architecture.
    func testS20SourcePublicCensus() throws {
        let source = try gtkWrapperProductSource()

        XCTAssertEqual(gtkWrapperCount("@available(*, deprecated, renamed: \"UWrapperView\")", in: source), 1)
        XCTAssertEqual(gtkWrapperCount("public typealias WrapperView = UWrapperView", in: source), 1)
        XCTAssertEqual(gtkWrapperCount("open class UWrapperView<V>: UView where V: BaseView", in: source), 1)
        XCTAssertEqual(gtkWrapperCount("public override var declarativeView: UWrapperView", in: source), 1)
        XCTAssertEqual(gtkWrapperCount("public let innerView: V", in: source), 1)
        XCTAssertEqual(gtkWrapperCount("public init(_ innerView: V)", in: source), 1)
        XCTAssertEqual(gtkWrapperCount("public convenience init(_ innerView: () -> V)", in: source), 1)
        XCTAssertEqual(gtkWrapperCount("public func padding", in: source), 5)

        XCTAssertEqual(gtkWrapperCount("nativeStrength: .required", in: source), 4)
        XCTAssertEqual(gtkWrapperCount("update(constant:", in: source), 1)
        XCTAssertEqual(gtkWrapperCount("install(", in: source), 4)

        // The four handle references are internal product storage, never public API.
        for name in ["topConstraint", "leadingConstraint", "trailingConstraint", "bottomConstraint"] {
            XCTAssertFalse(source.contains("public var \(name)"))
            XCTAssertFalse(source.contains("open var \(name)"))
            XCTAssertTrue(source.contains("var \(name): GTKConstraintHandle!"))
        }

        XCTAssertTrue(source.contains("body { innerView }"))
        XCTAssertTrue(source.contains("super.init()"))

        XCTAssertFalse(source.contains("strength: 1000"))
        XCTAssertFalse(source.contains("State<"))
        XCTAssertFalse(source.contains("State"))
        XCTAssertFalse(source.contains("becomeFirstResponder"))
        XCTAssertFalse(source.contains("resignFirstResponder"))
        XCTAssertFalse(source.contains("init?(coder"))
        XCTAssertFalse(source.contains("ultra_gtk_"))
        XCTAssertFalse(source.contains("widgetPointer"))
        XCTAssertFalse(source.contains("GtkWidget"))
        XCTAssertFalse(source.contains("UnsafeMutable"))
        XCTAssertFalse(source.contains("OpaquePointer"))
        XCTAssertFalse(source.contains(".remove("))
    }

    // Real logged-in Wayland material acceptance W01-W14.
    // Frozen gate: reserved for the single final W01-W14 real Wayland execution.
    func testFinalRealWaylandWrapperW01W14() throws {
        guard ProcessInfo.processInfo.environment["ULTRA_GTK_WRAPPER_WAYLAND_RUN"] == "1" else {
            throw XCTSkip("Reserved for the single final W01-W14 real Wayland execution")
        }

        let evidence = GTKWrapperWaylandEvidence()
        let quitFlag = GTKWrapperQuitFlag()

        MainActor.assumeIsolated {
            let environment = ProcessInfo.processInfo.environment
            let sessionType = environment["XDG_SESSION_TYPE"] ?? "<unset>"
            let gdkBackend = environment["GDK_BACKEND"]
            evidence.record("W01", "XDG_SESSION_TYPE_is_wayland", sessionType == "wayland", "value=\(sessionType)")
            evidence.record("W01", "GDK_BACKEND_is_not_overridden", gdkBackend == nil, "value=\(gdkBackend ?? "<unset>")")

            guard sessionType == "wayland", gdkBackend == nil else {
                return
            }

            gtk_init()
            let displayFacts = gtkWrapperNativeDisplayFacts()
            evidence.record(
                "W01",
                "default_display_class_is_GdkWaylandDisplay",
                displayFacts.className == "GdkWaylandDisplay",
                "class=\(displayFacts.className) name=\(displayFacts.name)"
            )
            evidence.record(
                "W01",
                "default_display_name_is_not_X11",
                !displayFacts.name.hasPrefix(":") && displayFacts.name.lowercased().contains("wayland"),
                "name=\(displayFacts.name)"
            )

            guard displayFacts.className == "GdkWaylandDisplay",
                  !displayFacts.name.hasPrefix(":"),
                  displayFacts.name.lowercased().contains("wayland")
            else {
                return
            }

            // Structured records only stay on descriptor 2 when no journal stream is configured.
            evidence.record(
                "W01",
                "JOURNAL_STREAM_is_unset",
                gtkWrapperExpectNoJournaldEnvironment("W01")
            )

            // Descriptor-2 critical sensitivity is proven in a handler-free window first: an installed
            // classic handler absorbs criticals before the default writer prints them.
            let handlerFreeProbe = GTKWrapperStderrRoute(label: "stderr-witness-critical-probe")
            handlerFreeProbe.start()
            gtkWrapperEmitClassicCriticalLiveness()
            let stderrCriticalSensitivity = gtkWrapperHasCriticalMarker(handlerFreeProbe.text(after: 0))
            handlerFreeProbe.stop()

            // Open both routes, prove each is live, then reset the classic sink and mark the stderr
            // offset so nothing the probes emitted can contaminate the candidate snapshot.
            let classic = GTKWrapperClassicRoute()
            let stderr = GTKWrapperStderrRoute(label: "ULTRA_GTK_WRAPPER_WAYLAND")
            stderr.start()
            classic.install()
            gtkWrapperEmitStructuredWarningLiveness()
            gtkWrapperEmitClassicCriticalLiveness()
            let livenessRouteText = stderr.text(after: 0)
            let livenessClassicWarnings = classic.sink.warningCount
            let livenessClassicCriticals = classic.sink.criticalCount
            let livenessStderrWarning = gtkWrapperHasWarningMarker(livenessRouteText)
            let livenessStderrCritical = gtkWrapperHasCriticalMarker(livenessRouteText)
            evidence.record(
                "W13",
                "diagnostic_routes_are_live_before_candidate",
                livenessStderrWarning && livenessClassicCriticals >= 1 && stderrCriticalSensitivity,
                "stderrWarning=\(livenessStderrWarning) classicCriticals=\(livenessClassicCriticals) classicWarnings=\(livenessClassicWarnings) stderrCritical=\(livenessStderrCritical) handlerFreeCriticalSensitivity=\(stderrCriticalSensitivity)"
            )
            classic.sink.reset()
            let stderrMark = stderr.mark()
            defer {
                classic.remove()
                stderr.surfaceSegments()
                stderr.stop()
            }

            let titleState = State(wrappedValue: "W10 initial")
            let inner = UButton(titleState)
            let wrapper = UWrapperView(inner)
            let innerIdentityBefore = gtkWrapperNativeIdentity(inner)
            let wrapperIdentityBefore = gtkWrapperNativeIdentity(wrapper)
            let handlesBefore = gtkWrapperHandles(wrapper)

            let naturalButton = UButton("Natural")
            let naturalWrapper = UWrapperView(naturalButton).padding(10)

            let root = UView()
            root.body {
                wrapper
                naturalWrapper
            }

            // Test-only parent-owned native REQUIRED fixture constraints. They are owned by the
            // root layout, never by the wrapper, so wrapper.constraintCount must stay exactly 4.
            var fixtureHandles: [GTKConstraintHandle] = []
            do {
                fixtureHandles.append(try GTKConstraint.install(
                    in: root,
                    target: wrapper,
                    targetAttribute: .width,
                    relation: .equal,
                    constant: 240,
                    nativeStrength: .required
                ))
                fixtureHandles.append(try GTKConstraint.install(
                    in: root,
                    target: wrapper,
                    targetAttribute: .height,
                    relation: .equal,
                    constant: 160,
                    nativeStrength: .required
                ))
                fixtureHandles.append(try GTKConstraint.install(
                    in: root,
                    target: wrapper,
                    targetAttribute: .top,
                    relation: .equal,
                    source: root,
                    sourceAttribute: .top,
                    nativeStrength: .required
                ))
                fixtureHandles.append(try GTKConstraint.install(
                    in: root,
                    target: wrapper,
                    targetAttribute: .leading,
                    relation: .equal,
                    source: root,
                    sourceAttribute: .leading,
                    nativeStrength: .required
                ))
                fixtureHandles.append(try GTKConstraint.install(
                    in: root,
                    target: naturalWrapper,
                    targetAttribute: .top,
                    relation: .equal,
                    source: root,
                    sourceAttribute: .top,
                    constant: 180,
                    nativeStrength: .required
                ))
                fixtureHandles.append(try GTKConstraint.install(
                    in: root,
                    target: naturalWrapper,
                    targetAttribute: .leading,
                    relation: .equal,
                    source: root,
                    sourceAttribute: .leading,
                    constant: 16,
                    nativeStrength: .required
                ))
            } catch {
                evidence.record("W04", "test_only_required_fixture_install", false, "error=\(error)")
                return
            }

            let window = Window { root }
                .title("Ultra GTK wrapper view Wayland qualification")
                .size(420, 320)
            let app = GTKWrapperWaylandApp(window: window)
            let appWindowCount = app.body.appBuilderContent._windows().count

            Task { @MainActor in
                // Deterministic, test-controlled termination: the material scenario cannot depend on an
                // external window close, and the quit runs on every exit path of this task.
                defer {
                    quitFlag.markQuitCalled()
                    app._quit()
                }

                // W02 — real hierarchy: root UView -> UWrapperView -> exact inner UButton.
                let rootParent = gtk_widget_get_parent(gtkWrapperNativeWidget(root))
                let wrapperParent = gtk_widget_get_parent(gtkWrapperNativeWidget(wrapper))
                let innerParent = gtk_widget_get_parent(gtkWrapperNativeWidget(inner))
                let hierarchyOK = appWindowCount == 1
                    && rootParent != nil
                    && wrapperParent == gtkWrapperNativeWidget(root)
                    && innerParent == gtkWrapperNativeWidget(wrapper)
                    && root.children.count == 2
                    && root.children.contains { $0 === wrapper }
                    && root.children.contains { $0 === naturalWrapper }
                    && wrapper.children.count == 1
                    && wrapper.children[0] === inner
                evidence.record(
                    "W02",
                    "real_hierarchy_root_wrapper_inner",
                    hierarchyOK,
                    "windows=\(appWindowCount) rootAttached=\(rootParent != nil)"
                )

                // W03 — exact four active REQUIRED wrapper handles under the live runtime.
                let handlesW03 = gtkWrapperHandles(wrapper)
                let w03HandlesOK = handlesBefore != nil
                    && handlesW03 != nil
                    && zip(handlesBefore!, handlesW03!).allSatisfy { $0 === $1 }
                    && handlesW03!.allSatisfy {
                        $0.isActive
                            && $0.nativeStrength == gtkWrapperRequiredRawStrength
                            && !$0.strengthWasClamped
                    }
                    && Set(handlesW03!.map { ObjectIdentifier($0) }).count == 4
                evidence.record(
                    "W03",
                    "four_active_required_wrapper_handles",
                    w03HandlesOK,
                    "constraintCount=\(wrapper.constraintCount)"
                )
                evidence.record(
                    "W03",
                    "wrapper_constraint_count_is_four",
                    wrapper.constraintCount == 4,
                    "constraintCount=\(wrapper.constraintCount)"
                )

                guard hierarchyOK, w03HandlesOK, wrapper.constraintCount == 4 else {
                    return
                }

                // W04 — explicit asymmetric geometry with a hard wrapper allocation proof.
                _ = wrapper.padding(top: 10, left: 20, right: 30, bottom: 40)

                // W05 — independent native-constant proof. It reads handle state only, so a geometry
                // miss anywhere else can never compound into this row.
                let constantsW05 = gtkWrapperConstants(wrapper)
                let handlesW05 = gtkWrapperHandles(wrapper)
                let w05OK = constantsW05?.top == 10
                    && constantsW05?.leading == 20
                    && constantsW05?.trailing == -30
                    && constantsW05?.bottom == -40
                    && handlesW05 != nil
                    && zip(handlesBefore!, handlesW05!).allSatisfy { $0 === $1 }
                    && Set(handlesW05!.map { ObjectIdentifier($0) }).count == 4
                    && handlesW05!.allSatisfy {
                        $0.isActive
                            && $0.nativeStrength == gtkWrapperRequiredRawStrength
                            && !$0.strengthWasClamped
                    }
                    && wrapper.constraintCount == 4
                evidence.record(
                    "W05",
                    "independent_constants_+10_+20_-30_-40_same_four_handles_ACTIVE_REQUIRED_count_4",
                    w05OK,
                    "constants=\(String(describing: constantsW05)) constraintCount=\(wrapper.constraintCount)"
                )

                // W04 — border-bounds oracle. The parent-owned REQUIRED hard allocation on the wrapper
                // must be proven before any inner geometry is accepted.
                let wrapperOuter = await gtkWrapperAwaitBorderBounds(
                    wrapper,
                    in: root,
                    width: 240,
                    height: 160
                )
                let wrapperContent = gtkWrapperAllocation(wrapper)
                evidence.record(
                    "W04",
                    "wrapper_border_bounds_in_root_240x160_via_parent_owned_REQUIRED_fixtures",
                    wrapperOuter.ok,
                    "border=\(gtkWrapperDescribe(wrapperOuter.observed)) contentBox=\(wrapperContent.width)x\(wrapperContent.height)"
                )
                var innerBorder: (ok: Bool, observed: GTKWrapperBorderBounds?) = (false, nil)
                if wrapperOuter.ok {
                    innerBorder = await gtkWrapperAwaitBorderBounds(
                        inner,
                        in: wrapper,
                        x: 20,
                        y: 10,
                        width: 190,
                        height: 110
                    )
                }
                let innerContent = gtkWrapperAllocation(inner)
                evidence.record(
                    "W04",
                    "inner_border_bounds_20_10_190_110_accepted_only_after_wrapper_proof",
                    innerBorder.ok,
                    "border=\(gtkWrapperDescribe(innerBorder.observed)) contentBox=\(innerContent.width)x\(innerContent.height)"
                )

                // W06 — padding(15) preserves identities, handles, count, REQUIRED, and geometry.
                _ = wrapper.padding(15)
                let innerBorderW06 = await gtkWrapperAwaitBorderBounds(
                    inner,
                    in: wrapper,
                    x: 15,
                    y: 15,
                    width: 210,
                    height: 130
                )
                let constantsW06 = gtkWrapperConstants(wrapper)
                let handlesW06 = gtkWrapperHandles(wrapper)
                let contentW06 = gtkWrapperAllocation(inner)
                let w06OK = innerBorderW06.ok
                    && gtkWrapperNativeIdentity(wrapper) == wrapperIdentityBefore
                    && gtkWrapperNativeIdentity(inner) == innerIdentityBefore
                    && wrapper.innerView === inner
                    && handlesW06 != nil
                    && zip(handlesBefore!, handlesW06!).allSatisfy { $0 === $1 }
                    && wrapper.constraintCount == 4
                    && handlesW06!.allSatisfy { $0.isActive && $0.nativeStrength == gtkWrapperRequiredRawStrength }
                    && constantsW06?.top == 15
                    && constantsW06?.leading == 15
                    && constantsW06?.trailing == -15
                    && constantsW06?.bottom == -15
                evidence.record(
                    "W06",
                    "padding_15_identity_handles_count_strength_inner_border_15_15_210_130",
                    w06OK,
                    "border=\(gtkWrapperDescribe(innerBorderW06.observed)) contentBox=\(contentW06.width)x\(contentW06.height) constraintCount=\(wrapper.constraintCount)"
                )

                // W07 — partial update from 15 to top 8 / right 25.
                _ = wrapper.padding(top: 8, right: 25)
                let innerBorderW07 = await gtkWrapperAwaitBorderBounds(
                    inner,
                    in: wrapper,
                    x: 15,
                    y: 8,
                    width: 200,
                    height: 137
                )
                let constantsW07 = gtkWrapperConstants(wrapper)
                let handlesW07 = gtkWrapperHandles(wrapper)
                let contentW07 = gtkWrapperAllocation(inner)
                let w07OK = innerBorderW07.ok
                    && constantsW07?.top == 8
                    && constantsW07?.leading == 15
                    && constantsW07?.trailing == -25
                    && constantsW07?.bottom == -15
                    && handlesW07 != nil
                    && zip(handlesBefore!, handlesW07!).allSatisfy { $0 === $1 }
                    && wrapper.constraintCount == 4
                evidence.record(
                    "W07",
                    "partial_update_constants_+8_+15_-25_-15_inner_border_15_8_200_137",
                    w07OK,
                    "border=\(gtkWrapperDescribe(innerBorderW07.observed)) contentBox=\(contentW07.width)x\(contentW07.height)"
                )

                // W08 — no duplicate wrapper constraints after updates.
                let distinctHandlesW08 = gtkWrapperHandles(wrapper).map { Set($0.map { ObjectIdentifier($0) }).count } ?? 0
                evidence.record(
                    "W08",
                    "no_duplicate_wrapper_constraints",
                    wrapper.constraintCount == 4 && distinctHandlesW08 == 4 && wrapper.children.count == 1,
                    "constraintCount=\(wrapper.constraintCount) distinctHandles=\(distinctHandlesW08) children=\(wrapper.children.count)"
                )

                // W09 — natural size: positional fixtures only, no width/height hard fixture on the
                // natural wrapper, and the border-area relation must hold exactly.
                let naturalPair = await gtkWrapperAwaitBorderPairRelation(
                    outer: naturalWrapper,
                    outerTarget: root,
                    inner: naturalButton,
                    insetX: 10,
                    insetY: 10,
                    deltaWidth: 20,
                    deltaHeight: 20
                )
                let naturalOuterContent = gtkWrapperAllocation(naturalWrapper)
                let naturalInnerContent = gtkWrapperAllocation(naturalButton)
                evidence.record(
                    "W09",
                    "natural_border_wrapper_minus_inner_is_20x20_with_10_inset",
                    naturalPair.ok && naturalWrapper.constraintCount == 4,
                    "wrapper=\(gtkWrapperDescribe(naturalPair.outer)) inner=\(gtkWrapperDescribe(naturalPair.inner)) contentBox=\(naturalOuterContent.width)x\(naturalOuterContent.height) minus \(naturalInnerContent.width)x\(naturalInnerContent.height)"
                )

                // W10 — State<String>-bound inner button: exact native pointer and label update after attach.
                let titleBefore = titleState.wrappedValue
                let nativeTitleBeforeAttachOK = gtkWrapperButtonNativeTitle(inner) == titleBefore
                titleState.wrappedValue = "W10 updated"
                let titleUpdated = await gtkWrapperAwaitButtonNativeTitle(inner, expected: "W10 updated")
                evidence.record(
                    "W10",
                    "state_bound_button_updates_label_on_same_native_pointer",
                    nativeTitleBeforeAttachOK && titleUpdated
                        && gtkWrapperNativeIdentity(inner) == innerIdentityBefore
                        && wrapper.innerView === inner,
                    "expected=W10 updated observed=\(gtkWrapperButtonNativeTitle(inner))"
                )

                // W11 — BodyBuilder construction preserved the exact wrapper and inner identities.
                evidence.record(
                    "W11",
                    "bodybuilder_preserves_wrapper_and_inner_identities",
                    gtkWrapperNativeIdentity(wrapper) == wrapperIdentityBefore
                        && gtkWrapperNativeIdentity(inner) == innerIdentityBefore
                        && wrapper.innerView === inner
                        && root.children.contains { $0 === wrapper }
                        && root.children.contains { $0 === naturalWrapper },
                    "identities stable through BodyBuilder hierarchy"
                )
            }

            let status = app.run()

            // W12 — candidate-only snapshot on BOTH routes. The classic sink was reset and the stderr
            // offset marked immediately before the candidate scenario, so anything recorded here is
            // attributable to the candidate. Message text is never filtered or allowlisted.
            let candidateRecords = classic.sink.records
            let candidateText = stderr.text(after: stderrMark)
            let candidateStderrWarningLines = candidateText.split(separator: "\n").filter { $0.contains("WARNING") }
            let candidateStderrCriticalLines = candidateText.split(separator: "\n").filter { $0.contains("CRITICAL") }
            evidence.record(
                "W12",
                "dual_route_candidate_diagnostics_zero",
                classic.sink.warningCount == 0
                    && classic.sink.criticalCount == 0
                    && !gtkWrapperHasWarningMarker(candidateText)
                    && !gtkWrapperHasCriticalMarker(candidateText),
                "classicWarnings=\(classic.sink.warningCount) classicCriticals=\(classic.sink.criticalCount) stderrWarningLines=\(candidateStderrWarningLines.count) stderrCriticalLines=\(candidateStderrCriticalLines.count) stderrMarkers=\(candidateStderrWarningLines + candidateStderrCriticalLines) classicMessages=\(candidateRecords.map(\.message))"
            )

            // W14 — the process must have terminated through the test's own quit path.
            evidence.record(
                "W14",
                "test_controlled_self_quit_executed",
                quitFlag.quitCalled,
                "quitCalled=\(quitFlag.quitCalled)"
            )
            evidence.record("W14", "clean_app_termination_status_zero", status == 0, "status=\(status)")
        }

        for line in evidence.lines {
            print("ULTRA_GTK_WRAPPER_WAYLAND \(line)")
        }

        let failures = evidence.failures
        XCTAssertTrue(failures.isEmpty, "W01-W14 failures:\n\(failures.joined(separator: "\n"))")

        // Fail closed on absence: every load-bearing row must have been recorded and must have passed.
        let requiredRows: [(row: String, fact: String)] = [
            ("W01", "XDG_SESSION_TYPE_is_wayland"),
            ("W01", "GDK_BACKEND_is_not_overridden"),
            ("W01", "default_display_class_is_GdkWaylandDisplay"),
            ("W01", "default_display_name_is_not_X11"),
            ("W01", "JOURNAL_STREAM_is_unset"),
            ("W02", "real_hierarchy_root_wrapper_inner"),
            ("W03", "four_active_required_wrapper_handles"),
            ("W03", "wrapper_constraint_count_is_four"),
            ("W04", "wrapper_border_bounds_in_root_240x160_via_parent_owned_REQUIRED_fixtures"),
            ("W04", "inner_border_bounds_20_10_190_110_accepted_only_after_wrapper_proof"),
            ("W05", "independent_constants_+10_+20_-30_-40_same_four_handles_ACTIVE_REQUIRED_count_4"),
            ("W06", "padding_15_identity_handles_count_strength_inner_border_15_15_210_130"),
            ("W07", "partial_update_constants_+8_+15_-25_-15_inner_border_15_8_200_137"),
            ("W08", "no_duplicate_wrapper_constraints"),
            ("W09", "natural_border_wrapper_minus_inner_is_20x20_with_10_inset"),
            ("W10", "state_bound_button_updates_label_on_same_native_pointer"),
            ("W11", "bodybuilder_preserves_wrapper_and_inner_identities"),
            ("W12", "dual_route_candidate_diagnostics_zero"),
            ("W13", "diagnostic_routes_are_live_before_candidate"),
            ("W14", "test_controlled_self_quit_executed"),
            ("W14", "clean_app_termination_status_zero"),
        ]
        for entry in requiredRows {
            XCTAssertTrue(
                evidence.passed(entry.row, entry.fact),
                "required row \(entry.row) \(entry.fact) is missing or did not PASS"
            )
        }
    }
}

#endif
