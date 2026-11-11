package enum CaptureClassification: String, Sendable {
    case headless = "HEADLESS"
    case posixTTY = "POSIX_TTY"
}

package enum SignalKind: String, Sendable, CaseIterable {
    case sigint = "SIGINT"
    case sigwinch = "SIGWINCH"
    case sigtstp = "SIGTSTP"
    case sigcont = "SIGCONT"
}

package enum SessionNotification: String, Sendable {
    case sigint = "SIGINT"
    case sigwinch = "SIGWINCH"
    case sigtstp = "SIGTSTP"
    case sigcont = "SIGCONT"
}

package struct TermiosSnapshot: Sendable, Equatable {
    package var digest: String
    package var raw: [UInt8]

    package init(digest: String, raw: [UInt8]) {
        self.digest = digest
        self.raw = raw
    }
}

package struct WindowSizeSnapshot: Sendable, Equatable {
    package var columns: UInt16
    package var rows: UInt16
    package var digest: String

    package init(columns: UInt16, rows: UInt16) {
        self.columns = columns
        self.rows = rows
        self.digest = SHA256.hex("window:\(columns)x\(rows)")
    }
}

package struct SigactionSnapshot: Sendable, Equatable {
    package var signal: SignalKind
    package var digest: String
    package var raw: [UInt8]?
    package var isDefaultDisposition: Bool

    package init(signal: SignalKind, digest: String, raw: [UInt8]?, isDefaultDisposition: Bool) {
        self.signal = signal
        self.digest = digest
        self.raw = raw
        self.isDefaultDisposition = isDefaultDisposition
    }

    package static func defaultDisposition(signal: SignalKind) -> SigactionSnapshot {
        SigactionSnapshot(signal: signal, digest: "SIG_DFL", raw: nil, isDefaultDisposition: true)
    }
}

package struct SelfPipeEndpoints: Sendable, Equatable {
    package var readFD: Int32
    package var writeFD: Int32

    package init(readFD: Int32, writeFD: Int32) {
        self.readFD = readFD
        self.writeFD = writeFD
    }
}

package struct NativeReceipt: Sendable, Equatable {
    package var sequence: Int
    package var operation: String
    package var succeeded: Bool
    package var errorCode: Int32?
    package var preDigest: String?
    package var postDigest: String?
    package var descriptor: Int32?
    package var payload: String?

    package init(
        sequence: Int,
        operation: String,
        succeeded: Bool,
        errorCode: Int32? = nil,
        preDigest: String? = nil,
        postDigest: String? = nil,
        descriptor: Int32? = nil,
        payload: String? = nil
    ) {
        self.sequence = sequence
        self.operation = operation
        self.succeeded = succeeded
        self.errorCode = errorCode
        self.preDigest = preDigest
        self.postDigest = postDigest
        self.descriptor = descriptor
        self.payload = payload
    }
}

package enum WaitEvent: Sendable {
    case notifications([SessionNotification])
    case terminalInput([UInt8])
    case terminalLoss
    case timeout
    case interrupted
}

package enum TerminalLossClassification: String, Sendable {
    case restoredWithNativeEquality = "RESTORED_WITH_NATIVE_EQUALITY"
    case disposablePTYDestroyed = "DISPOSABLE_PTY_DESTROYED_NO_PERSISTENT_USER_TERMINAL"
    case restorationUnproven = "RESTORATION_UNPROVEN_FAILED_CLOSED"
}

package enum TerminalEqualityQuery: Sendable, Equatable {
    case equal(Bool)
    case unqueryable
    case failed
}

/// Injected native boundary. The session state machine never calls POSIX APIs
/// directly; it records exactly what this adapter reports.
package protocol NativeAdapter: AnyObject {
    var hostProfile: String { get }

    func classifyCapture() -> (CaptureClassification, NativeReceipt)
    func acquireRestorationDescriptor() -> (Int32?, NativeReceipt)
    func captureTermios() -> (TermiosSnapshot?, NativeReceipt)
    func captureWindowSize() -> (WindowSizeSnapshot?, NativeReceipt)
    func createSelfPipe() -> (SelfPipeEndpoints?, NativeReceipt)
    func snapshotSignal(_ signal: SignalKind) -> (SigactionSnapshot?, NativeReceipt)
    func installSignalBridge(_ signal: SignalKind) -> NativeReceipt
    func restoreSignal(_ signal: SignalKind, snapshot: SigactionSnapshot) -> NativeReceipt
    func applyEpochTermios(baseline: TermiosSnapshot) -> NativeReceipt
    func restoreTermios(baseline: TermiosSnapshot) -> NativeReceipt
    func writeControlBytes(_ bytes: [UInt8], label: String) -> NativeReceipt
    func closeDescriptor(_ descriptor: Int32, label: String) -> NativeReceipt
    func latestWindowSize() -> (WindowSizeSnapshot?, NativeReceipt)
    func drainNotifications() -> [SessionNotification]
    func selfSignal(_ signal: SignalKind) -> NativeReceipt
    func queryNativeEquality(
        termios baselineTermios: TermiosSnapshot,
        window baselineWindow: WindowSizeSnapshot
    ) -> (TerminalEqualityQuery, NativeReceipt)
    func recordSessionBookkeeping() -> (String, NativeReceipt)
}
