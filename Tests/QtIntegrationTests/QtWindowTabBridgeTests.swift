#if os(Linux) && ULTRA_QT_TESTS

import Foundation
import QtRuntimeBridge
import UltraQtRuntime
import XCTest

private final class QtBridgeCallbackProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var storedEvents: [UltraQtTabEventSnapshot] = []
    private var requestedMove: (
        root: UltraQtTabRootHandle,
        window: UltraQtTabWindowHandle,
        from: Int32,
        to: Int32
    )?
    private var storedMoveStatus: Int32?
    private var storedCallbackDepth: UInt32?

    func configureMoveAttempt(
        root: UltraQtTabRootHandle,
        window: UltraQtTabWindowHandle,
        from: Int32,
        to: Int32
    ) {
        lock.lock()
        requestedMove = (root, window, from, to)
        lock.unlock()
    }

    func receive(_ event: UltraQtTabEventSnapshot) {
        lock.lock()
        storedEvents.append(event)
        let move = requestedMove
        requestedMove = nil
        lock.unlock()

        guard let move else { return }
        let depth = UltraQtTabRuntime.rootCallbackDepth(move.root)
        let status = UltraQtTabRuntime.windowMove(
            move.window,
            from: move.from,
            to: move.to
        )

        lock.lock()
        storedCallbackDepth = depth.status == UltraQtRuntimeStatus.ok ? depth.depth : nil
        storedMoveStatus = status
        lock.unlock()
    }

    var events: [UltraQtTabEventSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return storedEvents
    }

    var moveStatus: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return storedMoveStatus
    }

    var callbackDepthDuringEvent: UInt32? {
        lock.lock()
        defer { lock.unlock() }
        return storedCallbackDepth
    }
}

private final class QtBridgeCallbackRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var probes: [UInt64: QtBridgeCallbackProbe] = [:]

    func insert(_ probe: QtBridgeCallbackProbe, for token: UInt64) {
        lock.lock()
        probes[token] = probe
        lock.unlock()
    }

    func remove(for token: UInt64) {
        lock.lock()
        probes.removeValue(forKey: token)
        lock.unlock()
    }

    func probe(for token: UInt64) -> QtBridgeCallbackProbe? {
        lock.lock()
        defer { lock.unlock() }
        return probes[token]
    }
}

private let qtBridgeCallbackRegistry = QtBridgeCallbackRegistry()
private let qtTabCallbackContextToken: UInt64 = 0x51575402

private func qtBridgeEventCallback(
    _ contextToken: UInt64,
    _ event: UnsafePointer<UltraQtTabEvent>?
) {
    guard
        let event,
        let snapshot = UltraQtTabEventSnapshot(copying: event),
        let probe = qtBridgeCallbackRegistry.probe(for: contextToken)
    else {
        return
    }
    probe.receive(snapshot)
}

final class QtWindowTabBridgeTests: XCTestCase {
    private let childScenarioKey = "ULTRA_QT_TAB_CHILD_SCENARIO"

    func testFreshProcessBridgeScenarios() throws {
        guard ProcessInfo.processInfo.environment[childScenarioKey] == nil else { return }

        for scenario in ["B01", "B02", "B03", "B04", "B05", "B06", "B07", "B08", "B09"] {
            let child = try runChildScenario(scenario)
            let markers = qtBridgeMarkerLines(child.output)
            qtBridgeEvidence("QWT02_CHILD scenario=\(scenario) exit=\(child.terminationStatus)")
            for marker in markers {
                qtBridgeEvidence(marker)
            }

            XCTAssertEqual(
                child.terminationStatus,
                0,
                "QWT-02 scenario \(scenario) failed:\n\(child.output)"
            )
            XCTAssertNotEqual(child.terminationStatus, 124, "Scenario \(scenario) watchdog fired")
            XCTAssertTrue(
                child.output.contains("QWT02_SCENARIO_COMPLETE=\(scenario)"),
                child.output
            )
            assertCleanApplicationDestruction(in: markers)

            if ["B04", "B05", "B06", "B07", "B08"].contains(scenario) {
                assertWaylandTabWindowShown(in: markers)
            }
        }
    }

    func testScenarioRunner() throws {
        guard let scenario = ProcessInfo.processInfo.environment[childScenarioKey] else { return }

        MainActor.assumeIsolated {
            switch scenario {
            case "B01": Self.runLifecycleScenario()
            case "B02": Self.runStablePageScenario()
            case "B03": Self.runProgrammaticSuppressionScenario(contextToken: qtTabCallbackContextToken)
            case "B04": Self.runCloseInterceptScenario(contextToken: qtTabCallbackContextToken)
            case "B05": Self.runCancelCloseScenario(contextToken: qtTabCallbackContextToken)
            case "B06": Self.runInternalRetirementScenario(contextToken: qtTabCallbackContextToken)
            case "B07": Self.runCallbackDepthScenario(contextToken: qtTabCallbackContextToken)
            case "B08": Self.runRootTerminalScenario(contextToken: qtTabCallbackContextToken)
            case "B09": Self.runABIScenario()
            default: XCTFail("Unknown QWT-02 child scenario: \(scenario)")
            }
        }
        qtBridgeEvidence("QWT02_SCENARIO_COMPLETE=\(scenario)")
    }

    private func runChildScenario(_ scenario: String) throws -> (terminationStatus: Int32, output: String) {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultra-qwt02-child-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: false
        )
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let standardOutputURL = temporaryDirectory.appendingPathComponent("stdout.log")
        let standardErrorURL = temporaryDirectory.appendingPathComponent("stderr.log")
        guard FileManager.default.createFile(atPath: standardOutputURL.path, contents: nil) else {
            throw NSError(
                domain: "QtWindowTabBridgeTests.SubprocessLog",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not create subprocess stdout log"]
            )
        }
        guard FileManager.default.createFile(atPath: standardErrorURL.path, contents: nil) else {
            throw NSError(
                domain: "QtWindowTabBridgeTests.SubprocessLog",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Could not create subprocess stderr log"]
            )
        }
        let standardOutput = try FileHandle(forWritingTo: standardOutputURL)
        let standardError = try FileHandle(forWritingTo: standardErrorURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/timeout")
        process.arguments = [
            "25s",
            URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path,
            "UltraQtIntegrationTests.QtWindowTabBridgeTests/testScenarioRunner",
        ]
        process.currentDirectoryURL = temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        environment[childScenarioKey] = scenario
        environment["QT_QPA_PLATFORM"] = "wayland"
        process.environment = environment
        process.standardOutput = standardOutput
        process.standardError = standardError

        try process.run()
        process.waitUntilExit()
        try standardOutput.close()
        try standardError.close()

        let stdout = try String(contentsOf: standardOutputURL, encoding: .utf8)
        let stderr = try String(contentsOf: standardErrorURL, encoding: .utf8)
        return (process.terminationStatus, stdout + "\n" + stderr)
    }

    @MainActor
    private static func runLifecycleScenario() {
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        var root = makeRoot(rootToken: 1, generation: 1)
        var window = makeWindow(root, token: 11, generation: 1)
        var tabs: [UltraQtTabHandle?] = [
            makeTab(root, token: 101, generation: 1, title: "A"),
            makeTab(root, token: 102, generation: 1, title: "B"),
        ]
        guard let liveWindow = window, let tabA = tabs[0], let tabB = tabs[1] else { return }

        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabA, at: 0), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabB, at: 1), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.widgetsLive)

        let oldRoot = root
        let oldWindow = window
        let oldTab = tabs[0]
        cleanupHandles(root: &root, window: &window, tabs: &tabs)
        XCTAssertEqual(UltraQtTabRuntime.rootCallbackDepth(oldRoot).status, UltraQtRuntimeStatus.invalidHandle)
        XCTAssertEqual(UltraQtTabRuntime.windowTabCount(oldWindow).status, UltraQtRuntimeStatus.invalidHandle)
        XCTAssertEqual(UltraQtTabRuntime.tabPageInstanceId(oldTab).status, UltraQtRuntimeStatus.invalidHandle)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func runStablePageScenario() {
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        var root = makeRoot(rootToken: 2, generation: 1)
        var window = makeWindow(root, token: 21, generation: 1)
        var tabs: [UltraQtTabHandle?] = [
            makeTab(root, token: 201, generation: 1, title: "A"),
            makeTab(root, token: 202, generation: 1, title: "B"),
        ]
        guard let liveWindow = window, let tabA = tabs[0], let tabB = tabs[1] else { return }

        let windowId = UltraQtTabRuntime.windowNativeInstanceId(liveWindow)
        let pageA = UltraQtTabRuntime.tabPageInstanceId(tabA)
        let pageB = UltraQtTabRuntime.tabPageInstanceId(tabB)
        XCTAssertEqual(windowId.status, UltraQtRuntimeStatus.ok)
        XCTAssertEqual(pageA.status, UltraQtRuntimeStatus.ok)
        XCTAssertEqual(pageB.status, UltraQtRuntimeStatus.ok)

        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabA, at: 0), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabB, at: 1), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowRemove(liveWindow, tab: tabA), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.tabIsAttached(tabA).isAttached, false)
        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabA, at: 1), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowMove(liveWindow, from: 0, to: 1), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowNativeInstanceId(liveWindow).id, windowId.id)
        XCTAssertEqual(UltraQtTabRuntime.tabPageInstanceId(tabA).id, pageA.id)
        XCTAssertEqual(UltraQtTabRuntime.tabPageInstanceId(tabB).id, pageB.id)

        cleanupHandles(root: &root, window: &window, tabs: &tabs)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func runProgrammaticSuppressionScenario(contextToken: UInt64) {
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        let probe = QtBridgeCallbackProbe()
        qtBridgeCallbackRegistry.insert(probe, for: contextToken)
        var root = makeRoot(rootToken: 3, generation: 1, contextToken: contextToken, callback: true)
        var window = makeWindow(root, token: 31, generation: 1)
        var tabs: [UltraQtTabHandle?] = [
            makeTab(root, token: 301, generation: 1, title: "A"),
            makeTab(root, token: 302, generation: 1, title: "B"),
        ]
        guard let liveWindow = window, let tabA = tabs[0], let tabB = tabs[1] else { return }

        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabA, at: 0), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabB, at: 1), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowSetCurrentIndex(liveWindow, 1), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowMove(liveWindow, from: 0, to: 1), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.tabSetTitle(tabA, title: "Updated"), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowRemove(liveWindow, tab: tabA), UltraQtRuntimeStatus.ok)
        XCTAssertTrue(probe.events.isEmpty)

        cleanupHandles(root: &root, window: &window, tabs: &tabs)
        qtBridgeCallbackRegistry.remove(for: contextToken)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func runCloseInterceptScenario(contextToken: UInt64) {
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        let probe = QtBridgeCallbackProbe()
        qtBridgeCallbackRegistry.insert(probe, for: contextToken)
        var root = makeRoot(rootToken: 4, generation: 7, contextToken: contextToken, callback: true)
        var window = makeWindow(root, token: 41, generation: 2)
        var tabs: [UltraQtTabHandle?] = [makeTab(root, token: 401, generation: 3, title: "Close")]
        guard let liveWindow = window, let tab = tabs[0] else { return }

        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tab, at: 0), UltraQtRuntimeStatus.ok)
        showWaylandWindow(liveWindow)
        XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowIsVisible(liveWindow).status, UltraQtRuntimeStatus.ok)
        XCTAssertTrue(UltraQtTabRuntime.windowIsVisible(liveWindow).isVisible)
        XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(liveWindow).status, UltraQtRuntimeStatus.ok)
        XCTAssertTrue(UltraQtTabRuntime.windowHasPendingClose(liveWindow).hasPendingClose)
        XCTAssertEqual(probe.events.count, 1)
        XCTAssertEqual(probe.events[0].kind, .windowCloseRequested)
        XCTAssertEqual(probe.events[0].rootToken, 4)
        XCTAssertEqual(probe.events[0].runtimeGeneration, 7)
        XCTAssertEqual(probe.events[0].windowToken, 41)
        XCTAssertEqual(probe.events[0].windowGeneration, 2)
        XCTAssertEqual(probe.events[0].tabToken, 0)
        XCTAssertEqual(probe.events[0].fromIndex, -1)
        XCTAssertEqual(probe.events[0].toIndex, -1)

        XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(probe.events.count, 1)
        cleanupHandles(root: &root, window: &window, tabs: &tabs)
        qtBridgeCallbackRegistry.remove(for: contextToken)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func runCancelCloseScenario(contextToken: UInt64) {
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        let probe = QtBridgeCallbackProbe()
        qtBridgeCallbackRegistry.insert(probe, for: contextToken)
        var root = makeRoot(rootToken: 5, generation: 1, contextToken: contextToken, callback: true)
        var window = makeWindow(root, token: 51, generation: 1)
        var tabs: [UltraQtTabHandle?] = [makeTab(root, token: 501, generation: 1, title: "Cancel")]
        guard let liveWindow = window, let tab = tabs[0] else { return }

        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tab, at: 0), UltraQtRuntimeStatus.ok)
        showWaylandWindow(liveWindow)
        XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(probe.events.count, 1)
        XCTAssertEqual(UltraQtTabRuntime.windowCancelPendingClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(liveWindow).hasPendingClose, false)
        XCTAssertEqual(UltraQtTabRuntime.windowIsVisible(liveWindow).isVisible, true)
        XCTAssertEqual(probe.events.count, 1)

        cleanupHandles(root: &root, window: &window, tabs: &tabs)
        qtBridgeCallbackRegistry.remove(for: contextToken)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func runInternalRetirementScenario(contextToken: UInt64) {
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        let probe = QtBridgeCallbackProbe()
        qtBridgeCallbackRegistry.insert(probe, for: contextToken)
        var root = makeRoot(rootToken: 6, generation: 1, contextToken: contextToken, callback: true)
        var window = makeWindow(root, token: 61, generation: 1)
        var tabs: [UltraQtTabHandle?] = [makeTab(root, token: 601, generation: 1, title: "Retire")]
        guard let liveWindow = window, let tab = tabs[0] else { return }

        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tab, at: 0), UltraQtRuntimeStatus.ok)
        showWaylandWindow(liveWindow)
        XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(probe.events.count, 1)
        XCTAssertEqual(UltraQtTabRuntime.windowRemove(liveWindow, tab: tab), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowRetire(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowIsVisible(liveWindow).isVisible, false)
        XCTAssertEqual(UltraQtTabRuntime.windowTabCount(liveWindow).count, 0)
        XCTAssertEqual(UltraQtTabRuntime.windowNativeInstanceId(liveWindow).status, UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowRetire(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(probe.events.count, 1)

        XCTAssertEqual(UltraQtTabRuntime.tabDestroy(&tabs[0]), UltraQtRuntimeStatus.ok)
        let oldWindow = window
        XCTAssertEqual(UltraQtTabRuntime.windowDestroy(&window), UltraQtRuntimeStatus.ok)
        XCTAssertNil(window)
        XCTAssertEqual(UltraQtTabRuntime.windowDestroy(&window), UltraQtRuntimeStatus.invalidHandle)
        XCTAssertEqual(UltraQtTabRuntime.windowTabCount(oldWindow).status, UltraQtRuntimeStatus.invalidHandle)
        cleanupHandles(root: &root, window: &window, tabs: &tabs)
        qtBridgeCallbackRegistry.remove(for: contextToken)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func runCallbackDepthScenario(contextToken: UInt64) {
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        let probe = QtBridgeCallbackProbe()
        qtBridgeCallbackRegistry.insert(probe, for: contextToken)
        var root = makeRoot(rootToken: 7, generation: 1, contextToken: contextToken, callback: true)
        var window = makeWindow(root, token: 71, generation: 1)
        var tabs: [UltraQtTabHandle?] = [
            makeTab(root, token: 701, generation: 1, title: "A"),
            makeTab(root, token: 702, generation: 1, title: "B"),
        ]
        guard let liveRoot = root, let liveWindow = window,
              let tabA = tabs[0], let tabB = tabs[1] else { return }

        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabA, at: 0), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowInsert(liveWindow, tab: tabB, at: 1), UltraQtRuntimeStatus.ok)
        showWaylandWindow(liveWindow)
        probe.configureMoveAttempt(root: liveRoot, window: liveWindow, from: 0, to: 1)
        let initialIndex = UltraQtTabRuntime.windowCurrentIndex(liveWindow).index
        XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(probe.callbackDepthDuringEvent, 1)
        XCTAssertEqual(probe.moveStatus, UltraQtRuntimeStatus.callbackActive)
        XCTAssertEqual(UltraQtTabRuntime.windowCurrentIndex(liveWindow).index, initialIndex)
        XCTAssertEqual(UltraQtTabRuntime.rootCallbackDepth(liveRoot).depth, 0)

        cleanupHandles(root: &root, window: &window, tabs: &tabs)
        qtBridgeCallbackRegistry.remove(for: contextToken)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func runRootTerminalScenario(contextToken: UInt64) {
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        let probe = QtBridgeCallbackProbe()
        qtBridgeCallbackRegistry.insert(probe, for: contextToken)
        var root = makeRoot(rootToken: 8, generation: 1, contextToken: contextToken, callback: true)
        var window = makeWindow(root, token: 81, generation: 1)
        var tabs: [UltraQtTabHandle?] = []
        guard let liveWindow = window, let liveRoot = root else { return }

        showWaylandWindow(liveWindow)
        XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(probe.events.count, 1)
        XCTAssertEqual(UltraQtTabRuntime.windowCancelPendingClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.rootBeginTeardown(liveRoot), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(liveWindow).hasPendingClose, false)
        XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(liveWindow), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(probe.events.count, 1)
        XCTAssertEqual(UltraQtTabRuntime.rootCallbackDepth(liveRoot).depth, 0)

        cleanupHandles(root: &root, window: &window, tabs: &tabs)
        qtBridgeCallbackRegistry.remove(for: contextToken)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func runABIScenario() {
        XCTAssertEqual(UltraQtRuntimeStatus.ok, 0)
        XCTAssertEqual(UltraQtRuntimeStatus.alreadyCreated, 1)
        XCTAssertEqual(UltraQtRuntimeStatus.foreignApplicationPresent, 2)
        XCTAssertEqual(UltraQtRuntimeStatus.alreadyDestroyed, 3)
        XCTAssertEqual(UltraQtRuntimeStatus.noApplication, 4)
        XCTAssertEqual(UltraQtRuntimeStatus.widgetsLive, 5)
        XCTAssertEqual(UltraQtRuntimeStatus.wrongThread, 6)
        XCTAssertEqual(UltraQtRuntimeStatus.invalidHandle, 7)
        XCTAssertEqual(UltraQtRuntimeStatus.createFailed, 8)
        XCTAssertEqual(UltraQtRuntimeStatus.invalidArgument, 9)
        XCTAssertEqual(UltraQtRuntimeStatus.callbackActive, 10)
        XCTAssertEqual(UltraQtTabEventKind.currentChanged.rawValue, 1)
        XCTAssertEqual(UltraQtTabEventKind.moved.rawValue, 2)
        XCTAssertEqual(UltraQtTabEventKind.closeRequested.rawValue, 3)
        XCTAssertEqual(UltraQtTabEventKind.windowCloseRequested.rawValue, 4)
        XCTAssertEqual(ULTRA_QT_TAB_EVENT_CURRENT_CHANGED, 1)
        XCTAssertEqual(ULTRA_QT_TAB_EVENT_MOVED, 2)
        XCTAssertEqual(ULTRA_QT_TAB_EVENT_CLOSE_REQUESTED, 3)
        XCTAssertEqual(ULTRA_QT_TAB_EVENT_WINDOW_CLOSE_REQUESTED, 4)

        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        let zeroRoot = UltraQtTabRuntime.rootCreate(rootToken: 0, runtimeGeneration: 1)
        let zeroGeneration = UltraQtTabRuntime.rootCreate(rootToken: 91, runtimeGeneration: 0)
        let nullCallbackContext = UltraQtTabRuntime.rootCreate(
            rootToken: 92,
            runtimeGeneration: 1,
            callbackContextToken: 9
        )
        XCTAssertEqual(zeroRoot.status, UltraQtRuntimeStatus.invalidArgument)
        XCTAssertEqual(zeroGeneration.status, UltraQtRuntimeStatus.invalidArgument)
        XCTAssertEqual(nullCallbackContext.status, UltraQtRuntimeStatus.invalidArgument)
        XCTAssertNil(zeroRoot.handle)
        XCTAssertNil(zeroGeneration.handle)
        XCTAssertNil(nullCallbackContext.handle)

        var rootA = makeRoot(rootToken: 9, generation: 1)
        var rootB = makeRoot(rootToken: 10, generation: 1)
        let zeroWindowToken = UltraQtTabRuntime.windowCreate(
            root: rootA,
            windowToken: 0,
            windowGeneration: 1
        )
        let zeroWindowGeneration = UltraQtTabRuntime.windowCreate(
            root: rootA,
            windowToken: 91,
            windowGeneration: 0
        )
        XCTAssertEqual(zeroWindowToken.status, UltraQtRuntimeStatus.invalidArgument)
        XCTAssertEqual(zeroWindowGeneration.status, UltraQtRuntimeStatus.invalidArgument)

        var windowA = makeWindow(rootA, token: 91, generation: 1)
        var windowB = makeWindow(rootB, token: 92, generation: 1)
        let zeroTabToken = UltraQtTabRuntime.tabCreate(
            root: rootA,
            tabToken: 0,
            tabGeneration: 1
        )
        let zeroTabGeneration = UltraQtTabRuntime.tabCreate(
            root: rootA,
            tabToken: 901,
            tabGeneration: 0
        )
        XCTAssertEqual(zeroTabToken.status, UltraQtRuntimeStatus.invalidArgument)
        XCTAssertEqual(zeroTabGeneration.status, UltraQtRuntimeStatus.invalidArgument)

        let tabA = makeTab(rootA, token: 901, generation: 1, title: "A")
        guard let liveWindowB = windowB, let liveTabA = tabA else { return }
        XCTAssertEqual(
            UltraQtTabRuntime.windowInsert(liveWindowB, tab: liveTabA, at: 0),
            UltraQtRuntimeStatus.invalidArgument
        )

        var tabsA: [UltraQtTabHandle?] = [tabA]
        cleanupHandles(root: &rootA, window: &windowA, tabs: &tabsA)
        var tabsB: [UltraQtTabHandle?] = []
        cleanupHandles(root: &rootB, window: &windowB, tabs: &tabsB)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    @MainActor
    private static func makeRoot(
        rootToken: UInt64,
        generation: UInt64,
        contextToken: UInt64 = 0,
        callback: Bool = false
    ) -> UltraQtTabRootHandle? {
        let eventCallback: UltraQtTabRuntime.EventCallback? = callback ? qtBridgeEventCallback : nil
        let result = UltraQtTabRuntime.rootCreate(
            rootToken: rootToken,
            runtimeGeneration: generation,
            callbackContextToken: contextToken,
            callback: eventCallback
        )
        XCTAssertEqual(result.status, UltraQtRuntimeStatus.ok)
        return result.handle
    }

    @MainActor
    private static func makeWindow(
        _ root: UltraQtTabRootHandle?,
        token: UInt64,
        generation: UInt64
    ) -> UltraQtTabWindowHandle? {
        let result = UltraQtTabRuntime.windowCreate(
            root: root,
            windowToken: token,
            windowGeneration: generation
        )
        XCTAssertEqual(result.status, UltraQtRuntimeStatus.ok)
        return result.handle
    }

    @MainActor
    private static func makeTab(
        _ root: UltraQtTabRootHandle?,
        token: UInt64,
        generation: UInt64,
        title: String
    ) -> UltraQtTabHandle? {
        let result = UltraQtTabRuntime.tabCreate(
            root: root,
            tabToken: token,
            tabGeneration: generation,
            title: title
        )
        XCTAssertEqual(result.status, UltraQtRuntimeStatus.ok)
        return result.handle
    }

    @MainActor
    private static func cleanupHandles(
        root: inout UltraQtTabRootHandle?,
        window: inout UltraQtTabWindowHandle?,
        tabs: inout [UltraQtTabHandle?]
    ) {
        if let liveRoot = root {
            XCTAssertEqual(UltraQtTabRuntime.rootBeginTeardown(liveRoot), UltraQtRuntimeStatus.ok)
        }
        if let liveWindow = window {
            for tab in tabs.compactMap({ $0 }) {
                if UltraQtTabRuntime.tabIsAttached(tab).isAttached {
                    XCTAssertEqual(
                        UltraQtTabRuntime.windowRemove(liveWindow, tab: tab),
                        UltraQtRuntimeStatus.ok
                    )
                }
            }
        }
        for index in tabs.indices where tabs[index] != nil {
            XCTAssertEqual(UltraQtTabRuntime.tabDestroy(&tabs[index]), UltraQtRuntimeStatus.ok)
        }
        if window != nil {
            XCTAssertEqual(UltraQtTabRuntime.windowDestroy(&window), UltraQtRuntimeStatus.ok)
        }
        if root != nil {
            XCTAssertEqual(UltraQtTabRuntime.rootDestroy(&root), UltraQtRuntimeStatus.ok)
        }
    }

    @MainActor
    private static func showWaylandWindow(_ window: UltraQtTabWindowHandle) {
        XCTAssertEqual(UltraQtTabRuntime.windowShow(window), UltraQtRuntimeStatus.ok)
        let visibility = UltraQtTabRuntime.windowIsVisible(window)
        XCTAssertEqual(visibility.status, UltraQtRuntimeStatus.ok)
        XCTAssertTrue(visibility.isVisible)
    }
}

private func qtBridgeMarkerLines(_ output: String) -> [String] {
    output
        .split(whereSeparator: \.isNewline)
        .map(String.init)
        .filter { $0.contains("ULTRA_QT_MARKER") }
}

private func assertWaylandTabWindowShown(
    in markers: [String],
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let shown = markers.filter { $0.contains("ULTRA_QT_MARKER TAB_WINDOW_SHOWN") }
    XCTAssertEqual(shown.count, 1, "Expected one native QTabWidget show marker; saw \(markers)", file: file, line: line)
    XCTAssertTrue(
        shown.first?.contains("qt_platform=wayland") == true,
        "Expected the real Qt Wayland platform marker; saw \(shown)",
        file: file,
        line: line
    )
    XCTAssertTrue(shown.first?.contains("qt_top_levels=1") == true, "\(shown)", file: file, line: line)
    XCTAssertTrue(shown.first?.contains("qt_visible_top_levels=1") == true, "\(shown)", file: file, line: line)
}

private func assertCleanApplicationDestruction(
    in markers: [String],
    file: StaticString = #filePath,
    line: UInt = #line
) {
    guard let destroyed = markers.first(where: { $0.contains("ULTRA_QT_MARKER APP_DESTROYED") }) else {
        XCTFail("Missing QApplication destruction marker: \(markers)", file: file, line: line)
        return
    }
    XCTAssertTrue(destroyed.contains("app_creations=1"), destroyed, file: file, line: line)
    XCTAssertTrue(destroyed.contains("app_destructions=1"), destroyed, file: file, line: line)
    XCTAssertTrue(destroyed.contains("live_handles=0"), destroyed, file: file, line: line)
    XCTAssertTrue(destroyed.contains("qt_widgets=0"), destroyed, file: file, line: line)
    XCTAssertTrue(destroyed.contains("qt_top_levels=0"), destroyed, file: file, line: line)
    XCTAssertTrue(destroyed.contains("qt_visible_top_levels=0"), destroyed, file: file, line: line)
    XCTAssertTrue(destroyed.contains("qcore_instance=null"), destroyed, file: file, line: line)
}

private func qtBridgeEvidence(_ value: String) {
    FileHandle.standardError.write(Data((value + "\n").utf8))
}

#endif
