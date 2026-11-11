#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
public protocol Enableable: AnyObject {
    @discardableResult
    func enabled() -> Self
    
    @discardableResult
    func enabled(_ value: Bool) -> Self
    
    @discardableResult
    func enabled(_ binding: Ultra.State<Bool>) -> Self
}

@MainActor
protocol _Enableable: Enableable {
    func _setEnabled(_ v: Bool)
}

extension Enableable {
    @discardableResult
    public func enabled() -> Self {
        enabled(true)
    }
    
    @discardableResult
    public func enabled(_ binding: Ultra.State<Bool>) -> Self {
        binding.listen { [weak self] in
            self?.enabled($0)
        }
        .holdInStateBindingOwnerIfAvailable(self)
        return enabled(binding.wrappedValue)
    }
}

@available(iOS 13.0, *)
@MainActor
extension Enableable {
    @discardableResult
    public func enabled(_ value: Bool) -> Self {
        guard let s = self as? _Enableable else { return self }
        s._setEnabled(value)
        return self
    }
}

// for iOS lower than 13
@MainActor
extension _Enableable {
    @discardableResult
    public func enabled(_ value: Bool) -> Self {
        _setEnabled(value)
        return self
    }
}
#endif
#endif
