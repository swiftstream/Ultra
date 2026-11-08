/// A numeric override that applies only to the named compilation platform.
public struct AdaptiveNumeric<Value: Numeric> {
    fileprivate let value: Value
    fileprivate let matchesCurrentPlatform: Bool

    private init(value: Value, matchesCurrentPlatform: Bool) {
        self.value = value
        self.matchesCurrentPlatform = matchesCurrentPlatform
    }

    /// Creates an override that matches macOS builds only.
    public static func macOS(_ value: Value) -> Self {
        #if os(macOS)
        Self(value: value, matchesCurrentPlatform: true)
        #else
        Self(value: value, matchesCurrentPlatform: false)
        #endif
    }

    /// Creates an override that matches iOS builds only.
    public static func iOS(_ value: Value) -> Self {
        #if os(iOS)
        Self(value: value, matchesCurrentPlatform: true)
        #else
        Self(value: value, matchesCurrentPlatform: false)
        #endif
    }
}

precedencegroup NumberByModelPrecedence {
    higherThan: MultiplicationPrecedence
    associativity: left
}

infix operator !! : NumberByModelPrecedence

public func !! <Value: Numeric>(lhs: Value, rhs: AdaptiveNumeric<Value>) -> Value {
    rhs.matchesCurrentPlatform ? rhs.value : lhs
}
