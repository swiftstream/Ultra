#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public enum PreConstraintView {
    case view(BaseView)
    case tag(Int)
}

@MainActor
public protocol PreConstraintViewable {
    var preConstraintView: PreConstraintView? { get }
}

extension PreConstraintView {
    @MainActor
    public func unwrapWithSuperview(_ superview: BaseView) -> BaseView? {
        switch self {
        case .view(let view):
            return view
        case .tag(let tag):
            return superview.viewWithTagInSuperview(tag)
        }
    }
    
    public var tag: Int? {
        switch self {
        case .view:
            return nil
        case .tag(let tag):
            return tag
        }
    }
}

extension BaseView: PreConstraintViewable {
    public var preConstraintView: PreConstraintView? {
        .view(self)
    }
}

extension Int: PreConstraintViewable {
    public var preConstraintView: PreConstraintView? {
        .tag(self)
    }
}

/// A container that stores a `weak` reference to its `Element`
public class WeakBox<Element>: Hashable where Element: AnyObject, Element: Hashable {
    /// The stored element
    weak var underlying: Element?

    init(_ value: Element?) {
        underlying = value
    }

    public static func == (lhs: WeakBox<Element>, rhs: WeakBox<Element>) -> Bool {
        return lhs.underlying == rhs.underlying
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(underlying)
    }
}
typealias WeakBaseView = WeakBox<BaseView>

extension WeakBaseView: PreConstraintViewable {
    public var preConstraintView: PreConstraintView? {
        if let view = underlying {
            return .view(view)
        }
        return nil
    }
}

/// `PreConstraint` can be released from a nonisolated deinitializer on older
/// deployment targets. The listener handoff is serialized so cancellation
/// remains synchronous without an executor-backed deinitializer.
private final class PreConstraintListenerStorage: @unchecked Sendable {
    private let lock = NSLock()
    private var listener: StateListener?

    func get() -> StateListener? {
        lock.withLock { listener }
    }

    func set(_ newValue: StateListener?) {
        lock.withLock {
            listener = newValue
        }
    }

    func cancel() {
        lock.withLock {
            listener?.cancel()
            listener = nil
        }
    }
}

@MainActor
class PreConstraint: Equatable {
    /// Equality reads only the immutable, thread-safe identity token.
    nonisolated static func == (lhs: PreConstraint, rhs: PreConstraint) -> Bool {
        lhs.id == rhs.id
    }
    
    private let id = UUID()
    let intent: _LayoutConstraintIntent
    weak var fromView: BaseView?
    let value: State<CGFloat>
    let relation: NSLayoutConstraint.Relation
    let multiplier: CGFloat
    let priority: UILayoutPriority
    let attribute1: NSLayoutConstraint.Attribute
    let attribute2: NSLayoutConstraint.Attribute?
    let toSafe: Bool
    var destinationView: PreConstraintViewable?
    var constraint: NSLayoutConstraint?
    /// The locked storage is the only state reachable from `deinit`.
    private nonisolated let valueListenerStorage = PreConstraintListenerStorage()
    private(set) var valueListener: StateListener? {
        get { valueListenerStorage.get() }
        set { valueListenerStorage.set(newValue) }
    }
    
    convenience init (value: State<CGFloat>,
                      relation: NSLayoutConstraint.Relation,
                      multiplier: CGFloat,
                      priority: UILayoutPriority,
                      attribute1: NSLayoutConstraint.Attribute,
                      attribute2: NSLayoutConstraint.Attribute?,
                      toSafe: Bool,
                      fromView: BaseView,
                      destinationView: PreConstraintViewable?) {
        let intentKind: _LayoutConstraintKind
        if attribute2 == nil || (destinationView as? BaseView) === fromView {
            intentKind = .solo
        } else if destinationView == nil {
            intentKind = .super
        } else {
            intentKind = .relative
        }
        self.init(value: value,
                  relation: relation,
                  multiplier: multiplier,
                  priority: priority,
                  attribute1: attribute1,
                  attribute2: attribute2,
                  toSafe: toSafe,
                  fromView: fromView,
                  destinationView: destinationView,
                  intentKind: intentKind)
    }

    init (value: State<CGFloat>,
          relation: NSLayoutConstraint.Relation,
          multiplier: CGFloat,
          priority: UILayoutPriority,
          attribute1: NSLayoutConstraint.Attribute,
          attribute2: NSLayoutConstraint.Attribute?,
          toSafe: Bool,
          fromView: BaseView,
          destinationView: PreConstraintViewable?,
          intentKind: _LayoutConstraintKind) {
        self.value = value
        self.relation = relation
        self.multiplier = multiplier
        self.priority = priority
        self.attribute1 = attribute1
        self.attribute2 = attribute2
        self.toSafe = toSafe
        self.fromView = fromView
        let destinationIdentity: _LayoutTargetIdentity
        switch intentKind {
        case .solo:
            destinationIdentity = attribute2 == nil ? .noTarget : .selfTarget
        case .super:
            destinationIdentity = .parent
        case .relative:
            destinationIdentity = _AppleLayoutIdentityProvider.identity(for: destinationView)
        }
        let initialLifecycle: _LayoutConstraintLifecycle
        if intentKind == .relative, case .tag = destinationIdentity {
            initialLifecycle = .pendingTarget
        } else {
            initialLifecycle = .pendingContext
        }
        intent = _LayoutConstraintIntent(
            kind: intentKind,
            source: _AppleLayoutIdentityProvider.identity(for: fromView),
            sourceAttribute: _LayoutAttribute(appleAttribute: attribute1),
            relation: _LayoutRelation(appleRelation: relation),
            destination: destinationIdentity,
            destinationAttribute: attribute2.map(_LayoutAttribute.init(appleAttribute:)) ?? .notAnAttribute,
            destinationRegion: toSafe ? .safeContent : .bounds,
            multiplier: multiplier,
            constant: value,
            strength: _LayoutStrength(priority.rawValue),
            lifecycle: initialLifecycle
        )
        if let view = destinationView as? BaseView {
            self.destinationView = WeakBaseView(view)
        }
        else {
            self.destinationView = destinationView
        }
        valueListener = value.listen { [weak self] constant in
            self?.constraint?.constant = constant
            #if os(macOS)
            self?.fromView?.superview?.layoutSubtreeIfNeeded() // TODO: check
            #else
            self?.fromView?.superview?.layoutIfNeeded()
            #endif
        }
    }
    
    deinit {
        valueListenerStorage.cancel()
    }

    @MainActor
    func inverted() -> PreConstraint? {
        guard let attribute2 = attribute2, let destinationView = destinationView?.preConstraintView else { return nil }
        let unwrappedDestinationView: BaseView
        switch destinationView {
        case .view(let v):
            unwrappedDestinationView = v
        default:
            return nil
        }
        return PreConstraint(value: value,
                  relation: relation,
                  multiplier: multiplier,
                  priority: priority,
                  attribute1: attribute2,
                  attribute2: attribute1,
                  toSafe: toSafe,
                  fromView: unwrappedDestinationView,
                  destinationView: fromView,
                  intentKind: intent.kind)
    }
}
#endif
#endif
