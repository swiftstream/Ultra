#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
public protocol SegmentControlable {
    var item: SegmentControlableItem { get }
}
#endif
#endif
