#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
public protocol FirstResponderRefusable: AnyObject {
    @discardableResult
    func refuseFirstResponder() -> Self
    
    @discardableResult
    func refuseFirstResponder(_ value: Bool) -> Self
    
    @discardableResult
    func refuseFirstResponder(_ binding: Ultra.State<Bool>) -> Self
}

@MainActor
protocol _FirstResponderRefusable: FirstResponderRefusable {
    var _refuseFirstResponderState: State<Bool> { get }
    
    func _setRefuseFirstResponder(_ v: Bool)
}

extension FirstResponderRefusable {
    @discardableResult
    public func refuseFirstResponder() -> Self {
        refuseFirstResponder(true)
    }
    
    @discardableResult
    public func refuseFirstResponder(_ binding: Ultra.State<Bool>) -> Self {
        binding.listen { [weak self] in
            self?.refuseFirstResponder($0)
        }
        .holdInStateBindingOwnerIfAvailable(self)
        return refuseFirstResponder(binding.wrappedValue)
    }
}

@available(iOS 13.0, macOS 10.15, *)
@MainActor
extension FirstResponderRefusable {
    @discardableResult
    public func refuseFirstResponder(_ value: Bool) -> Self {
        guard let s = self as? _FirstResponderRefusable else { return self }
        s._setRefuseFirstResponder(value)
        return self
    }
}

// for iOS lower than 13
@MainActor
extension _FirstResponderRefusable {
    @discardableResult
    public func refuseFirstResponder(_ value: Bool) -> Self {
        _setRefuseFirstResponder(value)
        return self
    }
}
#endif
#endif
