#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
@MainActor
public protocol NavigationControllerable: AnyObject {
    var isSwipeBackEnabled: Bool { get set }
}
#endif
#endif
