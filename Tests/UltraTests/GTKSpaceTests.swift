#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

@MainActor
private func gtkSpaceNativeIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

@MainActor
private func gtkSpaceNativeWidget(_ view: GTKView) -> UnsafeMutablePointer<GtkWidget> {
    UnsafeMutablePointer<GtkWidget>(gtkSpaceNativeIdentity(view))
}

@MainActor
private func gtkSpaceAllocation(_ view: GTKView) -> (width: Int32, height: Int32) {
    let widget = gtkSpaceNativeWidget(view)
    return (gtk_widget_get_width(widget), gtk_widget_get_height(widget))
}

@MainActor
private func gtkSpaceDimensionIntents(_ view: UView) -> [_LayoutConstraintIntent] {
    view._layoutConstraintStore.intents.filter {
        $0.sourceAttribute == .width || $0.sourceAttribute == .height
    }
}

@MainActor
private func gtkSpaceDimensionHandleCount(
    _ view: UView,
    attribute: _LayoutAttribute
) -> Int {
    let nativeAttribute: GTKConstraintAttribute
    switch attribute {
    case .width:
        nativeAttribute = .width
    case .height:
        nativeAttribute = .height
    default:
        return 0
    }
    return view._layoutNativeHandles.values.filter {
        $0.nativeTargetAttribute == nativeAttribute.rawValue
    }.count
}

@MainActor
private func gtkSpaceProductAxisIsExact(
    _ view: UView,
    attribute: _LayoutAttribute,
    constant: CGFloat,
    strength: Float = 750
) -> Bool {
    let intents = gtkSpaceDimensionIntents(view)
    guard intents.count == 1,
          let intent = intents.first,
          intent.kind == .solo,
          intent.sourceAttribute == attribute,
          intent.relation == .equal,
          intent.destination == .noTarget,
          intent.destinationAttribute == .notAnAttribute,
          intent.multiplier == 1,
          intent.constant.wrappedValue == constant,
          intent.strength.rawValue == strength,
          let handle = view._layoutNativeHandles[intent.replacementKey]
    else {
        return false
    }

    let nativeAttribute: GTKConstraintAttribute
    switch attribute {
    case .width:
        nativeAttribute = .width
    case .height:
        nativeAttribute = .height
    default:
        return false
    }

    let expectedNativeStrength = strength == 1000 ? 1001001000 : Int(strength)
    return handle.isActive
        && handle.nativeTargetAttribute == nativeAttribute.rawValue
        && handle.nativeSourceAttribute == GTKConstraintAttribute.none.rawValue
        && handle.nativeConstant == Double(constant)
        && handle.nativeStrength == expectedNativeStrength
}

@MainActor
private func gtkSpaceHasNoUnrelatedDimension(
    _ view: UView,
    expected: _LayoutAttribute
) -> Bool {
    let unrelated: _LayoutAttribute = expected == .width ? .height : .width
    let unrelatedNative: GTKConstraintAttribute = expected == .width ? .height : .width
    return gtkSpaceDimensionIntents(view).allSatisfy {
        $0.sourceAttribute == expected
    } && gtkSpaceDimensionHandleCount(view, attribute: unrelated) == 0
        && !view._layoutNativeHandles.values.contains {
            $0.nativeTargetAttribute == unrelatedNative.rawValue
        }
}

@MainActor
private func gtkSpaceNoDimensionIntentOrHandle(_ view: UView) -> Bool {
    gtkSpaceDimensionIntents(view).isEmpty
        && gtkSpaceDimensionHandleCount(view, attribute: .width) == 0
        && gtkSpaceDimensionHandleCount(view, attribute: .height) == 0
}

@MainActor
private func gtkSpaceDimensionIDs(_ view: UView) -> Set<UUID> {
    Set(gtkSpaceDimensionIntents(view).map(\.id))
}

@MainActor
private func gtkSpaceAwaitAllocation(
    _ view: UView,
    attribute: _LayoutAttribute,
    requested: Int32
) async -> Bool {
    for _ in 0..<250 {
        let allocation = gtkSpaceAllocation(view)
        let observed = attribute == .width ? allocation.width : allocation.height
        if abs(Int(observed) - Int(requested)) <= 1 {
            return true
        }
        do {
            try await Task.sleep(for: .milliseconds(20))
        } catch {
            return false
        }
    }
    let allocation = gtkSpaceAllocation(view)
    let observed = attribute == .width ? allocation.width : allocation.height
    return abs(Int(observed) - Int(requested)) <= 1
}

private final class GTKSpaceWaylandEvidence: @unchecked Sendable {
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
}

private final class GTKSpaceWaylandDiagnosticSink: @unchecked Sendable {
    static let shared = GTKSpaceWaylandDiagnosticSink()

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

private let gtkSpaceWaylandDiagnosticDomains = [
    "Gtk",
    "Gdk",
    "GLib",
    "GLib-GObject",
    "GLib-GIO"
]

private let gtkSpaceWaylandDiagnosticMask =
    G_LOG_LEVEL_ERROR.rawValue | G_LOG_LEVEL_CRITICAL.rawValue | G_LOG_LEVEL_WARNING.rawValue

@MainActor
private final class GTKSpaceWaylandDiagnosticCapture {
    private var handlerIDs: [String: guint] = [:]

    func install() {
        GTKSpaceWaylandDiagnosticSink.shared.reset()
        for domain in gtkSpaceWaylandDiagnosticDomains {
            let handlerID = g_log_set_handler(
                domain,
                GLogLevelFlags(rawValue: gtkSpaceWaylandDiagnosticMask),
                { _, level, message, _ in
                    let text = message.map { String(cString: $0) } ?? "<nil>"
                    GTKSpaceWaylandDiagnosticSink.shared.record(
                        "level=\(level.rawValue): \(text)"
                    )
                },
                nil
            )
            handlerIDs[domain] = guint(truncatingIfNeeded: handlerID)
        }
    }

    func snapshot() -> [String] {
        GTKSpaceWaylandDiagnosticSink.shared.snapshot
    }

    func reset() {
        GTKSpaceWaylandDiagnosticSink.shared.reset()
    }

    func remove() {
        for (domain, handlerID) in handlerIDs {
            g_log_remove_handler(domain, handlerID)
        }
        handlerIDs.removeAll()
        GTKSpaceWaylandDiagnosticSink.shared.reset()
    }
}

private func gtkSpaceRecordedLevel(_ line: String) -> UInt64? {
    let prefix = "level="
    guard line.hasPrefix(prefix) else { return nil }
    let body = line.dropFirst(prefix.count)
    guard let colon = body.firstIndex(of: ":") else { return nil }
    return UInt64(body[..<colon])
}

@MainActor
private func gtkSpaceNativeDisplayFacts() -> (name: String, className: String) {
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
private final class GTKSpaceWaylandApp: Ultra.App {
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
private func gtkSpaceInitializeGTK() {
    gtk_init()
}

@MainActor
private func gtkSpaceAssertSoloProductIntent(
    _ intent: _LayoutConstraintIntent,
    attribute: _LayoutAttribute,
    constant: CGFloat,
    strength: Float = 1000,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertEqual(intent.kind, .solo, file: file, line: line)
    XCTAssertEqual(intent.sourceAttribute, attribute, file: file, line: line)
    XCTAssertEqual(intent.relation, .equal, file: file, line: line)
    XCTAssertEqual(intent.destination, .noTarget, file: file, line: line)
    XCTAssertEqual(intent.destinationAttribute, .notAnAttribute, file: file, line: line)
    XCTAssertEqual(intent.multiplier, 1, file: file, line: line)
    XCTAssertEqual(intent.constant.wrappedValue, constant, file: file, line: line)
    XCTAssertEqual(intent.strength.rawValue, strength, file: file, line: line)
}

final class GTKSpaceTests: XCTestCase {
    func testS01USpaceReturnsExactUViewType() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view = USpace()
            XCTAssertTrue(type(of: view) == UView.self)
        }
    }

    func testS02USpaceHasNoProductLayoutIntent() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view = USpace()
            XCTAssertEqual(view._layoutConstraintStore.intents.count, 0)
            XCTAssertTrue(view._layoutNativeHandles.isEmpty)
        }
    }

    func testS03USpacePreservesOneNativeIdentity() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view = USpace()
            let firstIdentity = gtkSpaceNativeIdentity(view)
            let secondIdentity = gtkSpaceNativeIdentity(view)
            XCTAssertEqual(firstIdentity, secondIdentity)
            XCTAssertTrue(view._layoutNativeHandles.isEmpty)
        }
    }

    func testS04UHSpaceScalarReturnsUView() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view: UView = UHSpace(CGFloat(96))
            XCTAssertTrue(type(of: view) == UView.self)
        }
    }

    func testS05UHSpaceScalarEmitsExactSoloWidthIntent() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view = UHSpace(CGFloat(96))
            let intents = view._layoutConstraintStore.intents
            XCTAssertEqual(intents.count, 1)
            guard let intent = intents.first else {
                return XCTFail("Expected one horizontal product intent")
            }
            gtkSpaceAssertSoloProductIntent(intent, attribute: .width, constant: 96)
            XCTAssertFalse(intents.contains { $0.sourceAttribute == .height })
        }
    }

    func testS06UHSpaceScalarMaterializesOnlyItsWidthHandle() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view = UHSpace(CGFloat(96))
            guard let intent = view._layoutConstraintStore.intents.first,
                  let handle = view._layoutNativeHandles[intent.replacementKey]
            else {
                return XCTFail("Expected an active native width handle")
            }
            XCTAssertEqual(view._layoutNativeHandles.count, 1)
            XCTAssertEqual(gtkSpaceDimensionHandleCount(view, attribute: .width), 1)
            XCTAssertTrue(handle.isActive)
            XCTAssertEqual(handle.nativeTargetAttribute, GTKConstraintAttribute.width.rawValue)
            XCTAssertEqual(handle.nativeSourceAttribute, GTKConstraintAttribute.none.rawValue)
            XCTAssertEqual(handle.nativeConstant, 96)
            XCTAssertFalse(view._layoutConstraintStore.intents.contains {
                $0.sourceAttribute == .height
            })
        }
    }

    func testS07UVSpaceScalarReturnsUView() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view: UView = UVSpace(CGFloat(72))
            XCTAssertTrue(type(of: view) == UView.self)
        }
    }

    func testS08UVSpaceScalarEmitsExactSoloHeightIntent() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view = UVSpace(CGFloat(72))
            let intents = view._layoutConstraintStore.intents
            XCTAssertEqual(intents.count, 1)
            guard let intent = intents.first else {
                return XCTFail("Expected one vertical product intent")
            }
            gtkSpaceAssertSoloProductIntent(intent, attribute: .height, constant: 72)
            XCTAssertFalse(intents.contains { $0.sourceAttribute == .width })
        }
    }

    func testS09UVSpaceScalarMaterializesOnlyItsHeightHandle() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view = UVSpace(CGFloat(72))
            guard let intent = view._layoutConstraintStore.intents.first,
                  let handle = view._layoutNativeHandles[intent.replacementKey]
            else {
                return XCTFail("Expected an active native height handle")
            }
            XCTAssertEqual(view._layoutNativeHandles.count, 1)
            XCTAssertEqual(gtkSpaceDimensionHandleCount(view, attribute: .height), 1)
            XCTAssertTrue(handle.isActive)
            XCTAssertEqual(handle.nativeTargetAttribute, GTKConstraintAttribute.height.rawValue)
            XCTAssertEqual(handle.nativeSourceAttribute, GTKConstraintAttribute.none.rawValue)
            XCTAssertEqual(handle.nativeConstant, 72)
            XCTAssertFalse(view._layoutConstraintStore.intents.contains {
                $0.sourceAttribute == .width
            })
        }
    }

    func testS10UHSpaceStateConsumesCurrentValueImmediately() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let state = State(wrappedValue: CGFloat(80))
            let view = UHSpace(state)
            XCTAssertTrue(gtkSpaceProductAxisIsExact(view, attribute: .width, constant: 80))
            XCTAssertEqual(view._layoutStateListeners.count, 1)
        }
    }

    func testS11UHSpaceStateUpdatesSameViewAndHandleOwner() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let state = State(wrappedValue: CGFloat(80))
            let view = UHSpace(state)
            guard let intent = view._layoutConstraintStore.intents.first,
                  let handle = view._layoutNativeHandles[intent.replacementKey]
            else {
                return XCTFail("Expected a materialized State-backed width handle")
            }
            let identity = gtkSpaceNativeIdentity(view)
            state.wrappedValue = 132
            XCTAssertEqual(state.wrappedValue, 132)
            XCTAssertEqual(handle.nativeConstant, 132)
            XCTAssertTrue(view._layoutNativeHandles[intent.replacementKey] === handle)
            XCTAssertEqual(gtkSpaceNativeIdentity(view), identity)
        }
    }

    func testS12UHSpaceStateRetainsOneLayoutListener() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let state = State(wrappedValue: CGFloat(80))
            let view = UHSpace(state)
            XCTAssertEqual(view._layoutConstraintStore.intents.count, 1)
            XCTAssertEqual(view._layoutStateListeners.count, 1)
        }
    }

    func testS13UVSpaceStateConsumesCurrentValueImmediately() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let state = State(wrappedValue: CGFloat(64))
            let view = UVSpace(state)
            XCTAssertTrue(gtkSpaceProductAxisIsExact(view, attribute: .height, constant: 64))
            XCTAssertEqual(view._layoutStateListeners.count, 1)
        }
    }

    func testS14UVSpaceStateUpdatesSameViewAndHandleOwner() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let state = State(wrappedValue: CGFloat(64))
            let view = UVSpace(state)
            guard let intent = view._layoutConstraintStore.intents.first,
                  let handle = view._layoutNativeHandles[intent.replacementKey]
            else {
                return XCTFail("Expected a materialized State-backed height handle")
            }
            let identity = gtkSpaceNativeIdentity(view)
            state.wrappedValue = 118
            XCTAssertEqual(state.wrappedValue, 118)
            XCTAssertEqual(handle.nativeConstant, 118)
            XCTAssertTrue(view._layoutNativeHandles[intent.replacementKey] === handle)
            XCTAssertEqual(gtkSpaceNativeIdentity(view), identity)
        }
    }

    func testS15UVSpaceStateRetainsOneLayoutListener() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let state = State(wrappedValue: CGFloat(64))
            let view = UVSpace(state)
            XCTAssertEqual(view._layoutConstraintStore.intents.count, 1)
            XCTAssertEqual(view._layoutStateListeners.count, 1)
        }
    }

    @available(*, deprecated, message: "Exercises deprecated Space-family compatibility.")
    func testS16LegacySpaceRemainsUnconstrained() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let view = Space()
            XCTAssertTrue(type(of: view) == UView.self)
            XCTAssertEqual(view._layoutConstraintStore.intents.count, 0)
            XCTAssertTrue(view._layoutNativeHandles.isEmpty)
        }
    }

    @available(*, deprecated, message: "Exercises deprecated Space-family compatibility.")
    func testS17LegacyHSpaceRoutesToWidthOnly() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let scalar = HSpace(CGFloat(48))
            let state = State(wrappedValue: CGFloat(52))
            let bound = HSpace(state)

            XCTAssertTrue(
                gtkSpaceProductAxisIsExact(
                    scalar,
                    attribute: .width,
                    constant: 48,
                    strength: 1000
                )
            )
            XCTAssertTrue(gtkSpaceProductAxisIsExact(bound, attribute: .width, constant: 52))
            XCTAssertTrue(gtkSpaceHasNoUnrelatedDimension(scalar, expected: .width))
            XCTAssertTrue(gtkSpaceHasNoUnrelatedDimension(bound, expected: .width))

            guard let intent = bound._layoutConstraintStore.intents.first,
                  let handle = bound._layoutNativeHandles[intent.replacementKey]
            else {
                return XCTFail("Expected the legacy State overload to retain a width handle")
            }
            state.wrappedValue = 61
            XCTAssertEqual(handle.nativeConstant, 61)
            XCTAssertEqual(bound._layoutStateListeners.count, 1)
        }
    }

    @available(*, deprecated, message: "Exercises deprecated Space-family compatibility.")
    func testS18LegacyVSpaceRoutesToHeightOnly() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let scalar = VSpace(CGFloat(36))
            let state = State(wrappedValue: CGFloat(44))
            let bound = VSpace(state)

            XCTAssertTrue(
                gtkSpaceProductAxisIsExact(
                    scalar,
                    attribute: .height,
                    constant: 36,
                    strength: 1000
                )
            )
            XCTAssertTrue(gtkSpaceProductAxisIsExact(bound, attribute: .height, constant: 44))
            XCTAssertTrue(gtkSpaceHasNoUnrelatedDimension(scalar, expected: .height))
            XCTAssertTrue(gtkSpaceHasNoUnrelatedDimension(bound, expected: .height))

            guard let intent = bound._layoutConstraintStore.intents.first,
                  let handle = bound._layoutNativeHandles[intent.replacementKey]
            else {
                return XCTFail("Expected the legacy State overload to retain a height handle")
            }
            state.wrappedValue = 57
            XCTAssertEqual(handle.nativeConstant, 57)
            XCTAssertEqual(bound._layoutStateListeners.count, 1)
        }
    }

    func testS19BodyBuilderKeepsSpaceViewsAndNativeIdentities() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let plain = USpace()
            let horizontal = UHSpace(CGFloat(24))
            let vertical = UVSpace(CGFloat(32))
            let identities = [
                gtkSpaceNativeIdentity(plain),
                gtkSpaceNativeIdentity(horizontal),
                gtkSpaceNativeIdentity(vertical)
            ]

            let root = UView {
                plain
                horizontal
                vertical
            }

            XCTAssertEqual(root.children.count, 3)
            XCTAssertTrue(root.children[0] === plain)
            XCTAssertTrue(root.children[1] === horizontal)
            XCTAssertTrue(root.children[2] === vertical)
            XCTAssertEqual(gtkSpaceNativeIdentity(plain), identities[0])
            XCTAssertEqual(gtkSpaceNativeIdentity(horizontal), identities[1])
            XCTAssertEqual(gtkSpaceNativeIdentity(vertical), identities[2])
        }
    }

    func testS20ProductionSourceHasExactSurfaceAndNoNativeOwnershipCode() throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/Kit/Views/Linux/LinuxSpace.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let lines = source.components(separatedBy: .newlines)
        let declarationLines = lines.filter { $0.contains("public func ") }
        let signatures = declarationLines.compactMap { line -> String? in
            guard let range = line.range(of: "public func ") else { return nil }
            let tail = line[range.lowerBound...]
            guard let brace = tail.firstIndex(of: "{") else { return nil }
            return String(tail[..<brace]).trimmingCharacters(in: .whitespaces)
        }
        let expectedSignatures: Set<String> = [
            "public func Space() -> UView",
            "public func USpace() -> UView",
            "public func HSpace(_ width: CGFloat) -> UView",
            "public func HSpace(_ width: State<CGFloat>) -> UView",
            "public func UHSpace(_ width: CGFloat) -> UView",
            "public func UHSpace(_ width: State<CGFloat>) -> UView",
            "public func VSpace(_ height: CGFloat) -> UView",
            "public func VSpace(_ height: State<CGFloat>) -> UView",
            "public func UVSpace(_ height: CGFloat) -> UView",
            "public func UVSpace(_ height: State<CGFloat>) -> UView"
        ]
        XCTAssertTrue(source.hasPrefix("#if os(Linux) && ULTRA_GTK_BACKEND"))
        XCTAssertEqual(declarationLines.count, 10)
        XCTAssertEqual(Set(signatures), expectedSignatures)
        XCTAssertEqual(lines.filter { $0 == "import Foundation" || $0 == "import UltraCore" }.count, 2)
        XCTAssertEqual(lines.filter { $0.hasPrefix("import ") }, ["import Foundation", "import UltraCore"])

        var pendingMainActor = false
        var actorAnnotatedFunctions = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "@MainActor" {
                pendingMainActor = true
            } else if trimmed.hasPrefix("@MainActor public func ") {
                actorAnnotatedFunctions += 1
                pendingMainActor = false
            } else if trimmed.hasPrefix("public func ") {
                if pendingMainActor {
                    actorAnnotatedFunctions += 1
                }
                pendingMainActor = false
            }
        }
        XCTAssertEqual(actorAnnotatedFunctions, 10)

        XCTAssertEqual(
            lines.filter { $0.hasPrefix("@available(*, deprecated, renamed:") },
            [
                "@available(*, deprecated, renamed: \"USpace\")",
                "@available(*, deprecated, renamed: \"UHSpace\")",
                "@available(*, deprecated, renamed: \"UHSpace\")",
                "@available(*, deprecated, renamed: \"UVSpace\")",
                "@available(*, deprecated, renamed: \"UVSpace\")"
            ]
        )
        XCTAssertEqual(
            lines.filter { $0.contains("public func ") || $0.contains("open func ") }.count,
            10
        )
        for forbidden in [
            "import UltraGTK",
            "import UltraCGTK",
            "import UltraGTKBridge",
            "_GTKRuntimeAttachable",
            "_layoutConstraintStore",
            "GTKFreeView",
            "GTKConstraint",
            "gtk_"
        ] {
            XCTAssertFalse(source.contains(forbidden), "Forbidden production source token: \(forbidden)")
        }
    }

    func testWaylandDiagnosticSinkLivenessCapturesWarningAndCritical() {
        MainActor.assumeIsolated {
            gtkSpaceInitializeGTK()
            let capture = GTKSpaceWaylandDiagnosticCapture()
            capture.install()
            defer { capture.remove() }

            g_warn_message(
                "GLib",
                "GTKSpaceTests.swift",
                0,
                "testWaylandDiagnosticSinkLivenessCapturesWarningAndCritical",
                "ultra-gtk-space-sink-liveness-warning"
            )
            XCTAssertEqual(gtk_widget_get_visible(nil), 0)

            let captured = capture.snapshot()
            let warningBit = UInt64(G_LOG_LEVEL_WARNING.rawValue)
            let criticalBit = UInt64(G_LOG_LEVEL_CRITICAL.rawValue)
            let warnings = captured.filter {
                $0.contains("ultra-gtk-space-sink-liveness-warning")
                    && (gtkSpaceRecordedLevel($0).map { $0 & warningBit } == warningBit)
            }
            let criticals = captured.filter {
                $0.contains("GTK_IS_WIDGET")
                    && (gtkSpaceRecordedLevel($0).map { $0 & criticalBit } == criticalBit)
            }
            XCTAssertEqual(captured.count, 2, "Both deliberate diagnostics must reach the sink: \(captured)")
            XCTAssertEqual(warnings.count, 1, "The sink must capture a WARNING: \(captured)")
            XCTAssertEqual(criticals.count, 1, "The sink must capture a CRITICAL: \(captured)")
        }
    }

    func testFinalRealWaylandSpaceFamilyW01W14() throws {
        guard ProcessInfo.processInfo.environment["ULTRA_GTK_SPACE_WAYLAND_RUN"] == "1" else {
            throw XCTSkip("Reserved for the single final W01-W14 real Wayland execution")
        }

        let evidence = GTKSpaceWaylandEvidence()
        var exitStatus: Int32?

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
            let displayFacts = gtkSpaceNativeDisplayFacts()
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

            let diagnostics = GTKSpaceWaylandDiagnosticCapture()
            diagnostics.install()
            defer { diagnostics.remove() }

            let plain = USpace()
            let scalarH = UHSpace(CGFloat(96))
            let scalarV = UVSpace(CGFloat(72))
            let stateHValue = State(wrappedValue: CGFloat(80))
            let stateVValue = State(wrappedValue: CGFloat(64))
            let stateH = UHSpace(stateHValue)
            let stateV = UVSpace(stateVValue)

            let plainDimensionIDs = gtkSpaceDimensionIDs(plain)
            let scalarHDimensionIDs = gtkSpaceDimensionIDs(scalarH)
            let scalarVDimensionIDs = gtkSpaceDimensionIDs(scalarV)
            let stateHDimensionIDs = gtkSpaceDimensionIDs(stateH)
            let stateVDimensionIDs = gtkSpaceDimensionIDs(stateV)

            evidence.record(
                "W03",
                "USpace_product_inventory_is_empty",
                plain._layoutConstraintStore.intents.isEmpty
                    && plain._layoutNativeHandles.isEmpty,
                "intents=\(plain._layoutConstraintStore.intents.count)"
            )
            evidence.record(
                "W04",
                "scalar_UHSpace_product_inventory_is_exact_width_96",
                gtkSpaceProductAxisIsExact(scalarH, attribute: .width, constant: 96, strength: 1000),
                "inventory=\(scalarH._layoutConstraintStore.intents.count)"
            )
            evidence.record(
                "W05",
                "scalar_UVSpace_product_inventory_is_exact_height_72",
                gtkSpaceProductAxisIsExact(scalarV, attribute: .height, constant: 72, strength: 1000),
                "inventory=\(scalarV._layoutConstraintStore.intents.count)"
            )
            evidence.record(
                "W07",
                "State_UHSpace_product_inventory_is_exact_width_80",
                gtkSpaceProductAxisIsExact(stateH, attribute: .width, constant: 80),
                "listeners=\(stateH._layoutStateListeners.count)"
            )
            evidence.record(
                "W09",
                "State_UVSpace_product_inventory_is_exact_height_64",
                gtkSpaceProductAxisIsExact(stateV, attribute: .height, constant: 64),
                "listeners=\(stateV._layoutStateListeners.count)"
            )

            let plainIdentity = gtkSpaceNativeIdentity(plain)
            let scalarHIdentity = gtkSpaceNativeIdentity(scalarH)
            let scalarVIdentity = gtkSpaceNativeIdentity(scalarV)
            let stateHIdentity = gtkSpaceNativeIdentity(stateH)
            let stateVIdentity = gtkSpaceNativeIdentity(stateV)

            let root = UView()
            root.body {
                plain
                scalarH
                scalarV
                stateH
                stateV
            }

            plain.topToSuperview(0).leadingToSuperview(0)
            scalarH.topToSuperview(8).leadingToSuperview(8)
            scalarV.topToSuperview(24).leadingToSuperview(120)
            stateH.topToSuperview(88).leadingToSuperview(8)
            stateV.topToSuperview(112).leadingToSuperview(160)

            let window = Window { root }
                .title("Ultra GTK Space Family Wayland Qualification")
                .size(360, 260)
            let app = GTKSpaceWaylandApp(window: window)
            let appWindowCount = app.body.appBuilderContent._windows().count

            Task { @MainActor in
                let rootIdentity = gtkSpaceNativeWidget(root)
                let rootParent = gtk_widget_get_parent(gtkSpaceNativeWidget(root))
                let productParents = [
                    gtk_widget_get_parent(gtkSpaceNativeWidget(plain)),
                    gtk_widget_get_parent(gtkSpaceNativeWidget(scalarH)),
                    gtk_widget_get_parent(gtkSpaceNativeWidget(scalarV)),
                    gtk_widget_get_parent(gtkSpaceNativeWidget(stateH)),
                    gtk_widget_get_parent(gtkSpaceNativeWidget(stateV))
                ]
                evidence.record(
                    "W02",
                    "real_App_Window_BodyBuilder_hierarchy_and_parents",
                    appWindowCount == 1
                        && rootParent != nil
                        && productParents.count == 5
                        && productParents.allSatisfy { $0 == rootIdentity },
                    "windows=\(appWindowCount) rootParent=\(rootParent != nil) productParents=\(productParents.count)"
                )
                evidence.record(
                    "W03",
                    "USpace_keeps_the_same_native_identity_in_the_real_hierarchy",
                    gtkSpaceNativeIdentity(plain) == plainIdentity
                        && root.children.contains { $0 === plain }
                        && gtkSpaceNoDimensionIntentOrHandle(plain),
                    "pointer=\(plainIdentity) productDimensions=0"
                )

                let scalarHAllocated = await gtkSpaceAwaitAllocation(
                    scalarH,
                    attribute: .width,
                    requested: 96
                )
                let scalarHAllocation = gtkSpaceAllocation(scalarH)
                evidence.record(
                    "W04",
                    "live_scalar_UHSpace_width_is_96_plus_minus_1",
                    scalarHAllocated
                        && abs(Int(scalarHAllocation.width) - 96) <= 1
                        && gtkSpaceNativeIdentity(scalarH) == scalarHIdentity,
                    "requested=96 observed=\(scalarHAllocation.width) tolerance=1"
                )

                let scalarVAllocated = await gtkSpaceAwaitAllocation(
                    scalarV,
                    attribute: .height,
                    requested: 72
                )
                let scalarVAllocation = gtkSpaceAllocation(scalarV)
                evidence.record(
                    "W05",
                    "live_scalar_UVSpace_height_is_72_plus_minus_1",
                    scalarVAllocated
                        && abs(Int(scalarVAllocation.height) - 72) <= 1
                        && gtkSpaceNativeIdentity(scalarV) == scalarVIdentity,
                    "requested=72 observed=\(scalarVAllocation.height) tolerance=1"
                )

                let stateHAllocated = await gtkSpaceAwaitAllocation(
                    stateH,
                    attribute: .width,
                    requested: 80
                )
                let stateHAllocation = gtkSpaceAllocation(stateH)
                evidence.record(
                    "W07",
                    "initial_State_UHSpace_width_is_80_plus_minus_1_on_same_pointer",
                    stateHAllocated
                        && abs(Int(stateHAllocation.width) - 80) <= 1
                        && gtkSpaceNativeIdentity(stateH) == stateHIdentity,
                    "requested=80 observed=\(stateHAllocation.width) tolerance=1"
                )

                let stateHIntentBefore = stateH._layoutConstraintStore.intents.first
                let stateHHandleBefore = stateHIntentBefore.flatMap {
                    stateH._layoutNativeHandles[$0.replacementKey]
                }
                stateHValue.wrappedValue = 132
                let stateHUpdated = await gtkSpaceAwaitAllocation(
                    stateH,
                    attribute: .width,
                    requested: 132
                )
                let stateHUpdatedAllocation = gtkSpaceAllocation(stateH)
                let stateHHandleStable: Bool
                if let stateHHandleBefore,
                   let stateHIntentAfter = stateH._layoutConstraintStore.intents.first,
                   let stateHHandleAfter = stateH._layoutNativeHandles[stateHIntentAfter.replacementKey] {
                    stateHHandleStable = stateHHandleAfter === stateHHandleBefore
                } else {
                    stateHHandleStable = false
                }
                evidence.record(
                    "W08",
                    "State_UHSpace_updates_80_to_132_on_same_pointer_and_handle",
                    stateHUpdated
                        && stateHValue.wrappedValue == 132
                        && abs(Int(stateHUpdatedAllocation.width) - 132) <= 1
                        && gtkSpaceNativeIdentity(stateH) == stateHIdentity
                        && stateHHandleStable,
                    "requested=132 observed=\(stateHUpdatedAllocation.width) tolerance=1"
                )

                let stateVAllocated = await gtkSpaceAwaitAllocation(
                    stateV,
                    attribute: .height,
                    requested: 64
                )
                let stateVAllocation = gtkSpaceAllocation(stateV)
                evidence.record(
                    "W09",
                    "initial_State_UVSpace_height_is_64_plus_minus_1_on_same_pointer",
                    stateVAllocated
                        && abs(Int(stateVAllocation.height) - 64) <= 1
                        && gtkSpaceNativeIdentity(stateV) == stateVIdentity,
                    "requested=64 observed=\(stateVAllocation.height) tolerance=1"
                )

                let stateVIntentBefore = stateV._layoutConstraintStore.intents.first
                let stateVHandleBefore = stateVIntentBefore.flatMap {
                    stateV._layoutNativeHandles[$0.replacementKey]
                }
                stateVValue.wrappedValue = 118
                let stateVUpdated = await gtkSpaceAwaitAllocation(
                    stateV,
                    attribute: .height,
                    requested: 118
                )
                let stateVUpdatedAllocation = gtkSpaceAllocation(stateV)
                let stateVHandleStable: Bool
                if let stateVHandleBefore,
                   let stateVIntentAfter = stateV._layoutConstraintStore.intents.first,
                   let stateVHandleAfter = stateV._layoutNativeHandles[stateVIntentAfter.replacementKey] {
                    stateVHandleStable = stateVHandleAfter === stateVHandleBefore
                } else {
                    stateVHandleStable = false
                }
                evidence.record(
                    "W10",
                    "State_UVSpace_updates_64_to_118_on_same_pointer_and_handle",
                    stateVUpdated
                        && stateVValue.wrappedValue == 118
                        && abs(Int(stateVUpdatedAllocation.height) - 118) <= 1
                        && gtkSpaceNativeIdentity(stateV) == stateVIdentity
                        && stateVHandleStable,
                    "requested=118 observed=\(stateVUpdatedAllocation.height) tolerance=1"
                )

                let plainParented = gtk_widget_get_parent(gtkSpaceNativeWidget(plain)) == rootIdentity
                let scalarHParented = gtk_widget_get_parent(gtkSpaceNativeWidget(scalarH)) == rootIdentity
                let scalarVParented = gtk_widget_get_parent(gtkSpaceNativeWidget(scalarV)) == rootIdentity
                let stateHParented = gtk_widget_get_parent(gtkSpaceNativeWidget(stateH)) == rootIdentity
                let stateVParented = gtk_widget_get_parent(gtkSpaceNativeWidget(stateV)) == rootIdentity
                evidence.record(
                    "W02",
                    "all_products_are_real_native_children_of_the_UView_root",
                    plainParented && scalarHParented && scalarVParented && stateHParented && stateVParented,
                    "nativeChildren=5"
                )

                let exactAxesRemain = gtkSpaceProductAxisIsExact(
                    scalarH,
                    attribute: .width,
                    constant: 96,
                    strength: 1000
                ) && gtkSpaceProductAxisIsExact(
                    scalarV,
                    attribute: .height,
                    constant: 72,
                    strength: 1000
                ) && gtkSpaceProductAxisIsExact(
                    stateH,
                    attribute: .width,
                    constant: 132
                ) && gtkSpaceProductAxisIsExact(
                    stateV,
                    attribute: .height,
                    constant: 118
                )
                let idsRemainProductOnly =
                    gtkSpaceDimensionIDs(plain) == plainDimensionIDs
                    && gtkSpaceDimensionIDs(scalarH) == scalarHDimensionIDs
                    && gtkSpaceDimensionIDs(scalarV) == scalarVDimensionIDs
                    && gtkSpaceDimensionIDs(stateH) == stateHDimensionIDs
                    && gtkSpaceDimensionIDs(stateV) == stateVDimensionIDs
                let unrelatedAxesRemainAbsent =
                    gtkSpaceNoDimensionIntentOrHandle(plain)
                    && gtkSpaceHasNoUnrelatedDimension(scalarH, expected: .width)
                    && gtkSpaceHasNoUnrelatedDimension(scalarV, expected: .height)
                    && gtkSpaceHasNoUnrelatedDimension(stateH, expected: .width)
                    && gtkSpaceHasNoUnrelatedDimension(stateV, expected: .height)
                evidence.record(
                    "W06",
                    "scalar_products_have_no_unrelated_dimension_intent_or_handle",
                    gtkSpaceHasNoUnrelatedDimension(scalarH, expected: .width)
                        && gtkSpaceHasNoUnrelatedDimension(scalarV, expected: .height)
                )
                evidence.record(
                    "W11",
                    "State_updates_preserve_only_frozen_product_dimension_intents_and_handles",
                    exactAxesRemain && idsRemainProductOnly && unrelatedAxesRemainAbsent,
                    "plain=0 scalarH=width scalarV=height stateH=width stateV=height"
                )

                app._quit()
            }

            let status = app.run()
            exitStatus = status

            let candidateDiagnostics = diagnostics.snapshot()
            evidence.record(
                "W12",
                "candidate_only_GTK_GLib_GDK_warning_critical_snapshot_is_zero",
                candidateDiagnostics.isEmpty,
                "count=\(candidateDiagnostics.count) lines=\(candidateDiagnostics)"
            )

            diagnostics.reset()
            g_warn_message(
                "GLib",
                "GTKSpaceTests.swift",
                0,
                "testFinalRealWaylandSpaceFamilyW01W14",
                "ultra-gtk-space-wayland-sink-liveness-warning"
            )
            _ = gtk_widget_get_visible(nil)
            let liveness = diagnostics.snapshot()
            let warningBit = UInt64(G_LOG_LEVEL_WARNING.rawValue)
            let criticalBit = UInt64(G_LOG_LEVEL_CRITICAL.rawValue)
            let warningSeen = liveness.filter {
                $0.contains("ultra-gtk-space-wayland-sink-liveness-warning")
                    && (gtkSpaceRecordedLevel($0).map { $0 & warningBit } == warningBit)
            }
            let criticalSeen = liveness.filter {
                $0.contains("GTK_IS_WIDGET")
                    && (gtkSpaceRecordedLevel($0).map { $0 & criticalBit } == criticalBit)
            }
            evidence.record(
                "W13",
                "post_snapshot_liveness_injection_captures_one_warning_and_one_critical",
                liveness.count == 2 && warningSeen.count == 1 && criticalSeen.count == 1,
                "count=\(liveness.count) lines=\(liveness)"
            )
            diagnostics.reset()

            evidence.record(
                "W14",
                "app_quit_and_window_hierarchy_teardown_return_cleanly",
                status == 0
                    && appWindowCount == 1
                    && root.children.count == 5
                    && gtkSpaceNativeIdentity(plain) == plainIdentity
                    && gtkSpaceNativeIdentity(scalarH) == scalarHIdentity
                    && gtkSpaceNativeIdentity(scalarV) == scalarVIdentity
                    && gtkSpaceNativeIdentity(stateH) == stateHIdentity
                    && gtkSpaceNativeIdentity(stateV) == stateVIdentity,
                "exit=\(status) rootChildren=\(root.children.count)"
            )
        }

        let lines = evidence.lines
        FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        let rows = Set(lines.map { String($0.prefix(3)) })
        let expectedRows = Set((1...14).map { String(format: "W%02d", $0) })
        XCTAssertEqual(rows, expectedRows, "Wayland evidence must cover exactly W01-W14: \(lines)")
        XCTAssertTrue(lines.allSatisfy { $0.contains("=PASS") }, "Wayland qualification failures: \(lines)")
        XCTAssertEqual(exitStatus, 0)
    }
}

#endif
