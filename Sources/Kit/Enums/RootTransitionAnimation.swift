#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
public enum RootTransitionAnimation {
    case none, dismiss, fade
}
#endif
#endif
