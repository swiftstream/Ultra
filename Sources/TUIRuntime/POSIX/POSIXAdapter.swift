#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Frozen bounded EINTR-only retry policy shared ONLY by the three hardened
/// termios call sites (captureTermios tcgetattr, applyEpochTermios tcgetattr
/// pre-read, applyEpochTermios tcsetattr). Internal: not a package API or
/// protocol commitment.
///
/// Semantics (Recovery Correction 01 §3.2, Authority §9):
/// - the first syscall attempt is not counted as a retry;
/// - retry ONLY when errno == EINTR;
/// - at most `maxEintrRetries` EINTR retries after the initial attempt
///   (1 initial + 8 retries = 9 total attempts maximum);
/// - success at any attempt returns success with the retry count;
/// - a non-EINTR failure returns immediately, fail-closed, preserving the
///   exact final errno without any retry;
/// - persistent EINTR exhaustion terminates fail-closed with final
///   errno == EINTR. No unbounded busy-spin is possible.
enum TermiosEintrRetryPolicy {
    static let maxEintrRetries = 8

    struct Outcome {
        let succeeded: Bool
        let eintrRetries: Int
        let finalErrno: Int32?
    }

    /// One internal EINTR retry primitive taking a syscall attempt closure.
    /// The closure returns 0 on success or -1 with `errno` set on failure,
    /// exactly like the underlying libc termios calls.
    static func run(_ attempt: () -> Int32) -> Outcome {
        var eintrRetries = 0
        while true {
            if attempt() == 0 {
                return Outcome(succeeded: true, eintrRetries: eintrRetries, finalErrno: nil)
            }
            let failure = errno
            if failure != EINTR {
                return Outcome(succeeded: false, eintrRetries: eintrRetries, finalErrno: failure)
            }
            if eintrRetries >= maxEintrRetries {
                return Outcome(succeeded: false, eintrRetries: eintrRetries, finalErrno: EINTR)
            }
            eintrRetries += 1
        }
    }

    /// Diagnostic reconstruction segment carried only inside receipt
    /// payload/descriptor/errorCode fields: syscall, fd (descriptor field),
    /// eintr_retries and final_errno.
    static func diagnosticSegment(_ syscall: String, _ outcome: Outcome) -> String {
        let finalErrno = outcome.finalErrno.map(String.init) ?? "null"
        return "syscall=\(syscall);eintr_retries=\(outcome.eintrRetries);final_errno=\(finalErrno)"
    }
}

/// Darwin/Glibc native adapter. All signal handlers installed here only write
/// one byte to the self-pipe; every state transition, termios operation,
/// control-byte write, sigaction change, and descriptor close happens in
/// normal control context through this adapter.
package final class POSIXNativeAdapter: NativeAdapter {
    package let hostProfile: String

    private var receiptSequence: Int = 0
    private var restorationDescriptor: Int32?
    private var selfPipeRead: Int32?
    private var selfPipeWrite: Int32?
    /// Exact control bytes that reached the terminal, in emission order.
    package private(set) var emittedControlBytes: [UInt8] = []

    /// Bounded internal deterministic test seam for the three hardened
    /// termios call sites ONLY. `nil` (the default) executes the real libc
    /// syscalls. Never routed to any other syscall and never package:
    /// invisible to package API, reachable only through `@testable import`.
    struct TermiosSyscallSeam {
        var getattr: (Int32, UnsafeMutablePointer<termios>) -> Int32
        var setattr: (Int32, Int32, UnsafeMutablePointer<termios>) -> Int32
    }

    var termiosSyscallSeam: TermiosSyscallSeam?

    package init() {
        #if os(macOS)
        self.hostProfile = "macos-native"
        #elseif os(Linux)
        self.hostProfile = "linux-native"
        #else
        self.hostProfile = "posix-native"
        #endif
    }

    private var terminalDescriptor: Int32 {
        restorationDescriptor ?? STDIN_FILENO
    }

    private func makeReceipt(
        _ operation: String,
        succeeded: Bool = true,
        errorCode: Int32? = nil,
        preDigest: String? = nil,
        postDigest: String? = nil,
        descriptor: Int32? = nil,
        payload: String? = nil
    ) -> NativeReceipt {
        receiptSequence += 1
        return NativeReceipt(
            sequence: receiptSequence,
            operation: operation,
            succeeded: succeeded,
            errorCode: errorCode,
            preDigest: preDigest,
            postDigest: postDigest,
            descriptor: descriptor,
            payload: payload
        )
    }

    package func classifyCapture() -> (CaptureClassification, NativeReceipt) {
        var termiosValue = termios()
        let isTerminal = isatty(STDIN_FILENO) == 1 && tcgetattr(STDIN_FILENO, &termiosValue) == 0
        return (
            isTerminal ? .posixTTY : .headless,
            makeReceipt(
                "classify_capture",
                payload: isTerminal ? "POSIX_TTY_isatty=1" : "HEADLESS_isatty=0"
            )
        )
    }

    package func acquireRestorationDescriptor() -> (Int32?, NativeReceipt) {
        var descriptor: Int32
        if isatty(STDIN_FILENO) == 1 {
            descriptor = dup(STDIN_FILENO)
        } else {
            descriptor = open("/dev/tty", O_RDWR | O_NOCTTY)
        }
        guard descriptor >= 0 else {
            return (nil, makeReceipt("dup_controlling_terminal", succeeded: false, errorCode: errno))
        }
        restorationDescriptor = descriptor
        return (descriptor, makeReceipt("dup_controlling_terminal", descriptor: descriptor))
    }

    package func captureTermios() -> (TermiosSnapshot?, NativeReceipt) {
        let fd = terminalDescriptor
        var value = termios()
        // Hardened call site A: tcgetattr under the bounded EINTR-only retry.
        let outcome = TermiosEintrRetryPolicy.run {
            hardenedTcgetattr(fd, &value)
        }
        let diagnostics = TermiosEintrRetryPolicy.diagnosticSegment("tcgetattr", outcome)
        guard outcome.succeeded else {
            return (nil, makeReceipt(
                "tcgetattr_snapshot",
                succeeded: false,
                errorCode: outcome.finalErrno,
                descriptor: fd,
                payload: diagnostics
            ))
        }
        let raw = bytes(of: value)
        let digest = SHA256.hex(raw)
        return (TermiosSnapshot(digest: digest, raw: raw), makeReceipt(
            "tcgetattr_snapshot",
            postDigest: digest,
            descriptor: fd,
            payload: diagnostics
        ))
    }

    package func captureWindowSize() -> (WindowSizeSnapshot?, NativeReceipt) {
        let fd = terminalDescriptor
        var size = winsize()
        guard ioctl(fd, UInt(TIOCGWINSZ), &size) == 0 else {
            return (nil, makeReceipt("tiocgwinsz_snapshot", succeeded: false, errorCode: errno))
        }
        let snapshot = WindowSizeSnapshot(columns: size.ws_col, rows: size.ws_row)
        return (snapshot, makeReceipt(
            "tiocgwinsz_snapshot",
            postDigest: snapshot.digest,
            descriptor: fd,
            payload: "\(snapshot.columns)x\(snapshot.rows)"
        ))
    }

    package func createSelfPipe() -> (SelfPipeEndpoints?, NativeReceipt) {
        var descriptors: [Int32] = [0, 0]
        guard pipe(&descriptors) == 0 else {
            return (nil, makeReceipt("pipe", succeeded: false, errorCode: errno))
        }
        for descriptor in descriptors {
            _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        }
        selfPipeRead = descriptors[0]
        selfPipeWrite = descriptors[1]
        // The handler-side descriptor is published before any bridge installs.
        p04SignalBridgeWriteFD = descriptors[1]
        let endpoints = SelfPipeEndpoints(readFD: descriptors[0], writeFD: descriptors[1])
        return (endpoints, makeReceipt(
            "pipe",
            descriptor: descriptors[1],
            payload: "read=\(descriptors[0]);write=\(descriptors[1])"
        ))
    }

    package func snapshotSignal(_ signal: SignalKind) -> (SigactionSnapshot?, NativeReceipt) {
        var current = sigaction()
        let number = signalNumber(signal)
        guard sigaction(number, nil, &current) == 0 else {
            return (nil, makeReceipt(
                "snapshot_\(signal.rawValue.lowercased())",
                succeeded: false,
                errorCode: errno
            ))
        }
        let raw = bytes(of: current)
        let digest = SHA256.hex(raw)
        return (SigactionSnapshot(
            signal: signal,
            digest: digest,
            raw: raw,
            isDefaultDisposition: false
        ), makeReceipt(
            "snapshot_\(signal.rawValue.lowercased())",
            postDigest: digest
        ))
    }

    package func installSignalBridge(_ signal: SignalKind) -> NativeReceipt {
        guard selfPipeWrite != nil else {
            return makeReceipt(
                "install_\(signal.rawValue.lowercased())_bridge",
                succeeded: false,
                errorCode: EIO
            )
        }
        let number = signalNumber(signal)
        var before = sigaction()
        _ = sigaction(number, nil, &before)
        var action = bridgeAction()
        guard sigaction(number, &action, nil) == 0 else {
            return makeReceipt(
                "install_\(signal.rawValue.lowercased())_bridge",
                succeeded: false,
                errorCode: errno
            )
        }
        var after = sigaction()
        _ = sigaction(number, nil, &after)
        return makeReceipt(
            "install_\(signal.rawValue.lowercased())_bridge",
            preDigest: SHA256.hex(bytes(of: before)),
            postDigest: SHA256.hex(bytes(of: after))
        )
    }

    package func restoreSignal(_ signal: SignalKind, snapshot: SigactionSnapshot) -> NativeReceipt {
        let number = signalNumber(signal)
        var before = sigaction()
        _ = sigaction(number, nil, &before)
        var action = sigaction()
        if snapshot.isDefaultDisposition {
            action = defaultAction()
        } else if let raw = snapshot.raw, raw.count == MemoryLayout<sigaction>.size {
            withUnsafeMutableBytes(of: &action) { destination in
                destination.copyBytes(from: raw)
            }
        } else {
            return makeReceipt(
                "restore_\(signal.rawValue.lowercased())",
                succeeded: false,
                errorCode: EINVAL
            )
        }
        guard sigaction(number, &action, nil) == 0 else {
            return makeReceipt(
                "restore_\(signal.rawValue.lowercased())",
                succeeded: false,
                errorCode: errno
            )
        }
        var after = sigaction()
        _ = sigaction(number, nil, &after)
        return makeReceipt(
            "restore_\(signal.rawValue.lowercased())",
            preDigest: SHA256.hex(bytes(of: before)),
            postDigest: SHA256.hex(bytes(of: after))
        )
    }

    package func applyEpochTermios(baseline: TermiosSnapshot) -> NativeReceipt {
        let fd = terminalDescriptor
        var current = termios()
        // Hardened call site B: tcgetattr pre-read under the bounded
        // EINTR-only retry.
        let preRead = TermiosEintrRetryPolicy.run {
            hardenedTcgetattr(fd, &current)
        }
        let preReadSegment = TermiosEintrRetryPolicy.diagnosticSegment("tcgetattr", preRead)
        guard preRead.succeeded else {
            return makeReceipt(
                "tcsetattr_cbreak_delta",
                succeeded: false,
                errorCode: preRead.finalErrno,
                descriptor: fd,
                payload: "\(preReadSegment);tcsetattr=not_invoked"
            )
        }
        let before = SHA256.hex(bytes(of: current))
        current.c_lflag &= ~tcflag_t(ICANON)
        current.c_lflag &= ~tcflag_t(ECHO)
        withUnsafeMutablePointer(to: &current.c_cc) { pointer in
            let controlCharacters = UnsafeMutableRawPointer(pointer)
                .assumingMemoryBound(to: cc_t.self)
            controlCharacters[Int(VMIN)] = 1
            controlCharacters[Int(VTIME)] = 0
        }
        // Hardened call site C: tcsetattr under the bounded EINTR-only retry.
        let apply = TermiosEintrRetryPolicy.run {
            hardenedTcsetattr(fd, TCSANOW, &current)
        }
        let applySegment = TermiosEintrRetryPolicy.diagnosticSegment("tcsetattr", apply)
        guard apply.succeeded else {
            return makeReceipt(
                "tcsetattr_cbreak_delta",
                succeeded: false,
                errorCode: apply.finalErrno,
                descriptor: fd,
                payload: "\(preReadSegment);\(applySegment)"
            )
        }
        // Post-apply diagnostic read: intentionally NOT hardened (single
        // shot, result discarded) exactly as candidate-10.
        var applied = termios()
        _ = tcgetattr(fd, &applied)
        return makeReceipt(
            "tcsetattr_cbreak_delta",
            preDigest: before,
            postDigest: SHA256.hex(bytes(of: applied)),
            descriptor: fd,
            payload: "baseline=\(baseline.digest);\(preReadSegment);\(applySegment)"
        )
    }

    package func restoreTermios(baseline: TermiosSnapshot) -> NativeReceipt {
        let fd = terminalDescriptor
        guard baseline.raw.count == MemoryLayout<termios>.size else {
            return makeReceipt("tcsetattr_epoch_baseline", succeeded: false, errorCode: EINVAL)
        }
        var value = termios()
        withUnsafeMutableBytes(of: &value) { destination in
            destination.copyBytes(from: baseline.raw)
        }
        var before = termios()
        _ = tcgetattr(fd, &before)
        guard tcsetattr(fd, TCSANOW, &value) == 0 else {
            return makeReceipt("tcsetattr_epoch_baseline", succeeded: false, errorCode: errno)
        }
        var after = termios()
        _ = tcgetattr(fd, &after)
        return makeReceipt(
            "tcsetattr_epoch_baseline",
            preDigest: SHA256.hex(bytes(of: before)),
            postDigest: SHA256.hex(bytes(of: after)),
            descriptor: fd,
            payload: "baseline=\(baseline.digest)"
        )
    }

    package func writeControlBytes(_ bytes: [UInt8], label: String) -> NativeReceipt {
        let fd = terminalDescriptor
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return 0 }
                return write(fd, base.advanced(by: offset), bytes.count - offset)
            }
            if written <= 0 {
                if written < 0 && errno == EINTR { continue }
                return makeReceipt("write_control_bytes", succeeded: false, errorCode: errno, payload: label)
            }
            offset += written
        }
        emittedControlBytes.append(contentsOf: bytes)
        return makeReceipt("write_control_bytes", descriptor: fd, payload: "\(label);bytes=\(bytes.count)")
    }

    package func closeDescriptor(_ descriptor: Int32, label: String) -> NativeReceipt {
        guard close(descriptor) == 0 else {
            return makeReceipt("close_descriptor", succeeded: false, errorCode: errno, descriptor: descriptor, payload: label)
        }
        if descriptor == selfPipeRead { selfPipeRead = nil }
        if descriptor == selfPipeWrite { selfPipeWrite = nil }
        if descriptor == restorationDescriptor { restorationDescriptor = nil }
        return makeReceipt("close_descriptor", descriptor: descriptor, payload: label)
    }

    package func latestWindowSize() -> (WindowSizeSnapshot?, NativeReceipt) {
        let fd = terminalDescriptor
        var size = winsize()
        guard ioctl(fd, UInt(TIOCGWINSZ), &size) == 0 else {
            return (nil, makeReceipt("tiocgwinsz_latest", succeeded: false, errorCode: errno))
        }
        let snapshot = WindowSizeSnapshot(columns: size.ws_col, rows: size.ws_row)
        return (snapshot, makeReceipt(
            "tiocgwinsz_latest",
            postDigest: snapshot.digest,
            payload: "\(snapshot.columns)x\(snapshot.rows)"
        ))
    }

    package func drainNotifications() -> [SessionNotification] {
        guard let readFD = selfPipeRead else { return [] }
        var notifications: [SessionNotification] = []
        var buffer = [UInt8](repeating: 0, count: 128)
        while true {
            let count = read(readFD, &buffer, buffer.count)
            if count <= 0 { break }
            for index in 0..<count {
                let value = Int32(buffer[index])
                if value == SIGINT {
                    notifications.append(.sigint)
                } else if value == SIGWINCH {
                    notifications.append(.sigwinch)
                } else if value == SIGTSTP {
                    notifications.append(.sigtstp)
                } else if value == SIGCONT {
                    notifications.append(.sigcont)
                }
            }
        }
        return notifications
    }

    package func selfSignal(_ signal: SignalKind) -> NativeReceipt {
        let result = kill(getpid(), signalNumber(signal))
        return makeReceipt(
            "self_signal_\(signal.rawValue.lowercased())",
            succeeded: result == 0,
            errorCode: result == 0 ? nil : errno
        )
    }

    package func queryNativeEquality(
        termios baselineTermios: TermiosSnapshot,
        window baselineWindow: WindowSizeSnapshot
    ) -> (TerminalEqualityQuery, NativeReceipt) {
        let fd = terminalDescriptor
        var currentTermios = termios()
        guard tcgetattr(fd, &currentTermios) == 0 else {
            return (queryFailure(errno), makeReceipt(
                "query_native_equality",
                succeeded: false,
                errorCode: errno,
                payload: isUnqueryable(errno) ? "unqueryable" : "query_failed"
            ))
        }
        var currentWindow = winsize()
        guard ioctl(fd, UInt(TIOCGWINSZ), &currentWindow) == 0 else {
            return (queryFailure(errno), makeReceipt(
                "query_native_equality",
                succeeded: false,
                errorCode: errno,
                payload: isUnqueryable(errno) ? "unqueryable" : "query_failed"
            ))
        }
        let termiosEqual = SHA256.hex(bytes(of: currentTermios)) == baselineTermios.digest
        let windowEqual = currentWindow.ws_col == baselineWindow.columns
            && currentWindow.ws_row == baselineWindow.rows
        return (.equal(termiosEqual && windowEqual), makeReceipt(
            "query_native_equality",
            postDigest: SHA256.hex(bytes(of: currentTermios)),
            payload: "termios_equal=\(termiosEqual);window_equal=\(windowEqual)"
        ))
    }

    private func queryFailure(_ code: Int32) -> TerminalEqualityQuery {
        isUnqueryable(code) ? .unqueryable : .failed
    }

    private func isUnqueryable(_ code: Int32) -> Bool {
        code == EIO || code == ENOTTY
    }

    package func recordSessionBookkeeping() -> (String, NativeReceipt) {
        let payload = "pid=\(getpid());sid=\(getsid(0));pgid=\(getpgrp());foreground=\(tcgetpgrp(STDIN_FILENO))"
        return (payload, makeReceipt("record_session_bookkeeping", payload: payload))
    }

    /// Normal-control event wait used by the scenario session executable.
    package func waitForEvent(timeoutMilliseconds: Int32) -> WaitEvent {
        var descriptors: [pollfd] = []
        var pipeIndex: Int?
        var terminalIndex: Int?
        if let readFD = selfPipeRead {
            pipeIndex = descriptors.count
            descriptors.append(pollfd(fd: readFD, events: Int16(POLLIN), revents: 0))
        }
        let fd = terminalDescriptor
        terminalIndex = descriptors.count
        descriptors.append(pollfd(fd: fd, events: Int16(POLLIN), revents: 0))

        let result = poll(&descriptors, nfds_t(descriptors.count), timeoutMilliseconds)
        if result == 0 { return .timeout }
        if result < 0 {
            return errno == EINTR ? .interrupted : .timeout
        }
        if let index = pipeIndex, (descriptors[index].revents & Int16(POLLIN)) != 0 {
            let notifications = drainNotifications()
            if !notifications.isEmpty { return .notifications(notifications) }
        }
        if let index = terminalIndex {
            let revents = descriptors[index].revents
            let lossFlags = Int16(POLLHUP) | Int16(POLLERR) | Int16(POLLNVAL)
            if (revents & lossFlags) != 0 || (revents & Int16(POLLIN)) != 0 {
                var buffer = [UInt8](repeating: 0, count: 256)
                let count = read(fd, &buffer, buffer.count)
                if count > 0 { return .terminalInput(Array(buffer[0..<count])) }
                if count == 0 { return .terminalLoss }
                if errno == EAGAIN || errno == EINTR {
                    return (revents & lossFlags) != 0 ? .terminalLoss : .timeout
                }
                return .terminalLoss
            }
        }
        return .timeout
    }

    // MARK: - Platform helpers

    /// Thin dispatch around the real libc tcgetattr for the two hardened
    /// tcgetattr call sites (A/B). With no seam installed this is exactly
    /// the candidate-10 libc call. Never used by any other call site.
    private func hardenedTcgetattr(_ fd: Int32, _ value: inout termios) -> Int32 {
        withUnsafeMutablePointer(to: &value) { pointer in
            if let seam = termiosSyscallSeam {
                return seam.getattr(fd, pointer)
            }
            return tcgetattr(fd, pointer)
        }
    }

    /// Thin dispatch around the real libc tcsetattr for the hardened
    /// tcsetattr call site (C). With no seam installed this is exactly the
    /// candidate-10 libc call. Never used by restoreTermios or any other
    /// call site.
    private func hardenedTcsetattr(_ fd: Int32, _ action: Int32, _ value: inout termios) -> Int32 {
        withUnsafeMutablePointer(to: &value) { pointer in
            if let seam = termiosSyscallSeam {
                return seam.setattr(fd, action, pointer)
            }
            return tcsetattr(fd, action, pointer)
        }
    }

    private func signalNumber(_ signal: SignalKind) -> Int32 {
        switch signal {
        case .sigint: return SIGINT
        case .sigwinch: return SIGWINCH
        case .sigtstp: return SIGTSTP
        case .sigcont: return SIGCONT
        }
    }

    private func bridgeAction() -> sigaction {
        var action = sigaction()
        #if canImport(Darwin)
        action.__sigaction_u.__sa_handler = p04SignalBridgeTrampoline
        #else
        action.__sigaction_handler.sa_handler = p04SignalBridgeTrampoline
        #endif
        sigemptyset(&action.sa_mask)
        action.sa_flags = 0
        return action
    }

    private func defaultAction() -> sigaction {
        var action = sigaction()
        #if canImport(Darwin)
        action.__sigaction_u.__sa_handler = SIG_DFL
        #else
        action.__sigaction_handler.sa_handler = SIG_DFL
        #endif
        sigemptyset(&action.sa_mask)
        action.sa_flags = 0
        return action
    }

    private func bytes<T>(of value: T) -> [UInt8] {
        withUnsafeBytes(of: value) { Array($0) }
    }
}
