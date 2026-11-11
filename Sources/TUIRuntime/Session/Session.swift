package enum SessionState: String, Sendable, CaseIterable {
    case new
    case classifiedHeadless
    case classifiedTerminal
    case sessionSnapshotCaptured
    case sessionAcquiring
    case epochAcquiring
    case active
    case epochQuiescing
    case epochRestoringForSuspend
    case suspended
    case resumeBaselineCapturing
    case epochReacquiring
    case terminalLost
    case finalTeardown
    case failedClosed
    case closed
}

package enum TeardownEntryReason: String, Sendable {
    case normalExit = "NORMAL_EXIT"
    case thrownError = "THROWN_ERROR"
    case catchableSIGINT = "CATCHABLE_SIGINT"
    case terminalLoss = "TERMINAL_LOSS"
    case setupFailure = "SETUP_FAILURE"
    case ownerClose = "OWNER_CLOSE"
}

package enum SessionError: Error, Equatable {
    case invalidTransition(from: SessionState, event: String)
    case nativeOperationFailed(operation: String, code: Int32?)
    case injectedFailure(FailureInjectionID, TokenKind)
    case missingNativeSnapshot(SignalKind)
    case missingTermiosBaseline
    case suspendRestoreFailed
    case resumeBaselineFailed
}

package struct TeardownTransition: Sendable, Equatable {
    package var tokenID: String
    package var kind: TokenKind
    package var action: String
    package var succeeded: Bool
    package var receiptSequence: Int?
    package var detail: String?
    package var errorCode: Int32? = nil
}

package struct TeardownEvidence: Sendable, Equatable {
    package var entryReason: TeardownEntryReason
    package var stateBefore: SessionState
    package var epochID: UInt64?
    package var transitions: [TeardownTransition]
    package var finalState: SessionState
    package var failed: Bool
    package var sigTstpInheritedRestored: Bool
    package var wasNoOp: Bool
    package var terminalLossClassification: TerminalLossClassification?
    package var terminalLossEqualityResult: Bool? = nil
    package var terminalLossEqualityQueryable: Bool = false
}

package struct TeardownResult: Sendable, Equatable {
    package var evidence: TeardownEvidence
    package var clean: Bool
}

package enum NotificationOutcome: Sendable, Equatable {
    case ignored
    case ignoredTerminalState
    case sigintClosed(TeardownResult)
    case resizeInvalidated(count: UInt64, columns: UInt16, rows: UInt16, pending: Bool)
    case suspendRequested
    case suspendFailed(TeardownResult)
    case resumeCompleted
    case resumeFailed(TeardownResult)
}

/// Instance-owned terminal session. No global singleton exists; suspend
/// restoration and final teardown are distinct state-machine paths.
package final class TerminalSession {
    package let sessionID: String
    package private(set) var state: SessionState
    package private(set) var epochID: UInt64
    package let ledger: TokenLedger
    package let native: NativeAdapter
    package let hostProfile: String
    package let failureInjection: FailureInjectionID?
    package let epochModePolicy: EpochModePolicy

    package private(set) var operationReceipts: [NativeReceipt] = []
    package private(set) var snapshotRecords: [NativeSnapshotRecord] = []
    package private(set) var latestColumns: UInt16 = 0
    package private(set) var latestRows: UInt16 = 0
    package private(set) var pendingInvalidation: Bool = false
    package private(set) var invalidationCount: UInt64 = 0
    package private(set) var resizeObservationCount: UInt64 = 0
    package private(set) var resizeQueryFailureCount: UInt64 = 0
    package private(set) var resizeDrainCount: UInt64 = 0
    package private(set) var notificationsConsumed: UInt64 = 0
    package private(set) var inputAdmissionClosed: Bool = false
    package private(set) var sigintEvidence: SIGINTEvidence?
    package private(set) var lastTeardownResult: TeardownResult?
    package private(set) var terminalLossClassification: TerminalLossClassification?
    package private(set) var terminalLossEqualityResult: Bool?
    package private(set) var terminalLossEqualityQueryable: Bool = false
    package private(set) var terminalLossQueryFailed: Bool = false
    package private(set) var epochActive: Bool = false

    private var sessionBaselineTermios: TermiosSnapshot?
    private var sessionBaselineWindow: WindowSizeSnapshot?
    private var currentEpochBaselineTermios: TermiosSnapshot?
    private var currentEpochBaselineWindow: WindowSizeSnapshot?
    private var inheritedSnapshots: [SignalKind: SigactionSnapshot] = [:]
    private var sigTstpBridgeEverInstalled: Bool = false
    private var sigTstpInheritedRestored: Bool = false
    private var teardownSequence: UInt64 = 0
    private var sigintNotificationCounter: UInt64 = 0

    package init(
        sessionID: String = "P04-SESSION-0001",
        native: NativeAdapter,
        failureInjection: FailureInjectionID? = nil,
        epochModePolicy: EpochModePolicy = .keyboardSafe
    ) {
        self.sessionID = sessionID
        self.native = native
        self.hostProfile = native.hostProfile
        self.failureInjection = failureInjection
        self.epochModePolicy = epochModePolicy
        self.state = .new
        self.epochID = 0
        self.ledger = TokenLedger(hostProfile: native.hostProfile)
    }

    package var isTerminalState: Bool {
        state == .closed || state == .failedClosed
    }

    package var inheritedSIGINTBridgeTerminal: Bool {
        guard let bridge = ledger.token(kind: .s08InstalledSIGINTBridge) else { return true }
        return bridge.state == .restoredOrReleased
    }

    package var inheritedSIGINTSnapshotConsumed: Bool {
        guard let snapshot = ledger.token(kind: .s04InheritedSIGINT) else { return false }
        return snapshot.state == .restoredOrReleased
            && snapshot.finalDisposition == .consumedByExactRestore
    }

    // MARK: - Acquisition

    package func start() throws {
        guard state == .new else {
            throw SessionError.invalidTransition(from: state, event: "start")
        }
        let (classification, classifyReceipt) = native.classifyCapture()
        record(classifyReceipt)
        guard classifyReceipt.succeeded else {
            throw SessionError.nativeOperationFailed(operation: classifyReceipt.operation, code: classifyReceipt.errorCode)
        }
        if classification == .headless {
            state = .classifiedHeadless
            return
        }
        state = .classifiedTerminal
        state = .sessionAcquiring

        // Plan order: restoration descriptor first, then the exact native
        // baseline captured through that descriptor, then remaining session
        // resources and the first epoch.
        let (descriptor, fdReceipt) = native.acquireRestorationDescriptor()
        record(fdReceipt)
        guard fdReceipt.succeeded, let descriptor else {
            throw SessionError.nativeOperationFailed(operation: fdReceipt.operation, code: fdReceipt.errorCode)
        }
        _ = try ledger.acquire(
            kind: .s01RestorationDescriptor,
            epochID: nil,
            receipt: fdReceipt,
            nativeHandle: descriptor
        )
        try injectIfNeeded(after: .s01RestorationDescriptor, phase: .initialAcquisition)

        let (termios, termiosReceipt) = native.captureTermios()
        record(termiosReceipt)
        guard termiosReceipt.succeeded, let termios else {
            throw SessionError.nativeOperationFailed(operation: termiosReceipt.operation, code: termiosReceipt.errorCode)
        }
        let (window, windowReceipt) = native.captureWindowSize()
        record(windowReceipt)
        guard windowReceipt.succeeded, let window else {
            throw SessionError.nativeOperationFailed(operation: windowReceipt.operation, code: windowReceipt.errorCode)
        }
        sessionBaselineTermios = termios
        sessionBaselineWindow = window
        latestColumns = window.columns
        latestRows = window.rows
        snapshotRecords.append(NativeSnapshotRecord(
            phase: "SESSION_BASELINE",
            termiosDigest: termios.digest,
            windowColumns: window.columns,
            windowRows: window.rows,
            receiptSequence: windowReceipt.sequence
        ))
        state = .sessionSnapshotCaptured
        state = .sessionAcquiring

        try acquireSessionLifetime()
        try beginEpoch(id: 1, baselineTermios: termios, baselineWindow: window, entryState: .epochAcquiring)
        state = .active
    }

    private func acquireSessionLifetime() throws {
        let (pipe, pipeReceipt) = native.createSelfPipe()
        record(pipeReceipt)
        guard pipeReceipt.succeeded, let pipe else {
            throw SessionError.nativeOperationFailed(operation: pipeReceipt.operation, code: pipeReceipt.errorCode)
        }
        _ = try ledger.acquire(
            kind: .s02SelfPipeRead,
            epochID: nil,
            receipt: pipeReceipt,
            nativeHandle: pipe.readFD
        )
        _ = try ledger.acquire(
            kind: .s03SelfPipeWrite,
            epochID: nil,
            receipt: pipeReceipt,
            nativeHandle: pipe.writeFD
        )
        // pipe() returns both endpoints atomically; one immediate post-call
        // injection boundary, while both tokens remain individually closeable.
        try injectIfNeeded(after: .s02SelfPipeRead, phase: .initialAcquisition)

        try snapshotAndInstall(
            signal: .sigint,
            snapshotKind: .s04InheritedSIGINT,
            bridgeKind: .s08InstalledSIGINTBridge
        )
        try snapshotAndInstall(
            signal: .sigwinch,
            snapshotKind: .s05InheritedSIGWINCH,
            bridgeKind: .s09InstalledSIGWINCHBridge
        )
        try snapshotAndInstall(
            signal: .sigcont,
            snapshotKind: .s07InheritedSIGCONT,
            bridgeKind: .s10InstalledSIGCONTBridge
        )

        let (bookkeeping, bookkeepingReceipt) = native.recordSessionBookkeeping()
        record(bookkeepingReceipt)
        guard bookkeepingReceipt.succeeded else {
            throw SessionError.nativeOperationFailed(
                operation: bookkeepingReceipt.operation,
                code: bookkeepingReceipt.errorCode
            )
        }
        _ = try ledger.acquire(
            kind: .s11JobControlBookkeeping,
            epochID: nil,
            receipt: bookkeepingReceipt,
            postDigest: SHA256.hex(bookkeeping)
        )
    }

    private func snapshotAndInstall(
        signal: SignalKind,
        snapshotKind: TokenKind,
        bridgeKind: TokenKind
    ) throws {
        let (snapshot, snapshotReceipt) = native.snapshotSignal(signal)
        record(snapshotReceipt)
        guard snapshotReceipt.succeeded, let snapshot else {
            throw SessionError.nativeOperationFailed(
                operation: snapshotReceipt.operation,
                code: snapshotReceipt.errorCode
            )
        }
        inheritedSnapshots[signal] = snapshot
        snapshotRecords.append(NativeSnapshotRecord(
            phase: "INHERITED_\(signal.rawValue)",
            signal: signal,
            signalDigest: snapshot.digest,
            receiptSequence: snapshotReceipt.sequence
        ))
        _ = try ledger.acquire(kind: snapshotKind, epochID: nil, receipt: snapshotReceipt)

        let installReceipt = native.installSignalBridge(signal)
        record(installReceipt)
        guard installReceipt.succeeded else {
            throw SessionError.nativeOperationFailed(
                operation: installReceipt.operation,
                code: installReceipt.errorCode
            )
        }
        _ = try ledger.acquire(kind: bridgeKind, epochID: nil, receipt: installReceipt)
        try injectIfNeeded(after: bridgeKind, phase: .initialAcquisition)
    }

    private func beginEpoch(
        id: UInt64,
        baselineTermios: TermiosSnapshot,
        baselineWindow: WindowSizeSnapshot,
        entryState: SessionState
    ) throws {
        epochID = id
        currentEpochBaselineTermios = baselineTermios
        currentEpochBaselineWindow = baselineWindow
        epochActive = false
        state = entryState

        if inheritedSnapshots[.sigtstp] == nil {
            let (snapshot, snapshotReceipt) = native.snapshotSignal(.sigtstp)
            record(snapshotReceipt)
            guard snapshotReceipt.succeeded, let snapshot else {
                throw SessionError.missingNativeSnapshot(.sigtstp)
            }
            inheritedSnapshots[.sigtstp] = snapshot
            snapshotRecords.append(NativeSnapshotRecord(
                phase: "INHERITED_SIGTSTP",
                signal: .sigtstp,
                signalDigest: snapshot.digest,
                receiptSequence: snapshotReceipt.sequence
            ))
            _ = try ledger.acquire(kind: .s06InheritedSIGTSTP, epochID: nil, receipt: snapshotReceipt)
        }

        let phase: FailureInjectionPhase = entryState == .epochAcquiring
            ? .initialAcquisition
            : .resumeReacquisition

        let installReceipt = native.installSignalBridge(.sigtstp)
        record(installReceipt)
        guard installReceipt.succeeded else {
            throw SessionError.nativeOperationFailed(
                operation: installReceipt.operation,
                code: installReceipt.errorCode
            )
        }
        _ = try ledger.acquire(
            kind: .e08SIGTSTPInterception,
            epochID: id,
            receipt: installReceipt,
            failureInjectionRow: TokenKind.e08SIGTSTPInterception.failureInjectionRow(for: phase)
        )
        sigTstpBridgeEverInstalled = true
        try injectIfNeeded(after: .e08SIGTSTPInterception, phase: phase)

        let termiosReceipt = native.applyEpochTermios(baseline: baselineTermios)
        record(termiosReceipt)
        guard termiosReceipt.succeeded else {
            throw SessionError.nativeOperationFailed(
                operation: termiosReceipt.operation,
                code: termiosReceipt.errorCode
            )
        }
        _ = try ledger.acquire(
            kind: .e01TermiosDelta,
            epochID: id,
            receipt: termiosReceipt,
            preDigest: baselineTermios.digest,
            failureInjectionRow: TokenKind.e01TermiosDelta.failureInjectionRow(for: phase)
        )
        try injectIfNeeded(after: .e01TermiosDelta, phase: phase)

        for kind in epochModePolicy.epochControlKinds {
            let bytes = ControlBytes.enableBytes(for: kind)
            let receipt = native.writeControlBytes(bytes, label: kind.rawValue)
            record(receipt)
            guard receipt.succeeded else {
                throw SessionError.nativeOperationFailed(operation: receipt.operation, code: receipt.errorCode)
            }
            _ = try ledger.acquire(
                kind: kind,
                epochID: id,
                receipt: receipt,
                enableBytes: bytes,
                failureInjectionRow: kind.failureInjectionRow(for: phase)
            )
            try injectIfNeeded(after: kind, phase: phase)
        }
        epochActive = true
    }

    private func injectIfNeeded(after kind: TokenKind, phase: FailureInjectionPhase) throws {
        guard let injection = failureInjection,
              let row = FailureInjectionManifest.row(for: injection) else {
            return
        }
        guard row.phase == phase, row.tokenKind == kind else { return }
        throw SessionError.injectedFailure(injection, kind)
    }

    // MARK: - Notifications (normal control context only)

    @discardableResult
    package func consumeNotifications() -> [NotificationOutcome] {
        let notifications = native.drainNotifications()
        var outcomes: [NotificationOutcome] = []
        for notification in notifications {
            let outcome = handleNotification(notification)
            outcomes.append(outcome)
            if case .sigintClosed = outcome { break }
        }
        return outcomes
    }

    package func handleNotification(_ notification: SessionNotification) -> NotificationOutcome {
        guard !isTerminalState else { return .ignoredTerminalState }
        notificationsConsumed += 1
        switch notification {
        case .sigint:
            sigintNotificationCounter += 1
            let receiptID = "SIGINT-NOTIFICATION-\(sigintNotificationCounter)"
            inputAdmissionClosed = true
            let result = finalTeardown(reason: .catchableSIGINT)
            let repeated = verifyRepeatedTeardownNoOp()
            sigintEvidence = SIGINTEvidence(
                notificationReceiptID: receiptID,
                consumedInNormalContext: true,
                restorationPerformedInSignalContext: false,
                teardownEntryReason: .catchableSIGINT,
                finalState: result.evidence.finalState,
                inheritedSIGINTRestored: inheritedSIGINTBridgeTerminal && inheritedSIGINTSnapshotConsumed,
                repeatedTeardownNoOp: repeated
            )
            return .sigintClosed(result)

        case .sigwinch:
            handleResizeNotification()
            return .resizeInvalidated(
                count: invalidationCount,
                columns: latestColumns,
                rows: latestRows,
                pending: pendingInvalidation
            )

        case .sigtstp:
            guard state == .active else { return .ignored }
            do {
                try requestSuspend()
                return .suspendRequested
            } catch {
                let result = finalTeardown(reason: .thrownError)
                return .suspendFailed(result)
            }

        case .sigcont:
            guard state == .suspended else { return .ignored }
            do {
                try resume()
                return .resumeCompleted
            } catch {
                let result = finalTeardown(reason: .thrownError)
                return .resumeFailed(result)
            }
        }
    }

    package func handleResizeNotification() {
        let (size, receipt) = native.latestWindowSize()
        record(receipt)
        resizeObservationCount += 1
        guard receipt.succeeded, let size else {
            resizeQueryFailureCount += 1
            return
        }
        latestColumns = size.columns
        latestRows = size.rows
        if !pendingInvalidation {
            pendingInvalidation = true
            invalidationCount += 1
        }
    }

    package func drainResizeInvalidation() {
        guard pendingInvalidation else { return }
        pendingInvalidation = false
        resizeDrainCount += 1
    }

    // MARK: - Suspend / resume

    package func requestSuspend() throws {
        guard state == .active else {
            throw SessionError.invalidTransition(from: state, event: "requestSuspend")
        }
        state = .epochQuiescing
        inputAdmissionClosed = true
        state = .epochRestoringForSuspend

        for kind in TokenKind.epochReverseRestorationOrder where kind != .e08SIGTSTPInterception {
            guard let token = ledger.currentEpochToken(kind: kind, epoch: epochID) else { continue }
            let transition = restoreEpochToken(token, action: "suspend_restore")
            if !transition.succeeded {
                throw SessionError.suspendRestoreFailed
            }
        }

        guard let e08 = ledger.currentEpochToken(kind: .e08SIGTSTPInterception, epoch: epochID) else {
            throw SessionError.suspendRestoreFailed
        }
        let defaultSnapshot = SigactionSnapshot.defaultDisposition(signal: .sigtstp)
        let restoreReceipt = native.restoreSignal(.sigtstp, snapshot: defaultSnapshot)
        record(restoreReceipt)
        let e08Restored = ledger.restore(
            e08.id,
            receipt: restoreReceipt,
            disposition: .restoredBySuspendTransition
        )
        guard e08Restored else {
            throw SessionError.suspendRestoreFailed
        }
        epochActive = false

        // Deterministic injection point after the successful PE08 -> SIG_DFL
        // transition and before the mandatory self-stop.
        try injectIfNeeded(after: .e08SIGTSTPInterception, phase: .suspendTransition)

        let selfStopReceipt = native.selfSignal(.sigtstp)
        record(selfStopReceipt)
        guard selfStopReceipt.succeeded else {
            throw SessionError.nativeOperationFailed(
                operation: selfStopReceipt.operation,
                code: selfStopReceipt.errorCode
            )
        }
        state = .suspended
    }

    package func resume() throws {
        guard state == .suspended else {
            throw SessionError.invalidTransition(from: state, event: "resume")
        }
        state = .resumeBaselineCapturing

        let (termios, termiosReceipt) = native.captureTermios()
        record(termiosReceipt)
        guard termiosReceipt.succeeded, let termios else {
            throw SessionError.resumeBaselineFailed
        }
        let (window, windowReceipt) = native.captureWindowSize()
        record(windowReceipt)
        guard windowReceipt.succeeded, let window else {
            throw SessionError.resumeBaselineFailed
        }
        snapshotRecords.append(NativeSnapshotRecord(
            phase: "RESUME_BASELINE",
            termiosDigest: termios.digest,
            windowColumns: window.columns,
            windowRows: window.rows,
            receiptSequence: windowReceipt.sequence
        ))
        latestColumns = window.columns
        latestRows = window.rows

        state = .epochReacquiring
        try beginEpoch(
            id: epochID + 1,
            baselineTermios: termios,
            baselineWindow: window,
            entryState: .epochReacquiring
        )
        state = .active
        inputAdmissionClosed = false
    }

    // MARK: - Terminal loss

    package func handleTerminalLoss() -> TeardownResult {
        guard !isTerminalState else {
            return lastTeardownResult ?? noOpResult(reason: .terminalLoss)
        }
        inputAdmissionClosed = true
        state = .terminalLost
        return finalTeardown(reason: .terminalLoss)
    }

    // MARK: - Final teardown

    @discardableResult
    package func finalTeardown(reason: TeardownEntryReason) -> TeardownResult {
        if isTerminalState {
            return noOpResult(reason: reason)
        }
        let stateBefore = state
        state = .finalTeardown
        inputAdmissionClosed = true
        var transitions: [TeardownTransition] = []
        var failed = false

        // 1. Current active-epoch terminal modes, exact reverse acquisition.
        for kind in TokenKind.epochReverseRestorationOrder where kind != .e08SIGTSTPInterception {
            guard let token = ledger.currentEpochToken(kind: kind, epoch: epochID) else { continue }
            let transition = restoreEpochToken(token, action: "final_restore")
            transitions.append(transition)
            if !transition.succeeded { failed = true }
        }

        // 2. Remove current E08 and restore the exact inherited SIGTSTP
        //    disposition. If the epoch was already suspended, E08 is terminal
        //    and the inherited disposition is restored through S06 once.
        var e08ActiveAttemptFailed = false
        if let e08 = ledger.tokens.last(where: {
            $0.kind == .e08SIGTSTPInterception && $0.epochID == epochID
        }), e08.restoreAttemptCount > 0, e08.restoreSuccessCount == 0 {
            // A prior failed E08 restore is terminal; never retry it through
            // the inherited S06 token.
            e08ActiveAttemptFailed = true
            failed = true
        }
        if let e08 = ledger.currentEpochToken(kind: .e08SIGTSTPInterception, epoch: epochID) {
            if e08.restoreAttemptCount == 0, let snapshot = inheritedSnapshots[.sigtstp] {
                let receipt = native.restoreSignal(.sigtstp, snapshot: snapshot)
                record(receipt)
                let ok = ledger.restore(e08.id, receipt: receipt, disposition: .restored)
                transitions.append(TeardownTransition(
                    tokenID: e08.id,
                    kind: e08.kind,
                    action: "restore_inherited_sigtstp",
                    succeeded: ok,
                    receiptSequence: receipt.sequence,
                    detail: nil,
                    errorCode: receipt.errorCode
                ))
                if ok {
                    sigTstpInheritedRestored = true
                    if let s06 = ledger.token(kind: .s06InheritedSIGTSTP), s06.state == .owned {
                        _ = ledger.markSnapshotConsumed(s06.id)
                    }
                } else {
                    failed = true
                    e08ActiveAttemptFailed = true
                    if let s06 = ledger.token(kind: .s06InheritedSIGTSTP), s06.state == .owned {
                        _ = ledger.markSnapshotRestoreFailed(s06.id, receipt: receipt)
                    }
                }
            } else {
                failed = true
                e08ActiveAttemptFailed = true
            }
        }

        if !sigTstpInheritedRestored,
           !e08ActiveAttemptFailed,
           sigTstpBridgeEverInstalled,
           let s06 = ledger.token(kind: .s06InheritedSIGTSTP),
           s06.state == .owned,
           s06.restoreAttemptCount == 0,
           let snapshot = inheritedSnapshots[.sigtstp] {
            let receipt = native.restoreSignal(.sigtstp, snapshot: snapshot)
            record(receipt)
            let ok = receipt.succeeded
            if ok {
                _ = ledger.markSnapshotConsumed(s06.id)
                sigTstpInheritedRestored = true
            } else {
                _ = ledger.markSnapshotRestoreFailed(s06.id, receipt: receipt)
                failed = true
            }
            transitions.append(TeardownTransition(
                tokenID: s06.id,
                kind: s06.kind,
                action: "restore_inherited_sigtstp_suspended_path",
                succeeded: ok,
                receiptSequence: receipt.sequence,
                detail: nil,
                errorCode: receipt.errorCode
            ))
        }

        if !sigTstpBridgeEverInstalled,
           let s06 = ledger.token(kind: .s06InheritedSIGTSTP),
           s06.state == .owned {
            _ = ledger.markNotRequired(s06.id)
            transitions.append(TeardownTransition(
                tokenID: s06.id,
                kind: s06.kind,
                action: "mark_not_required",
                succeeded: true,
                receiptSequence: nil,
                detail: "SIGTSTP bridge never installed"
            ))
        }

        // 3. SESSION-lifetime bridges in reverse ownership order.
        if !restoreSessionBridge(
            bridgeKind: .s10InstalledSIGCONTBridge,
            snapshotKind: .s07InheritedSIGCONT,
            signal: .sigcont,
            transitions: &transitions
        ) { failed = true }

        if !restoreSessionBridge(
            bridgeKind: .s09InstalledSIGWINCHBridge,
            snapshotKind: .s05InheritedSIGWINCH,
            signal: .sigwinch,
            transitions: &transitions
        ) { failed = true }

        if !restoreSessionBridge(
            bridgeKind: .s08InstalledSIGINTBridge,
            snapshotKind: .s04InheritedSIGINT,
            signal: .sigint,
            transitions: &transitions
        ) { failed = true }

        // 4. Terminal-loss equality proof while the restoration descriptor is
        //    still owned and queryable. The query result is recorded factually;
        //    classification is decided once after all owned obligations.
        if reason == .terminalLoss {
            if let baselineTermios = currentEpochBaselineTermios ?? sessionBaselineTermios,
               let baselineWindow = currentEpochBaselineWindow ?? sessionBaselineWindow {
                let (query, receipt) = native.queryNativeEquality(
                    termios: baselineTermios,
                    window: baselineWindow
                )
                record(receipt)
                switch query {
                case .equal(let value):
                    terminalLossEqualityResult = value
                    terminalLossEqualityQueryable = true
                case .unqueryable:
                    terminalLossEqualityQueryable = false
                case .failed:
                    terminalLossEqualityQueryable = false
                    terminalLossQueryFailed = true
                }
            }
        }

        // 5. SESSION descriptors: self-pipe write, self-pipe read, restoration.
        if !closeDescriptorToken(.s03SelfPipeWrite, transitions: &transitions) { failed = true }
        if !closeDescriptorToken(.s02SelfPipeRead, transitions: &transitions) { failed = true }
        if !closeDescriptorToken(.s01RestorationDescriptor, transitions: &transitions) { failed = true }

        // 6. SESSION bookkeeping without a native handle is released only after
        //    all dependent native tokens are terminal.
        if let s11 = ledger.token(kind: .s11JobControlBookkeeping), s11.state == .owned {
            let ok = ledger.markBookkeepingReleased(s11.id)
            transitions.append(TeardownTransition(
                tokenID: s11.id,
                kind: s11.kind,
                action: "release_session_bookkeeping",
                succeeded: ok,
                receiptSequence: nil,
                detail: nil
            ))
            if !ok { failed = true }
        }

        // Terminal-loss classification reports observed equality/query facts.
        // It is independent from teardown success: a destroyed disposable PTY
        // may explain failed restores, but cannot make those obligations clean.
        if reason == .terminalLoss {
            let ioFailure = transitions.contains {
                !$0.succeeded && isTerminalLossIOError($0.errorCode)
            }
            let nonIOFailure = transitions.contains {
                !$0.succeeded && !isTerminalLossIOError($0.errorCode)
            }
            if terminalLossQueryFailed || terminalLossEqualityResult == false || nonIOFailure {
                terminalLossClassification = .restorationUnproven
                failed = true
            } else if terminalLossEqualityResult == true && !ioFailure {
                terminalLossClassification = .restoredWithNativeEquality
            } else {
                terminalLossClassification = .disposablePTYDestroyed
            }
        }

        // A factual terminal-loss classification never erases a required
        // restoration or release failure recorded by the ownership ledger.
        let ledgerFailure = ledger.tokens.contains {
            $0.finalDisposition == .restoreFailed || $0.finalDisposition == .releaseFailed
        }
        if ledgerFailure { failed = true }

        state = failed ? .failedClosed : .closed
        epochActive = false
        teardownSequence += 1

        let evidence = TeardownEvidence(
            entryReason: reason,
            stateBefore: stateBefore,
            epochID: epochID == 0 ? nil : epochID,
            transitions: transitions,
            finalState: state,
            failed: failed,
            sigTstpInheritedRestored: sigTstpInheritedRestored,
            wasNoOp: false,
            terminalLossClassification: terminalLossClassification,
            terminalLossEqualityResult: terminalLossEqualityResult,
            terminalLossEqualityQueryable: terminalLossEqualityQueryable
        )
        let result = TeardownResult(evidence: evidence, clean: !failed && state == .closed)
        lastTeardownResult = result
        return result
    }

    @discardableResult
    package func verifyRepeatedTeardownNoOp() -> Bool {
        let previous = lastTeardownResult
        let result = finalTeardown(reason: .ownerClose)
        lastTeardownResult = previous
        let noOp = result.evidence.wasNoOp && result.evidence.transitions.isEmpty
        if noOp, sigintEvidence != nil {
            sigintEvidence?.repeatedTeardownNoOp = true
        }
        return noOp
    }

    private func restoreEpochToken(_ token: Token, action: String) -> TeardownTransition {
        guard token.restoreAttemptCount == 0 else {
            return TeardownTransition(
                tokenID: token.id,
                kind: token.kind,
                action: action,
                succeeded: false,
                receiptSequence: token.restoreReceiptSequence,
                detail: "prior restore attempt recorded"
            )
        }
        switch token.kind {
        case .e01TermiosDelta:
            guard let baseline = currentEpochBaselineTermios ?? sessionBaselineTermios else {
                return TeardownTransition(
                    tokenID: token.id,
                    kind: token.kind,
                    action: action,
                    succeeded: false,
                    receiptSequence: nil,
                    detail: "missing termios baseline"
                )
            }
            let receipt = native.restoreTermios(baseline: baseline)
            record(receipt)
            let ok = ledger.restore(token.id, receipt: receipt, disposition: .restored)
            return TeardownTransition(
                tokenID: token.id,
                kind: token.kind,
                action: action,
                succeeded: ok,
                receiptSequence: receipt.sequence,
                detail: nil,
                errorCode: receipt.errorCode
            )

        case .e02AlternateScreen, .e03CursorHidden, .e04BracketedPaste,
             .e05FocusReporting, .e06ButtonEventMouse, .e06AnyMotionMouse,
             .e07SGRMouse:
            let bytes = ControlBytes.restoreBytes(for: token.kind)
            let receipt = native.writeControlBytes(bytes, label: token.kind.restoreOperation)
            record(receipt)
            let ok = ledger.restore(
                token.id,
                receipt: receipt,
                disposition: .restored,
                restoreBytes: bytes
            )
            return TeardownTransition(
                tokenID: token.id,
                kind: token.kind,
                action: action,
                succeeded: ok,
                receiptSequence: receipt.sequence,
                detail: nil,
                errorCode: receipt.errorCode
            )

        default:
            return TeardownTransition(
                tokenID: token.id,
                kind: token.kind,
                action: action,
                succeeded: false,
                receiptSequence: nil,
                detail: "unexpected epoch token kind"
            )
        }
    }

    private func restoreSessionBridge(
        bridgeKind: TokenKind,
        snapshotKind: TokenKind,
        signal: SignalKind,
        transitions: inout [TeardownTransition]
    ) -> Bool {
        guard let bridge = ledger.token(kind: bridgeKind), bridge.state == .owned else {
            if let snapshot = ledger.token(kind: snapshotKind), snapshot.state == .owned {
                _ = ledger.markNotRequired(snapshot.id)
                transitions.append(TeardownTransition(
                    tokenID: snapshot.id,
                    kind: snapshot.kind,
                    action: "mark_not_required",
                    succeeded: true,
                    receiptSequence: nil,
                    detail: "bridge never installed"
                ))
            }
            return true
        }
        guard let snapshotToken = ledger.token(kind: snapshotKind),
              let snapshot = inheritedSnapshots[signal] else {
            return false
        }
        guard bridge.restoreAttemptCount == 0 else { return false }
        let receipt = native.restoreSignal(signal, snapshot: snapshot)
        record(receipt)
        let ok = ledger.restore(bridge.id, receipt: receipt, disposition: .restored)
        transitions.append(TeardownTransition(
            tokenID: bridge.id,
            kind: bridge.kind,
            action: "restore_inherited_\(signal.rawValue.lowercased())",
            succeeded: ok,
            receiptSequence: receipt.sequence,
            detail: nil,
            errorCode: receipt.errorCode
        ))
        if ok {
            _ = ledger.markSnapshotConsumed(snapshotToken.id)
        } else {
            _ = ledger.markSnapshotRestoreFailed(snapshotToken.id, receipt: receipt)
        }
        return ok
    }

    private func closeDescriptorToken(_ kind: TokenKind, transitions: inout [TeardownTransition]) -> Bool {
        guard let token = ledger.token(kind: kind), token.state == .owned else { return true }
        guard token.closeCount == 0 else { return false }
        guard let descriptor = token.nativeHandle else {
            transitions.append(TeardownTransition(
                tokenID: token.id,
                kind: kind,
                action: "close_descriptor",
                succeeded: false,
                receiptSequence: nil,
                detail: "missing native handle"
            ))
            return false
        }
        let receipt = native.closeDescriptor(descriptor, label: kind.rawValue)
        record(receipt)
        let ok = ledger.release(token.id, receipt: receipt, disposition: .released)
        transitions.append(TeardownTransition(
            tokenID: token.id,
            kind: kind,
            action: "close_descriptor",
            succeeded: ok,
            receiptSequence: receipt.sequence,
            detail: nil,
            errorCode: receipt.errorCode
        ))
        return ok
    }

    private func noOpResult(reason: TeardownEntryReason) -> TeardownResult {
        let evidence = TeardownEvidence(
            entryReason: reason,
            stateBefore: state,
            epochID: epochID == 0 ? nil : epochID,
            transitions: [],
            finalState: state,
            failed: state == .failedClosed,
            sigTstpInheritedRestored: sigTstpInheritedRestored,
            wasNoOp: true,
            terminalLossClassification: terminalLossClassification,
            terminalLossEqualityResult: terminalLossEqualityResult,
            terminalLossEqualityQueryable: terminalLossEqualityQueryable
        )
        return TeardownResult(evidence: evidence, clean: state == .closed)
    }

    private func record(_ receipt: NativeReceipt) {
        operationReceipts.append(receipt)
    }

    /// POSIX EIO=5 and ENOTTY=25 on both Darwin and Glibc hosts. EBADF is not a
    /// destroyed-PTY limitation and remains fatal.
    private func isTerminalLossIOError(_ code: Int32?) -> Bool {
        code == 5 || code == 25
    }
}
