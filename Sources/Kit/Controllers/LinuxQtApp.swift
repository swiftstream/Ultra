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

    package var _beforeExecForTesting: (() -> Void)?

    package var _materializedQtWindowCountForTesting: Int {
        retainedWindows.count
    }

    package func run() -> Int32 {
        precondition(!didRun, "Ultra Qt App can run only once per process")
        didRun = true

        let createStatus = UltraQtRuntimeFoundation.appCreate()
        guard createStatus == UltraQtRuntimeStatus.ok else {
            preconditionFailure(
                "Ultra Qt QApplication creation failed with UltraQtRuntime status \(createStatus)"
            )
        }

        retainedWindows = body.appBuilderContent._windows()

        do {
            for window in retainedWindows {
                try window._installQtWindow()
            }
            for window in retainedWindows {
                try window._showQtWindow()
            }

            if !retainedWindows.isEmpty {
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

            let teardownFailures = teardownRetainedWindows()
            guard teardownFailures.isEmpty else {
                preconditionFailure(
                    "Ultra Qt Window teardown failed; QApplication remains live: "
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
            let teardownFailures = teardownRetainedWindows()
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

    private func teardownRetainedWindows() -> [String] {
        var failures: [String] = []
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
