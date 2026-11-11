#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
public enum ContentInsetAdjustment: Int {
    case automatic
    case scrollableAxes
    case never
    case always
}
#endif
#endif
