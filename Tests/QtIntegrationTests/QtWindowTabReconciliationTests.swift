#if os(Linux) && ULTRA_QT_TESTS

import Dispatch
import Foundation
import QtRuntimeBridge
import UltraQtRuntime
import XCTest
@testable import Ultra

@MainActor
private struct QWT03FixtureContent: AppBuilderContent {
    let appBuilderContent: AppBuilderItem
}

@MainActor
private final class QWT03FixtureApp: App {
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
        QWT03FixtureContent(appBuilderContent: content)
    }
}

private struct QWT03Item: Identable {
    static var idKey: KeyPath<QWT03Item, Int> { \.id }

    let id: Int
    let title: String
}

private final class QWT03QuitRequestStatus: @unchecked Sendable {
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

final class QtWindowTabReconciliationTests: XCTestCase {
    private let childScenarioKey = "ULTRA_QWT03_RECONCILIATION_SCENARIO"
    @MainActor private static var scheduledQuitStatus: QWT03QuitRequestStatus?

    func testQWT03EventValuesAppendWithoutChangingQWT02() {
        XCTAssertEqual(UltraQtTabEventKind.currentChanged.rawValue, 1)
        XCTAssertEqual(UltraQtTabEventKind.moved.rawValue, 2)
        XCTAssertEqual(UltraQtTabEventKind.closeRequested.rawValue, 3)
        XCTAssertEqual(UltraQtTabEventKind.windowCloseRequested.rawValue, 4)
        XCTAssertEqual(UltraQtTabEventKind.settlementReady.rawValue, 5)
        XCTAssertEqual(UltraQtTabEventKind.windowTabTransferred.rawValue, 6)
        XCTAssertEqual(UltraQtTabEventKind.tabTornOut.rawValue, 7)
        XCTAssertEqual(UltraQtTabEventKind.windowActivated.rawValue, 8)
        XCTAssertEqual(ULTRA_QT_TAB_EVENT_SETTLEMENT_READY, 5)
        XCTAssertEqual(ULTRA_QT_TAB_EVENT_WINDOW_TAB_TRANSFERRED, 6)
        XCTAssertEqual(ULTRA_QT_TAB_EVENT_TAB_TORN_OUT, 7)
        XCTAssertEqual(ULTRA_QT_TAB_EVENT_WINDOW_ACTIVATED, 8)
    }

    func testFreshProcessQ03Scenarios() throws {
        guard ProcessInfo.processInfo.environment[childScenarioKey] == nil else { return }

        for scenario in ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O"] {
            let child = try runChildScenario(scenario)
            let markers = child.output.split(whereSeparator: \.isNewline).map(String.init)
                .filter { $0.contains("ULTRA_QT_MARKER") }
            qwt03Evidence("QWT03_CHILD scenario=\(scenario) exit=\(child.terminationStatus)")
            markers.forEach(qwt03Evidence)
            XCTAssertEqual(child.terminationStatus, 0, "Q03-\(scenario) failed:\n\(child.output)")
            XCTAssertNotEqual(child.terminationStatus, 124, "Q03-\(scenario) watchdog fired")
            XCTAssertTrue(child.output.contains("QWT03_SCENARIO_COMPLETE=\(scenario)"), child.output)
            assertCleanQtDestroy(markers)
        }
    }

    func testScenarioRunner() {
        guard let scenario = ProcessInfo.processInfo.environment[childScenarioKey] else { return }
        MainActor.assumeIsolated {
            Self.scheduledQuitStatus = nil
            switch scenario {
            case "A": Self.runStaticGroupRoot()
            case "B": Self.runDesiredAndSourceConvergence()
            case "C": Self.runExternalSourceMembership()
            case "D": Self.runNativeSelectionSettlement()
            case "E": Self.runNativeReorderSettlement()
            case "F": Self.runSameRootTransferSettlement()
            case "G": Self.runWaylandPhysicalFallbackAndSemanticDetach()
            case "H": Self.runEmptyWindowIdentity()
            case "I": Self.runDirectLayoutPlacementOnly()
            case "J": Self.runFailClosedCloseBoundary()
            case "K": Self.runTeardownWithQueuedWork()
            case "L": Self.runIndependentOverlappingRoots()
            case "M": Self.runWindowActivationProjection()
            case "N": Self.runStaleWindowActivationObservation()
            case "O": Self.runSingletonSourceMoveRetirement()
            default: XCTFail("Unknown QWT-03 scenario: \(scenario)")
            }
            if let status = Self.scheduledQuitStatus?.wait() {
                XCTAssertEqual(status, UltraQtRuntimeStatus.ok)
            } else {
                XCTFail("Timed out waiting for the QWT-03 quit request status")
            }
        }
        qwt03Evidence("QWT03_SCENARIO_COMPLETE=\(scenario)")
    }

    private func runChildScenario(_ scenario: String) throws -> (terminationStatus: Int32, output: String) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultra-qwt03-child-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let stdoutURL = directory.appendingPathComponent("stdout.log")
        let stderrURL = directory.appendingPathComponent("stderr.log")
        guard FileManager.default.createFile(atPath: stdoutURL.path, contents: nil),
              FileManager.default.createFile(atPath: stderrURL.path, contents: nil) else {
            throw NSError(
                domain: "QtWindowTabReconciliationTests.SubprocessLog",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not create QWT-03 child logs"]
            )
        }
        let stdout = try FileHandle(forWritingTo: stdoutURL)
        let stderr = try FileHandle(forWritingTo: stderrURL)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/timeout")
        process.arguments = [
            "25s",
            URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path,
            "UltraQtIntegrationTests.QtWindowTabReconciliationTests/testScenarioRunner",
        ]
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        environment[childScenarioKey] = scenario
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

    // Q03-A: App activates a real static group root and reconciles multiple
    // logical windows, order, selection, and stable native presentation IDs.
    @MainActor
    private static func runStaticGroupRoot() {
        let firstId = UUID()
        let secondId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [
                .init(id: firstId, tabIds: [1, 2], selectedTabId: 2),
                .init(id: secondId, tabIds: [3], selectedTabId: 3),
            ],
            activeWindowId: firstId
        ))
        let group = WindowTabGroup(layout) {
            WindowTab(id: 1).title("One")
            WindowTab(id: 2).title("Two")
            WindowTab(id: 3).title("Three")
        }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        var initial: _QtWindowTabGroupTestingSnapshot?
        app._beforeExecForTesting = {
            XCTAssertEqual(app._materializedQtWindowTabGroupCountForTesting, 1)
            XCTAssertEqual(app._materializedQtTabWindowCountForTesting, 2)
            initial = group._qtTestingSnapshot()
            XCTAssertEqual(initial?.windows.count, 2)
            XCTAssertEqual(initial?.tabs.count, 3)
            XCTAssertEqual(initial?.windows[firstId]?.nativeTabIds, [1, 2].map(AnyHashable.init))
            XCTAssertEqual(initial?.windows[firstId]?.selectedTabId, AnyHashable(2))
            XCTAssertEqual(initial?.windows[secondId]?.nativeTabIds, [AnyHashable(3)])
            XCTAssertEqual(initial?.tabs[AnyHashable(2)]?.title, "Two")
            if let handle = initial?.windows[firstId]?.handle {
                assertNativeTabTitle(handle, index: 1, expected: "Two")
            } else {
                XCTFail("Missing Qt tab title window")
            }
            XCTAssertTrue(initial?.windows.values.allSatisfy { $0.isVisible == true } == true)
            requestQuit()
        }
        app._afterExecForTesting = {
            let after = group._qtTestingSnapshot()
            XCTAssertEqual(after?.rootToken, initial?.rootToken)
            XCTAssertEqual(after?.windows[firstId]?.nativeInstanceId, initial?.windows[firstId]?.nativeInstanceId)
            XCTAssertEqual(after?.tabs[AnyHashable(2)]?.pageInstanceId, initial?.tabs[AnyHashable(2)]?.pageInstanceId)
            XCTAssertEqual(after?.windows[firstId]?.nativeTabIds, [1, 2].map(AnyHashable.init))
        }
        XCTAssertEqual(app.run(), 0)
        XCTAssertNil(group._qtTestingSnapshot(), "App teardown must retire the static group runtime")
    }

    // Q03-B/C: layout and external source changes converge to the native
    // projection while registered tab/page identity remains stable.
    @MainActor
    private static func runDesiredAndSourceConvergence() {
        let source = State(wrappedValue: [
            QWT03Item(id: 10, title: "Ten"),
            QWT03Item(id: 11, title: "Eleven"),
        ])
        var updateCount = 0
        let each = ForEach(source, update: { item, tab in
            updateCount += 1
            _ = tab.title(item.title)
        }) { item in
            WindowTab(id: item.id).title(item.title)
        }
        let windowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [.init(id: windowId, tabIds: [1, 10, 11], selectedTabId: 1)],
            activeWindowId: windowId
        ))
        let group = WindowTabGroup(layout) {
            WindowTab(id: 1).title("Pinned")
            each
        }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        app._beforeExecForTesting = {
            let initial = group._qtTestingSnapshot()
            let pageTen = initial?.tabs[AnyHashable(10)]?.pageInstanceId
            let pageEleven = initial?.tabs[AnyHashable(11)]?.pageInstanceId
            let nativeWindowId = initial?.windows[windowId]?.nativeInstanceId
            let sourceOrderBeforePlacement = source.wrappedValue.map(\.id)
            let updateCountBeforePlacement = updateCount
            let secondWindowId = UUID()
            layout.wrappedValue = WindowTabLayout<Int>(
                windows: [
                    .init(id: windowId, tabIds: [11, 1], selectedTabId: 11),
                    .init(id: secondWindowId, tabIds: [10], selectedTabId: 10),
                ],
                activeWindowId: windowId
            )
            let placed = group._qtTestingSnapshot()
            XCTAssertEqual(source.wrappedValue.map(\.id), sourceOrderBeforePlacement)
            XCTAssertEqual(updateCount, updateCountBeforePlacement)
            XCTAssertEqual(placed?.windows[windowId]?.nativeTabIds, [11, 1].map(AnyHashable.init))
            XCTAssertEqual(placed?.windows[secondWindowId]?.nativeTabIds, [AnyHashable(10)])
            XCTAssertEqual(placed?.windows[windowId]?.nativeInstanceId, nativeWindowId)
            XCTAssertEqual(placed?.tabs[AnyHashable(10)]?.pageInstanceId, pageTen)
            XCTAssertEqual(placed?.tabs[AnyHashable(11)]?.pageInstanceId, pageEleven)
            if let handle = placed?.windows[windowId]?.handle {
                assertNativeTabTitle(handle, index: 0, expected: "Eleven")
            } else {
                XCTFail("Missing Qt title window after placement")
            }
            XCTAssertTrue(group._qtTakeSettledNativeObservationsForTesting().isEmpty)
            XCTAssertTrue(group._qtTakeSettlementCallbackDepthsForTesting().isEmpty)

            source.wrappedValue = [
                QWT03Item(id: 11, title: "Eleven updated"),
                QWT03Item(id: 10, title: "Ten updated"),
                QWT03Item(id: 12, title: "Twelve"),
            ]
            let changed = group._qtTestingSnapshot()
            XCTAssertEqual(changed?.windows[windowId]?.nativeTabIds, [11, 12, 1].map(AnyHashable.init))
            XCTAssertEqual(changed?.windows[secondWindowId]?.nativeTabIds, [AnyHashable(10)])
            XCTAssertEqual(changed?.windows[windowId]?.selectedTabId, AnyHashable(11))
            XCTAssertEqual(changed?.tabs[AnyHashable(10)]?.pageInstanceId, pageTen)
            XCTAssertEqual(changed?.tabs[AnyHashable(11)]?.pageInstanceId, pageEleven)
            XCTAssertEqual(changed?.tabs[AnyHashable(11)]?.title, "Eleven updated")
            XCTAssertEqual(changed?.windows[windowId]?.nativeInstanceId, nativeWindowId)
            if let handle = changed?.windows[windowId]?.handle {
                assertNativeTabTitle(handle, index: 0, expected: "Eleven updated")
            } else {
                XCTFail("Missing Qt title window after metadata update")
            }

            source.wrappedValue = [QWT03Item(id: 12, title: "Twelve"), QWT03Item(id: 11, title: "Eleven updated")]
            let removed = group._qtTestingSnapshot()
            XCTAssertEqual(removed?.windows[windowId]?.nativeTabIds, [12, 11, 1].map(AnyHashable.init))
            XCTAssertEqual(removed?.windows[secondWindowId]?.nativeTabIds, [])
            XCTAssertEqual(removed?.windows[secondWindowId]?.nativeInstanceId, changed?.windows[secondWindowId]?.nativeInstanceId)
            XCTAssertEqual(removed?.tabs[AnyHashable(11)]?.pageInstanceId, pageEleven)
            XCTAssertEqual(UltraQtTabRuntime.tabPageInstanceId(initial?.tabs[AnyHashable(10)]?.handle).status, UltraQtRuntimeStatus.invalidHandle)
            XCTAssertTrue(group._qtTakeSettledNativeObservationsForTesting().isEmpty)
            XCTAssertTrue(group._qtTakeSettlementCallbackDepthsForTesting().isEmpty)
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [12, 11, 1])
            XCTAssertEqual(group._qtTestingSnapshot()?.windows[windowId]?.nativeTabIds, [12, 11, 1].map(AnyHashable.init))
            XCTAssertEqual(source.wrappedValue.map(\.id), [12, 11])
            XCTAssertGreaterThan(updateCount, 0)
            XCTAssertTrue(group._qtTakeSettlementCallbackDepthsForTesting().isEmpty)
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-C: source membership is authoritative through insert/remove/reorder.
    @MainActor
    private static func runExternalSourceMembership() {
        let source = State(wrappedValue: [QWT03Item(id: 20, title: "Twenty")])
        let each = ForEach(source) { item in WindowTab(id: item.id).title(item.title) }
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([20])) { each }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        app._beforeExecForTesting = {
            let windowId = group.layoutState.wrappedValue.windows[0].id
            let first = group._qtTestingSnapshot()
            let nativeWindowId = first?.windows[windowId]?.nativeInstanceId
            let firstPage = first?.tabs[AnyHashable(20)]?.pageInstanceId
            source.wrappedValue = [
                QWT03Item(id: 21, title: "Twenty one"),
                QWT03Item(id: 20, title: "Twenty"),
            ]
            let inserted = group._qtTestingSnapshot()
            XCTAssertEqual(inserted?.windows[windowId]?.nativeTabIds, [21, 20].map(AnyHashable.init))
            XCTAssertEqual(inserted?.windows[windowId]?.nativeInstanceId, nativeWindowId)
            XCTAssertEqual(inserted?.tabs[AnyHashable(20)]?.pageInstanceId, firstPage)
            source.wrappedValue = [QWT03Item(id: 21, title: "Twenty one")]
            let removed = group._qtTestingSnapshot()
            XCTAssertEqual(removed?.windows[windowId]?.nativeTabIds, [AnyHashable(21)])
            XCTAssertEqual(removed?.tabs[AnyHashable(21)]?.title, "Twenty one")
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [21])
            XCTAssertEqual(source.wrappedValue.map(\.id), [21])
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-D: actual currentChanged signal is captured inside native callback,
    // then layout/native state settles only after Qt returns to its event loop.
    @MainActor
    private static func runNativeSelectionSettlement() {
        let windowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [.init(id: windowId, tabIds: [1, 2], selectedTabId: 1)],
            activeWindowId: windowId
        ))
        let group = WindowTabGroup(layout) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        app._beforeExecForTesting = {
            guard let window = group._qtTestingSnapshot()?.windows[windowId],
                  let handle = window.handle else { return XCTFail("Missing Qt selection window") }
            XCTAssertEqual(ultra_qt_tab_window_select_for_testing(handle, 1), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(layout.wrappedValue.windows[0].selectedTabId, 1, "Native selection must not commit synchronously")
            guard let root = group._qtTestingSnapshot()?.rootHandle else {
                return XCTFail("Missing Qt selection root")
            }
            XCTAssertEqual(UltraQtTabRuntime.rootCallbackDepth(
                root
            ).depth, 0)
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(layout.wrappedValue.windows[0].selectedTabId, 2)
            XCTAssertEqual(group._qtTestingSnapshot()?.windows[windowId]?.selectedTabId, AnyHashable(2))
            XCTAssertEqual(group._qtTakeSettlementCallbackDepthsForTesting(), [0])
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-E: the same-bar custom DnD path writes one settled order and mirrors
    // only the collection-relative source order under its echo suppression.
    @MainActor
    private static func runNativeReorderSettlement() {
        let source = State(wrappedValue: [1, 2, 3].map { QWT03Item(id: $0, title: "\($0)") })
        var updateCount = 0
        let each = ForEach(source, update: { _, _ in updateCount += 1 }) { item in WindowTab(id: item.id) }
        let windowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [.init(id: windowId, tabIds: [1, 2, 3], selectedTabId: 1)],
            activeWindowId: windowId
        ))
        let group = WindowTabGroup(layout) { each }
        var layoutWriteCount = 0
        let layoutWriteListener = layout.listen { _, _ in layoutWriteCount += 1 }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        var layoutWriteCountBeforeMove = 0
        app._beforeExecForTesting = {
            let initial = group._qtTestingSnapshot()
            let pageIds = initial?.tabs.mapValues(\.pageInstanceId)
            let beforeUpdates = updateCount
            guard let window = initial?.windows[windowId], let handle = window.handle,
                  let tab = initial?.tabs[AnyHashable(1)]?.handle else {
                return XCTFail("Missing Qt reorder window")
            }
            layoutWriteCountBeforeMove = layoutWriteCount
            XCTAssertEqual(
                ultra_qt_tab_drop_for_testing(handle, handle, tab, 3),
                UltraQtRuntimeStatus.ok
            )
            XCTAssertEqual(layout.wrappedValue.windows[0].tabIds, [1, 2, 3], "Native reorder must wait for queued settlement")
            XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2, 3])
            XCTAssertEqual(group._qtTestingSnapshot()?.windows[windowId]?.nativeTabIds, [2, 3, 1].map(AnyHashable.init))
            requestQuit()
            app._afterExecForTesting = {
                XCTAssertEqual(layout.wrappedValue.windows[0].tabIds, [2, 3, 1])
                XCTAssertEqual(source.wrappedValue.map(\.id), [2, 3, 1])
                XCTAssertEqual(updateCount, beforeUpdates)
                XCTAssertEqual(group._qtTestingSnapshot()?.tabs.mapValues(\.pageInstanceId), pageIds)
                XCTAssertEqual(layoutWriteCount - layoutWriteCountBeforeMove, 1)
                let callbackDepths = group._qtTakeSettlementCallbackDepthsForTesting()
                XCTAssertFalse(callbackDepths.isEmpty)
                XCTAssertTrue(callbackDepths.allSatisfy { $0 == 0 })
            }
        }
        withExtendedLifetime(layoutWriteListener) {
            XCTAssertEqual(app.run(), 0)
        }
    }

    // Q03-F: the synthetic QDropEvent enters the production tab-bar drop
    // handler. Same-root state commits only in queued settlement and keeps the
    // existing page while collection-relative source order follows layout.
    @MainActor
    private static func runSameRootTransferSettlement() {
        let source = State(wrappedValue: [1, 2, 3].map { QWT03Item(id: $0, title: "\($0)") })
        let each = ForEach(source) { item in WindowTab(id: item.id) }
        let sourceWindowId = UUID()
        let destinationWindowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [
                .init(id: sourceWindowId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: destinationWindowId, tabIds: [3], selectedTabId: 3),
            ],
            activeWindowId: sourceWindowId
        ))
        let group = WindowTabGroup(layout) { each }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        var pageOne: UInt64?
        app._beforeExecForTesting = {
            let initial = group._qtTestingSnapshot()
            pageOne = initial?.tabs[AnyHashable(1)]?.pageInstanceId
            guard let sourceWindow = initial?.windows[sourceWindowId],
                  let destinationWindow = initial?.windows[destinationWindowId],
                  let sourceHandle = sourceWindow.handle,
                  let destinationHandle = destinationWindow.handle,
                  let tab = initial?.tabs[AnyHashable(1)]?.handle else {
                return XCTFail("Missing same-root transfer handles")
            }
            XCTAssertEqual(
                ultra_qt_tab_drop_for_testing(sourceHandle, destinationHandle, tab, 1),
                UltraQtRuntimeStatus.ok
            )
            XCTAssertEqual(layout.wrappedValue.windows.map(\.tabIds), [[1, 2], [3]], "Drop must await Qt queued settlement")
            XCTAssertEqual(group._qtTestingSnapshot()?.windows[sourceWindowId]?.nativeTabIds, [1, 2].map(AnyHashable.init))
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(layout.wrappedValue.windows.map(\.tabIds), [[2], [3, 1]])
            XCTAssertEqual(source.wrappedValue.map(\.id), [2, 3, 1])
            let after = group._qtTestingSnapshot()
            XCTAssertEqual(after?.windows[sourceWindowId]?.nativeTabIds, [AnyHashable(2)])
            XCTAssertEqual(after?.windows[destinationWindowId]?.nativeTabIds, [3, 1].map(AnyHashable.init))
            XCTAssertEqual(after?.tabs[AnyHashable(1)]?.pageInstanceId, pageOne)
            XCTAssertEqual(group._qtTakeSettlementCallbackDepthsForTesting(), [0])
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q05-E correction: a physical native move from a singleton source retires
    // that logical/native window in the same final layout transaction.
    @MainActor
    private static func runSingletonSourceMoveRetirement() {
        let source = State(wrappedValue: [1, 2, 3].map { QWT03Item(id: $0, title: "\($0)") })
        let each = ForEach(source) { item in WindowTab(id: item.id) }
        let aWindowId = UUID()
        let cWindowId = UUID()
        let bWindowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [
                .init(id: aWindowId, tabIds: [1], selectedTabId: 1),
                .init(id: cWindowId, tabIds: [3], selectedTabId: 3),
                .init(id: bWindowId, tabIds: [2], selectedTabId: 2),
            ],
            activeWindowId: bWindowId
        ))
        let group = WindowTabGroup(layout) { each }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        var layoutWriteCount = 0
        let layoutWriteListener = layout.listen { _, _ in layoutWriteCount += 1 }
        var rootToken: UInt64?
        var aNativeInstanceId: UInt64?
        var cNativeInstanceId: UInt64?
        var bTabToken: UInt64?
        var bTabGeneration: UInt64?
        var bTabHandle: UltraQtTabHandle?
        var bPageInstanceId: UInt64?
        let initialLayout = layout.wrappedValue

        app._beforeExecForTesting = {
            let initial = group._qtTestingSnapshot()
            guard let aWindow = initial?.windows[aWindowId],
                  let cWindow = initial?.windows[cWindowId],
                  let bWindow = initial?.windows[bWindowId],
                  let aNativeId = aWindow.nativeInstanceId,
                  let cNativeId = cWindow.nativeInstanceId,
                  let bNativeId = bWindow.nativeInstanceId,
                  let bTab = initial?.tabs[AnyHashable(2)],
                  let bHandle = bWindow.handle,
                  let cHandle = cWindow.handle,
                  let tabHandle = bTab.handle,
                  let pageInstanceId = bTab.pageInstanceId else {
                return XCTFail("Missing singleton-source transfer identity")
            }
            rootToken = initial?.rootToken
            XCTAssertNotEqual(aNativeId, cNativeId)
            XCTAssertNotEqual(aNativeId, bNativeId)
            XCTAssertNotEqual(cNativeId, bNativeId)
            aNativeInstanceId = aNativeId
            cNativeInstanceId = cNativeId
            bTabToken = bTab.token
            bTabGeneration = bTab.generation
            bTabHandle = tabHandle
            bPageInstanceId = pageInstanceId

            let genericMove = initialLayout.moving(2, to: cWindowId, at: 1)
            XCTAssertEqual(genericMove.windows.map(\.tabIds), [[1], [3, 2], []])
            XCTAssertEqual(genericMove.activeWindowId, bWindowId, "Public generic moving semantics stay unchanged")

            let writesBeforeRejectedCalls = layoutWriteCount
            group._qtCommitNativeMove(AnyHashable(2), from: aWindowId, to: cWindowId, at: 1)
            group._qtCommitNativeMove(AnyHashable(2), from: bWindowId, to: UUID(), at: 0)
            group._qtCommitNativeMove(AnyHashable(2), from: bWindowId, to: cWindowId, at: 2)
            XCTAssertEqual(layout.wrappedValue, initialLayout, "Stale source, destination, and index fences cannot retire a window")
            XCTAssertEqual(layoutWriteCount, writesBeforeRejectedCalls)
            XCTAssertEqual(group._qtTestingSnapshot()?.retiredWindowCounts[bWindowId] ?? 0, 0)

            let writesBeforeMove = layoutWriteCount
            group._qtCommitNativeMove(AnyHashable(2), from: bWindowId, to: cWindowId, at: 1)
            XCTAssertEqual(layout.wrappedValue.windows.map(\.id), [aWindowId, cWindowId])
            XCTAssertEqual(layout.wrappedValue.windows.map(\.tabIds), [[1], [3, 2]])
            XCTAssertEqual(layout.wrappedValue.activeWindowId, cWindowId)
            XCTAssertEqual(layoutWriteCount - writesBeforeMove, 1, "Singleton rejoin commits one final logical layout")
            XCTAssertEqual(group._qtTestingSnapshot()?.retiredWindowCounts[bWindowId] ?? 0, 1)
            requestQuit()
        }
        app._afterExecForTesting = {
            let after = group._qtTestingSnapshot()
            XCTAssertEqual(layout.wrappedValue.windows.map(\.id), [aWindowId, cWindowId])
            XCTAssertEqual(layout.wrappedValue.windows.map(\.tabIds), [[1], [3, 2]])
            XCTAssertEqual(source.wrappedValue.map(\.id), [1, 3, 2])
            XCTAssertEqual(Set(source.wrappedValue.map(\.id)), Set([1, 2, 3]), "Collection membership is unchanged")
            XCTAssertEqual(after?.rootToken, rootToken)
            XCTAssertEqual(after?.windows.count, 2)
            XCTAssertNil(after?.windows[bWindowId], "The retired source must not resurrect during the bounded event-loop wait")
            XCTAssertEqual(after?.windows[aWindowId]?.nativeInstanceId, aNativeInstanceId)
            XCTAssertEqual(after?.windows[aWindowId]?.nativeTabIds, [AnyHashable(1)])
            XCTAssertEqual(after?.windows[cWindowId]?.nativeInstanceId, cNativeInstanceId)
            XCTAssertEqual(after?.windows[cWindowId]?.nativeTabIds, [3, 2].map(AnyHashable.init))
            XCTAssertEqual(after?.tabs[AnyHashable(2)]?.token, bTabToken)
            XCTAssertEqual(after?.tabs[AnyHashable(2)]?.generation, bTabGeneration)
            XCTAssertEqual(after?.tabs[AnyHashable(2)]?.handle, bTabHandle)
            XCTAssertEqual(after?.tabs[AnyHashable(2)]?.pageInstanceId, bPageInstanceId)
            XCTAssertEqual(after?.retiredWindowCounts[bWindowId] ?? 0, 1, "The singleton source top-level retires exactly once")
            XCTAssertEqual(after?.retiredTabCounts[AnyHashable(2)] ?? 0, 0, "The moved tab is not retired")
            XCTAssertEqual(app._materializedQtTabWindowCountForTesting, 2)
        }
        XCTAssertEqual(app.run(), 0)
        _ = layoutWriteListener
    }

    // Q03-G: generic Qt Wayland outside release and Escape facts do not
    // trigger physical tear-out, while application-owned layout placement can
    // still detach the same tab/page into a new native window.
    @MainActor
    private static func runWaylandPhysicalFallbackAndSemanticDetach() {
        let source = State(wrappedValue: [QWT03Item(id: 1, title: "One"), QWT03Item(id: 2, title: "Two")])
        let each = ForEach(source) { item in WindowTab(id: item.id) }
        let windowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [.init(id: windowId, tabIds: [1, 2], selectedTabId: 1)],
            activeWindowId: windowId
        ))
        let group = WindowTabGroup(layout) { each }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        var pageOne: UInt64?
        app._beforeExecForTesting = {
            let initial = group._qtTestingSnapshot()
            pageOne = initial?.tabs[AnyHashable(1)]?.pageInstanceId
            guard let window = initial?.windows[windowId],
                  let windowHandle = window.handle,
                  let tab = initial?.tabs[AnyHashable(1)]?.handle else {
                return XCTFail("Missing tear-out source handles")
            }
            XCTAssertEqual(
                ultra_qt_physical_outside_tear_out_supported_for_testing(),
                0,
                "Q03-G requires the generic Qt Wayland drag fallback"
            )
            let ignoreAction = UInt32(ULTRA_QT_TEST_DRAG_SESSION_IGNORE_ACTION)
            let escapeSeen = UInt32(ULTRA_QT_TEST_DRAG_SESSION_ESCAPE_SEEN)
            let identityLive = UInt32(ULTRA_QT_TEST_DRAG_SESSION_SOURCE_IDENTITY_LIVE)
            let explicitLeave = UInt32(ULTRA_QT_TEST_DRAG_SESSION_EXPLICIT_LEAVE_TO_OUTSIDE)
            let outside = UInt32(ULTRA_QT_TEST_DRAG_ZONE_OUTSIDE_ALL_ULTRA_WINDOWS)
            let positive = ignoreAction | identityLive | explicitLeave
            let physicalFallbackCases: [(String, UInt32)] = [
                ("outside release", positive),
                ("Escape cancellation", positive | escapeSeen),
            ]
            for (name, facts) in physicalFallbackCases {
                XCTAssertEqual(
                    ultra_qt_tab_tear_out_for_testing(windowHandle, tab, facts, outside),
                    UltraQtRuntimeStatus.invalidArgument,
                    name
                )
                XCTAssertEqual(layout.wrappedValue.windows.map(\.tabIds), [[1, 2]])
                XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
                XCTAssertEqual(group._qtTestingSnapshot()?.windows.count, 1)
            }
            let detachedWindowId = UUID()
            layout.wrappedValue = WindowTabLayout<Int>(
                windows: [
                    .init(id: windowId, tabIds: [2], selectedTabId: 2),
                    .init(id: detachedWindowId, tabIds: [1], selectedTabId: 1),
                ],
                activeWindowId: detachedWindowId
            )
            let detached = group._qtTestingSnapshot()
            XCTAssertEqual(layout.wrappedValue.windows.map(\.tabIds), [[2], [1]])
            XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
            XCTAssertEqual(detached?.windows[windowId]?.nativeTabIds, [AnyHashable(2)])
            XCTAssertEqual(detached?.windows[detachedWindowId]?.nativeTabIds, [AnyHashable(1)])
            XCTAssertEqual(detached?.windows[windowId]?.nativeInstanceId, window.nativeInstanceId)
            XCTAssertEqual(detached?.tabs[AnyHashable(1)]?.pageInstanceId, pageOne)
            XCTAssertEqual(detached?.windows.count, 2)
            requestQuit()
        }
        app._afterExecForTesting = {
            let result = group.layoutState.wrappedValue
            XCTAssertEqual(result.windows.count, 2)
            XCTAssertEqual(result.windows[0].id, windowId)
            XCTAssertEqual(result.windows.map(\.tabIds), [[2], [1]])
            XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
            XCTAssertEqual(group._qtTestingSnapshot()?.tabs[AnyHashable(1)]?.pageInstanceId, pageOne)
            XCTAssertTrue(group._qtTakeSettlementCallbackDepthsForTesting().isEmpty)
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-H: one empty logical window retains the same native identity through
    // empty -> nonempty -> empty collection changes; no placeholder tab exists.
    @MainActor
    private static func runEmptyWindowIdentity() {
        let source = State<[QWT03Item]>(wrappedValue: [])
        var emptyWindowBuilds = 0
        let each = ForEach(source) { item in WindowTab(id: item.id) }
        let windowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [.init(id: windowId, tabIds: [], selectedTabId: nil)],
            activeWindowId: windowId
        ))
        let group = WindowTabGroup(layout, content: { each }, emptyWindow: { _ in
            emptyWindowBuilds += 1
            return EmptyBodyBuilderItem()
        })
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        app._beforeExecForTesting = {
            let empty = group._qtTestingSnapshot()?.windows[windowId]
            XCTAssertEqual(empty?.nativeTabIds, [])
            let nativeWindowId = empty?.nativeInstanceId
            source.wrappedValue = [QWT03Item(id: 5, title: "Five")]
            let nonempty = group._qtTestingSnapshot()?.windows[windowId]
            let pageId = group._qtTestingSnapshot()?.tabs[AnyHashable(5)]?.pageInstanceId
            XCTAssertEqual(nonempty?.nativeInstanceId, nativeWindowId)
            XCTAssertEqual(nonempty?.nativeTabIds, [AnyHashable(5)])
            source.wrappedValue = []
            let emptyAgain = group._qtTestingSnapshot()?.windows[windowId]
            XCTAssertEqual(emptyAgain?.nativeInstanceId, nativeWindowId)
            XCTAssertEqual(emptyAgain?.nativeTabIds, [])
            XCTAssertEqual(layout.wrappedValue.windows.map(\.id), [windowId])
            XCTAssertEqual(UltraQtTabRuntime.tabPageInstanceId(group._qtTestingSnapshot()?.tabs[AnyHashable(5)]?.handle).status, UltraQtRuntimeStatus.invalidHandle)
            XCTAssertNotNil(pageId)
            XCTAssertEqual(emptyWindowBuilds, 0)
            requestQuit()
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-I: a direct placement write that omits registered tabs is normalized
    // back without source removal or source-order mutation.
    @MainActor
    private static func runDirectLayoutPlacementOnly() {
        let source = State(wrappedValue: [QWT03Item(id: 8, title: "Eight"), QWT03Item(id: 9, title: "Nine")])
        let each = ForEach(source) { item in WindowTab(id: item.id) }
        let layout = State(wrappedValue: WindowTabLayout<Int>.singleWindow([8, 9]))
        let group = WindowTabGroup(layout) { each }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        app._beforeExecForTesting = {
            let sourceOrder = source.wrappedValue.map(\.id)
            layout.wrappedValue = .empty
            XCTAssertEqual(source.wrappedValue.map(\.id), sourceOrder)
            XCTAssertEqual(layout.wrappedValue.tabIds, sourceOrder)
            XCTAssertEqual(group._qtTestingSnapshot()?.windows.values.first?.nativeTabIds, sourceOrder.map(AnyHashable.init))
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(group._qtTestingSnapshot()?.tabs.count, 2)
            XCTAssertEqual(source.wrappedValue.map(\.id), [8, 9])
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-J: tab 30 closes after queued settlement, making the captured
    // window-close transaction stale while tab 31 and its native window survive.
    @MainActor
    private static func runFailClosedCloseBoundary() {
        let source = State(wrappedValue: [QWT03Item(id: 30, title: "Thirty"), QWT03Item(id: 31, title: "Thirty one")])
        let each = ForEach(source) { item in WindowTab(id: item.id) }
        let windowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [.init(id: windowId, tabIds: [30, 31], selectedTabId: 30)],
            activeWindowId: windowId
        ))
        let group = WindowTabGroup(layout) { each }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        var preSettlementNativeWindowInstanceId: UInt64?
        app._beforeExecForTesting = {
            guard let window = group._qtTestingSnapshot()?.windows[windowId], let handle = window.handle else {
                return XCTFail("Missing close-test native window")
            }
            preSettlementNativeWindowInstanceId = window.nativeInstanceId
            XCTAssertEqual(ultra_qt_tab_window_close_tab_for_testing(handle, 0), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(UltraQtTabRuntime.windowRequestClose(handle), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(UltraQtTabRuntime.windowHasPendingClose(handle).hasPendingClose, true)
            XCTAssertEqual(layout.wrappedValue.windows[0].tabIds, [30, 31])
            XCTAssertEqual(source.wrappedValue.map(\.id), [30, 31])
            requestQuit()
        }
        app._afterExecForTesting = {
            let snapshot = group._qtTestingSnapshot()
            let window = snapshot?.windows[windowId]
            XCTAssertEqual(snapshot?.windows.count, 1)
            XCTAssertEqual(window?.logicalId, windowId)
            XCTAssertNotNil(window?.handle)
            XCTAssertNotNil(window?.nativeInstanceId)
            XCTAssertEqual(window?.nativeInstanceId, preSettlementNativeWindowInstanceId)
            XCTAssertEqual(window?.hasPendingClose, false)
            XCTAssertEqual(window?.isVisible, true)
            XCTAssertEqual(window?.nativeTabIds, [31].map(AnyHashable.init))
            XCTAssertEqual(layout.wrappedValue.windows.count, 1)
            XCTAssertEqual(layout.wrappedValue.windows[0].id, windowId)
            XCTAssertEqual(layout.wrappedValue.windows[0].tabIds, [31])
            XCTAssertEqual(source.wrappedValue.map(\.id), [31])
            let events = group._qtTakeSettledNativeObservationsForTesting()
            XCTAssertEqual(events.map(\.kind), [.closeRequested, .windowCloseRequested])
            XCTAssertEqual(group._qtTakeSettlementCallbackDepthsForTesting(), [0, 0])
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-K: a real queued event becomes inert after terminal routing removal;
    // App teardown then reaches QApplication with no live native handles.
    @MainActor
    private static func runTeardownWithQueuedWork() {
        let layout = State(wrappedValue: WindowTabLayout<Int>.singleWindow([40]))
        let group = WindowTabGroup(layout) { WindowTab(id: 40) }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        app._beforeExecForTesting = {
            guard let window = group._qtTestingSnapshot()?.windows.values.first,
                  let handle = window.handle else { return XCTFail("Missing teardown test window") }
            XCTAssertEqual(ultra_qt_tab_window_close_tab_for_testing(handle, 0), UltraQtRuntimeStatus.ok)
            XCTAssertEqual(group._qtTeardownRuntime(), UltraQtRuntimeStatus.ok)
            XCTAssertNil(group._qtTestingSnapshot())
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertNil(group._qtTestingSnapshot())
            XCTAssertEqual(app._materializedQtTabWindowCountForTesting, 0)
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-L: separate static groups may reuse logical tab Ids but keep distinct
    // native transfer roots; a cross-root drop is rejected before mutation.
    @MainActor
    private static func runIndependentOverlappingRoots() {
        let secondWindowId = UUID()
        let first = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1])) {
            WindowTab(id: 1).title("First root")
        }
        let second = WindowTabGroup(WindowTabLayout<Int>(
            windows: [.init(id: secondWindowId, tabIds: [1], selectedTabId: 1)],
            activeWindowId: secondWindowId
        )) {
            WindowTab(id: 1).title("Second root")
        }
        let app = QWT03FixtureApp(content: .items([first.appBuilderContent, second.appBuilderContent]))
        app._beforeExecForTesting = {
            guard let firstSnapshot = first._qtTestingSnapshot(),
                  let secondSnapshot = second._qtTestingSnapshot(),
                  let firstWindowBefore = firstSnapshot.windows.values.first,
                  let secondWindowBefore = secondSnapshot.windows[secondWindowId],
                  let firstTabBefore = firstSnapshot.tabs[AnyHashable(1)],
                  let secondTabBefore = secondSnapshot.tabs[AnyHashable(1)],
                  let source = firstWindowBefore.handle,
                  let destination = secondWindowBefore.handle,
                  let tab = firstTabBefore.handle,
                  let firstNativeWindowId = firstWindowBefore.nativeInstanceId,
                  let secondNativeWindowId = secondWindowBefore.nativeInstanceId,
                  let firstPageInstanceId = firstTabBefore.pageInstanceId,
                  let secondPageInstanceId = secondTabBefore.pageInstanceId else {
                return XCTFail("Missing isolated-root test handles")
            }
            XCTAssertNotEqual(firstSnapshot.rootToken, secondSnapshot.rootToken)
            XCTAssertNotEqual(firstNativeWindowId, secondNativeWindowId)
            XCTAssertNotEqual(firstPageInstanceId, secondPageInstanceId)
            XCTAssertEqual(ultra_qt_tab_drop_for_testing(source, destination, tab, 0), UltraQtRuntimeStatus.invalidArgument)
            XCTAssertEqual(first.layoutState.wrappedValue.tabIds, [1])
            XCTAssertEqual(second.layoutState.wrappedValue.tabIds, [1])
            let firstAfter = first._qtTestingSnapshot()
            let secondAfter = second._qtTestingSnapshot()
            XCTAssertEqual(firstAfter?.rootToken, firstSnapshot.rootToken)
            XCTAssertEqual(secondAfter?.rootToken, secondSnapshot.rootToken)
            XCTAssertEqual(firstAfter?.windows.values.first?.token, firstWindowBefore.token)
            XCTAssertEqual(secondAfter?.windows[secondWindowId]?.token, secondWindowBefore.token)
            XCTAssertEqual(firstAfter?.windows.values.first?.nativeInstanceId, firstNativeWindowId)
            XCTAssertEqual(secondAfter?.windows[secondWindowId]?.nativeInstanceId, secondNativeWindowId)
            XCTAssertEqual(firstAfter?.tabs[AnyHashable(1)]?.token, firstTabBefore.token)
            XCTAssertEqual(secondAfter?.tabs[AnyHashable(1)]?.token, secondTabBefore.token)
            XCTAssertEqual(firstAfter?.tabs[AnyHashable(1)]?.generation, firstTabBefore.generation)
            XCTAssertEqual(secondAfter?.tabs[AnyHashable(1)]?.generation, secondTabBefore.generation)
            XCTAssertEqual(firstAfter?.tabs[AnyHashable(1)]?.pageInstanceId, firstPageInstanceId)
            XCTAssertEqual(secondAfter?.tabs[AnyHashable(1)]?.pageInstanceId, secondPageInstanceId)
            XCTAssertEqual(firstAfter?.windows.values.first?.nativeTabIds, [AnyHashable(1)])
            XCTAssertEqual(secondAfter?.windows[secondWindowId]?.nativeTabIds, [AnyHashable(1)])
            print(
                "Q03L_IDENTITIES roots=\(firstSnapshot.rootToken),\(secondSnapshot.rootToken) "
                    + "windows=\(firstNativeWindowId),\(secondNativeWindowId) "
                    + "tabs=\(firstTabBefore.token):\(firstTabBefore.generation),\(secondTabBefore.token):\(secondTabBefore.generation) "
                    + "pages=\(firstPageInstanceId),\(secondPageInstanceId)"
            )
            requestQuit()
        }
        XCTAssertEqual(app.run(), 0)
        XCTAssertNil(first._qtTestingSnapshot())
        XCTAssertNil(second._qtTestingSnapshot())
    }

    // Q03-M: desired activeWindowId submits one native raise/activation
    // request after show. A native WindowActivate observation changes only
    // activeWindowId after queued settlement; request submission is not proof
    // that a Wayland compositor accepted it.
    @MainActor
    private static func runWindowActivationProjection() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [
                .init(id: firstWindowId, tabIds: [], selectedTabId: nil),
                .init(id: secondWindowId, tabIds: [], selectedTabId: nil),
            ],
            activeWindowId: firstWindowId
        ))
        let group = WindowTabGroup(layout) { }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        var firstWindowToken: UInt64?
        var nativeWindowIds: [UUID: UInt64] = [:]
        var expectedLayoutWindowOrder: [UUID] = []
        var nativePageInstanceIds: [AnyHashable: UInt64] = [:]
        var injectedActivationEventSequence: UInt64 = 0
        app._beforeExecForTesting = {
            guard let initial = group._qtTestingSnapshot(),
                  let first = initial.windows[firstWindowId],
                  let second = initial.windows[secondWindowId],
                  let firstHandle = first.handle,
                  let secondHandle = second.handle else {
                return XCTFail("Missing Qt activation windows")
            }
            firstWindowToken = first.token
            XCTAssertNotNil(first.nativeInstanceId)
            XCTAssertNotNil(second.nativeInstanceId)
            nativeWindowIds = [
                firstWindowId: first.nativeInstanceId ?? 0,
                secondWindowId: second.nativeInstanceId ?? 0,
            ]
            nativePageInstanceIds = initial.tabs.compactMapValues(\.pageInstanceId)
            XCTAssertEqual(first.isVisible, true)
            XCTAssertEqual(second.isVisible, true)
            XCTAssertTrue(initial.tabs.isEmpty)
            XCTAssertEqual(first.nativeTabIds, [])
            XCTAssertEqual(second.nativeTabIds, [])
            XCTAssertNil(first.selectedTabId)
            XCTAssertNil(second.selectedTabId)

            let firstRequestCount = UltraQtTabRuntime.windowActivationRequestCountForTesting(firstHandle)
            let secondRequestCount = UltraQtTabRuntime.windowActivationRequestCountForTesting(secondHandle)
            XCTAssertEqual(firstRequestCount.status, UltraQtRuntimeStatus.ok)
            XCTAssertEqual(firstRequestCount.count, 1)
            XCTAssertEqual(secondRequestCount.status, UltraQtRuntimeStatus.ok)
            XCTAssertEqual(secondRequestCount.count, 0)

            layout.wrappedValue = WindowTabLayout<Int>(
                windows: [
                    .init(id: firstWindowId, tabIds: [], selectedTabId: nil),
                    .init(id: secondWindowId, tabIds: [], selectedTabId: nil),
                ],
                activeWindowId: secondWindowId
            )
            XCTAssertEqual(
                UltraQtTabRuntime.windowActivationRequestCountForTesting(secondHandle).count,
                1,
                "Desired activeWindowId must submit one request for the visible native window"
            )
            XCTAssertEqual(UltraQtTabRuntime.windowActivationRequestCountForTesting(firstHandle).count, 1)

            // Reconcile an unrelated presentation ordering change while the
            // desired active window remains the same; it must not repeat the
            // native activation request.
            layout.wrappedValue = WindowTabLayout<Int>(
                windows: [
                    .init(id: secondWindowId, tabIds: [], selectedTabId: nil),
                    .init(id: firstWindowId, tabIds: [], selectedTabId: nil),
                ],
                activeWindowId: secondWindowId
            )
            XCTAssertEqual(UltraQtTabRuntime.windowActivationRequestCountForTesting(firstHandle).count, 1)
            XCTAssertEqual(UltraQtTabRuntime.windowActivationRequestCountForTesting(secondHandle).count, 1)
            expectedLayoutWindowOrder = layout.wrappedValue.windows.map(\.id)

            XCTAssertEqual(ultra_qt_tab_window_activate_for_testing(firstHandle), UltraQtRuntimeStatus.ok)
            injectedActivationEventSequence = group._qtLastReceivedActivationEventSequenceForTesting()
            XCTAssertNotEqual(injectedActivationEventSequence, 0)
            XCTAssertEqual(
                layout.wrappedValue.activeWindowId,
                secondWindowId,
                "Native activation observation must wait for queued settlement"
            )
            let beforeObservation = group._qtTestingSnapshot()
            XCTAssertEqual(beforeObservation?.windows[firstWindowId]?.nativeInstanceId, nativeWindowIds[firstWindowId])
            XCTAssertEqual(beforeObservation?.windows[secondWindowId]?.nativeInstanceId, nativeWindowIds[secondWindowId])
            XCTAssertEqual(beforeObservation?.windows[firstWindowId]?.nativeTabIds, [])
            XCTAssertEqual(beforeObservation?.windows[secondWindowId]?.nativeTabIds, [])
            XCTAssertTrue(beforeObservation?.tabs.isEmpty == true)
            XCTAssertTrue(layout.wrappedValue.windows.allSatisfy {
                $0.tabIds.isEmpty && $0.selectedTabId == nil
            })
            XCTAssertEqual(
                beforeObservation?.tabs.compactMapValues(\.pageInstanceId),
                nativePageInstanceIds
            )
            requestQuit()
        }
        app._afterExecForTesting = {
            XCTAssertEqual(layout.wrappedValue.windows.map(\.id), expectedLayoutWindowOrder)
            let activations = group._qtTakeSettledNativeActivationObservationsForTesting()
            guard let expectedFirstWindowToken = firstWindowToken else {
                return XCTFail("Missing expected native activation token")
            }
            XCTAssertTrue(activations.contains {
                $0.kind == .windowActivated
                    && $0.eventSequence == injectedActivationEventSequence
                    && $0.windowToken == expectedFirstWindowToken
            }, "The exact injected current activation must commit during queued settlement")
            let depths = group._qtTakeActivationSettlementCallbackDepthsForTesting()
            XCTAssertFalse(depths.isEmpty)
            XCTAssertTrue(depths.allSatisfy { $0 == 0 }, "Activation settlement must run after callback depth reaches zero")
            guard let settled = group._qtTestingSnapshot(),
                  let firstWindow = settled.windows[firstWindowId],
                  let secondWindow = settled.windows[secondWindowId],
                  let first = settled.windows[firstWindowId]?.handle,
                  let second = settled.windows[secondWindowId]?.handle else {
                return XCTFail("Missing settled Qt activation windows")
            }
            XCTAssertEqual(firstWindow.nativeInstanceId, nativeWindowIds[firstWindowId])
            XCTAssertEqual(secondWindow.nativeInstanceId, nativeWindowIds[secondWindowId])
            XCTAssertEqual(firstWindow.nativeTabIds, [])
            XCTAssertEqual(secondWindow.nativeTabIds, [])
            XCTAssertNil(firstWindow.selectedTabId)
            XCTAssertNil(secondWindow.selectedTabId)
            XCTAssertTrue(layout.wrappedValue.windows.allSatisfy {
                $0.tabIds.isEmpty && $0.selectedTabId == nil
            })
            XCTAssertTrue(settled.tabs.isEmpty)
            XCTAssertEqual(
                settled.tabs.compactMapValues(\.pageInstanceId),
                nativePageInstanceIds
            )
            XCTAssertEqual(UltraQtTabRuntime.windowActivationRequestCountForTesting(first).count, 1)
            XCTAssertEqual(UltraQtTabRuntime.windowActivationRequestCountForTesting(second).count, 1)
        }
        XCTAssertEqual(app.run(), 0)
    }

    // Q03-N: a valid native activation observation that becomes stale after
    // an unrelated desired-layout change must not suppress the latest active
    // window projection.
    @MainActor
    private static func runStaleWindowActivationObservation() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = State(wrappedValue: WindowTabLayout<Int>(
            windows: [
                .init(id: firstWindowId, tabIds: [], selectedTabId: nil),
                .init(id: secondWindowId, tabIds: [], selectedTabId: nil),
            ],
            activeWindowId: firstWindowId
        ))
        let group = WindowTabGroup(layout) { }
        let app = QWT03FixtureApp(content: group.appBuilderContent)
        var firstWindowToken: UInt64?
        var staleInjectedEventSequence: UInt64 = 0
        var expectedLayoutWindowOrder: [UUID] = []

        app._beforeExecForTesting = {
            guard let initial = group._qtTestingSnapshot(),
                  let first = initial.windows[firstWindowId],
                  let second = initial.windows[secondWindowId],
                  let firstHandle = first.handle,
                  let secondHandle = second.handle else {
                return XCTFail("Missing Qt stale-activation windows")
            }
            firstWindowToken = first.token
            XCTAssertEqual(first.isVisible, true)
            XCTAssertEqual(second.isVisible, true)
            let firstRequests = UltraQtTabRuntime.windowActivationRequestCountForTesting(firstHandle)
            let secondRequests = UltraQtTabRuntime.windowActivationRequestCountForTesting(secondHandle)
            XCTAssertEqual(firstRequests.status, UltraQtRuntimeStatus.ok)
            XCTAssertEqual(firstRequests.count, 1)
            XCTAssertEqual(secondRequests.status, UltraQtRuntimeStatus.ok)
            XCTAssertEqual(secondRequests.count, 0)

            let initialGeneration = initial.desiredGeneration
            XCTAssertEqual(
                ultra_qt_tab_window_activate_for_testing(secondHandle),
                UltraQtRuntimeStatus.ok
            )
            staleInjectedEventSequence = group._qtLastReceivedActivationEventSequenceForTesting()
            XCTAssertNotEqual(staleInjectedEventSequence, 0)
            XCTAssertEqual(
                layout.wrappedValue.activeWindowId,
                firstWindowId,
                "Native activation observation must wait for queued settlement"
            )

            layout.wrappedValue = WindowTabLayout<Int>(
                windows: [
                    .init(id: secondWindowId, tabIds: [], selectedTabId: nil),
                    .init(id: firstWindowId, tabIds: [], selectedTabId: nil),
                ],
                activeWindowId: firstWindowId
            )
            let changed = group._qtTestingSnapshot()
            XCTAssertGreaterThan(changed?.desiredGeneration ?? 0, initialGeneration)
            let firstRequestsBeforeSettlement = UltraQtTabRuntime.windowActivationRequestCountForTesting(firstHandle)
            XCTAssertEqual(
                firstRequestsBeforeSettlement.status,
                UltraQtRuntimeStatus.ok
            )
            XCTAssertEqual(
                firstRequestsBeforeSettlement.count,
                1,
                "The stale observation has not settled yet"
            )
            expectedLayoutWindowOrder = layout.wrappedValue.windows.map(\.id)
            requestQuit()
        }

        app._afterExecForTesting = {
            XCTAssertEqual(layout.wrappedValue.windows.map(\.id), expectedLayoutWindowOrder)
            guard let first = group._qtTestingSnapshot()?.windows[firstWindowId]?.handle,
                  let second = group._qtTestingSnapshot()?.windows[secondWindowId]?.handle else {
                return XCTFail("Missing Qt windows after stale-activation settlement")
            }
            let firstRequests = UltraQtTabRuntime.windowActivationRequestCountForTesting(first)
            let secondRequests = UltraQtTabRuntime.windowActivationRequestCountForTesting(second)
            XCTAssertEqual(
                firstRequests.status,
                UltraQtRuntimeStatus.ok
            )
            XCTAssertEqual(
                firstRequests.count,
                2,
                "Latest desired activation must be re-requested after the stale observation"
            )
            XCTAssertEqual(secondRequests.status, UltraQtRuntimeStatus.ok)
            XCTAssertEqual(secondRequests.count, 0)
            let observations = group._qtTakeSettledNativeActivationObservationsForTesting()
            XCTAssertFalse(observations.contains {
                $0.kind == .windowActivated && $0.eventSequence == staleInjectedEventSequence
            }, "The exact injected stale activation event must not commit")
            let depths = group._qtTakeActivationSettlementCallbackDepthsForTesting()
            XCTAssertFalse(depths.isEmpty, "The stale activation observation must reach queued settlement")
            XCTAssertTrue(depths.allSatisfy { $0 == 0 })
            XCTAssertEqual(firstWindowToken, group._qtTestingSnapshot()?.windows[firstWindowId]?.token)
        }
        XCTAssertEqual(app.run(), 0)
    }

    @MainActor
    private static func requestQuit() {
        let status = QWT03QuitRequestStatus()
        scheduledQuitStatus = status
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.25)
            status.complete(UltraQtRuntimeFoundation.appRequestQuit())
        }
    }

    @MainActor
    private static func assertNativeTabTitle(
        _ window: UltraQtTabWindowHandle,
        index: Int32,
        expected: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var matches: Int32 = 0
        let status = expected.withCString { title in
            ultra_qt_tab_window_title_matches_for_testing(window, index, title, &matches)
        }
        XCTAssertEqual(status, UltraQtRuntimeStatus.ok, file: file, line: line)
        XCTAssertEqual(matches, 1, "Native tab title did not match \(expected)", file: file, line: line)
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

private func qwt03Evidence(_ value: String) {
    FileHandle.standardError.write(Data((value + "\n").utf8))
}

#endif
