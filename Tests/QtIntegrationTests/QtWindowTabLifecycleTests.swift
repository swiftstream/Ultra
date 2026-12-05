#if os(Linux) && ULTRA_QT_TESTS

import Foundation
import Dispatch
import QtRuntimeBridge
import UltraQtRuntime
import XCTest
@testable import Ultra

@MainActor
private struct QWT04FixtureContent: AppBuilderContent {
    let appBuilderContent: AppBuilderItem
}

@MainActor
private final class QWT04FixtureApp: App {
    private let content: AppBuilderItem

    required init() {
        content = .none
        super.init()
    }

    init(content: AppBuilderItem) {
        self.content = content
        super.init()
    }

    @AppBuilder
    override var body: AppBuilderContent {
        QWT04FixtureContent(appBuilderContent: content)
    }
}

private struct QWT04Item: Identable {
    static var idKey: KeyPath<QWT04Item, Int> { \.id }
    let id: Int
}

private final class QWT04QuitRequestStatus: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var storedStatus: Int32?

    func complete(_ status: Int32) {
        lock.lock()
        storedStatus = status
        lock.unlock()
        semaphore.signal()
    }

    func wait() -> Int32? {
        guard semaphore.wait(timeout: .now() + 5) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return storedStatus
    }
}

private struct QWT04CollectionFixture {
    let windowId: UUID
    let source: State<[QWT04Item]>
    let layout: State<WindowTabLayout<Int>>
    let group: WindowTabGroup<Int>
    let app: QWT04FixtureApp
}

private struct QWT04PolicyObservation {
    let tabId: Int
    let callbackDepthStatus: Int32
    let callbackDepth: UInt32
    let rootTokenBefore: UInt64
    let rootTokenAfter: UInt64
    let runtimeGenerationBefore: UInt64
    let runtimeGenerationAfter: UInt64
    let desiredGenerationBefore: UInt64
    let desiredGenerationAfter: UInt64
    let eventSequence: UInt64
    let windowToken: UInt64?
    let windowGeneration: UInt64?
    let windowInstanceId: UInt64?
    let tabToken: UInt64?
    let tabGeneration: UInt64?
    let pageInstanceId: UInt64?
}

@MainActor
private final class QWT04PolicyTrace {
    var observations: [QWT04PolicyObservation] = []
}

final class QtWindowTabLifecycleTests: XCTestCase {
    private let childScenarioKey = "ULTRA_QWT04_LIFECYCLE_SCENARIO"
    @MainActor private static var scheduledQuitStatus: QWT04QuitRequestStatus?

    @MainActor
    private static func evaluatePolicy(
        group: WindowTabGroup<Int>,
        windowId: UUID,
        tabId: Int,
        trace: QWT04PolicyTrace,
        decision: () -> WindowTabCloseDecision
    ) -> WindowTabCloseDecision {
        let before = group._qtTestingSnapshot()
        let callbackDepth = UltraQtTabRuntime.rootCallbackDepth(before?.rootHandle)
        let result = decision()
        let after = group._qtTestingSnapshot()
        let window = before?.windows[windowId]
        let tab = before?.tabs[AnyHashable(tabId)]
        let observation = QWT04PolicyObservation(
            tabId: tabId,
            callbackDepthStatus: callbackDepth.status,
            callbackDepth: callbackDepth.depth,
            rootTokenBefore: before?.rootToken ?? 0,
            rootTokenAfter: after?.rootToken ?? 0,
            runtimeGenerationBefore: before?.runtimeGeneration ?? 0,
            runtimeGenerationAfter: after?.runtimeGeneration ?? 0,
            desiredGenerationBefore: before?.desiredGeneration ?? 0,
            desiredGenerationAfter: after?.desiredGeneration ?? 0,
            eventSequence: before?.lastCloseEventSequence ?? 0,
            windowToken: window?.token,
            windowGeneration: window?.generation,
            windowInstanceId: window?.nativeInstanceId,
            tabToken: tab?.token,
            tabGeneration: tab?.generation,
            pageInstanceId: tab?.pageInstanceId
        )
        trace.observations.append(observation)
        qwt04Evidence(
            "QWT04_POLICY tab=\(tabId) depth=\(observation.callbackDepth) "
                + "root=\(observation.rootTokenBefore)/\(observation.rootTokenAfter) "
                + "runtime=\(observation.runtimeGenerationBefore)/\(observation.runtimeGenerationAfter) "
                + "desired=\(observation.desiredGenerationBefore)/\(observation.desiredGenerationAfter) "
                + "event=\(observation.eventSequence) "
                + "window=\(observation.windowToken ?? 0):\(observation.windowGeneration ?? 0):\(observation.windowInstanceId ?? 0) "
                + "tab=\(observation.tabToken ?? 0):\(observation.tabGeneration ?? 0):\(observation.pageInstanceId ?? 0)"
        )
        return result
    }

    @MainActor
    private static func assertPolicyTrace(
        _ trace: QWT04PolicyTrace,
        tabIds: [Int],
        settledEvent: UltraQtTabEventSnapshot?,
        mutationExpected: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(trace.observations.map(\.tabId), tabIds, file: file, line: line)
        if mutationExpected, let first = trace.observations.first {
            XCTAssertNotEqual(first.desiredGenerationBefore, first.desiredGenerationAfter, file: file, line: line)
            for observation in trace.observations.dropFirst() {
                XCTAssertEqual(observation.desiredGenerationBefore, observation.desiredGenerationAfter, file: file, line: line)
            }
        } else {
            for observation in trace.observations {
                XCTAssertEqual(observation.desiredGenerationBefore, observation.desiredGenerationAfter, file: file, line: line)
            }
        }
        guard let settledEvent else {
            XCTFail("Policy close event did not reach a settlement", file: file, line: line)
            return
        }
        for observation in trace.observations {
            XCTAssertEqual(observation.callbackDepthStatus, UltraQtRuntimeStatus.ok, file: file, line: line)
            XCTAssertEqual(observation.callbackDepth, 1, file: file, line: line)
            XCTAssertGreaterThan(observation.rootTokenBefore, 0, file: file, line: line)
            XCTAssertEqual(observation.rootTokenAfter, observation.rootTokenBefore, file: file, line: line)
            XCTAssertGreaterThan(observation.runtimeGenerationBefore, 0, file: file, line: line)
            XCTAssertEqual(observation.runtimeGenerationAfter, observation.runtimeGenerationBefore, file: file, line: line)
            XCTAssertGreaterThan(observation.eventSequence, 0, file: file, line: line)
            XCTAssertEqual(observation.eventSequence, settledEvent.eventSequence, file: file, line: line)
            XCTAssertEqual(observation.windowToken, settledEvent.windowToken, file: file, line: line)
            XCTAssertEqual(observation.windowGeneration, settledEvent.windowGeneration, file: file, line: line)
            XCTAssertGreaterThan(observation.windowInstanceId ?? 0, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.tabToken ?? 0, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.tabGeneration ?? 0, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.pageInstanceId ?? 0, 0, file: file, line: line)
            if settledEvent.tabToken != 0 {
                XCTAssertEqual(observation.tabToken, settledEvent.tabToken, file: file, line: line)
                XCTAssertEqual(observation.tabGeneration, settledEvent.tabGeneration, file: file, line: line)
            }
        }
    }

    @MainActor
    private static func assertPolicyTraceWithoutSettlement(
        _ trace: QWT04PolicyTrace,
        tabIds: [Int],
        mutationExpected: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(trace.observations.map(\.tabId), tabIds, file: file, line: line)
        if mutationExpected, let first = trace.observations.first {
            XCTAssertNotEqual(first.desiredGenerationBefore, first.desiredGenerationAfter, file: file, line: line)
            for observation in trace.observations.dropFirst() {
                XCTAssertEqual(observation.desiredGenerationBefore, observation.desiredGenerationAfter, file: file, line: line)
            }
        } else {
            for observation in trace.observations {
                XCTAssertEqual(observation.desiredGenerationBefore, observation.desiredGenerationAfter, file: file, line: line)
            }
        }
        for observation in trace.observations {
            XCTAssertEqual(observation.callbackDepthStatus, UltraQtRuntimeStatus.ok, file: file, line: line)
            XCTAssertEqual(observation.callbackDepth, 1, file: file, line: line)
            XCTAssertGreaterThan(observation.rootTokenBefore, 0, file: file, line: line)
            XCTAssertEqual(observation.rootTokenAfter, observation.rootTokenBefore, file: file, line: line)
            XCTAssertGreaterThan(observation.runtimeGenerationBefore, 0, file: file, line: line)
            XCTAssertEqual(observation.runtimeGenerationAfter, observation.runtimeGenerationBefore, file: file, line: line)
            XCTAssertGreaterThan(observation.eventSequence, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.windowToken ?? 0, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.windowGeneration ?? 0, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.windowInstanceId ?? 0, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.tabToken ?? 0, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.tabGeneration ?? 0, 0, file: file, line: line)
            XCTAssertGreaterThan(observation.pageInstanceId ?? 0, 0, file: file, line: line)
        }
    }

    func testFreshProcessCloseScenarios() throws {
        guard ProcessInfo.processInfo.environment[childScenarioKey] == nil else { return }

        for scenario in ["A", "B", "C", "D", "E", "F", "G", "H", "I", "I2", "J", "N"] {
            let child = try runChildScenario(scenario)
            let markers = child.output.split(whereSeparator: \.isNewline).map(String.init)
                .filter { $0.contains("ULTRA_QT_MARKER") }
            qwt04Evidence("QWT04_CHILD scenario=\(scenario) exit=\(child.terminationStatus)")
            qwt04Evidence("QWT04_CHILD_RAW_BEGIN scenario=\(scenario)")
            qwt04Evidence(child.output)
            qwt04Evidence("QWT04_CHILD_RAW_END scenario=\(scenario)")
            XCTAssertEqual(child.terminationStatus, 0, "Q04-\(scenario) failed:\n\(child.output)")
            XCTAssertNotEqual(child.terminationStatus, 124, "Q04-\(scenario) watchdog fired")
            XCTAssertTrue(child.output.contains("QWT04_SCENARIO_COMPLETE=\(scenario)"), child.output)
            assertCleanQtDestroy(markers)
        }
    }

    func testScenarioRunner() {
        guard let scenario = ProcessInfo.processInfo.environment[childScenarioKey] else { return }
        MainActor.assumeIsolated {
            Self.scheduledQuitStatus = nil
            switch scenario {
            case "A": Self.runTabVeto(decision: .deny)
            case "B": Self.runTabVeto(decision: .handled)
            case "C": Self.runAllowedCollectionTabClose()
            case "D": Self.runWindowVetoes()
            case "E": Self.runAllowedWindowClose()
            case "F": Self.runSupersededWindowClose()
            case "G": Self.runRepeatedWindowClose()
            case "H": Self.runQueueFailure()
            case "I": Self.runEmptyWindowClose(stale: false)
            case "I2": Self.runEmptyWindowClose(stale: true)
            case "J": Self.runTerminalPendingClose()
            case "N": Self.runPolicyReentrancy()
            default: XCTFail("Unknown QWT-04 close scenario: \(scenario)")
            }
            if let status = Self.scheduledQuitStatus?.wait() {
                if ["E", "G", "I"].contains(scenario) {
                    XCTAssertTrue(
                        status == UltraQtRuntimeStatus.ok
                            || status == UltraQtRuntimeStatus.alreadyDestroyed,
                        "Expected an explicit quit or natural last-window exit, got status \(status)"
                    )
                } else {
                    XCTAssertEqual(status, UltraQtRuntimeStatus.ok)
                }
            } else {
                XCTFail("Timed out waiting for the QWT-04 close scenario quit request")
            }
        }
        qwt04Evidence("QWT04_SCENARIO_COMPLETE=\(scenario)")
    }

    private func runChildScenario(_ scenario: String) throws -> (terminationStatus: Int32, output: String) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultra-qwt04-close-child-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let stdoutURL = directory.appendingPathComponent("stdout.log")
        let stderrURL = directory.appendingPathComponent("stderr.log")
        guard FileManager.default.createFile(atPath: stdoutURL.path, contents: nil),
              FileManager.default.createFile(atPath: stderrURL.path, contents: nil) else {
            throw NSError(
                domain: "QtWindowTabLifecycleTests.SubprocessLog",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not create QWT-04 child logs"]
            )
        }
        let stdout = try FileHandle(forWritingTo: stdoutURL)
        let stderr = try FileHandle(forWritingTo: stderrURL)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/timeout")
        process.arguments = [
            "25s",
            URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path,
            "UltraQtIntegrationTests.QtWindowTabLifecycleTests/testScenarioRunner",
        ]
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        environment[childScenarioKey] = scenario
        environment["WAYLAND_DISPLAY"] = "wayland-0"
        environment["QT_QPA_PLATFORM"] = "wayland"
        process.environment = environment
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        try stdout.close()
        try stderr.close()
        let output = try String(contentsOf: stdoutURL, encoding: .utf8)
            + "\n"
            + String(contentsOf: stderrURL, encoding: .utf8)
        return (process.terminationStatus, output)
    }

    @MainActor
    private static func makeCollectionFixture(
        sourceIds: [Int],
        layoutIds: [Int],
        directTab: WindowTab<Int>? = nil
    ) -> QWT04CollectionFixture {
        let windowId = UUID()
        let source = State(wrappedValue: sourceIds.map(QWT04Item.init(id:)))
        let each = ForEach(source) { item in
            WindowTab(id: item.id).title("Tab \(item.id)")
        }
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [
                .init(id: windowId, tabIds: layoutIds, selectedTabId: layoutIds.first)
            ],
            activeWindowId: windowId
        ))
        let group: WindowTabGroup<Int>
        if let directTab {
            group = WindowTabGroup(layout) {
                each
                directTab
            }
        } else {
            group = WindowTabGroup(layout) { each }
        }
        let app = QWT04FixtureApp(content: group.appBuilderContent)
        return QWT04CollectionFixture(
            windowId: windowId,
            source: source,
            layout: layout,
            group: group,
            app: app
        )
    }

    @MainActor
    private static func runTabVeto(decision: WindowTabCloseDecision) {
        let fixture = makeCollectionFixture(sourceIds: [1, 2], layoutIds: [1, 2])
        var calls: [Int] = []
        var depths: [UInt32] = []
        let trace = QWT04PolicyTrace()
        _ = fixture.group.onCloseRequest { tabId, _ in
            calls.append(tabId)
            let snapshot = fixture.group._qtTestingSnapshot()
            depths.append(UltraQtTabRuntime.rootCallbackDepth(snapshot?.rootHandle).depth)
            return Self.evaluatePolicy(
                group: fixture.group,
                windowId: fixture.windowId,
                tabId: tabId,
                trace: trace
            ) { tabId == 1 ? decision : .allow }
        }
        var initialWindow: _QtWindowTabGroupTestingSnapshot.Window?
        fixture.app._beforeExecForTesting = {
            let snapshot = fixture.group._qtTestingSnapshot()
            initialWindow = snapshot?.windows[fixture.windowId]
            guard let window = initialWindow, let handle = window.handle else {
                return XCTFail("Missing Q04-\(decision) tab-close window")
            }
            XCTAssertEqual(ultra_qt_tab_window_close_tab_for_testing(handle, 0), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(calls, [1])
            XCTAssertEqual(depths, [1])
            XCTAssertEqual(fixture.group._qtPendingNativeClosePlanCountForTesting, 0)
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2])
            XCTAssertEqual(fixture.group._qtRegisteredTabIdsForTesting, [1, 2].map(AnyHashable.init))
            let beforeSettlement = fixture.group._qtTestingSnapshot()
            XCTAssertGreaterThan(beforeSettlement?.lastCloseEventSequence ?? 0, 0)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1])
            XCTAssertEqual(beforeSettlement?.windows[fixture.windowId]?.nativeTabIds, [1, 2].map(AnyHashable.init))
            XCTAssertEqual(beforeSettlement?.tabs[1]?.pageInstanceId, snapshot?.tabs[1]?.pageInstanceId)
            requestQuit()
        }
        fixture.app._afterExecForTesting = {
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2])
            XCTAssertEqual(fixture.group._qtRegisteredTabIdsForTesting, [1, 2].map(AnyHashable.init))
            let settled = fixture.group._qtTakeSettledNativeObservationsForTesting()
            let closeEvents = settled.filter { $0.kind == .closeRequested }
            XCTAssertEqual(closeEvents.count, 1)
            Self.assertPolicyTrace(trace, tabIds: [1], settledEvent: closeEvents.first)
            XCTAssertTrue(fixture.group._qtTakeSettlementCallbackDepthsForTesting().allSatisfy { $0 == 0 })
            let final = fixture.group._qtTestingSnapshot()
            XCTAssertEqual(final?.windows[fixture.windowId]?.nativeInstanceId, initialWindow?.nativeInstanceId)
            XCTAssertEqual(final?.retiredTabCounts[1], nil)
            XCTAssertEqual(final?.retiredWindowCounts[fixture.windowId], nil)
            XCTAssertEqual(calls, [1])
        }
        XCTAssertEqual(fixture.app.run(), 0)
    }

    @MainActor
    private static func runAllowedCollectionTabClose() {
        let fixture = makeCollectionFixture(sourceIds: [1, 2], layoutIds: [1, 2])
        var calls: [Int] = []
        var policyDepths: [UInt32] = []
        let trace = QWT04PolicyTrace()
        _ = fixture.group.onCloseRequest { tabId, _ in
            calls.append(tabId)
            policyDepths.append(UltraQtTabRuntime.rootCallbackDepth(
                fixture.group._qtTestingSnapshot()?.rootHandle
            ).depth)
            return Self.evaluatePolicy(
                group: fixture.group,
                windowId: fixture.windowId,
                tabId: tabId,
                trace: trace
            ) { .allow }
        }
        var initialWindow: _QtWindowTabGroupTestingSnapshot.Window?
        var unaffectedPage: UInt64?
        fixture.app._beforeExecForTesting = {
            let initial = fixture.group._qtTestingSnapshot()
            initialWindow = initial?.windows[fixture.windowId]
            unaffectedPage = initial?.tabs[2]?.pageInstanceId
            guard let handle = initialWindow?.handle else { return XCTFail("Missing Q04-C window") }
            XCTAssertEqual(ultra_qt_tab_window_close_tab_for_testing(handle, 0), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(calls, [1])
            XCTAssertEqual(policyDepths, [1])
            XCTAssertEqual(fixture.group._qtPendingNativeClosePlanCountForTesting, 1)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1])
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2], "Source removal waits for queued Phase B")
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2])
            XCTAssertEqual(fixture.group._qtTestingSnapshot()?.windows[fixture.windowId]?.nativeInstanceId, initialWindow?.nativeInstanceId)
            XCTAssertEqual(fixture.group._qtTestingSnapshot()?.tabs[1]?.pageInstanceId, initial?.tabs[1]?.pageInstanceId)
            requestQuit()
        }
        fixture.app._afterExecForTesting = {
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [2])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [2])
            XCTAssertEqual(fixture.group._qtRegisteredTabIdsForTesting, [2].map(AnyHashable.init))
            let final = fixture.group._qtTestingSnapshot()
            XCTAssertEqual(final?.windows[fixture.windowId]?.nativeTabIds, [AnyHashable(2)])
            XCTAssertEqual(final?.windows[fixture.windowId]?.nativeInstanceId, initialWindow?.nativeInstanceId)
            XCTAssertEqual(final?.tabs[2]?.pageInstanceId, unaffectedPage)
            XCTAssertEqual(final?.retiredTabCounts[1], 1)
            XCTAssertNil(final?.retiredWindowCounts[fixture.windowId])
            XCTAssertEqual(calls, [1])
            let settled = fixture.group._qtTakeSettledNativeObservationsForTesting()
            let closeEvents = settled.filter { $0.kind == .closeRequested }
            XCTAssertEqual(closeEvents.count, 1)
            Self.assertPolicyTrace(trace, tabIds: [1], settledEvent: closeEvents.first)
            XCTAssertTrue(settled.allSatisfy { $0.eventSequence > 0 })
            XCTAssertTrue(fixture.group._qtTakeSettlementCallbackDepthsForTesting().allSatisfy { $0 == 0 })
        }
        XCTAssertEqual(fixture.app.run(), 0)
    }

    @MainActor
    private static func runWindowVetoes() {
        let fixture = makeCollectionFixture(sourceIds: [1, 2, 3], layoutIds: [1, 2, 3])
        var calls: [Int] = []
        var policyDepths: [UInt32] = []
        let trace = QWT04PolicyTrace()
        _ = fixture.group.onCloseRequest { tabId, _ in
            calls.append(tabId)
            policyDepths.append(UltraQtTabRuntime.rootCallbackDepth(
                fixture.group._qtTestingSnapshot()?.rootHandle
            ).depth)
            return Self.evaluatePolicy(
                group: fixture.group,
                windowId: fixture.windowId,
                tabId: tabId,
                trace: trace
            ) {
                switch tabId {
                case 1: return .deny
                case 2: return .handled
                default: return .allow
                }
            }
        }
        var initialWindow: _QtWindowTabGroupTestingSnapshot.Window?
        fixture.app._beforeExecForTesting = {
            initialWindow = fixture.group._qtTestingSnapshot()?.windows[fixture.windowId]
            guard let window = initialWindow, let handle = window.handle else {
                return XCTFail("Missing Q04-D window")
            }
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(calls, [1, 2, 3], "Window preflight evaluates every tab in logical order")
            XCTAssertEqual(policyDepths, [1, 1, 1])
            XCTAssertEqual(fixture.group._qtPendingNativeClosePlanCountForTesting, 0)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1, 2, 3])
            XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose, true)
            XCTAssertTrue(UltraQtTabRuntime.windowIsVisible(handle).isVisible)
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2, 3])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2, 3])
            requestQuit()
        }
        fixture.app._afterExecForTesting = {
            XCTAssertEqual(calls, [1, 2, 3])
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2, 3])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2, 3])
            let final = fixture.group._qtTestingSnapshot()
            XCTAssertEqual(final?.windows[fixture.windowId]?.nativeInstanceId, initialWindow?.nativeInstanceId)
            XCTAssertEqual(final?.windows[fixture.windowId]?.isVisible, true)
            XCTAssertEqual(final?.windows[fixture.windowId]?.hasPendingClose, false)
            XCTAssertTrue(final?.retiredTabCounts.isEmpty == true)
            XCTAssertTrue(final?.retiredWindowCounts.isEmpty == true)
            let settled = fixture.group._qtTakeSettledNativeObservationsForTesting()
            let closeEvents = settled.filter { $0.kind == .windowCloseRequested }
            XCTAssertEqual(closeEvents.count, 1)
            Self.assertPolicyTrace(trace, tabIds: [1, 2, 3], settledEvent: closeEvents.first)
            XCTAssertTrue(fixture.group._qtTakeSettlementCallbackDepthsForTesting().allSatisfy { $0 == 0 })
        }
        XCTAssertEqual(fixture.app.run(), 0)
    }

    @MainActor
    private static func runAllowedWindowClose() {
        let fixture = makeCollectionFixture(
            sourceIds: [1, 2],
            layoutIds: [1, 2, 3],
            directTab: WindowTab(id: 3).title("Direct")
        )
        var calls: [Int] = []
        var policyDepths: [UInt32] = []
        let trace = QWT04PolicyTrace()
        _ = fixture.group.onCloseRequest { tabId, _ in
            calls.append(tabId)
            policyDepths.append(UltraQtTabRuntime.rootCallbackDepth(
                fixture.group._qtTestingSnapshot()?.rootHandle
            ).depth)
            return Self.evaluatePolicy(
                group: fixture.group,
                windowId: fixture.windowId,
                tabId: tabId,
                trace: trace
            ) { .allow }
        }
        var initialWindow: _QtWindowTabGroupTestingSnapshot.Window?
        fixture.app._beforeExecForTesting = {
            let initial = fixture.group._qtTestingSnapshot()
            initialWindow = initial?.windows[fixture.windowId]
            guard let window = initialWindow, let handle = window.handle else {
                return XCTFail("Missing Q04-E window")
            }
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(calls, [1, 2, 3])
            XCTAssertEqual(policyDepths, [1, 1, 1])
            XCTAssertEqual(fixture.group._qtPendingNativeClosePlanCountForTesting, 1)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1, 2, 3])
            XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose, true)
            XCTAssertTrue(UltraQtTabRuntime.windowIsVisible(handle).isVisible, "External QCloseEvent remains held")
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2, 3])
            XCTAssertEqual(fixture.group._qtRegisteredTabIdsForTesting, [1, 2, 3].map(AnyHashable.init))
            XCTAssertTrue(initial?.retiredTabCounts.isEmpty == true)
            XCTAssertTrue(initial?.retiredWindowCounts.isEmpty == true)
            requestQuit()
        }
        fixture.app._afterExecForTesting = {
            XCTAssertTrue(fixture.source.wrappedValue.isEmpty)
            XCTAssertTrue(fixture.layout.wrappedValue.windows.isEmpty)
            XCTAssertTrue(fixture.group._qtRegisteredTabIdsForTesting.isEmpty)
            let final = fixture.group._qtTestingSnapshot()
            XCTAssertNil(final?.windows[fixture.windowId])
            XCTAssertEqual(final?.retiredTabCounts[1], 1)
            XCTAssertEqual(final?.retiredTabCounts[2], 1)
            XCTAssertEqual(final?.retiredTabCounts[3], 1)
            XCTAssertEqual(final?.retiredWindowCounts[fixture.windowId], 1)
            XCTAssertEqual(calls, [1, 2, 3])
            let settled = fixture.group._qtTakeSettledNativeObservationsForTesting()
            let closeEvents = settled.filter { $0.kind == .windowCloseRequested }
            XCTAssertEqual(closeEvents.count, 1)
            Self.assertPolicyTrace(trace, tabIds: [1, 2, 3], settledEvent: closeEvents.first)
            XCTAssertTrue(settled.allSatisfy { $0.eventSequence > 0 })
            XCTAssertTrue(fixture.group._qtTakeSettlementCallbackDepthsForTesting().allSatisfy { $0 == 0 })
        }
        XCTAssertEqual(fixture.app.run(), 0)
    }

    @MainActor
    private static func runSupersededWindowClose() {
        let fixture = makeCollectionFixture(sourceIds: [1, 2], layoutIds: [1, 2])
        let trace = QWT04PolicyTrace()
        _ = fixture.group.onCloseRequest { tabId, windowId in
            Self.evaluatePolicy(group: fixture.group, windowId: windowId, tabId: tabId, trace: trace) { .allow }
        }
        var initialWindow: _QtWindowTabGroupTestingSnapshot.Window?
        var initialDesiredGeneration: UInt64 = 0
        fixture.app._beforeExecForTesting = {
            let initial = fixture.group._qtTestingSnapshot()
            initialWindow = initial?.windows[fixture.windowId]
            initialDesiredGeneration = initial?.desiredGeneration ?? 0
            guard let window = initialWindow, let handle = window.handle else {
                return XCTFail("Missing Q04-F window")
            }
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1, 2])
            XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose, true)
            let nextLayout = WindowTabLayout<Int>(
                windows: [.init(id: fixture.windowId, tabIds: [1, 2], selectedTabId: 2)],
                activeWindowId: fixture.windowId
            )
            fixture.layout.wrappedValue = nextLayout
            XCTAssertNotEqual(fixture.group._qtTestingSnapshot()?.desiredGeneration, initialDesiredGeneration)
            XCTAssertEqual(fixture.group._qtTestingSnapshot()?.windows[fixture.windowId]?.nativeInstanceId, initialWindow?.nativeInstanceId)
            XCTAssertEqual(fixture.group._qtTestingSnapshot()?.windows[fixture.windowId]?.isVisible, true)
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2])
            requestQuit()
        }
        fixture.app._afterExecForTesting = {
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2])
            let final = fixture.group._qtTestingSnapshot()
            XCTAssertEqual(final?.windows[fixture.windowId]?.nativeInstanceId, initialWindow?.nativeInstanceId)
            XCTAssertEqual(final?.windows[fixture.windowId]?.isVisible, true)
            XCTAssertEqual(final?.windows[fixture.windowId]?.hasPendingClose, false)
            XCTAssertTrue(final?.retiredTabCounts.isEmpty == true)
            XCTAssertTrue(final?.retiredWindowCounts.isEmpty == true)
            let closeEvents = fixture.group._qtTakeSettledNativeObservationsForTesting()
                .filter { $0.kind == .windowCloseRequested }
            XCTAssertEqual(closeEvents.count, 1)
            Self.assertPolicyTrace(trace, tabIds: [1, 2], settledEvent: closeEvents.first)
            XCTAssertTrue(fixture.group._qtTakeSettlementCallbackDepthsForTesting().allSatisfy { $0 == 0 })
        }
        XCTAssertEqual(fixture.app.run(), 0)
    }

    @MainActor
    private static func runRepeatedWindowClose() {
        let fixture = makeCollectionFixture(sourceIds: [1], layoutIds: [1])
        var calls = 0
        let trace = QWT04PolicyTrace()
        _ = fixture.group.onCloseRequest { tabId, windowId in
            calls += 1
            return Self.evaluatePolicy(group: fixture.group, windowId: windowId, tabId: tabId, trace: trace) { .allow }
        }
        fixture.app._beforeExecForTesting = {
            guard let handle = fixture.group._qtTestingSnapshot()?.windows[fixture.windowId]?.handle else {
                return XCTFail("Missing Q04-G window")
            }
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(fixture.group._qtPendingNativeClosePlanCountForTesting, 1)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1])
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1])
            requestQuit()
        }
        fixture.app._afterExecForTesting = {
            XCTAssertEqual(calls, 1)
            XCTAssertTrue(fixture.source.wrappedValue.isEmpty)
            XCTAssertTrue(fixture.layout.wrappedValue.windows.isEmpty)
            let final = fixture.group._qtTestingSnapshot()
            XCTAssertEqual(final?.retiredTabCounts[1], 1)
            XCTAssertEqual(final?.retiredWindowCounts[fixture.windowId], 1)
            let closeEvents = fixture.group._qtTakeSettledNativeObservationsForTesting()
                .filter { $0.kind == .windowCloseRequested }
            XCTAssertEqual(closeEvents.count, 1)
            Self.assertPolicyTrace(trace, tabIds: [1], settledEvent: closeEvents.first)
            XCTAssertTrue(fixture.group._qtTakeSettlementCallbackDepthsForTesting().allSatisfy { $0 == 0 })
        }
        XCTAssertEqual(fixture.app.run(), 0)
    }

    @MainActor
    private static func runQueueFailure() {
        let fixture = makeCollectionFixture(sourceIds: [1], layoutIds: [1])
        var calls = 0
        let trace = QWT04PolicyTrace()
        _ = fixture.group.onCloseRequest { tabId, windowId in
            calls += 1
            return Self.evaluatePolicy(group: fixture.group, windowId: windowId, tabId: tabId, trace: trace) { .allow }
        }
        fixture.app._beforeExecForTesting = {
            guard let snapshot = fixture.group._qtTestingSnapshot(),
                  let root = snapshot.rootHandle,
                  let window = snapshot.windows[fixture.windowId],
                  let handle = window.handle else {
                return XCTFail("Missing Q04-H bridge handles")
            }
            XCTAssertEqual(UltraQtTabRuntime.rootFailNextSettlementForTesting(root), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(fixture.group._qtPendingNativeClosePlanCountForTesting, 0)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1])
            XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose, false)
            XCTAssertTrue(UltraQtTabRuntime.windowIsVisible(handle).isVisible)
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1])
            requestQuit()
        }
        fixture.app._afterExecForTesting = {
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1])
            XCTAssertEqual(fixture.group._qtRegisteredTabIdsForTesting, [1].map(AnyHashable.init))
            let final = fixture.group._qtTestingSnapshot()
            XCTAssertEqual(final?.windows[fixture.windowId]?.isVisible, true)
            XCTAssertEqual(final?.windows[fixture.windowId]?.hasPendingClose, false)
            XCTAssertTrue(final?.retiredTabCounts.isEmpty == true)
            XCTAssertTrue(final?.retiredWindowCounts.isEmpty == true)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1])
            XCTAssertTrue(fixture.group._qtTakeSettledNativeObservationsForTesting()
                .allSatisfy { $0.kind != .windowCloseRequested })
            XCTAssertTrue(fixture.group._qtTakeSettlementCallbackDepthsForTesting().isEmpty)
        }
        XCTAssertEqual(fixture.app.run(), 0)
    }

    @MainActor
    private static func runEmptyWindowClose(stale: Bool) {
        let firstId = UUID()
        let secondId = UUID()
        let windows = stale
            ? [
                WindowTabLayout<Int>.Window(id: firstId, tabIds: [], selectedTabId: nil),
                WindowTabLayout<Int>.Window(id: secondId, tabIds: [], selectedTabId: nil),
            ]
            : [WindowTabLayout<Int>.Window(id: firstId, tabIds: [], selectedTabId: nil)]
        let layout = State(wrappedValue: WindowTabLayout(windows: windows, activeWindowId: firstId))
        let group = WindowTabGroup(layout) {}
        let app = QWT04FixtureApp(content: group.appBuilderContent)
        var policyCalls = 0
        _ = group.onCloseRequest { _, _ in
            policyCalls += 1
            return .allow
        }
        var firstWindow: _QtWindowTabGroupTestingSnapshot.Window?
        var closeEventSequence: UInt64 = 0
        app._beforeExecForTesting = {
            let snapshot = group._qtTestingSnapshot()
            firstWindow = snapshot?.windows[firstId]
            guard let handle = firstWindow?.handle else { return XCTFail("Missing Q04-I empty window") }
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            closeEventSequence = group._qtTestingSnapshot()?.lastCloseEventSequence ?? 0
            XCTAssertGreaterThan(closeEventSequence, 0)
            XCTAssertEqual(policyCalls, 0, "An empty logical window has no tab policies")
            XCTAssertEqual(group._qtPendingNativeClosePlanCountForTesting, 1)
            XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose, true)
            XCTAssertTrue(UltraQtTabRuntime.windowIsVisible(handle).isVisible)
            if stale {
                layout.wrappedValue = WindowTabLayout(windows: windows, activeWindowId: secondId)
                XCTAssertEqual(group._qtTestingSnapshot()?.windows[firstId]?.nativeInstanceId, firstWindow?.nativeInstanceId)
                XCTAssertTrue(group._qtTestingSnapshot()?.windows[firstId]?.isVisible == true)
            }
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(policyCalls, 0)
            let closeEvents = group._qtTakeSettledNativeObservationsForTesting()
                .filter { $0.kind == .windowCloseRequested }
            XCTAssertEqual(closeEvents.count, 1)
            XCTAssertEqual(closeEvents.first?.eventSequence, closeEventSequence)
            XCTAssertEqual(closeEvents.first?.windowToken, firstWindow?.token)
            XCTAssertEqual(closeEvents.first?.windowGeneration, firstWindow?.generation)
            let final = group._qtTestingSnapshot()
            if stale {
                XCTAssertEqual(layout.wrappedValue.windows.map(\.id), [firstId, secondId])
                XCTAssertEqual(final?.windows[firstId]?.nativeInstanceId, firstWindow?.nativeInstanceId)
                XCTAssertEqual(final?.windows[firstId]?.isVisible, true)
                XCTAssertEqual(final?.windows[firstId]?.hasPendingClose, false)
                XCTAssertTrue(final?.retiredWindowCounts.isEmpty == true)
            } else {
                XCTAssertTrue(layout.wrappedValue.windows.isEmpty)
                XCTAssertNil(final?.windows[firstId])
                XCTAssertEqual(final?.retiredWindowCounts[firstId], 1)
            }
            XCTAssertTrue(group._qtTakeSettlementCallbackDepthsForTesting().allSatisfy { $0 == 0 })
        }
        XCTAssertEqual(app.run(), 0)
    }

    @MainActor
    private static func runTerminalPendingClose() {
        let fixture = makeCollectionFixture(sourceIds: [1, 2], layoutIds: [1, 2])
        var calls: [Int] = []
        let trace = QWT04PolicyTrace()
        _ = fixture.group.onCloseRequest { tabId, _ in
            calls.append(tabId)
            return Self.evaluatePolicy(
                group: fixture.group,
                windowId: fixture.windowId,
                tabId: tabId,
                trace: trace
            ) { .allow }
        }
        var closeEventSequence: UInt64 = 0
        fixture.app._beforeExecForTesting = {
            guard let window = fixture.group._qtTestingSnapshot()?.windows[fixture.windowId],
                  let handle = window.handle else {
                return XCTFail("Missing Q04-J window")
            }
            XCTAssertTrue(window.isVisible == true)
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            closeEventSequence = fixture.group._qtTestingSnapshot()?.lastCloseEventSequence ?? 0
            XCTAssertGreaterThan(closeEventSequence, 0)
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1, 2])
            XCTAssertEqual(fixture.group._qtPendingNativeClosePlanCountForTesting, 1)
            XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose, true)
            XCTAssertEqual(fixture.group._qtTestingSnapshot()?.windows[fixture.windowId]?.nativeInstanceId, window.nativeInstanceId)
            XCTAssertTrue(fixture.group._qtTestingSnapshot()?.windows[fixture.windowId]?.isVisible == true)
            XCTAssertEqual(fixture.group._qtTeardownRuntime(), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(fixture.group._qtPendingNativeClosePlanCountForTesting, 0)
            XCTAssertNil(fixture.group._qtTestingSnapshot(), "Terminal teardown must disconnect the runtime")
            XCTAssertEqual(trace.observations.first?.eventSequence, closeEventSequence)
            XCTAssertTrue(trace.observations.allSatisfy { $0.eventSequence == closeEventSequence })
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2])
            requestQuit()
        }
        fixture.app._afterExecForTesting = {
            XCTAssertEqual(calls, [1, 2])
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [1, 2])
            XCTAssertEqual(fixture.layout.wrappedValue.windows[0].tabIds, [1, 2])
            XCTAssertNil(fixture.group._qtTestingSnapshot())
        }
        XCTAssertEqual(fixture.app.run(), 0)
    }

    @MainActor
    private static func runPolicyReentrancy() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let source = State(wrappedValue: [QWT04Item(id: 1), QWT04Item(id: 2)])
        let permission = State(wrappedValue: true)
        let secondTab = WindowTab(id: 2).canClose(permission)
        let each = ForEach(source) { item in
            item.id == 2 ? secondTab : WindowTab(id: item.id)
        }
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [
                .init(id: firstWindowId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: secondWindowId, tabIds: [], selectedTabId: nil),
            ],
            activeWindowId: firstWindowId
        ))
        let group = WindowTabGroup(layout) { each }
        let app = QWT04FixtureApp(content: group.appBuilderContent)
        var calls: [Int] = []
        var depths: [UInt32] = []
        var mutated = false
        let trace = QWT04PolicyTrace()
        _ = group.onCloseRequest { tabId, _ in
            calls.append(tabId)
            depths.append(UltraQtTabRuntime.rootCallbackDepth(group._qtTestingSnapshot()?.rootHandle).depth)
            return Self.evaluatePolicy(group: group, windowId: firstWindowId, tabId: tabId, trace: trace) {
                if tabId == 1 && !mutated {
                    mutated = true
                    source.wrappedValue = Array(source.wrappedValue.reversed())
                    layout.wrappedValue = WindowTabLayout(
                        windows: [
                            .init(id: firstWindowId, tabIds: [2, 1], selectedTabId: 2),
                            .init(id: secondWindowId, tabIds: [], selectedTabId: nil),
                        ],
                        activeWindowId: secondWindowId
                    )
                    permission.wrappedValue = false
                }
                return .allow
            }
        }
        app._beforeExecForTesting = {
            guard let handle = group._qtTestingSnapshot()?.windows[firstWindowId]?.handle else {
                return XCTFail("Missing Q04-N window")
            }
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(calls, [1, 2], "Reentrant mutation must not short-circuit the captured policy pass")
            XCTAssertEqual(depths, [1, 1])
            Self.assertPolicyTraceWithoutSettlement(trace, tabIds: [1, 2], mutationExpected: true)
            XCTAssertEqual(group._qtPendingNativeClosePlanCountForTesting, 0)
            XCTAssertEqual(source.wrappedValue.map(\.id), [2, 1])
            XCTAssertEqual(layout.wrappedValue.windows[0].tabIds, [2, 1])
            XCTAssertEqual(layout.wrappedValue.activeWindowId, secondWindowId)
            XCTAssertFalse(secondTab.closeAllowed)
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(calls, [1, 2])
            XCTAssertEqual(source.wrappedValue.map(\.id), [2, 1])
            XCTAssertEqual(layout.wrappedValue.windows[0].tabIds, [2, 1])
            let final = group._qtTestingSnapshot()
            // The desired id was asserted before app.exec above. A valid
            // native activation during the event loop may then update it.
            let activations = group._qtTakeSettledNativeActivationObservationsForTesting()
            if let activation = activations.last {
                XCTAssertEqual(activation.kind, .windowActivated)
                guard let activatedWindow = final?.windows.values.first(where: {
                    $0.token == activation.windowToken && $0.generation == activation.windowGeneration
                }) else {
                    return XCTFail("Q04-N native activation did not resolve to a current window")
                }
                XCTAssertEqual(layout.wrappedValue.activeWindowId, activatedWindow.logicalId)
            } else {
                XCTAssertEqual(layout.wrappedValue.activeWindowId, secondWindowId)
            }
            XCTAssertEqual(final?.windows[firstWindowId]?.nativeTabIds, [2, 1].map(AnyHashable.init))
            XCTAssertEqual(final?.windows[firstWindowId]?.isVisible, true)
            XCTAssertTrue(final?.retiredTabCounts.isEmpty == true)
            XCTAssertTrue(final?.retiredWindowCounts.isEmpty == true)
            let closeEvents = group._qtTakeSettledNativeObservationsForTesting()
                .filter { $0.kind == .windowCloseRequested }
            XCTAssertEqual(closeEvents.count, 1)
            Self.assertPolicyTrace(trace, tabIds: [1, 2], settledEvent: closeEvents.first, mutationExpected: true)
            XCTAssertTrue(group._qtTakeSettlementCallbackDepthsForTesting().allSatisfy { $0 == 0 })
        }
        XCTAssertEqual(app.run(), 0)
    }

    @MainActor
    private static func requestQuit() {
        let status = QWT04QuitRequestStatus()
        scheduledQuitStatus = status
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.25)
            status.complete(UltraQtRuntimeFoundation.appRequestQuit())
        }
    }
}

private func assertCleanQtDestroy(
    _ markers: [String],
    file: StaticString = #filePath,
    line: UInt = #line
) {
    guard let marker = markers.first(where: { $0.contains("ULTRA_QT_MARKER APP_DESTROYED") }) else {
        XCTFail("Missing QApplication destruction marker: \(markers)", file: file, line: line)
        return
    }
    XCTAssertTrue(marker.contains("live_handles=0"), marker, file: file, line: line)
    XCTAssertTrue(marker.contains("qt_widgets=0"), marker, file: file, line: line)
    XCTAssertTrue(marker.contains("qt_top_levels=0"), marker, file: file, line: line)
    XCTAssertTrue(marker.contains("qcore_instance=null"), marker, file: file, line: line)
}

private func qwt04Evidence(_ value: String) {
    FileHandle.standardError.write(Data((value + "\n").utf8))
}

private struct QWT04DynamicProfile: Identable {
    static var idKey: KeyPath<QWT04DynamicProfile, Int> { \.id }
    let id: Int
    let nestedItems: State<[QWT04Item]>

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }
}

private struct QWT04DynamicProfileRoot: Identable {
    static var idKey: KeyPath<QWT04DynamicProfileRoot, Int> { \.id }
    let id: Int
    let tabId: Int
}

private struct QWT04DynamicGroupFixture {
    let windowId: UUID
    let source: State<[QWT04Item]>
    let layout: State<WindowTabLayout<Int>>
    let group: WindowTabGroup<Int>
}

extension QtWindowTabLifecycleTests {
    private var dynamicChildScenarioKey: String { "ULTRA_QWT04_DYNAMIC_ROOT_SCENARIO" }

    func testFreshProcessDynamicRootScenarios() throws {
        guard ProcessInfo.processInfo.environment[dynamicChildScenarioKey] == nil else { return }

        for scenario in ["K", "L", "M", "O"] {
            let child = try runDynamicChildScenario(scenario)
            let markers = child.output.split(whereSeparator: \.isNewline).map(String.init)
                .filter { $0.contains("ULTRA_QT_MARKER") }
            qwt04Evidence("QWT04_CHILD scenario=\(scenario) exit=\(child.terminationStatus)")
            qwt04Evidence("QWT04_CHILD_RAW_BEGIN scenario=\(scenario)")
            qwt04Evidence(child.output)
            qwt04Evidence("QWT04_CHILD_RAW_END scenario=\(scenario)")
            XCTAssertEqual(child.terminationStatus, 0, "Q04-\(scenario) failed:\n\(child.output)")
            XCTAssertNotEqual(child.terminationStatus, 124, "Q04-\(scenario) watchdog fired")
            XCTAssertTrue(child.output.contains("QWT04_SCENARIO_COMPLETE=\(scenario)"), child.output)
            assertCleanQtDestroy(markers)
        }
    }

    func testDynamicScenarioRunner() {
        guard let scenario = ProcessInfo.processInfo.environment[dynamicChildScenarioKey] else { return }
        MainActor.assumeIsolated {
            Self.scheduledQuitStatus = nil
            switch scenario {
            case "K": Self.runDynamicWelcomeProfileWelcome()
            case "L": Self.runNestedDynamicRemoveReinsert()
            case "M": Self.runDynamicPendingCloseRemoval()
            case "O": Self.runDynamicAppShutdownStress()
            default: XCTFail("Unknown QWT-04 dynamic root scenario: \(scenario)")
            }
            if let status = Self.scheduledQuitStatus?.wait() {
                XCTAssertEqual(status, UltraQtRuntimeStatus.ok)
            } else {
                XCTFail("Timed out waiting for the QWT-04 dynamic root quit request")
            }
        }
        qwt04Evidence("QWT04_SCENARIO_COMPLETE=\(scenario)")
    }

    private func runDynamicChildScenario(
        _ scenario: String
    ) throws -> (terminationStatus: Int32, output: String) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultra-qwt04-dynamic-child-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let stdoutURL = directory.appendingPathComponent("stdout.log")
        let stderrURL = directory.appendingPathComponent("stderr.log")
        guard FileManager.default.createFile(atPath: stdoutURL.path, contents: nil),
              FileManager.default.createFile(atPath: stderrURL.path, contents: nil) else {
            throw NSError(
                domain: "QtWindowTabLifecycleTests.DynamicSubprocessLog",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not create QWT-04 dynamic child logs"]
            )
        }
        let stdout = try FileHandle(forWritingTo: stdoutURL)
        let stderr = try FileHandle(forWritingTo: stderrURL)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/timeout")
        process.arguments = [
            "25s",
            URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path,
            "UltraQtIntegrationTests.QtWindowTabLifecycleTests/testDynamicScenarioRunner",
        ]
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        environment[dynamicChildScenarioKey] = scenario
        environment["WAYLAND_DISPLAY"] = "wayland-0"
        environment["QT_QPA_PLATFORM"] = "wayland"
        process.environment = environment
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        try stdout.close()
        try stderr.close()
        let output = try String(contentsOf: stdoutURL, encoding: .utf8)
            + "\n"
            + String(contentsOf: stderrURL, encoding: .utf8)
        return (process.terminationStatus, output)
    }

    @MainActor
    private static func makeDynamicGroupFixture(tabId: Int) -> QWT04DynamicGroupFixture {
        let windowId = UUID()
        let source = State(wrappedValue: [QWT04Item(id: tabId)])
        let each = ForEach(source) { item in
            WindowTab(id: item.id).title("Dynamic \(item.id)")
        }
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [.init(id: windowId, tabIds: [tabId], selectedTabId: tabId)],
            activeWindowId: windowId
        ))
        return QWT04DynamicGroupFixture(
            windowId: windowId,
            source: source,
            layout: layout,
            group: WindowTabGroup(layout) { each }
        )
    }

    @MainActor
    private static func collectionIdentity<Item: Identable>(of each: ForEach<Item>) -> ObjectIdentifier {
        guard let collection = each._appBuilderForEachCollection else {
            preconditionFailure("Expected an AppBuilder ForEach runtime collection")
        }
        return ObjectIdentifier(collection)
    }

    @MainActor
    private static func runDynamicWelcomeProfileWelcome() {
        let profileSource = State(wrappedValue: [QWT04DynamicProfileRoot]())
        let welcome = Window().title("QWT04 welcome")
        var groups: [WindowTabGroup<Int>] = []
        let each = ForEach(profileSource, content: { profile in
            let fixture = makeDynamicGroupFixture(tabId: profile.tabId)
            let _ = groups.append(fixture.group)
            fixture.group
        }, empty: {
            welcome
        })
        let collectionId = collectionIdentity(of: each)
        let app = QWT04FixtureApp(content: AppBuilder.buildExpression(each).appBuilderContent)
        var events: [(String, ObjectIdentifier?, App._QtAppBuilderRootsSnapshotForTesting)] = []
        var initialGeneration: UUID?
        var initialRevision: UInt64 = 0
        var groupRootToken: UInt64 = 0
        var groupRuntimeGeneration: UInt64 = 0
        var groupIdentity: ObjectIdentifier?
        var nativeWindowIds: Set<UInt64> = []
        var didObserveWindowGroupEmpty = false
        var didObserveGroupWindowEmpty = false

        app._qtAppBuilderLifecycleEventForTesting = {
            (event: String, identity: ObjectIdentifier?, snapshot: App._QtAppBuilderRootsSnapshotForTesting) in
            events.append((event, identity, snapshot))
            if event == "windowRetired", snapshot.rootKind == nil {
                didObserveWindowGroupEmpty = true
            }
            if event == "windowTabGroupRetired", snapshot.rootKind == nil {
                didObserveGroupWindowEmpty = true
            }
        }
        app._qtBeforeAppDestroyForTesting = {
            (snapshot: App._QtAppBuilderRootsSnapshotForTesting) in
            XCTAssertEqual(snapshot.windowCount, 0)
            XCTAssertEqual(snapshot.windowTabGroupCount, 0)
            XCTAssertEqual(snapshot.dynamicCollectionCount, 0)
            XCTAssertNil(snapshot.rootKind)
            XCTAssertEqual(snapshot.materializedWindowCount, 0)
        }
        app._beforeExecForTesting = {
            let initial = app._qtAppBuilderRootsSnapshotForTesting
            XCTAssertEqual(initial.windowCount, 1)
            XCTAssertEqual(initial.windowTabGroupCount, 0)
            XCTAssertEqual(initial.rootKind, "windows")
            XCTAssertEqual(initial.materializedWindowCount, 1)
            let collection = app._qtDynamicAppRootsSnapshotForTesting(for: collectionId)
            initialGeneration = collection?.generation
            initialRevision = collection?.reconciliationRevision ?? 0
            XCTAssertEqual(collection?.listenerStopped, false)
            XCTAssertEqual(collection?.retainedRootCount, 1)

            profileSource.wrappedValue = [QWT04DynamicProfileRoot(id: 1, tabId: 11)]
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.rootKind, "windowTabGroups")
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowCount, 0)
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)
            XCTAssertGreaterThan(app._qtDynamicAppRootsSnapshotForTesting(for: collectionId)?.reconciliationRevision ?? 0,
                                 initialRevision)
            guard let group = groups.last,
                  let active = group._qtTestingSnapshot() else {
                return XCTFail("Q04-K did not install the dynamic WindowTabGroup")
            }
            groupIdentity = ObjectIdentifier(group)
            groupRootToken = active.rootToken
            groupRuntimeGeneration = active.runtimeGeneration
            nativeWindowIds = Set(active.windows.values.compactMap(\.nativeInstanceId))
            XCTAssertEqual(active.windows.count, 1)
            XCTAssertEqual(group._qtMaterializedWindowCount, 1)
            XCTAssertFalse(nativeWindowIds.isEmpty)
            XCTAssertTrue(didObserveWindowGroupEmpty,
                          "Welcome Window teardown must empty root-kind before group installation")

            profileSource.wrappedValue = []
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.rootKind, "windows")
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowCount, 1)
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
            XCTAssertNil(group._qtTestingSnapshot(), "Removed group runtime must be terminal")
            XCTAssertEqual(group._qtMaterializedWindowCount, 0)
            XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: ObjectIdentifier(group)), 1)
            XCTAssertTrue(didObserveGroupWindowEmpty,
                          "Group teardown must empty root-kind before the welcome Window is reinstalled")
            XCTAssertEqual(app._qtDynamicAppRootsSnapshotForTesting(for: collectionId)?.generation,
                           initialGeneration)
            XCTAssertEqual(nativeWindowIds.count, 1)
            XCTAssertGreaterThan(groupRootToken, 0)
            XCTAssertGreaterThan(groupRuntimeGeneration, 0)
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.rootKind, "windows")
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowCount, 1)
            XCTAssertNil(groups.first?._qtTestingSnapshot())
        }
        XCTAssertEqual(app.run(), 0)
        XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.dynamicCollectionCount, 0)
        XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: groupIdentity!), 1)
        XCTAssertEqual(app._qtDynamicRootGenerationForTesting(for: collectionId), nil)
        XCTAssertEqual(events.filter { $0.0 == "windowTabGroupRetired" }.count, 1)
    }

    @MainActor
    private static func runNestedDynamicRemoveReinsert() {
        let profile = QWT04DynamicProfile(
            id: 7,
            nestedItems: State(wrappedValue: [QWT04Item(id: 71)])
        )
        let outerSource = State(wrappedValue: [profile])
        var nestedCollections: [ForEach<QWT04Item>] = []
        var groups: [WindowTabGroup<Int>] = []
        let outer = ForEach(outerSource, content: { item in
            let nested = ForEach(item.nestedItems, content: { nestedItem in
                let fixture = makeDynamicGroupFixture(tabId: nestedItem.id)
                let _ = groups.append(fixture.group)
                fixture.group
            }, empty: {
                QWT04FixtureContent(appBuilderContent: .none)
            })
            let _ = nestedCollections.append(nested)
            QWT04FixtureContent(appBuilderContent: AppBuilder.buildExpression(nested).appBuilderContent)
        }, empty: {
            Window().title("QWT04 nested welcome")
        })
        let outerCollectionId = collectionIdentity(of: outer)
        let app = QWT04FixtureApp(content: AppBuilder.buildExpression(outer).appBuilderContent)
        var events: [(String, ObjectIdentifier?, App._QtAppBuilderRootsSnapshotForTesting)] = []
        var oldInnerCollectionId: ObjectIdentifier?
        var oldInnerGeneration: UUID?
        var oldGroupId: ObjectIdentifier?
        var oldRootToken: UInt64 = 0
        var oldRuntimeGeneration: UInt64 = 0
        var oldNativeWindowId: UInt64 = 0
        var oldTeardownEventCount = 0
        var newInnerCollectionId: ObjectIdentifier?
        var newInnerGeneration: UUID?
        var newGroupId: ObjectIdentifier?
        var newRootToken: UInt64 = 0
        var newRuntimeGeneration: UInt64 = 0
        var newNativeWindowId: UInt64 = 0

        app._qtAppBuilderLifecycleEventForTesting = {
            (event: String, identity: ObjectIdentifier?, snapshot: App._QtAppBuilderRootsSnapshotForTesting) in
            events.append((event, identity, snapshot))
            if event == "windowTabGroupRetired", identity == oldGroupId {
                oldTeardownEventCount += 1
                XCTAssertNil(snapshot.rootKind, "Group root-kind must be empty before welcome Window install")
            }
        }
        app._qtBeforeAppDestroyForTesting = {
            (snapshot: App._QtAppBuilderRootsSnapshotForTesting) in
            XCTAssertEqual(snapshot.windowCount, 0)
            XCTAssertEqual(snapshot.windowTabGroupCount, 0)
            XCTAssertEqual(snapshot.dynamicCollectionCount, 0)
            XCTAssertNil(snapshot.rootKind)
        }
        app._beforeExecForTesting = {
            guard let oldNested = nestedCollections.first,
                  let oldGroup = groups.first,
                  let active = oldGroup._qtTestingSnapshot() else {
                return XCTFail("Q04-L initial nested group was not installed")
            }
            oldInnerCollectionId = collectionIdentity(of: oldNested)
            oldInnerGeneration = app._qtDynamicAppRootsSnapshotForTesting(for: oldInnerCollectionId!)?.generation
            oldGroupId = ObjectIdentifier(oldGroup)
            oldRootToken = active.rootToken
            oldRuntimeGeneration = active.runtimeGeneration
            oldNativeWindowId = active.windows.values.compactMap(\.nativeInstanceId).first ?? 0
            XCTAssertGreaterThan(oldRootToken, 0)
            XCTAssertGreaterThan(oldRuntimeGeneration, 0)
            XCTAssertGreaterThan(oldNativeWindowId, 0)
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)

            outerSource.wrappedValue = []
            let stopIndex = events.firstIndex { $0.0 == "dynamicCollectionStopped" && $0.1 == oldInnerCollectionId }
            let teardownIndex = events.firstIndex { $0.0 == "windowTabGroupTeardownStarted" && $0.1 == oldGroupId }
            XCTAssertNotNil(stopIndex)
            XCTAssertNotNil(teardownIndex)
            if let stopIndex, let teardownIndex {
                XCTAssertLessThan(stopIndex, teardownIndex,
                                  "Nested listener must stop before its child group starts teardown")
            }
            XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: oldGroupId!), 1)
            XCTAssertNil(oldGroup._qtTestingSnapshot())
            XCTAssertEqual(oldGroup._qtMaterializedWindowCount, 0)
            XCTAssertNil(app._qtDynamicAppRootsSnapshotForTesting(for: oldInnerCollectionId!))
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.rootKind, "windows")
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowCount, 1)
            XCTAssertEqual(oldTeardownEventCount, 1)

            let eventCountAfterStop = events.count
            profile.nestedItems.wrappedValue = [QWT04Item(id: 72)]
            XCTAssertEqual(events.count, eventCountAfterStop,
                           "Mutation after stop must not invoke the retired nested collection")
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowCount, 1)
            XCTAssertEqual(oldTeardownEventCount, 1, "A stale nested callback must not retire twice")

            outerSource.wrappedValue = [profile]
            guard nestedCollections.count == 2,
                  groups.count == 2,
                  let newGroup = groups.last,
                  let newActive = newGroup._qtTestingSnapshot() else {
                return XCTFail("Q04-L reinsertion did not create a replacement nested root")
            }
            let newNested = nestedCollections[1]
            newInnerCollectionId = collectionIdentity(of: newNested)
            newInnerGeneration = app._qtDynamicAppRootsSnapshotForTesting(for: newInnerCollectionId!)?.generation
            newGroupId = ObjectIdentifier(newGroup)
            newRootToken = newActive.rootToken
            newRuntimeGeneration = newActive.runtimeGeneration
            newNativeWindowId = newActive.windows.values.compactMap(\.nativeInstanceId).first ?? 0
            XCTAssertNotEqual(newInnerCollectionId, oldInnerCollectionId)
            XCTAssertNotEqual(newInnerGeneration, oldInnerGeneration)
            XCTAssertNotEqual(newGroupId, oldGroupId)
            XCTAssertNotEqual(newRootToken, oldRootToken)
            XCTAssertNotEqual(newRuntimeGeneration, oldRuntimeGeneration)
            XCTAssertNotEqual(newNativeWindowId, oldNativeWindowId)
            XCTAssertNil(oldGroup._qtTestingSnapshot())
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.rootKind, "windowTabGroups")
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)
            XCTAssertNotNil(groups.last?._qtTestingSnapshot())
            XCTAssertNil(groups.first?._qtTestingSnapshot())
        }
        XCTAssertEqual(app.run(), 0)
        XCTAssertEqual(oldTeardownEventCount, 1)
        XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: oldGroupId!), 1)
        XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: newGroupId!), 1)
        XCTAssertNil(app._qtDynamicRootGenerationForTesting(for: outerCollectionId))
        XCTAssertNil(app._qtDynamicRootGenerationForTesting(for: oldInnerCollectionId!))
        XCTAssertNil(app._qtDynamicRootGenerationForTesting(for: newInnerCollectionId!))
    }

    @MainActor
    private static func runDynamicPendingCloseRemoval() {
        let first = QWT04DynamicProfileRoot(id: 1, tabId: 101)
        let second = QWT04DynamicProfileRoot(id: 2, tabId: 202)
        let profileSource = State(wrappedValue: [first, second])
        var fixtures: [Int: QWT04DynamicGroupFixture] = [:]
        var policyCalls: [Int] = []
        let each = ForEach(profileSource, content: { profile in
            let fixture = makeDynamicGroupFixture(tabId: profile.tabId)
            let _ = fixtures.updateValue(fixture, forKey: profile.id)
            let _ = fixture.group.onCloseRequest { tabId, _ in
                policyCalls.append(tabId)
                return .allow
            }
            fixture.group
        }, empty: {
            Window().title("QWT04 pending-close welcome")
        })
        let collectionId = collectionIdentity(of: each)
        let app = QWT04FixtureApp(content: AppBuilder.buildExpression(each).appBuilderContent)
        var events: [(String, ObjectIdentifier?, App._QtAppBuilderRootsSnapshotForTesting)] = []
        var removedGroupId: ObjectIdentifier?
        var otherGroupId: ObjectIdentifier?
        var otherNativeWindowId: UInt64 = 0
        var sourceBeforeRemoval: [Int] = []
        var layoutBeforeRemoval: WindowTabLayout<Int>?
        var collectionGeneration: UUID?
        var collectionRevision: UInt64 = 0

        app._qtAppBuilderLifecycleEventForTesting = {
            (event: String, identity: ObjectIdentifier?, snapshot: App._QtAppBuilderRootsSnapshotForTesting) in
            events.append((event, identity, snapshot))
        }
        app._qtBeforeAppDestroyForTesting = {
            (snapshot: App._QtAppBuilderRootsSnapshotForTesting) in
            XCTAssertEqual(snapshot.windowCount, 0)
            XCTAssertEqual(snapshot.windowTabGroupCount, 0)
            XCTAssertEqual(snapshot.dynamicCollectionCount, 0)
            XCTAssertNil(snapshot.rootKind)
        }
        app._beforeExecForTesting = {
            guard let removed = fixtures[1],
                  let other = fixtures[2],
                  let closeWindow = removed.group._qtTestingSnapshot()?.windows[removed.windowId],
                  let handle = closeWindow.handle,
                  let otherWindow = other.group._qtTestingSnapshot()?.windows[other.windowId] else {
                return XCTFail("Q04-M did not install both dynamic profile roots")
            }
            removedGroupId = ObjectIdentifier(removed.group)
            otherGroupId = ObjectIdentifier(other.group)
            let collection = app._qtDynamicAppRootsSnapshotForTesting(for: collectionId)
            collectionGeneration = collection?.generation
            collectionRevision = collection?.reconciliationRevision ?? 0
            XCTAssertEqual(collection?.listenerStopped, false)
            otherNativeWindowId = otherWindow.nativeInstanceId ?? 0
            XCTAssertGreaterThan(otherNativeWindowId, 0)
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(policyCalls, [101])
            XCTAssertEqual(removed.group._qtPendingNativeClosePlanCountForTesting, 1)
            XCTAssertTrue(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose)
            sourceBeforeRemoval = removed.source.wrappedValue.map(\.id)
            layoutBeforeRemoval = removed.layout.wrappedValue

            profileSource.wrappedValue = [second]
            XCTAssertNil(removed.group._qtTestingSnapshot(),
                         "Dynamic root removal must teardown the pending-close group")
            XCTAssertEqual(removed.group._qtPendingNativeClosePlanCountForTesting, 0)
            XCTAssertEqual(removed.source.wrappedValue.map(\.id), sourceBeforeRemoval)
            XCTAssertEqual(removed.layout.wrappedValue, layoutBeforeRemoval)
            XCTAssertEqual(other.group._qtTestingSnapshot()?.windows[other.windowId]?.nativeInstanceId,
                           otherNativeWindowId)
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.rootKind, "windowTabGroups")
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.materializedWindowCount, 1)
            let reconciled = app._qtDynamicAppRootsSnapshotForTesting(for: collectionId)
            XCTAssertEqual(reconciled?.generation, collectionGeneration)
            XCTAssertGreaterThan(reconciled?.reconciliationRevision ?? 0, collectionRevision)
            XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: removedGroupId!), 1)
            XCTAssertTrue(events.contains { $0.0 == "windowTabGroupRetired" && $0.1 == removedGroupId })
            requestQuit()
        }
        app._afterExecForTesting = {
            guard let removed = fixtures[1], let other = fixtures[2] else {
                return XCTFail("Q04-M profile fixtures disappeared")
            }
            XCTAssertEqual(policyCalls, [101])
            XCTAssertNil(removed.group._qtTestingSnapshot(), "Late settlement must not resurrect the removed group")
            XCTAssertEqual(removed.source.wrappedValue.map(\.id), sourceBeforeRemoval)
            XCTAssertEqual(removed.layout.wrappedValue, layoutBeforeRemoval)
            XCTAssertEqual(other.group._qtTestingSnapshot()?.windows[other.windowId]?.nativeInstanceId,
                           otherNativeWindowId)
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)
            XCTAssertEqual(app._qtDynamicAppRootsSnapshotForTesting(for: collectionId)?.listenerStopped, false)
        }
        XCTAssertEqual(app.run(), 0)
        XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: removedGroupId!), 1)
        XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: otherGroupId!), 1)
        XCTAssertNil(app._qtDynamicRootGenerationForTesting(for: collectionId))
    }

    @MainActor
    private static func runDynamicAppShutdownStress() {
        let profile = QWT04DynamicProfile(
            id: 8,
            nestedItems: State(wrappedValue: [QWT04Item(id: 808)])
        )
        let outerSource = State(wrappedValue: [profile])
        var nestedCollections: [ForEach<QWT04Item>] = []
        var groups: [WindowTabGroup<Int>] = []
        var groupFixtures: [QWT04DynamicGroupFixture] = []
        var policies = 0
        let outer = ForEach(outerSource, content: { item in
            let nested = ForEach(item.nestedItems, content: { nestedItem in
                let fixture = makeDynamicGroupFixture(tabId: nestedItem.id)
                let _ = groups.append(fixture.group)
                let _ = groupFixtures.append(fixture)
                let _ = fixture.group.onCloseRequest { _, _ in
                    policies += 1
                    return .allow
                }
                fixture.group
            }, empty: {
                QWT04FixtureContent(appBuilderContent: .none)
            })
            let _ = nestedCollections.append(nested)
            QWT04FixtureContent(appBuilderContent: AppBuilder.buildExpression(nested).appBuilderContent)
        }, empty: {
            Window().title("QWT04 shutdown welcome")
        })
        let outerCollectionId = collectionIdentity(of: outer)
        let app = QWT04FixtureApp(content: AppBuilder.buildExpression(outer).appBuilderContent)
        var events: [(String, ObjectIdentifier?, App._QtAppBuilderRootsSnapshotForTesting)] = []
        var stoppedCollectionIds: [ObjectIdentifier] = []
        var groupId: ObjectIdentifier?
        var pendingEventSequence: UInt64 = 0
        var destroySnapshot: App._QtAppBuilderRootsSnapshotForTesting?
        var outerGeneration: UUID?
        var outerRevision: UInt64 = 0
        var innerCollectionId: ObjectIdentifier?
        var innerGeneration: UUID?
        var innerRevision: UInt64 = 0

        app._qtAppBuilderLifecycleEventForTesting = {
            (event: String, identity: ObjectIdentifier?, snapshot: App._QtAppBuilderRootsSnapshotForTesting) in
            events.append((event, identity, snapshot))
            if event == "dynamicCollectionStopped", let identity {
                stoppedCollectionIds.append(identity)
                let collectionState = app._qtDynamicAppRootsSnapshotForTesting(for: identity)
                XCTAssertEqual(collectionState?.listenerStopped, true)
            }
        }
        app._qtBeforeAppDestroyForTesting = {
            (snapshot: App._QtAppBuilderRootsSnapshotForTesting) in
            destroySnapshot = snapshot
            XCTAssertEqual(snapshot.windowCount, 0)
            XCTAssertEqual(snapshot.windowTabGroupCount, 0)
            XCTAssertEqual(snapshot.dynamicCollectionCount, 0)
            XCTAssertNil(snapshot.rootKind)
            XCTAssertEqual(snapshot.materializedWindowCount, 0)
            XCTAssertNil(groups.first?._qtTestingSnapshot())
        }
        app._beforeExecForTesting = {
            guard nestedCollections.count == 1,
                  let group = groups.first,
                  group._qtTestingSnapshot() != nil else {
                return XCTFail("Q04-O nested dynamic group was not installed")
            }
            groupId = ObjectIdentifier(group)
            let outerState = app._qtDynamicAppRootsSnapshotForTesting(for: outerCollectionId)
            outerGeneration = outerState?.generation
            outerRevision = outerState?.reconciliationRevision ?? 0
            XCTAssertEqual(outerState?.listenerStopped, false)
            guard let nested = nestedCollections.first else {
                return XCTFail("Q04-O nested collection was not retained")
            }
            innerCollectionId = collectionIdentity(of: nested)
            let innerState = app._qtDynamicAppRootsSnapshotForTesting(for: innerCollectionId!)
            innerGeneration = innerState?.generation
            innerRevision = innerState?.reconciliationRevision ?? 0
            XCTAssertEqual(innerState?.listenerStopped, false)
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.rootKind, "windowTabGroups")
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.materializedWindowCount, 1)
            requestQuit()
        }
        app._afterExecForTesting = {
            guard let group = groups.first,
                  let window = group._qtTestingSnapshot()?.windows.values.first,
                  let handle = window.handle else {
                return XCTFail("Q04-O lost its group before shutdown stress")
            }
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            pendingEventSequence = group._qtTestingSnapshot()?.lastCloseEventSequence ?? 0
            XCTAssertGreaterThan(pendingEventSequence, 0)
            XCTAssertEqual(policies, 1)
            XCTAssertEqual(group._qtPendingNativeClosePlanCountForTesting, 1)
            XCTAssertTrue(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose)
            guard let fixture = groupFixtures.first else {
                return XCTFail("Q04-O lost its fixture before shutdown stress")
            }
            XCTAssertEqual(fixture.source.wrappedValue.map(\.id), [808])
            XCTAssertEqual(fixture.layout.wrappedValue.windows.first?.tabIds, [808])
            XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.dynamicCollectionCount, 2)
            XCTAssertEqual(app._qtDynamicAppRootsSnapshotForTesting(for: outerCollectionId)?.generation,
                           outerGeneration)
            XCTAssertEqual(app._qtDynamicAppRootsSnapshotForTesting(for: outerCollectionId)?.reconciliationRevision,
                           outerRevision)
            XCTAssertEqual(app._qtDynamicAppRootsSnapshotForTesting(for: innerCollectionId!)?.generation,
                           innerGeneration)
            XCTAssertEqual(app._qtDynamicAppRootsSnapshotForTesting(for: innerCollectionId!)?.reconciliationRevision,
                           innerRevision)
        }
        XCTAssertEqual(app.run(), 0)
        let teardownIndex = events.firstIndex { $0.0 == "windowTabGroupTeardownStarted" && $0.1 == groupId }
        XCTAssertNotNil(teardownIndex)
        for collectionId in stoppedCollectionIds {
            let stoppedIndex = events.firstIndex {
                $0.0 == "dynamicCollectionStopped" && $0.1 == collectionId
            }
            XCTAssertNotNil(stoppedIndex)
            if let stoppedIndex, let teardownIndex {
                XCTAssertLessThan(stoppedIndex, teardownIndex,
                                  "Every dynamic listener must stop before any group teardown")
            }
        }
        XCTAssertEqual(Set(stoppedCollectionIds), Set([outerCollectionId, collectionIdentity(of: nestedCollections[0])]))
        XCTAssertEqual(app._qtGroupTeardownAttemptsForTesting(for: groupId!), 1)
        XCTAssertEqual(app._qtAppBuilderRootsSnapshotForTesting.dynamicCollectionCount, 0)
        XCTAssertNil(app._qtAppBuilderRootsSnapshotForTesting.rootKind)
        XCTAssertEqual(destroySnapshot?.materializedWindowCount, 0)
        XCTAssertNil(app._qtDynamicRootGenerationForTesting(for: outerCollectionId))
        XCTAssertNil(app._qtDynamicRootGenerationForTesting(for: innerCollectionId!))
        XCTAssertGreaterThan(pendingEventSequence, 0)
        XCTAssertNil(groups.first?._qtTestingSnapshot())
        XCTAssertEqual(groups.first?._qtPendingNativeClosePlanCountForTesting, 0)
        XCTAssertEqual(groupFixtures.first?.source.wrappedValue.map(\.id), [808])
        XCTAssertEqual(groupFixtures.first?.layout.wrappedValue.windows.first?.tabIds, [808])
    }
}

#endif
