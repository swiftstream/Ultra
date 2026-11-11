package enum LedgerError: Error, Equatable {
    case duplicateActiveToken(TokenKind, epoch: UInt64?)
    case epochTokenWithoutEpoch(TokenKind)
    case unknownToken(String)
}

/// Exactly-once token ledger. Every native ownership mutation is represented
/// here; teardown consumes tokens, never raw state.
package final class TokenLedger {
    package private(set) var tokens: [Token] = []
    package private(set) var nextAcquisitionSequence: Int = 1
    private var nextTokenNumber: Int = 1
    private let hostProfile: String

    package init(hostProfile: String) {
        self.hostProfile = hostProfile
    }

    @discardableResult
    package func acquire(
        kind: TokenKind,
        epochID: UInt64?,
        receipt: NativeReceipt,
        enableBytes: [UInt8] = [],
        preDigest: String? = nil,
        postDigest: String? = nil,
        nativeHandle: Int32? = nil,
        failureInjectionRow: FailureInjectionID? = nil
    ) throws -> String {
        if kind.lifetime == .epoch && epochID == nil {
            throw LedgerError.epochTokenWithoutEpoch(kind)
        }
        if tokens.contains(where: { $0.kind == kind && $0.epochID == epochID && $0.state == .owned }) {
            throw LedgerError.duplicateActiveToken(kind, epoch: epochID)
        }
        var digits = String(nextTokenNumber)
        while digits.count < 4 {
            digits = "0" + digits
        }
        let id = "T" + digits
        nextTokenNumber += 1
        let token = Token(
            id: id,
            kind: kind,
            lifetime: kind.lifetime,
            epochID: epochID,
            acquisitionSequence: nextAcquisitionSequence,
            hostProfile: hostProfile,
            nativeOperation: kind.nativeOperation,
            restoreOperation: kind.restoreOperation,
            failureInjectionRow: failureInjectionRow ?? kind.failureInjectionRow,
            state: .owned,
            acquired: true,
            restoreRequired: kind.lifetime == .epoch || kind.lifetime == .session,
            restoreAttemptCount: 0,
            restoreSuccessCount: 0,
            closeCount: 0,
            emittedEnableBytes: enableBytes,
            emittedRestoreBytes: [],
            preDigest: preDigest ?? receipt.preDigest,
            postDigest: postDigest ?? receipt.postDigest,
            finalDisposition: .notOwned,
            nativeHandle: nativeHandle,
            restoreReceiptSequence: nil,
            closeReceiptSequence: nil
        )
        nextAcquisitionSequence += 1
        tokens.append(token)
        return id
    }

    /// Returns true only when the native operation succeeded and the token
    /// reached a terminal restored disposition. A failed attempt is recorded
    /// as the sole attempt and can never be retried.
    @discardableResult
    package func restore(
        _ id: String,
        receipt: NativeReceipt,
        disposition: TokenDisposition,
        restoreBytes: [UInt8] = []
    ) -> Bool {
        guard let index = tokens.firstIndex(where: { $0.id == id }) else { return false }
        guard tokens[index].state == .owned else { return false }
        guard tokens[index].restoreAttemptCount == 0 else { return false }
        tokens[index].restoreAttemptCount = 1
        tokens[index].restoreReceiptSequence = receipt.sequence
        if receipt.succeeded {
            if !restoreBytes.isEmpty {
                tokens[index].emittedRestoreBytes = restoreBytes
            }
            tokens[index].restoreSuccessCount = 1
            tokens[index].state = .restoredOrReleased
            tokens[index].finalDisposition = disposition
            if let post = receipt.postDigest {
                tokens[index].postDigest = post
            }
            return true
        } else {
            // The sole failed attempt is terminal evidence; the session enters
            // failedClosed and can never retry this token.
            tokens[index].state = .restoredOrReleased
            tokens[index].finalDisposition = .restoreFailed
            return false
        }
    }

    /// Snapshot facts (S04/S05/S06/S07) are immutable evidence, not closeable
    /// resources. They become CONSUMED_BY_EXACT_RESTORE when the corresponding
    /// bridge restore completed, or NOT_REQUIRED when the bridge was never
    /// installed.
    @discardableResult
    package func markSnapshotConsumed(_ id: String) -> Bool {
        guard let index = tokens.firstIndex(where: { $0.id == id }) else { return false }
        guard tokens[index].state == .owned else { return false }
        guard tokens[index].restoreAttemptCount == 0 else { return false }
        tokens[index].state = .restoredOrReleased
        tokens[index].finalDisposition = .consumedByExactRestore
        tokens[index].restoreAttemptCount = 1
        return true
    }

    @discardableResult
    package func markSnapshotRestoreFailed(_ id: String, receipt: NativeReceipt) -> Bool {
        guard let index = tokens.firstIndex(where: { $0.id == id }) else { return false }
        guard tokens[index].state == .owned else { return false }
        guard tokens[index].restoreAttemptCount == 0 else { return false }
        tokens[index].restoreAttemptCount = 1
        tokens[index].restoreReceiptSequence = receipt.sequence
        tokens[index].state = .restoredOrReleased
        tokens[index].finalDisposition = .restoreFailed
        return false
    }

    @discardableResult
    package func markNotRequired(_ id: String) -> Bool {
        guard let index = tokens.firstIndex(where: { $0.id == id }) else { return false }
        guard tokens[index].state == .owned else { return false }
        tokens[index].state = .restoredOrReleased
        tokens[index].finalDisposition = .notRequired
        return true
    }

    @discardableResult
    package func markBookkeepingReleased(_ id: String) -> Bool {
        guard let index = tokens.firstIndex(where: { $0.id == id }) else { return false }
        guard tokens[index].state == .owned else { return false }
        guard tokens[index].closeCount == 0 else { return false }
        tokens[index].state = .restoredOrReleased
        tokens[index].finalDisposition = .released
        return true
    }

    /// Returns true only when the close succeeded. A failed close is recorded
    /// as the sole close attempt and can never be retried.
    @discardableResult
    package func release(_ id: String, receipt: NativeReceipt, disposition: TokenDisposition) -> Bool {
        guard let index = tokens.firstIndex(where: { $0.id == id }) else { return false }
        guard tokens[index].state == .owned else { return false }
        guard tokens[index].closeCount == 0 else { return false }
        tokens[index].closeCount = 1
        tokens[index].closeReceiptSequence = receipt.sequence
        if receipt.succeeded {
            tokens[index].state = .restoredOrReleased
            tokens[index].finalDisposition = disposition
            return true
        } else {
            tokens[index].state = .restoredOrReleased
            tokens[index].finalDisposition = .releaseFailed
            return false
        }
    }

    package func token(id: String) -> Token? {
        tokens.first { $0.id == id }
    }

    package func token(kind: TokenKind) -> Token? {
        tokens.last { $0.kind == kind }
    }

    package func currentEpochToken(kind: TokenKind, epoch: UInt64) -> Token? {
        tokens.first { $0.kind == kind && $0.epochID == epoch && $0.state == .owned }
    }

    package func ownedTokens(epoch: UInt64? = nil) -> [Token] {
        tokens.filter { $0.state == .owned && (epoch == nil || $0.epochID == epoch) }
    }

    package func tokens(kind: TokenKind) -> [Token] {
        tokens.filter { $0.kind == kind }
    }

    package var allTokensTerminal: Bool {
        tokens.allSatisfy { $0.state != .owned }
    }
}
