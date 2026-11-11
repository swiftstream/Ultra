#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore
import UltraGTK

/// Internal axis discriminator for the `UScrollView` native-change seam.
internal enum _GTKScrollDirection {
    case horizontal
    case vertical
}

/// A first-class Linux/GTK scroll container backed by one authoritative native
/// `GtkScrolledWindow`.
///
/// `UScrollView` is the Ultra product layer over the published `GTKScrolledWindow`
/// foundation. It keeps exactly one document, exposes the immediate effective
/// ``contentOffset``, and observes native scroll position into a single
/// ``scrollPosition(_:)`` `State<CGPoint>` while it is runtime-attached.
///
/// The scrolled window is a one-document container: the flattened `BodyBuilder` result must
/// have at most one effective root, and that root becomes the native child unchanged. No
/// wrapper view, stack, or second native hierarchy is ever synthesized, and `GTKScrolledWindow`
/// stays the only strong owner of the installed document.
///
/// Scroll position is observed, not driven. Native movement — user gesture, scrollbar drag, or
/// a product `contentOffset` write — publishes the effective native point into the bound State;
/// mutating that State never moves either native adjustment.
@MainActor
open class UScrollView: GTKScrolledWindow, DeclarativeProtocol {
    public typealias V = UScrollView

    public var declarativeView: UScrollView { self }

    /// Bookkeeping only. `GTKScrolledWindow` remains the sole strong owner of the document; this
    /// reference exists so a document installed while detached can be attached exactly once when
    /// the scroll runtime later attaches, and so the child hooks can recognise exact identity.
    private weak var currentDocument: GTKView?

    private var attachedRuntime: GTKMainActorRuntime?
    private var horizontalPositionConnection: GTKSignalConnection?
    private var verticalPositionConnection: GTKSignalConnection?
    private var programmaticOffsetWriteDepth = 0
    private var observedScrollPosition: State<CGPoint>?

    /// Creates an empty scroll container with one native `GtkScrolledWindow` and the default
    /// `automatic`/`automatic` scroll policy.
    ///
    /// No document is installed and no observation State exists afterwards, so nothing is
    /// published until a document is installed and a `scrollPosition(_:)` target is bound while
    /// the view is runtime-attached.
    public override init() {
        super.init()
        setPolicy(horizontal: .automatic, vertical: .automatic)
    }

    /// Creates a scroll container whose single document is the effective `BodyBuilder` root.
    ///
    /// The default `automatic`/`automatic` policy is materialized first, then the builder result
    /// is evaluated and flattened exactly once. Zero roots install no document, one `GTKView`
    /// root becomes the document, and more than one effective root — or a root that is not a
    /// `GTKView` — fails before any native child mutation happens.
    ///
    /// - Parameter block: The document builder.
    public convenience init(@BodyBuilder block: BodyBuilder.SingleView) {
        self.init()
        _installDocument(from: block())
    }

    /// Creates a scroll container whose single document is `innerView`.
    ///
    /// The view is installed unchanged; this initializer adds no wrapper and retains the
    /// document no longer than the inherited native child ownership does.
    ///
    /// - Parameter innerView: The document view.
    public convenience init(_ innerView: BaseView) {
        self.init()
        _installDocument(from: innerView)
    }

    /// Replaces the single document with the effective `BodyBuilder` root.
    ///
    /// Zero roots remove the current document, one `GTKView` root becomes the document, and more
    /// than one effective root — or a root that is not a `GTKView` — fails before any native
    /// child mutation happens. Replacing an attached document detaches the outgoing document's
    /// runtime first and attaches the incoming document's runtime once, in the order the
    /// inherited `GTKScrolledWindow` hooks publish.
    ///
    /// - Parameter block: The document builder.
    /// - Returns: The same scroll container.
    @discardableResult
    public func body(@BodyBuilder block: BodyBuilder.SingleView) -> Self {
        _installDocument(from: block())
        return self
    }

    /// Replaces the single document through the document builder.
    ///
    /// Equivalent to ``body(block:)`` and subject to the same one-document cardinality rules.
    ///
    /// - Parameter block: The document builder.
    /// - Returns: The same scroll container.
    @discardableResult
    public func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> Self {
        body { block() }
    }

    /// Creates a scroll container whose single document is the effective `BodyBuilder` root.
    ///
    /// - Parameter block: The document builder.
    /// - Returns: A new scroll container.
    public static func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> UScrollView {
        UScrollView(block: block)
    }

    /// The effective native scroll position of both axes.
    ///
    /// The getter always reads the authoritative `GtkAdjustment` values, so it reports the
    /// effective position after any native clamping; nothing is cached.
    ///
    /// The setter is synchronous, immediate, and non-animated. It writes each axis through the
    /// published `GTKAdjustment` interface only when that axis differs exactly from the requested
    /// component, spans the complete two-axis write with the programmatic write depth so the
    /// synchronous per-axis `value-changed` feedback stays suppressed, and then publishes at most
    /// one final effective point to the bound ``scrollPosition(_:)`` State when the view is
    /// runtime-attached. GTK remains the clamp authority: an out-of-range request is not
    /// remembered, and neither the getter nor the publication ever reports a position the native
    /// adjustments do not hold.
    public var contentOffset: CGPoint {
        get {
            CGPoint(
                x: CGFloat(horizontalAdjustment.value),
                y: CGFloat(verticalAdjustment.value)
            )
        }
        set {
            writeProgrammaticContentOffset(newValue)
            publishEffectiveScrollPosition()
        }
    }

    /// Observes native scroll position into `binding`.
    ///
    /// Exactly one observation target is stored, so a later call replaces the previous one and
    /// the replaced State stops receiving publications. No State listener is installed, the
    /// current State value is not applied to either adjustment, and no publication is synthesized
    /// when the binding is installed: the next effective native or programmatic position change
    /// while the view is runtime-attached is the observation event. Mutating `binding` from
    /// outside never moves the native position.
    ///
    /// - Parameter binding: The State that receives effective native scroll position.
    /// - Returns: The same scroll container.
    @discardableResult
    public func scrollPosition(_ binding: State<CGPoint>) -> Self {
        observedScrollPosition = binding
        return self
    }

    /// Internal seam: called before the base publishes a native scroll change, and once per axis at
    /// runtime attach before the observation connections exist.
    ///
    /// The base performs no native mutation and always allows publication, so `UScrollView` behavior is
    /// byte-for-byte unchanged. A subclass that confines one axis may normalize that axis' native value
    /// and deny publication for the callback it is handling.
    ///
    /// - Parameter axis: The adjustment axis whose native value changed, or which is being normalized.
    /// - Returns: `true` when the base may publish the effective scroll position.
    internal func _prepareNativeScrollChange(for axis: _GTKScrollDirection) -> Bool {
        true
    }

    private func _installDocument(from item: BodyBuilderItemable) {
        let roots = item.bodyBuilderItem._flatten()
        precondition(
            roots.count <= 1,
            "Ultra GTK scroll view accepts at most one effective document root"
        )
        guard let root = roots.first else {
            setChild(nil)
            return
        }
        guard let document = root as? GTKView else {
            preconditionFailure("Unsupported Ultra GTK scroll view document root")
        }
        setChild(document)
    }

    private func writeProgrammaticContentOffset(_ position: CGPoint) {
        programmaticOffsetWriteDepth += 1
        defer { programmaticOffsetWriteDepth -= 1 }

        let horizontal = horizontalAdjustment
        let requestedX = Double(position.x)
        if horizontal.value != requestedX {
            horizontal.value = requestedX
        }

        let vertical = verticalAdjustment
        let requestedY = Double(position.y)
        if vertical.value != requestedY {
            vertical.value = requestedY
        }
    }

    /// Publishes the combined effective native position to the one observation State.
    ///
    /// Shared by both axis callbacks and by the completed programmatic write. Feedback from a
    /// product-owned write is suppressed while the write depth is held, a detached view never
    /// publishes, and an unchanged effective point never reassigns the State, because `State`
    /// notifies listeners even when assigned an equal value.
    private func publishEffectiveScrollPosition() {
        guard programmaticOffsetWriteDepth == 0 else { return }
        guard attachedRuntime != nil else { return }
        guard let observedScrollPosition else { return }
        let effective = contentOffset
        guard observedScrollPosition.wrappedValue != effective else { return }
        observedScrollPosition.wrappedValue = effective
    }

    public override func _didSetChild(_ child: GTKView) {
        currentDocument = child
        if let attachedRuntime,
           let attachable = child as? _GTKRuntimeAttachable {
            attachable._attachGTKRuntime(attachedRuntime)
        }
        (child as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
    }

    public override func _didRemoveChild(_ child: GTKView) {
        if attachedRuntime != nil,
           let attachable = child as? _GTKRuntimeAttachable {
            attachable._detachGTKRuntime()
        }
        if currentDocument === child {
            currentDocument = nil
        }
        (child as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
    }

    deinit {
        let horizontalPositionConnection = self.horizontalPositionConnection
        let verticalPositionConnection = self.verticalPositionConnection
        self.horizontalPositionConnection = nil
        self.verticalPositionConnection = nil
        horizontalPositionConnection?.disconnect()
        verticalPositionConnection?.disconnect()
        attachedRuntime = nil
    }
}

@MainActor
extension UScrollView: _GTKRuntimeAttachable {
    package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        if let attachedRuntime {
            precondition(attachedRuntime === runtime, "GTK scroll view attached to a different runtime")
            return
        }
        _ = _prepareNativeScrollChange(for: .horizontal)
        _ = _prepareNativeScrollChange(for: .vertical)
        attachedRuntime = runtime

        guard let horizontalPositionConnection = GTKSignalConnection.connectValueChanged(
            to: horizontalAdjustment,
            runtime: runtime,
            callback: { [weak self] in
                guard let self else { return }
                if self._prepareNativeScrollChange(for: .horizontal) {
                    self.publishEffectiveScrollPosition()
                }
            }
        ) else {
            attachedRuntime = nil
            preconditionFailure("Failed to connect GTK scroll view horizontal adjustment signal")
        }
        self.horizontalPositionConnection = horizontalPositionConnection

        guard let verticalPositionConnection = GTKSignalConnection.connectValueChanged(
            to: verticalAdjustment,
            runtime: runtime,
            callback: { [weak self] in
                guard let self else { return }
                if self._prepareNativeScrollChange(for: .vertical) {
                    self.publishEffectiveScrollPosition()
                }
            }
        ) else {
            let horizontalPositionConnection = self.horizontalPositionConnection
            self.horizontalPositionConnection = nil
            horizontalPositionConnection?.disconnect()
            attachedRuntime = nil
            preconditionFailure("Failed to connect GTK scroll view vertical adjustment signal")
        }
        self.verticalPositionConnection = verticalPositionConnection

        if let attachable = currentDocument as? _GTKRuntimeAttachable {
            attachable._attachGTKRuntime(runtime)
        }
    }

    package func _detachGTKRuntime() {
        guard attachedRuntime != nil else { return }
        let horizontalPositionConnection = self.horizontalPositionConnection
        let verticalPositionConnection = self.verticalPositionConnection
        self.horizontalPositionConnection = nil
        self.verticalPositionConnection = nil
        horizontalPositionConnection?.disconnect()
        verticalPositionConnection?.disconnect()
        if let attachable = currentDocument as? _GTKRuntimeAttachable {
            attachable._detachGTKRuntime()
        }
        attachedRuntime = nil
    }
}

#endif
