package enum FailureInjectionID: String, Sendable, CaseIterable {
    case fiRestoreFD = "FI_RESTORE_FD"
    case fiSelfPipe = "FI_SELFPIPE"
    case fiSIGINT = "FI_SIGINT"
    case fiSIGWINCH = "FI_SIGWINCH"
    case fiSIGCONT = "FI_SIGCONT"
    case fiEpochSIGTSTP = "FI_EPOCH_SIGTSTP"
    case fiTermios = "FI_TERMIOS"
    case fiAltScreen = "FI_ALTSCREEN"
    case fiCursor = "FI_CURSOR"
    case fiBracketedPaste = "FI_BRACKETED_PASTE"
    case fiFocus = "FI_FOCUS"
    case fiMouseAny = "FI_MOUSE_ANY"
    case fiMouseSGR = "FI_MOUSE_SGR"
    case fiSuspendSIGTSTPDefault = "FI_SUSPEND_SIGTSTP_DFL"
    case fiResumeSIGTSTP = "FI_RESUME_SIGTSTP"
    case fiResumeTermios = "FI_RESUME_TERMIOS"
    case fiResumeAltScreen = "FI_RESUME_ALTSCREEN"
    case fiResumeCursor = "FI_RESUME_CURSOR"
    case fiResumeBracketedPaste = "FI_RESUME_BRACKETED_PASTE"
    case fiResumeFocus = "FI_RESUME_FOCUS"
    case fiResumeMouseAny = "FI_RESUME_MOUSE_ANY"
    case fiResumeMouseSGR = "FI_RESUME_MOUSE_SGR"
    case fiMouseButtonEvent = "FI_MOUSE_BUTTON_EVENT"
    case fiResumeMouseButtonEvent = "FI_RESUME_MOUSE_BUTTON_EVENT"
}

package enum FailureInjectionPhase: String, Sendable {
    case initialAcquisition = "INITIAL_ACQUISITION"
    case suspendTransition = "SUSPEND_TRANSITION"
    case resumeReacquisition = "RESUME_REACQUISITION"
}

package struct FailureInjectionRow: Sendable, Equatable {
    package let id: FailureInjectionID
    package let phase: FailureInjectionPhase
    package let tokenKind: TokenKind
    package let note: String

    package init(_ id: FailureInjectionID, phase: FailureInjectionPhase, tokenKind: TokenKind, note: String) {
        self.id = id
        self.phase = phase
        self.tokenKind = tokenKind
        self.note = note
    }
}

/// Single source of truth for the frozen token-level injection matrix.
/// Every row is executed exactly once as its own scenario ID.
package enum FailureInjectionManifest {
    package static let rows: [FailureInjectionRow] = [
        FailureInjectionRow(.fiRestoreFD, phase: .initialAcquisition, tokenKind: .s01RestorationDescriptor,
                            note: "after restoration descriptor ownership"),
        FailureInjectionRow(.fiSelfPipe, phase: .initialAcquisition, tokenKind: .s02SelfPipeRead,
                            note: "one post-pipe() boundary; both endpoint tokens remain individually closeable"),
        FailureInjectionRow(.fiSIGINT, phase: .initialAcquisition, tokenKind: .s08InstalledSIGINTBridge,
                            note: "after SIGINT bridge installation"),
        FailureInjectionRow(.fiSIGWINCH, phase: .initialAcquisition, tokenKind: .s09InstalledSIGWINCHBridge,
                            note: "after SIGWINCH bridge installation"),
        FailureInjectionRow(.fiSIGCONT, phase: .initialAcquisition, tokenKind: .s10InstalledSIGCONTBridge,
                            note: "after SIGCONT bridge installation"),
        FailureInjectionRow(.fiEpochSIGTSTP, phase: .initialAcquisition, tokenKind: .e08SIGTSTPInterception,
                            note: "after epoch 1 SIGTSTP interception installation"),
        FailureInjectionRow(.fiTermios, phase: .initialAcquisition, tokenKind: .e01TermiosDelta,
                            note: "after cbreak termios delta"),
        FailureInjectionRow(.fiAltScreen, phase: .initialAcquisition, tokenKind: .e02AlternateScreen,
                            note: "after alternate screen enable"),
        FailureInjectionRow(.fiCursor, phase: .initialAcquisition, tokenKind: .e03CursorHidden,
                            note: "after cursor hidden enable"),
        FailureInjectionRow(.fiBracketedPaste, phase: .initialAcquisition, tokenKind: .e04BracketedPaste,
                            note: "after bracketed paste enable"),
        FailureInjectionRow(.fiFocus, phase: .initialAcquisition, tokenKind: .e05FocusReporting,
                            note: "after focus reporting enable"),
        FailureInjectionRow(.fiMouseAny, phase: .initialAcquisition, tokenKind: .e06AnyMotionMouse,
                            note: "after any-motion mouse enable"),
        FailureInjectionRow(.fiMouseSGR, phase: .initialAcquisition, tokenKind: .e07SGRMouse,
                            note: "after SGR mouse enable"),
        FailureInjectionRow(.fiSuspendSIGTSTPDefault, phase: .suspendTransition, tokenKind: .e08SIGTSTPInterception,
                            note: "after PE08 -> SIG_DFL transition, before self-stop"),
        FailureInjectionRow(.fiResumeSIGTSTP, phase: .resumeReacquisition, tokenKind: .e08SIGTSTPInterception,
                            note: "after new-epoch SIGTSTP interception installation"),
        FailureInjectionRow(.fiResumeTermios, phase: .resumeReacquisition, tokenKind: .e01TermiosDelta,
                            note: "after new-epoch termios acquisition"),
        FailureInjectionRow(.fiResumeAltScreen, phase: .resumeReacquisition, tokenKind: .e02AlternateScreen,
                            note: "after new-epoch alternate screen acquisition"),
        FailureInjectionRow(.fiResumeCursor, phase: .resumeReacquisition, tokenKind: .e03CursorHidden,
                            note: "after new-epoch cursor-hidden acquisition"),
        FailureInjectionRow(.fiResumeBracketedPaste, phase: .resumeReacquisition, tokenKind: .e04BracketedPaste,
                            note: "after new-epoch bracketed-paste acquisition"),
        FailureInjectionRow(.fiResumeFocus, phase: .resumeReacquisition, tokenKind: .e05FocusReporting,
                            note: "after new-epoch focus-reporting acquisition"),
        FailureInjectionRow(.fiResumeMouseAny, phase: .resumeReacquisition, tokenKind: .e06AnyMotionMouse,
                            note: "after new-epoch any-motion mouse acquisition"),
        FailureInjectionRow(.fiResumeMouseSGR, phase: .resumeReacquisition, tokenKind: .e07SGRMouse,
                            note: "after new-epoch SGR mouse acquisition"),
        FailureInjectionRow(.fiMouseButtonEvent, phase: .initialAcquisition, tokenKind: .e06ButtonEventMouse,
                            note: "after button-event mouse enable, before SGR mouse acquisition"),
        FailureInjectionRow(.fiResumeMouseButtonEvent, phase: .resumeReacquisition, tokenKind: .e06ButtonEventMouse,
                            note: "after new-epoch button-event mouse acquisition, before SGR mouse acquisition"),
    ]

    package static func row(for id: FailureInjectionID) -> FailureInjectionRow? {
        rows.first { $0.id == id }
    }
}
