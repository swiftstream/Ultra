#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
extension DeclarativeProtocol {
    internal var _declarativeView: DeclarativeProtocolInternal { self as! DeclarativeProtocolInternal }
}
#endif
#endif
