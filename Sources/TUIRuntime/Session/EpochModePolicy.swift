/// Immutable terminal modes requested for every epoch of one session.
///
/// The safe default requests no optional terminal reporting modes. P04 remains
/// the sole owner of applying and restoring the selected modes.
package struct EpochModePolicy: Sendable, Equatable {
    package let bracketedPaste: Bool
    package let focusReporting: Bool
    package let mouseTracking: MouseTrackingPolicy

    package init(
        bracketedPaste: Bool,
        focusReporting: Bool,
        mouseTracking: MouseTrackingPolicy
    ) {
        self.bracketedPaste = bracketedPaste
        self.focusReporting = focusReporting
        self.mouseTracking = mouseTracking
    }

    package static let keyboardSafe = EpochModePolicy(
        bracketedPaste: false,
        focusReporting: false,
        mouseTracking: .disabled
    )

    /// Historical P04 scenario policy; callers must select it explicitly.
    package static let legacyFull = EpochModePolicy(
        bracketedPaste: true,
        focusReporting: true,
        mouseTracking: .anyMotion
    )

    /// Ordered epoch control token sequence selected by this policy, including E02/E03.
    var epochControlKinds: [TokenKind] {
        var kinds: [TokenKind] = [.e02AlternateScreen, .e03CursorHidden]
        if bracketedPaste { kinds.append(.e04BracketedPaste) }
        if focusReporting { kinds.append(.e05FocusReporting) }
        switch mouseTracking {
        case .disabled:
            break
        case .buttonEvent:
            kinds.append(.e06ButtonEventMouse)
            kinds.append(.e07SGRMouse)
        case .anyMotion:
            kinds.append(.e06AnyMotionMouse)
            kinds.append(.e07SGRMouse)
        }
        return kinds
    }
}

package enum MouseTrackingPolicy: String, Sendable, CaseIterable {
    case disabled
    case buttonEvent
    case anyMotion
}
