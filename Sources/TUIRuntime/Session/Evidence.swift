package struct NativeSnapshotRecord: Sendable, Equatable {
    package var phase: String
    package var termiosDigest: String?
    package var windowColumns: UInt16?
    package var windowRows: UInt16?
    package var signal: SignalKind?
    package var signalDigest: String?
    package var receiptSequence: Int

    package init(
        phase: String,
        termiosDigest: String? = nil,
        windowColumns: UInt16? = nil,
        windowRows: UInt16? = nil,
        signal: SignalKind? = nil,
        signalDigest: String? = nil,
        receiptSequence: Int
    ) {
        self.phase = phase
        self.termiosDigest = termiosDigest
        self.windowColumns = windowColumns
        self.windowRows = windowRows
        self.signal = signal
        self.signalDigest = signalDigest
        self.receiptSequence = receiptSequence
    }
}

package struct SIGINTEvidence: Sendable, Equatable {
    package var notificationReceiptID: String
    package var consumedInNormalContext: Bool
    package var restorationPerformedInSignalContext: Bool
    package var teardownEntryReason: TeardownEntryReason
    package var finalState: SessionState
    package var inheritedSIGINTRestored: Bool
    package var repeatedTeardownNoOp: Bool
}
