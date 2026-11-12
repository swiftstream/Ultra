#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

// MARK: - Local helpers

private func runSecureFieldGTKApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.securetextfield.product",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

private final class SecureFieldCounter: @unchecked Sendable {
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

@MainActor
private func secureFieldNativeIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

/// Direct `GtkEntry` visibility read, independent of the inherited Ultra wrapper property.
@MainActor
private func secureFieldDirectNativeVisibility(_ view: GTKView) -> Bool {
    view.withNativeWidget { native in
        let entry = UnsafeMutableRawPointer(native).assumingMemoryBound(to: GtkEntry.self)
        return gtk_entry_get_visibility(entry) != 0
    }
}

private let secureFieldUnicodeSample = "Жёлтый ÆØÅ — 日本語 🚀 café‍ß"
private let secureFieldUnicodeOtherSample = "Ελληνικά ☕ привет 🐧 naïve"

// MARK: - Diagnostics capture

/// A live `g_log_set_handler` sink for the warning/critical classes the plan gates on. The capture is
/// installed by *resetting first*, so diagnostics emitted before the candidate window opens — including
/// this file's own deliberate sink-liveness emissions — can never be attributed to the candidate.
private final class SecureFieldDiagnosticSink: @unchecked Sendable {
    static let shared = SecureFieldDiagnosticSink()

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

    func reset() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}

private let secureFieldDiagnosticDomains = ["Gtk", "Gdk", "GLib", "GLib-GObject", "GLib-GIO"]
private nonisolated(unsafe) var secureFieldDiagnosticHandlerIDs: [String: guint] = [:]

private let secureFieldDiagnosticMaskValue =
    G_LOG_LEVEL_ERROR.rawValue | G_LOG_LEVEL_CRITICAL.rawValue | G_LOG_LEVEL_WARNING.rawValue

private func secureFieldRecordedLevel(_ line: String) -> UInt64? {
    let prefix = "level="
    guard line.hasPrefix(prefix) else { return nil }
    let body = line.dropFirst(prefix.count)
    guard let colon = body.firstIndex(of: ":") else { return nil }
    return UInt64(body[..<colon])
}

@MainActor
private func secureFieldInstallDiagnostics() {
    SecureFieldDiagnosticSink.shared.reset()
    secureFieldDiagnosticHandlerIDs.removeAll()
    for domain in secureFieldDiagnosticDomains {
        let handlerID = g_log_set_handler(
            domain,
            GLogLevelFlags(rawValue: secureFieldDiagnosticMaskValue),
            { _, level, message, _ in
                let text = message.map { String(cString: $0) } ?? "<nil>"
                SecureFieldDiagnosticSink.shared.record("level=\(level.rawValue): \(text)")
            },
            nil
        )
        secureFieldDiagnosticHandlerIDs[domain] = guint(truncatingIfNeeded: handlerID)
    }
}

@MainActor
private func secureFieldDiagnosticSnapshot() -> [String] {
    SecureFieldDiagnosticSink.shared.snapshot
}

@MainActor
private func secureFieldRemoveDiagnostics() {
    for (domain, handlerID) in secureFieldDiagnosticHandlerIDs {
        g_log_remove_handler(domain, handlerID)
    }
    secureFieldDiagnosticHandlerIDs.removeAll()
    SecureFieldDiagnosticSink.shared.reset()
}

// MARK: - Real Wayland product host

@MainActor
private final class SecureFieldWaylandApp: Ultra.App {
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

private final class SecureFieldWaylandEvidence: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [String: Bool] = [:]
    private var counts: [String: Int] = [:]

    func record(_ key: String, _ value: Bool) {
        lock.lock()
        results[key] = value
        lock.unlock()
    }

    func recordCount(_ key: String, _ value: Int) {
        lock.lock()
        counts[key] = value
        lock.unlock()
    }

    func value(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return results[key] ?? false
    }

    func count(_ key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return counts[key] ?? -1
    }
}

final class GTKSecureTextFieldTests: XCTestCase {
    // T01 — default construction: P01 class identity, P02 UTextField/GTKEntry subtype, P03 secure,
    // empty inherited text, direct native visibility truth and one stable native pointer (P06/P11).
    func testT01DefaultConstructionIsSecureSingleNativeEntry() {
        MainActor.assumeIsolated {
            gtk_init()

            let field = USecureTextField()

            XCTAssertTrue(type(of: field) == USecureTextField.self, "P01 Linux class identity")

            let asTextField: UTextField = field
            let asEntry: GTKEntry = field
            XCTAssertTrue(asTextField === field, "P02 the UTextField view is the very same object")
            XCTAssertTrue(asEntry === field, "P02 the GTKEntry view is the very same object")
            XCTAssertTrue(type(of: asTextField) == USecureTextField.self, "P02 inheritance keeps one instance")

            XCTAssertEqual(field.text, "")
            XCTAssertEqual(asTextField.text, "")
            XCTAssertEqual(asEntry.text, "")

            XCTAssertFalse(field.isTextVisible, "P03 wrapper reports secure presentation")
            XCTAssertFalse(secureFieldDirectNativeVisibility(field), "P03 native GtkEntry is secure")

            let identity = secureFieldNativeIdentity(field)
            XCTAssertEqual(secureFieldNativeIdentity(asTextField), identity, "P06 one native object via UTextField")
            XCTAssertEqual(secureFieldNativeIdentity(asEntry), identity, "P06 one native object via GTKEntry")

            asEntry.isTextVisible = false
            XCTAssertFalse(field.isTextVisible, "P11 visibility is same-object state, not shadow state")
            XCTAssertEqual(field.text, "")
            XCTAssertEqual(secureFieldNativeIdentity(field), identity, "P06 identity stable through the checks")
        }
    }

    // T02 — String construction: P04 exact scalar text plus secure visibility, and the inherited scalar
    // fluent write keeps the same native entry and stays secure.
    func testT02StringConstructionPreservesExactTextAndStaysSecure() {
        MainActor.assumeIsolated {
            gtk_init()

            let field = USecureTextField(secureFieldUnicodeSample)

            XCTAssertEqual(field.text, secureFieldUnicodeSample, "P04 exact scalar text")
            XCTAssertFalse(field.isTextVisible)
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))

            let before = secureFieldNativeIdentity(field)

            XCTAssertTrue(field.text(secureFieldUnicodeOtherSample) === field, "P10 fluent identity is the same object")
            XCTAssertEqual(field.text, secureFieldUnicodeOtherSample)
            XCTAssertFalse(field.isTextVisible, "P04 inherited scalar write keeps the entry secure")
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))
            XCTAssertEqual(secureFieldNativeIdentity(field), before, "P06 no native replacement")

            let asEntry: GTKEntry = field
            asEntry.text = secureFieldUnicodeSample
            XCTAssertEqual(field.text, secureFieldUnicodeSample, "P06 direct native boundary is the same entry")
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))
            XCTAssertEqual(secureFieldNativeIdentity(field), before)
        }
    }

    // T03 — State<String> construction: current value materialized, runtime-attached propagation in both
    // directions, all on the same native entry and still secure (P05/P07/P08).
    func testT03StateConstructionPropagatesBothDirectionsAndStaysSecure() {
        let state = State(wrappedValue: secureFieldUnicodeSample)
        let nativeToStateNotifications = SecureFieldCounter()

        let status = runSecureFieldGTKApp { application in
            let field = USecureTextField(state)
            let identity = secureFieldNativeIdentity(field)

            XCTAssertEqual(field.text, secureFieldUnicodeSample, "P05 current State value materialized")
            XCTAssertFalse(field.isTextVisible)
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))

            field._attachGTKRuntime(application.runtime)
            XCTAssertEqual(field.text, secureFieldUnicodeSample, "P05 attach keeps the materialized value")
            XCTAssertFalse(field.isTextVisible)

            _ = state.listen { _, _ in nativeToStateNotifications.increment() }

            // P07 — State -> native through the inherited binding.
            state.wrappedValue = secureFieldUnicodeOtherSample
            XCTAssertEqual(field.text, secureFieldUnicodeOtherSample, "P07 State drives native text")
            XCTAssertFalse(field.isTextVisible, "P07 visibility stays false")
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))
            XCTAssertEqual(secureFieldNativeIdentity(field), identity, "P06 State-driven write replaces nothing")

            // P08 — a genuine unsuppressed native edit publishes the exact value back into State.
            field.text = ""
            XCTAssertEqual(state.wrappedValue, "")
            field.text = secureFieldUnicodeSample
            XCTAssertEqual(state.wrappedValue, secureFieldUnicodeSample, "P08 native edit publishes exact value")
            XCTAssertEqual(field.text, secureFieldUnicodeSample, "P08 native remains authoritative")
            XCTAssertFalse(field.isTextVisible, "P08 visibility stays false")
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))
            XCTAssertEqual(secureFieldNativeIdentity(field), identity)

            field._detachGTKRuntime()
            application.quit()
        }

        XCTAssertEqual(status, 0)
        XCTAssertGreaterThan(nativeToStateNotifications.value, 0)
    }

    // T04 — detach/reattach: inherited desired-text semantics, one current publication path, same native
    // entry, and secure presentation that survives the lifecycle cycle (P09).
    func testT04DetachReattachPreservesInheritedDesiredTextAndSecurity() {
        let state = State(wrappedValue: "first")
        let notifications = SecureFieldCounter()

        let status = runSecureFieldGTKApp { application in
            let field = USecureTextField(state)
            let identity = secureFieldNativeIdentity(field)
            field._attachGTKRuntime(application.runtime)
            field._detachGTKRuntime()

            XCTAssertFalse(field.isTextVisible, "P09 visibility survives detach")
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))

            state.wrappedValue = secureFieldUnicodeSample
            XCTAssertEqual(field.text, "first", "P09 detached State mutation updates desired intent only")

            field._attachGTKRuntime(application.runtime)
            XCTAssertEqual(field.text, secureFieldUnicodeSample, "P09 reattach applies newest desired value")
            XCTAssertEqual(secureFieldNativeIdentity(field), identity, "P06 lifecycle replaces no native object")
            XCTAssertFalse(field.isTextVisible, "P09 visibility survives reattach")

            _ = state.listen { _, _ in notifications.increment() }

            field.text = ""
            let notificationsBeforeFinalEdit = notifications.value
            field.text = secureFieldUnicodeOtherSample

            XCTAssertEqual(
                notifications.value - notificationsBeforeFinalEdit,
                1,
                "P09 one publication path after reattach, no duplicate"
            )
            XCTAssertEqual(state.wrappedValue, secureFieldUnicodeOtherSample)
            XCTAssertFalse(field.isTextVisible)
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))

            field._detachGTKRuntime()
            application.quit()
        }

        XCTAssertEqual(status, 0)
    }

    // T05 — dedicated native-identity witness: one and the same GtkEntry across representative inherited
    // operations, which also falsifies P11 (no second native/shadow object).
    func testT05NativeIdentityWitnessAcrossRepresentativeInheritedOperations() {
        let state = State(wrappedValue: "seed")

        let status = runSecureFieldGTKApp { application in
            let field = USecureTextField(state)
            let witness = secureFieldNativeIdentity(field)
            var observed: [String: OpaquePointer] = [:]

            observed["constructed"] = secureFieldNativeIdentity(field)
            _ = field.text("scalar")
            observed["scalarFluent"] = secureFieldNativeIdentity(field)
            _ = field.text(state)
            observed["stateBindingFluent"] = secureFieldNativeIdentity(field)
            state.wrappedValue = "state-driven"
            observed["stateDrivenWrite"] = secureFieldNativeIdentity(field)
            field._attachGTKRuntime(application.runtime)
            observed["attached"] = secureFieldNativeIdentity(field)
            field.text = "native-edit"
            observed["nativeEdit"] = secureFieldNativeIdentity(field)
            field._detachGTKRuntime()
            observed["detached"] = secureFieldNativeIdentity(field)
            field._attachGTKRuntime(application.runtime)
            observed["reattached"] = secureFieldNativeIdentity(field)
            field.isTextVisible = false
            observed["visibilityWrite"] = secureFieldNativeIdentity(field)
            let host = UVStack {
                field
            }
            XCTAssertTrue(host.children.first === field, "P10 the same object enters the BodyBuilder hierarchy")
            observed["hierarchyInsertion"] = secureFieldNativeIdentity(field)

            for (name, identity) in observed.sorted(by: { $0.key < $1.key }) {
                XCTAssertEqual(identity, witness, "P06/P11 native identity changed at \(name)")
            }
            XCTAssertFalse(field.isTextVisible)
            XCTAssertFalse(secureFieldDirectNativeVisibility(field))

            field._detachGTKRuntime()
            application.quit()
        }

        XCTAssertEqual(status, 0)
    }

    // T06 — diagnostics: construction plus representative inherited operations produce zero
    // candidate-attributable Gtk/GLib warnings or criticals (P15).
    func testT06CandidateOperationsGenerateNoAttributableDiagnostics() {
        let state = State(wrappedValue: secureFieldUnicodeSample)

        MainActor.assumeIsolated {
            gtk_init()
            secureFieldInstallDiagnostics()
            XCTAssertTrue(secureFieldDiagnosticSnapshot().isEmpty, "capture window opened from an empty sink")
        }

        let status = runSecureFieldGTKApp { application in
            let defaultField = USecureTextField()
            let stringField = USecureTextField(secureFieldUnicodeSample)
            let boundField = USecureTextField(state)

            _ = defaultField.text("diagnostics")
            _ = stringField.text(secureFieldUnicodeOtherSample)
            _ = boundField.text(state)

            boundField._attachGTKRuntime(application.runtime)
            state.wrappedValue = secureFieldUnicodeSample
            boundField.text = ""
            boundField.text = secureFieldUnicodeOtherSample
            boundField._detachGTKRuntime()

            XCTAssertFalse(defaultField.isTextVisible)
            XCTAssertFalse(stringField.isTextVisible)
            XCTAssertFalse(boundField.isTextVisible)
            XCTAssertFalse(secureFieldDirectNativeVisibility(defaultField))
            XCTAssertFalse(secureFieldDirectNativeVisibility(stringField))
            XCTAssertFalse(secureFieldDirectNativeVisibility(boundField))

            application.quit()
        }

        XCTAssertEqual(status, 0)

        MainActor.assumeIsolated {
            let captured = secureFieldDiagnosticSnapshot()
            for line in captured {
                print("GTKSecureTextFieldTests candidate-attributable diagnostic=\(line)")
            }
            XCTAssertTrue(captured.isEmpty, "P15 candidate diagnostics: \(captured)")
            secureFieldRemoveDiagnostics()

            // Sink liveness: the mask above is falsified only after the candidate window closes, so a
            // deliberate WARNING and CRITICAL are proven to reach the sink without ever counting against
            // the candidate.
            secureFieldInstallDiagnostics()
            XCTAssertTrue(secureFieldDiagnosticSnapshot().isEmpty, "liveness window opened from an empty sink")
            g_warn_message(
                "GLib",
                "GTKSecureTextFieldTests.swift",
                0,
                "testT06CandidateOperationsGenerateNoAttributableDiagnostics",
                "ultra-gtk-secure-text-field-sink-liveness-warning"
            )
            XCTAssertEqual(gtk_widget_get_visible(nil), 0, "the NULL widget must be rejected, not dereferenced")

            let liveness = secureFieldDiagnosticSnapshot()
            let livenessWarning = liveness.filter { $0.contains("ultra-gtk-secure-text-field-sink-liveness-warning") }
            let livenessCritical = liveness.filter { $0.contains("GTK_IS_WIDGET") }
            XCTAssertEqual(livenessWarning.count, 1, "sink must capture the deliberate warning: \(liveness)")
            XCTAssertEqual(livenessCritical.count, 1, "sink must capture the deliberate critical: \(liveness)")
            let warningBit = UInt64(G_LOG_LEVEL_WARNING.rawValue)
            let criticalBit = UInt64(G_LOG_LEVEL_CRITICAL.rawValue)
            XCTAssertTrue(
                secureFieldRecordedLevel(livenessWarning.first ?? "").map { $0 & warningBit } == warningBit,
                "deliberate warning must carry the WARNING level bit: \(livenessWarning)"
            )
            XCTAssertTrue(
                secureFieldRecordedLevel(livenessCritical.first ?? "").map { $0 & criticalBit } == criticalBit,
                "deliberate critical must carry the CRITICAL level bit: \(livenessCritical)"
            )
            secureFieldRemoveDiagnostics()
        }
    }

    // T07 — real logged-in Wayland product proof: a published Ultra App/Window/BodyBuilder hierarchy with
    // the secure field inserted as the real child, one native entry through presentation, both propagation
    // directions, secure presentation throughout, inherited lifecycle, and teardown truth.
    func testT07RealWaylandSecureTextFieldProductScenario() throws {
        guard ProcessInfo.processInfo.environment["XDG_SESSION_TYPE"] == "wayland" else {
            throw XCTSkip("Requires the real logged-in Ubuntu Wayland session")
        }

        let evidence = SecureFieldWaylandEvidence()
        let notifications = SecureFieldCounter()
        let state = State(wrappedValue: secureFieldUnicodeSample)

        MainActor.assumeIsolated {
            gtk_init()
            secureFieldInstallDiagnostics()
            XCTAssertTrue(secureFieldDiagnosticSnapshot().isEmpty, "capture window opened from an empty sink")

            let field = USecureTextField(state)
            let identityBeforePresentation = secureFieldNativeIdentity(field)

            evidence.record("classIdentity", type(of: field) == USecureTextField.self)
            let asTextField: UTextField = field
            let asEntry: GTKEntry = field
            evidence.record("isUTextField", asTextField === field)
            evidence.record("isGTKEntry", asEntry === field)
            evidence.record("initialTextMaterialized", field.text == secureFieldUnicodeSample)
            evidence.record("initiallySecure", !field.isTextVisible)
            evidence.record("initiallySecureNatively", !secureFieldDirectNativeVisibility(field))

            let stack = UVStack {
                UText("Wayland secure text field proof")
                field
            }
            let window = Window { stack }
                .title("Ultra GTK USecureTextField Wayland Proof")
                .size(480, 180)
            let app = SecureFieldWaylandApp(window: window)
            evidence.record("singleEffectiveAppWindow", app.body.appBuilderContent._windows().count == 1)
            evidence.record("bodyBuilderIdentityInherited", stack.children.count == 2 && stack.children[1] === field)

            Task { @MainActor in
                await Task.yield()
                await Task.yield()

                // The real hierarchy attach is witnessed behaviorally: native -> State publication only
                // exists while the inherited runtime binding is attached.
                field.text = ""
                field.text = "attach-witness"
                evidence.record("runtimeAttachedByHierarchy", state.wrappedValue == "attach-witness")

                // P06 — the same authoritative GtkEntry survived real presentation.
                evidence.record(
                    "identityStableThroughPresentation",
                    secureFieldNativeIdentity(field) == identityBeforePresentation
                )
                evidence.record("secureThroughPresentation", !field.isTextVisible)
                evidence.record("secureThroughPresentationNatively", !secureFieldDirectNativeVisibility(field))

                _ = state.listen { _, _ in notifications.increment() }

                // P07 — State -> native through the real reactive path, still secure.
                state.wrappedValue = secureFieldUnicodeOtherSample
                evidence.record("stateDrivesNative", field.text == secureFieldUnicodeOtherSample)
                evidence.record("secureAfterStateDrive", !field.isTextVisible)

                // P08 — deterministic unsuppressed native edit publishes the exact value back.
                field.text = ""
                field.text = secureFieldUnicodeSample
                evidence.record("nativeEditPublishedExactValue", state.wrappedValue == secureFieldUnicodeSample)
                evidence.record("nativeIsAuthoritative", field.text == secureFieldUnicodeSample)
                evidence.record("secureAfterNativeEdit", !secureFieldDirectNativeVisibility(field))

                // P09/P10 — the real hierarchy lifecycle detaches and reattaches the same object.
                stack.remove(field)
                evidence.record("fieldRemovedFromHierarchy", !stack.children.contains { $0 === field })
                evidence.record("secureAfterHierarchyDetach", !field.isTextVisible)

                let nativeWhileDetached = field.text
                state.wrappedValue = "detached-desired"
                evidence.record(
                    "detachedStateMutationLeavesNativeAlone",
                    field.text == nativeWhileDetached && nativeWhileDetached == secureFieldUnicodeSample
                )

                stack.append(field)
                evidence.record("reattachMaterializesLatestDesired", field.text == "detached-desired")
                evidence.record(
                    "identityStableThroughDetachReattach",
                    secureFieldNativeIdentity(field) == identityBeforePresentation
                )
                evidence.record("secureThroughDetachReattach", !secureFieldDirectNativeVisibility(field))

                // One publication path remains after the lifecycle cycle.
                field.text = ""
                let notificationsBeforeFinalEdit = notifications.value
                field.text = "final-native-edit"
                evidence.recordCount("finalEditNotifications", notifications.value - notificationsBeforeFinalEdit)
                evidence.record("finalEditPublished", state.wrappedValue == "final-native-edit")

                // Teardown truth: only the detach itself may stop publication.
                window._teardownGTKHierarchy()
                state.wrappedValue = "post-teardown-mutation"
                evidence.record(
                    "teardownDetachesRuntimeHierarchy",
                    field.text == "final-native-edit" && state.wrappedValue == "post-teardown-mutation"
                )
                evidence.record(
                    "identityStableThroughTeardown",
                    secureFieldNativeIdentity(field) == identityBeforePresentation
                )
                evidence.record("secureThroughTeardown", !secureFieldDirectNativeVisibility(field))

                app._quit()
            }

            let status = app.run()
            XCTAssertEqual(status, 0)
        }

        XCTAssertTrue(evidence.value("classIdentity"), "P01 class identity")
        XCTAssertTrue(evidence.value("isUTextField"), "P02 UTextField subtype")
        XCTAssertTrue(evidence.value("isGTKEntry"), "P02 GTKEntry subtype")
        XCTAssertTrue(evidence.value("initialTextMaterialized"), "P05 State constructor value")
        XCTAssertTrue(evidence.value("initiallySecure"), "P03/P05 wrapper secure")
        XCTAssertTrue(evidence.value("initiallySecureNatively"), "P03/P05 native secure")
        XCTAssertTrue(evidence.value("singleEffectiveAppWindow"), "P10 one effective app window")
        XCTAssertTrue(evidence.value("bodyBuilderIdentityInherited"), "P10 same object in the hierarchy")
        XCTAssertTrue(evidence.value("runtimeAttachedByHierarchy"), "P08 hierarchy attached the runtime binding")
        XCTAssertTrue(evidence.value("identityStableThroughPresentation"), "P06 native identity")
        XCTAssertTrue(evidence.value("secureThroughPresentation"), "P06 wrapper secure")
        XCTAssertTrue(evidence.value("secureThroughPresentationNatively"), "P06 native secure")
        XCTAssertTrue(evidence.value("stateDrivesNative"), "P07 State -> native")
        XCTAssertTrue(evidence.value("secureAfterStateDrive"), "P07 stays secure")
        XCTAssertTrue(evidence.value("nativeEditPublishedExactValue"), "P08 native -> State")
        XCTAssertTrue(evidence.value("nativeIsAuthoritative"), "P08 native truth")
        XCTAssertTrue(evidence.value("secureAfterNativeEdit"), "P08 stays secure")
        XCTAssertTrue(evidence.value("fieldRemovedFromHierarchy"), "P09 hierarchy removal")
        XCTAssertTrue(evidence.value("secureAfterHierarchyDetach"), "P09 secure after removal")
        XCTAssertTrue(evidence.value("detachedStateMutationLeavesNativeAlone"), "P09 detached desired intent")
        XCTAssertTrue(evidence.value("reattachMaterializesLatestDesired"), "P09 reattach materializes")
        XCTAssertTrue(evidence.value("identityStableThroughDetachReattach"), "P09 same native entry")
        XCTAssertTrue(evidence.value("secureThroughDetachReattach"), "P09 secure after reattach")
        XCTAssertTrue(evidence.value("finalEditPublished"), "P09 publication after reattach")
        XCTAssertEqual(evidence.count("finalEditNotifications"), 1, "P09 no duplicate publication path")
        XCTAssertTrue(evidence.value("teardownDetachesRuntimeHierarchy"), "P09 teardown truth")
        XCTAssertTrue(evidence.value("identityStableThroughTeardown"), "P06 identity at teardown")
        XCTAssertTrue(evidence.value("secureThroughTeardown"), "P03 secure at teardown")

        MainActor.assumeIsolated {
            let captured = secureFieldDiagnosticSnapshot()
            for line in captured {
                print("GTKSecureTextFieldTests T07 diagnostic=\(line)")
            }
            XCTAssertTrue(captured.isEmpty, "P15 real-Wayland candidate diagnostics: \(captured)")
            secureFieldRemoveDiagnostics()

            secureFieldInstallDiagnostics()
            XCTAssertTrue(secureFieldDiagnosticSnapshot().isEmpty, "liveness window opened from an empty sink")
            g_warn_message(
                "GLib",
                "GTKSecureTextFieldTests.swift",
                0,
                "testT07RealWaylandSecureTextFieldProductScenario",
                "ultra-gtk-secure-text-field-wayland-sink-liveness-warning"
            )
            XCTAssertEqual(gtk_widget_get_visible(nil), 0, "the NULL widget must be rejected, not dereferenced")
            let liveness = secureFieldDiagnosticSnapshot()
            XCTAssertEqual(
                liveness.filter { $0.contains("ultra-gtk-secure-text-field-wayland-sink-liveness-warning") }.count,
                1,
                "Wayland sink liveness: \(liveness)"
            )
            XCTAssertEqual(liveness.filter { $0.contains("GTK_IS_WIDGET") }.count, 1, "Wayland critical liveness")
            secureFieldRemoveDiagnostics()
        }
    }
}

#endif
