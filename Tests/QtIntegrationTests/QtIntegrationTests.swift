#if os(Linux) && ULTRA_QT_TESTS

import Dispatch
import Foundation
import QtRuntimeBridge
import UltraQtRuntime
import XCTest
@testable import Ultra

@MainActor
private struct QtFixtureContent: AppBuilderContent {
    let appBuilderContent: AppBuilderItem
}

@MainActor
private final class QtFixtureApp: App {
    private var content: AppBuilderItem = .none
    private(set) var bodyEvaluationCount = 0

    required init() {
        super.init()
    }

    init(content: AppBuilderItem) {
        self.content = content
        super.init()
    }

    @AppBuilder
    override var body: AppBuilderContent {
        makeBody()
    }

    private func makeBody() -> AppBuilderContent {
        bodyEvaluationCount += 1
        qtEvidence("QT_BODY_EVALUATIONS=\(bodyEvaluationCount)")
        return QtFixtureContent(appBuilderContent: content)
    }
}

private final class QtThreadStatus: @unchecked Sendable {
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
        guard semaphore.wait(timeout: .now() + 5) == .success else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return storedStatus
    }
}

final class UltraQtIntegrationTests: XCTestCase {
    private let childScenarioKey = "ULTRA_QT_CHILD_SCENARIO"

    func testFreshProcessLifecycleScenarios() throws {
        guard ProcessInfo.processInfo.environment[childScenarioKey] == nil else { return }

        for scenario in ["zero", "one", "lazy-window", "three", "foundation", "rollback"] {
            let child = try runChildScenario(scenario)
            let markers = qtMarkerLines(child.output)
            qtEvidence("QT_CHILD scenario=\(scenario) termination=\(child.terminationStatus)")
            for marker in markers {
                qtEvidence(marker)
            }

            if scenario == "rollback" {
                XCTAssertNotEqual(child.terminationStatus, 0, "Duplicate installation must fail closed")
                XCTAssertNotEqual(child.terminationStatus, 124, "Rollback scenario watchdog fired")
                XCTAssertTrue(
                    child.output.contains("cannot be installed more than once concurrently"),
                    child.output
                )
                assertCleanApplicationDestruction(in: markers)
                XCTAssertFalse(markers.contains { $0.contains("ULTRA_QT_MARKER WIDGET_SHOWN") })
                continue
            }

            XCTAssertEqual(child.terminationStatus, 0, "Child scenario \(scenario) failed:\n\(child.output)")
            XCTAssertTrue(child.output.contains("QT_BODY_EVALUATIONS=1") || scenario == "foundation")
            assertCleanApplicationDestruction(in: markers)

            switch scenario {
            case "zero":
                XCTAssertTrue(child.output.contains("QT_APP_EXIT_CODE=0"))
                XCTAssertTrue(markers.contains { $0.contains("ULTRA_QT_MARKER APP_EXEC_ENTERED") })
                XCTAssertTrue(markers.contains { $0.contains("ULTRA_QT_MARKER QUIT_DELIVERED") })
                XCTAssertTrue(markers.contains { $0.contains("ULTRA_QT_MARKER APP_EXEC_RETURNED") && $0.contains("exit_code=0") })
                XCTAssertFalse(markers.contains { $0.contains("WIDGET_CREATED") })
                XCTAssertTrue(markers.contains { $0.contains("APP_DESTROYED") && $0.contains("qt_top_levels=0") })
            case "one":
                XCTAssertTrue(child.output.contains("QT_APP_WINDOW_COUNT_BEFORE_EXEC=1"))
                assertRealQtPlatform(in: markers)
                let shown = markers.filter { $0.contains("ULTRA_QT_MARKER WIDGET_SHOWN") }
                XCTAssertEqual(shown.count, 1)
                XCTAssertTrue(shown[0].contains("qt_top_levels=1"))
                XCTAssertTrue(shown[0].contains("qt_visible_top_levels=1"))
                let updatedTitleHex = qtUTF8Hex("Mise à jour 世界")
                XCTAssertTrue(markers.contains {
                    $0.contains("ULTRA_QT_MARKER WIDGET_TITLE_SET")
                        && $0.contains("window_title_utf8_hex=\(updatedTitleHex)")
                })
                XCTAssertTrue(markers.contains {
                    $0.contains("ULTRA_QT_MARKER WIDGET_RESIZED")
                        && $0.contains("window_width=333")
                        && $0.contains("window_height=222")
                })
            case "lazy-window":
                XCTAssertTrue(child.output.contains("QT_LAZY_WINDOW_FACTORY_EVALUATIONS=0"))
                XCTAssertTrue(child.output.contains("QT_LAZY_WINDOW_FACTORY_RETAINED=true"))
                assertRealQtPlatform(in: markers)
                XCTAssertEqual(markers.filter { $0.contains("ULTRA_QT_MARKER WIDGET_SHOWN") }.count, 1)
            case "three":
                XCTAssertTrue(child.output.contains("QT_APP_WINDOW_COUNT_BEFORE_EXEC=3"))
                assertRealQtPlatform(in: markers)
                let shown = markers.filter { $0.contains("ULTRA_QT_MARKER WIDGET_SHOWN") }
                XCTAssertEqual(shown.count, 3)
                XCTAssertTrue(shown.contains {
                    $0.contains("live_handles=3")
                        && $0.contains("qt_top_levels=3")
                        && $0.contains("qt_visible_top_levels=3")
                })
            case "foundation":
                XCTAssertTrue(child.output.contains("QT_R7_DUPLICATE_CREATE=1"))
                XCTAssertTrue(child.output.contains("QT_R7_DESTROY_WITH_WIDGET=5"))
                XCTAssertTrue(child.output.contains("QT_INVALID_ARGUMENT_STATUS=9"))
                XCTAssertTrue(child.output.contains("QT_INVALID_HANDLE_STATUS=7"))
                XCTAssertTrue(child.output.contains("QT_WRONG_THREAD_STATUS=6"))
                XCTAssertTrue(markers.contains { $0.contains("QUIT_DELIVERED") })
            default:
                XCTFail("Unexpected child scenario: \(scenario)")
            }
        }
    }

    func testAppBuilderConditionalFlattening() {
        guard ProcessInfo.processInfo.environment[childScenarioKey] == nil else { return }

        MainActor.assumeIsolated {
            XCTAssertEqual(qtConditionalWindows(includeOptional: false, chooseFirst: false).count, 2)
            XCTAssertEqual(qtConditionalWindows(includeOptional: true, chooseFirst: true).count, 3)
        }
    }

    func testScenarioRunner() throws {
        guard let scenario = ProcessInfo.processInfo.environment[childScenarioKey] else { return }

        try MainActor.assumeIsolated {
            switch scenario {
            case "zero":
                try UltraQtIntegrationTests.runZeroWindowApp()
            case "one":
                try UltraQtIntegrationTests.runOneWindowApp()
            case "lazy-window":
                try UltraQtIntegrationTests.runLazyWindowContentApp()
            case "three":
                try UltraQtIntegrationTests.runThreeWindowApp()
            case "foundation":
                try UltraQtIntegrationTests.runFoundationLifecycleAndStatusProbes()
            case "rollback":
                UltraQtIntegrationTests.runDuplicateWindowRollback()
            default:
                XCTFail("Unknown Qt child scenario: \(scenario)")
            }
        }
    }

    private func runChildScenario(_ scenario: String) throws -> (terminationStatus: Int32, output: String) {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultra-qt-child-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: false
        )
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let standardOutputURL = temporaryDirectory.appendingPathComponent("stdout.log")
        let standardErrorURL = temporaryDirectory.appendingPathComponent("stderr.log")
        guard FileManager.default.createFile(atPath: standardOutputURL.path, contents: nil) else {
            throw NSError(
                domain: "UltraQtIntegrationTests.SubprocessLog",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not create subprocess stdout log"]
            )
        }
        guard FileManager.default.createFile(atPath: standardErrorURL.path, contents: nil) else {
            throw NSError(
                domain: "UltraQtIntegrationTests.SubprocessLog",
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
            "UltraQtIntegrationTests.UltraQtIntegrationTests/testScenarioRunner",
        ]
        process.currentDirectoryURL = temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        environment[childScenarioKey] = scenario
        if environment["QT_QPA_PLATFORM"] == nil {
            environment["QT_QPA_PLATFORM"] = "wayland"
        }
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
    private static func runZeroWindowApp() throws {
        let app = QtFixtureApp(content: .none)
        let exitCode = app.run()
        XCTAssertEqual(app.bodyEvaluationCount, 1)
        XCTAssertEqual(app._materializedQtWindowCountForTesting, 0)
        qtEvidence("QT_APP_EXIT_CODE=\(exitCode)")
    }

    @MainActor
    private static func runOneWindowApp() throws {
        let window = Window().title("Fenêtre initiale 🌤").size(320, 240)
        let app = QtFixtureApp(content: .windows([window]))
        var quitStatus: Int32?
        app._beforeExecForTesting = {
            XCTAssertEqual(app._materializedQtWindowCountForTesting, 1)
            qtEvidence("QT_APP_WINDOW_COUNT_BEFORE_EXEC=1")
            window.title("Mise à jour 世界")
            window.size(333, 222)
            let worker = QtThreadStatus()
            Thread.detachNewThread {
                worker.complete(UltraQtRuntimeFoundation.appRequestQuit())
            }
            quitStatus = worker.wait()
            qtEvidence("QT_ANY_THREAD_QUIT_STATUS=\(quitStatus ?? -1)")
        }

        let exitCode = app.run()
        XCTAssertEqual(app.bodyEvaluationCount, 1)
        XCTAssertEqual(app._materializedQtWindowCountForTesting, 0)
        XCTAssertEqual(quitStatus, UltraQtRuntimeStatus.ok)
        qtEvidence("QT_APP_EXIT_CODE=\(exitCode)")
    }

    @MainActor
    private static func runLazyWindowContentApp() throws {
        var factoryEvaluations = 0
        let window = Window {
            factoryEvaluations += 1
            return EmptyBodyBuilderItem()
        }
        .title("Lazy content")
        .size(320, 240)

        XCTAssertTrue(window._hasRetainedBodyFactoryForTesting)
        XCTAssertEqual(factoryEvaluations, 0)

        let app = QtFixtureApp(content: .windows([window]))
        var quitStatus: Int32?
        app._beforeExecForTesting = {
            XCTAssertEqual(app._materializedQtWindowCountForTesting, 1)
            XCTAssertEqual(factoryEvaluations, 0)
            XCTAssertTrue(window._hasRetainedBodyFactoryForTesting)
            qtEvidence("QT_LAZY_WINDOW_FACTORY_RETAINED=true")
            let worker = QtThreadStatus()
            Thread.detachNewThread {
                worker.complete(UltraQtRuntimeFoundation.appRequestQuit())
            }
            quitStatus = worker.wait()
        }

        let exitCode = app.run()
        XCTAssertEqual(factoryEvaluations, 0)
        XCTAssertTrue(window._hasRetainedBodyFactoryForTesting)
        XCTAssertEqual(app._materializedQtWindowCountForTesting, 0)
        XCTAssertEqual(quitStatus, UltraQtRuntimeStatus.ok)
        qtEvidence("QT_LAZY_WINDOW_FACTORY_EVALUATIONS=\(factoryEvaluations)")
        qtEvidence("QT_APP_EXIT_CODE=\(exitCode)")
    }

    @MainActor
    private static func runThreeWindowApp() throws {
        let windows = [
            Window().title("One").size(320, 240),
            Window().title("Two").size(321, 241),
            Window().title("Three").size(322, 242),
        ]
        let app = QtFixtureApp(content: .windows(windows))
        var quitStatus: Int32?
        app._beforeExecForTesting = {
            XCTAssertEqual(app._materializedQtWindowCountForTesting, 3)
            qtEvidence("QT_APP_WINDOW_COUNT_BEFORE_EXEC=3")
            let worker = QtThreadStatus()
            Thread.detachNewThread {
                worker.complete(UltraQtRuntimeFoundation.appRequestQuit())
            }
            quitStatus = worker.wait()
            qtEvidence("QT_ANY_THREAD_QUIT_STATUS=\(quitStatus ?? -1)")
        }

        let exitCode = app.run()
        XCTAssertEqual(app.bodyEvaluationCount, 1)
        XCTAssertEqual(app._materializedQtWindowCountForTesting, 0)
        XCTAssertEqual(quitStatus, UltraQtRuntimeStatus.ok)
        qtEvidence("QT_APP_EXIT_CODE=\(exitCode)")
    }

    @MainActor
    private static func runFoundationLifecycleAndStatusProbes() throws {
        XCTAssertEqual(UltraQtRuntimeStatus.invalidArgument, 9)
        XCTAssertEqual(ultra_qt_app_create(), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(ultra_qt_app_create(), 1)
        qtEvidence("QT_R7_DUPLICATE_CREATE=1")

        let created = UltraQtRuntimeFoundation.widgetCreate()
        XCTAssertEqual(created.status, UltraQtRuntimeStatus.ok)
        let handle = try XCTUnwrap(created.handle)
        XCTAssertEqual(ultra_qt_app_destroy(), UltraQtRuntimeStatus.widgetsLive)
        qtEvidence("QT_R7_DESTROY_WITH_WIDGET=5")

        XCTAssertEqual(ultra_qt_app_exec(nil), UltraQtRuntimeStatus.invalidArgument)
        XCTAssertEqual(ultra_qt_widget_show(nil), UltraQtRuntimeStatus.invalidHandle)
        XCTAssertEqual(ultra_qt_widget_set_window_title(nil, nil), UltraQtRuntimeStatus.invalidHandle)
        XCTAssertEqual(ultra_qt_widget_set_window_title(handle, nil), UltraQtRuntimeStatus.invalidArgument)
        XCTAssertEqual(ultra_qt_widget_resize(handle, 0, 10), UltraQtRuntimeStatus.invalidArgument)
        XCTAssertEqual(ultra_qt_widget_resize(handle, 10, 0), UltraQtRuntimeStatus.invalidArgument)
        XCTAssertEqual(
            UltraQtRuntimeFoundation.widgetSetWindowTitle(handle, "ABI 世界"),
            UltraQtRuntimeStatus.ok
        )
        XCTAssertEqual(
            UltraQtRuntimeFoundation.widgetResize(handle, width: 120, height: 90),
            UltraQtRuntimeStatus.ok
        )
        qtEvidence("QT_INVALID_ARGUMENT_STATUS=9")
        qtEvidence("QT_INVALID_HANDLE_STATUS=7")

        let wrongThread = QtThreadStatus()
        Thread.detachNewThread {
            wrongThread.complete(ultra_qt_app_exec(nil))
        }
        let wrongThreadStatus = try XCTUnwrap(wrongThread.wait())
        XCTAssertEqual(wrongThreadStatus, UltraQtRuntimeStatus.wrongThread)
        qtEvidence("QT_WRONG_THREAD_STATUS=\(wrongThreadStatus)")

        let quitWorker = QtThreadStatus()
        Thread.detachNewThread {
            quitWorker.complete(ultra_qt_app_request_quit())
        }
        XCTAssertEqual(try XCTUnwrap(quitWorker.wait()), UltraQtRuntimeStatus.ok)
        var exitCode: Int32 = -1
        XCTAssertEqual(ultra_qt_app_exec(&exitCode), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(exitCode, 0)

        var mutableHandle: UltraQtWidgetHandle? = handle
        XCTAssertEqual(ultra_qt_widget_destroy(&mutableHandle), UltraQtRuntimeStatus.ok)
        XCTAssertNil(mutableHandle)
        XCTAssertEqual(ultra_qt_widget_show(handle), UltraQtRuntimeStatus.invalidHandle)
        XCTAssertEqual(ultra_qt_app_destroy(), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(ultra_qt_app_create(), UltraQtRuntimeStatus.alreadyDestroyed)
        XCTAssertEqual(ultra_qt_app_destroy(), UltraQtRuntimeStatus.alreadyDestroyed)
    }

    @MainActor
    private static func runDuplicateWindowRollback() {
        let window = Window().title("Duplicate").size(100, 80)
        let app = QtFixtureApp(content: .windows([window, window]))
        _ = app.run()
        XCTFail("The same Window reference cannot be installed twice")
    }
}

@MainActor
private func qtConditionalWindows(
    includeOptional: Bool,
    chooseFirst: Bool
) -> [Window] {
    @AppBuilder
    func build() -> AppBuilderContent {
        Window()
        if includeOptional {
            Window()
        }
        if chooseFirst {
            Window()
        } else {
            Window()
        }
    }
    return build().appBuilderContent._windows()
}

private func qtMarkerLines(_ output: String) -> [String] {
    output
        .split(whereSeparator: \.isNewline)
        .map(String.init)
        .filter { $0.contains("ULTRA_QT_MARKER") }
}

private func qtUTF8Hex(_ value: String) -> String {
    value.utf8.map { String(format: "%02x", $0) }.joined()
}

private func assertRealQtPlatform(
    in markers: [String],
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertTrue(
        markers.contains {
            $0.contains("qt_platform=wayland") || $0.contains("qt_platform=xcb")
        },
        "Expected a real Wayland or XCB platform marker; saw \(markers)",
        file: file,
        line: line
    )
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

private func qtEvidence(_ value: String) {
    FileHandle.standardError.write(Data((value + "\n").utf8))
}

#endif
