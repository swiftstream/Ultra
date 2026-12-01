#if os(Linux) && ULTRA_QT_BACKEND

import Glibc
import UltraQtRuntime

@MainActor
open class App {
    public required init() {}

    @AppBuilder
    open var body: AppBuilderContent { Window() }

    nonisolated public class func main() {
        MainActor.preconditionIsolated()
        MainActor.assumeIsolated {
            let app = Self.init()
            let exitCode = app.run()
            if exitCode != 0 {
                exit(exitCode)
            }
        }
    }

    private var didRun = false
    private var retainedWindows: [Window] = []
    private var retainedWindowTabGroups: [any _QtWindowTabGroupRuntimeBinding] = []

    package var _beforeExecForTesting: (() -> Void)?
    package var _afterExecForTesting: (() -> Void)?

    package var _materializedQtWindowCountForTesting: Int {
        retainedWindows.count
    }

    package var _materializedQtWindowTabGroupCountForTesting: Int {
        retainedWindowTabGroups.count
    }

    package var _materializedQtTabWindowCountForTesting: Int {
        retainedWindowTabGroups.reduce(0) { $0 + $1._qtMaterializedWindowCount }
    }

    package func run() -> Int32 {
        precondition(!didRun, "Ultra Qt App can run only once per process")
        didRun = true

        let root = body.appBuilderContent._qtRoot()
        switch root {
        case .windows(let windows):
            retainedWindows = windows
        case .windowTabGroups(let groups):
            retainedWindowTabGroups = groups.compactMap { $0 as? any _QtWindowTabGroupRuntimeBinding }
            guard retainedWindowTabGroups.count == groups.count else {
                preconditionFailure("Qt AppBuilder received a WindowTabGroup without the Qt runtime binding")
            }
        case .dynamicRoots:
            preconditionFailure("Qt dynamic AppBuilder roots are not supported until QWT-04")
        case .invalid(let message):
            preconditionFailure(message)
        }

        let createStatus = UltraQtRuntimeFoundation.appCreate()
        guard createStatus == UltraQtRuntimeStatus.ok else {
            preconditionFailure(
                "Ultra Qt QApplication creation failed with UltraQtRuntime status \(createStatus)"
            )
        }

        do {
            for window in retainedWindows {
                try window._installQtWindow()
            }
            for group in retainedWindowTabGroups {
                try group._qtInstallRuntime()
            }
            for window in retainedWindows {
                try window._showQtWindow()
            }
            for group in retainedWindowTabGroups {
                try group._qtShowRuntime()
            }

            let hasNativeWindows = !retainedWindows.isEmpty
                || retainedWindowTabGroups.contains { $0._qtMaterializedWindowCount > 0 }
            if hasNativeWindows {
                _beforeExecForTesting?()
            } else {
                let quitStatus = UltraQtRuntimeFoundation.appRequestQuit()
                guard quitStatus == UltraQtRuntimeStatus.ok else {
                    throw _QtRuntimeFailure(
                        operation: "Ultra Qt zero-window queued quit",
                        status: quitStatus
                    )
                }
            }

            let execution = UltraQtRuntimeFoundation.appExec()
            guard execution.status == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(
                    operation: "Ultra Qt QApplication::exec",
                    status: execution.status
                )
            }
            _afterExecForTesting?()

            let teardownFailures = teardownRetainedRoots()
            guard teardownFailures.isEmpty else {
                preconditionFailure(
                    "Ultra Qt root teardown failed; QApplication remains live: "
                        + teardownFailures.joined(separator: "; ")
                )
            }

            let destroyStatus = UltraQtRuntimeFoundation.appDestroy()
            guard destroyStatus == UltraQtRuntimeStatus.ok else {
                preconditionFailure(
                    "Ultra Qt QApplication destruction failed with UltraQtRuntime status \(destroyStatus)"
                )
            }
            return execution.exitCode
        } catch {
            let originalFailure = String(describing: error)
            let teardownFailures = teardownRetainedRoots()
            guard teardownFailures.isEmpty else {
                preconditionFailure(
                    "Ultra Qt App failed: \(originalFailure). Rollback also failed; "
                        + "QApplication was retained to avoid destroying it with live QWidget handles: "
                        + teardownFailures.joined(separator: "; ")
                )
            }

            let destroyStatus = UltraQtRuntimeFoundation.appDestroy()
            preconditionFailure(
                "Ultra Qt App failed: \(originalFailure). Rollback completed; "
                    + "appDestroy status was \(destroyStatus)"
            )
        }
    }

    private func teardownRetainedRoots() -> [String] {
        var failures: [String] = []
        for group in retainedWindowTabGroups.reversed() {
            let status = group._qtTeardownRuntime()
            if status != UltraQtRuntimeStatus.ok {
                failures.append(
                    "WindowTabGroup teardown returned UltraQtRuntime status \(status)"
                )
            }
        }
        retainedWindowTabGroups.removeAll(keepingCapacity: false)
        for window in retainedWindows.reversed() {
            let status = window._teardownQtWindow()
            if status != UltraQtRuntimeStatus.ok {
                failures.append(
                    "Window teardown returned UltraQtRuntime status \(status)"
                )
            }
        }
        retainedWindows.removeAll(keepingCapacity: false)
        return failures
    }
}

#endif
