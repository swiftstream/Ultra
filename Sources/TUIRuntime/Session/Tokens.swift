package enum TokenLifetime: String, Sendable, CaseIterable {
    case session = "SESSION"
    case epoch = "EPOCH"
}

package enum TokenKind: String, Sendable, CaseIterable {
    case s01RestorationDescriptor = "S01_RESTORATION_DESCRIPTOR"
    case s02SelfPipeRead = "S02_SELF_PIPE_READ"
    case s03SelfPipeWrite = "S03_SELF_PIPE_WRITE"
    case s04InheritedSIGINT = "S04_INHERITED_SIGINT"
    case s05InheritedSIGWINCH = "S05_INHERITED_SIGWINCH"
    case s06InheritedSIGTSTP = "S06_INHERITED_SIGTSTP"
    case s07InheritedSIGCONT = "S07_INHERITED_SIGCONT"
    case s08InstalledSIGINTBridge = "S08_INSTALLED_SIGINT_BRIDGE"
    case s09InstalledSIGWINCHBridge = "S09_INSTALLED_SIGWINCH_BRIDGE"
    case s10InstalledSIGCONTBridge = "S10_INSTALLED_SIGCONT_BRIDGE"
    case s11JobControlBookkeeping = "S11_JOB_CONTROL_BOOKKEEPING"
    case e01TermiosDelta = "E01_TERMIOS_DELTA"
    case e02AlternateScreen = "E02_ALTERNATE_SCREEN"
    case e03CursorHidden = "E03_CURSOR_HIDDEN"
    case e04BracketedPaste = "E04_BRACKETED_PASTE"
    case e05FocusReporting = "E05_FOCUS_REPORTING"
    case e06ButtonEventMouse = "E06_BUTTON_EVENT_MOUSE"
    case e06AnyMotionMouse = "E06_ANY_MOTION_MOUSE"
    case e07SGRMouse = "E07_SGR_MOUSE"
    case e08SIGTSTPInterception = "E08_SIGTSTP_INTERCEPTION"
}

package enum TokenState: String, Sendable {
    case notOwned = "NOT_OWNED"
    case owned = "OWNED"
    case restoredOrReleased = "RESTORED_OR_RELEASED"
}

package enum TokenDisposition: String, Sendable {
    case notOwned = "NOT_OWNED"
    case restored = "RESTORED"
    case released = "RELEASED"
    case restoredBySuspendTransition = "RESTORED_BY_SUSPEND_TRANSITION"
    case consumedByExactRestore = "CONSUMED_BY_EXACT_RESTORE"
    case notRequired = "NOT_REQUIRED"
    case restoreFailed = "RESTORE_FAILED"
    case releaseFailed = "RELEASE_FAILED"
}

package struct Token: Sendable, Identifiable {
    package let id: String
    package let kind: TokenKind
    package let lifetime: TokenLifetime
    package let epochID: UInt64?
    package let acquisitionSequence: Int
    package let hostProfile: String
    package let nativeOperation: String
    package let restoreOperation: String
    package let failureInjectionRow: FailureInjectionID?
    package var state: TokenState
    package var acquired: Bool
    package var restoreRequired: Bool
    package var restoreAttemptCount: Int
    package var restoreSuccessCount: Int
    package var closeCount: Int
    package var emittedEnableBytes: [UInt8]
    package var emittedRestoreBytes: [UInt8]
    package var preDigest: String?
    package var postDigest: String?
    package var finalDisposition: TokenDisposition
    package var nativeHandle: Int32?
    package var restoreReceiptSequence: Int?
    package var closeReceiptSequence: Int?

    package var isTerminal: Bool { state == .restoredOrReleased }
}

extension TokenKind {
    package var lifetime: TokenLifetime {
        switch self {
        case .s01RestorationDescriptor, .s02SelfPipeRead, .s03SelfPipeWrite,
             .s04InheritedSIGINT, .s05InheritedSIGWINCH, .s06InheritedSIGTSTP,
             .s07InheritedSIGCONT, .s08InstalledSIGINTBridge,
             .s09InstalledSIGWINCHBridge, .s10InstalledSIGCONTBridge,
             .s11JobControlBookkeeping:
            return .session
        case .e01TermiosDelta, .e02AlternateScreen, .e03CursorHidden,
             .e04BracketedPaste, .e05FocusReporting, .e06AnyMotionMouse,
             .e06ButtonEventMouse, .e07SGRMouse, .e08SIGTSTPInterception:
            return .epoch
        }
    }

    /// Session-lifetime acquisition order fixed by the plan.
    package var sessionAcquisitionOrder: Int? {
        switch self {
        case .s01RestorationDescriptor: return 1
        case .s02SelfPipeRead: return 5
        case .s03SelfPipeWrite: return 6
        case .s04InheritedSIGINT: return 7
        case .s05InheritedSIGWINCH: return 9
        case .s06InheritedSIGTSTP: return 11
        case .s07InheritedSIGCONT: return 13
        case .s08InstalledSIGINTBridge: return 8
        case .s09InstalledSIGWINCHBridge: return 10
        case .s10InstalledSIGCONTBridge: return 14
        case .s11JobControlBookkeeping: return 15
        default: return nil
        }
    }

    /// Epoch acquisition order: E08 first, then E01..E07.
    package var epochAcquisitionOrder: Int? {
        switch self {
        case .e08SIGTSTPInterception: return 1
        case .e01TermiosDelta: return 2
        case .e02AlternateScreen: return 3
        case .e03CursorHidden: return 4
        case .e04BracketedPaste: return 5
        case .e05FocusReporting: return 6
        case .e06ButtonEventMouse: return 7
        case .e06AnyMotionMouse: return 7
        case .e07SGRMouse: return 8
        default: return nil
        }
    }

    /// Exact reverse order used for suspend restoration and final teardown.
    /// Only the E06 variant owned by the active epoch is present in the ledger.
    package static let epochReverseRestorationOrder: [TokenKind] = [
        .e07SGRMouse, .e06ButtonEventMouse, .e06AnyMotionMouse, .e05FocusReporting,
        .e04BracketedPaste, .e03CursorHidden, .e02AlternateScreen,
        .e01TermiosDelta, .e08SIGTSTPInterception,
    ]

    /// Historical full any-motion order. New acquisition uses the immutable
    /// `EpochModePolicy` sequence and never treats this as a default policy.
    package static let epochControlOrder: [TokenKind] = [
        .e02AlternateScreen, .e03CursorHidden, .e04BracketedPaste,
        .e05FocusReporting, .e06AnyMotionMouse, .e07SGRMouse,
    ]

    package var nativeOperation: String {
        switch self {
        case .s01RestorationDescriptor: return "dup_controlling_terminal"
        case .s02SelfPipeRead: return "pipe_read_endpoint"
        case .s03SelfPipeWrite: return "pipe_write_endpoint"
        case .s04InheritedSIGINT: return "snapshot_sigint"
        case .s05InheritedSIGWINCH: return "snapshot_sigwinch"
        case .s06InheritedSIGTSTP: return "snapshot_sigtstp"
        case .s07InheritedSIGCONT: return "snapshot_sigcont"
        case .s08InstalledSIGINTBridge: return "install_sigint_bridge"
        case .s09InstalledSIGWINCHBridge: return "install_sigwinch_bridge"
        case .s10InstalledSIGCONTBridge: return "install_sigcont_bridge"
        case .s11JobControlBookkeeping: return "record_session_bookkeeping"
        case .e01TermiosDelta: return "tcsetattr_cbreak_delta"
        case .e02AlternateScreen: return "write_alt_screen_enable"
        case .e03CursorHidden: return "write_cursor_hidden_enable"
        case .e04BracketedPaste: return "write_bracketed_paste_enable"
        case .e05FocusReporting: return "write_focus_reporting_enable"
        case .e06ButtonEventMouse: return "write_button_event_mouse_enable"
        case .e06AnyMotionMouse: return "write_any_motion_mouse_enable"
        case .e07SGRMouse: return "write_sgr_mouse_enable"
        case .e08SIGTSTPInterception: return "install_sigtstp_bridge"
        }
    }

    package var restoreOperation: String {
        switch self {
        case .s01RestorationDescriptor: return "close_restoration_descriptor"
        case .s02SelfPipeRead: return "close_self_pipe_read"
        case .s03SelfPipeWrite: return "close_self_pipe_write"
        case .s04InheritedSIGINT: return "restore_sigint"
        case .s05InheritedSIGWINCH: return "restore_sigwinch"
        case .s06InheritedSIGTSTP: return "restore_inherited_sigtstp"
        case .s07InheritedSIGCONT: return "restore_sigcont"
        case .s08InstalledSIGINTBridge: return "restore_inherited_sigint"
        case .s09InstalledSIGWINCHBridge: return "restore_inherited_sigwinch"
        case .s10InstalledSIGCONTBridge: return "restore_inherited_sigcont"
        case .s11JobControlBookkeeping: return "release_session_bookkeeping"
        case .e01TermiosDelta: return "tcsetattr_epoch_baseline"
        case .e02AlternateScreen: return "write_alt_screen_disable"
        case .e03CursorHidden: return "write_cursor_visible"
        case .e04BracketedPaste: return "write_bracketed_paste_disable"
        case .e05FocusReporting: return "write_focus_reporting_disable"
        case .e06ButtonEventMouse: return "write_button_event_mouse_disable"
        case .e06AnyMotionMouse: return "write_any_motion_mouse_disable"
        case .e07SGRMouse: return "write_sgr_mouse_disable"
        case .e08SIGTSTPInterception: return "restore_inherited_sigtstp"
        }
    }

    package var failureInjectionRow: FailureInjectionID? {
        failureInjectionRow(for: .initialAcquisition)
    }

    package func failureInjectionRow(for phase: FailureInjectionPhase) -> FailureInjectionID? {
        switch self {
        case .s01RestorationDescriptor: return .fiRestoreFD
        case .s02SelfPipeRead, .s03SelfPipeWrite: return .fiSelfPipe
        case .s08InstalledSIGINTBridge: return .fiSIGINT
        case .s09InstalledSIGWINCHBridge: return .fiSIGWINCH
        case .s10InstalledSIGCONTBridge: return .fiSIGCONT
        case .e08SIGTSTPInterception:
            switch phase {
            case .initialAcquisition: return .fiEpochSIGTSTP
            case .suspendTransition: return .fiSuspendSIGTSTPDefault
            case .resumeReacquisition: return .fiResumeSIGTSTP
            }
        case .e01TermiosDelta:
            return phase == .resumeReacquisition ? .fiResumeTermios : .fiTermios
        case .e02AlternateScreen:
            return phase == .resumeReacquisition ? .fiResumeAltScreen : .fiAltScreen
        case .e03CursorHidden:
            return phase == .resumeReacquisition ? .fiResumeCursor : .fiCursor
        case .e04BracketedPaste:
            return phase == .resumeReacquisition ? .fiResumeBracketedPaste : .fiBracketedPaste
        case .e05FocusReporting:
            return phase == .resumeReacquisition ? .fiResumeFocus : .fiFocus
        case .e06ButtonEventMouse:
            return phase == .resumeReacquisition ? .fiResumeMouseButtonEvent : .fiMouseButtonEvent
        case .e06AnyMotionMouse:
            return phase == .resumeReacquisition ? .fiResumeMouseAny : .fiMouseAny
        case .e07SGRMouse:
            return phase == .resumeReacquisition ? .fiResumeMouseSGR : .fiMouseSGR
        default: return nil
        }
    }
}

package enum ControlBytes {
    package static let alternateScreenEnable: [UInt8] = Array("\u{1B}[?1049h".utf8)
    package static let alternateScreenDisable: [UInt8] = Array("\u{1B}[?1049l".utf8)
    package static let cursorHiddenEnable: [UInt8] = Array("\u{1B}[?25l".utf8)
    package static let cursorVisible: [UInt8] = Array("\u{1B}[?25h".utf8)
    package static let bracketedPasteEnable: [UInt8] = Array("\u{1B}[?2004h".utf8)
    package static let bracketedPasteDisable: [UInt8] = Array("\u{1B}[?2004l".utf8)
    package static let focusReportingEnable: [UInt8] = Array("\u{1B}[?1004h".utf8)
    package static let focusReportingDisable: [UInt8] = Array("\u{1B}[?1004l".utf8)
    package static let anyMotionMouseEnable: [UInt8] = Array("\u{1B}[?1003h".utf8)
    package static let anyMotionMouseDisable: [UInt8] = Array("\u{1B}[?1003l".utf8)
    package static let buttonEventMouseEnable: [UInt8] = Array("\u{1B}[?1002h".utf8)
    package static let buttonEventMouseDisable: [UInt8] = Array("\u{1B}[?1002l".utf8)
    package static let sgrMouseEnable: [UInt8] = Array("\u{1B}[?1006h".utf8)
    package static let sgrMouseDisable: [UInt8] = Array("\u{1B}[?1006l".utf8)

    package static func enableBytes(for kind: TokenKind) -> [UInt8] {
        switch kind {
        case .e02AlternateScreen: return alternateScreenEnable
        case .e03CursorHidden: return cursorHiddenEnable
        case .e04BracketedPaste: return bracketedPasteEnable
        case .e05FocusReporting: return focusReportingEnable
        case .e06ButtonEventMouse: return buttonEventMouseEnable
        case .e06AnyMotionMouse: return anyMotionMouseEnable
        case .e07SGRMouse: return sgrMouseEnable
        default: return []
        }
    }

    package static func restoreBytes(for kind: TokenKind) -> [UInt8] {
        switch kind {
        case .e02AlternateScreen: return alternateScreenDisable
        case .e03CursorHidden: return cursorVisible
        case .e04BracketedPaste: return bracketedPasteDisable
        case .e05FocusReporting: return focusReportingDisable
        case .e06ButtonEventMouse: return buttonEventMouseDisable
        case .e06AnyMotionMouse: return anyMotionMouseDisable
        case .e07SGRMouse: return sgrMouseDisable
        default: return []
        }
    }
}
