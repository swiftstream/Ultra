#if os(macOS) || os(iOS) || os(tvOS) || (os(Linux) && (ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND))
#if !os(macOS) || !ULTRA_TUI_BACKEND
public protocol AnyIdentable {
    func identHash() -> Int
    func identValue() -> AnyHashable
}

public extension AnyIdentable {
    func identValue() -> AnyHashable {
        AnyHashable(identHash())
    }
}

public protocol Identable: Hashable, AnyIdentable {
    associatedtype Id: Hashable
    
    typealias IdKey = KeyPath<Self, Id>
    
    static var idKey: IdKey { get }
}

extension Identable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(self[keyPath: Self.idKey])
    }
    
    public func identHash() -> Int {
        self[keyPath: Self.idKey].hashValue
    }

    public func identValue() -> AnyHashable {
        AnyHashable(self[keyPath: Self.idKey])
    }
}
#endif
#endif
