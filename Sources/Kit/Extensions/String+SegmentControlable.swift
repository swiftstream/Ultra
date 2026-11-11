#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
extension String: SegmentControlable {
    public var item: SegmentControlableItem { .title(self) }
}
#endif
#endif
