#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
public protocol Cellable: AnyObject {}

extension Cellable {
    public static var reuseIdentifier: String { String(describing: self) }
}
#endif
#endif
