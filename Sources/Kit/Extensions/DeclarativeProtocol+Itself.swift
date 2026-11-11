#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
extension DeclarativeProtocol {
    public func itself(_ itself: inout Self?) -> Self {
        itself = self
        return self
    }
}
#endif
#endif
