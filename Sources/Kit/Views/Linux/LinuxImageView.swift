#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore
import UltraGTK

private typealias GTKImagePublicationCompletion = @Sendable () -> Void

private final class GTKImagePublicationToken: Sendable {
    private let completion: GTKImagePublicationCompletion?

    init(completion: GTKImagePublicationCompletion?) {
        self.completion = completion
    }

    deinit {
        completion?()
    }
}

private final class GTKImageDesiredState: @unchecked Sendable {
    private let lock = NSLock()
    private var texture: GTKTexture?
    private var nextPublicationCompletion: GTKImagePublicationCompletion?

    init(texture: GTKTexture? = nil) {
        self.texture = texture
    }

    func set(_ texture: GTKTexture?) {
        lock.lock()
        self.texture = texture
        lock.unlock()
    }

    func setAndMakePublicationToken(_ texture: GTKTexture?) -> GTKImagePublicationToken {
        lock.lock()
        self.texture = texture
        let completion = nextPublicationCompletion
        nextPublicationCompletion = nil
        lock.unlock()
        return GTKImagePublicationToken(completion: completion)
    }

    func observeNextPublicationCompletion(
        _ completion: @escaping GTKImagePublicationCompletion
    ) {
        lock.lock()
        precondition(
            nextPublicationCompletion == nil,
            "GTK image publication completion observer already installed"
        )
        nextPublicationCompletion = completion
        lock.unlock()
    }

    var snapshot: GTKTexture? {
        lock.lock()
        defer { lock.unlock() }
        return texture
    }
}

/// A declarative image backed by the exact native ``GTKPicture`` widget.
///
/// The product keeps GTK's texture identity and natural measurement. Scalar image changes apply
/// immediately; a State-backed image publishes while attached and reconciles its latest value
/// when attached again.
@MainActor
open class UImage: GTKPicture, DeclarativeProtocol {
    public typealias V = UImage

    public var declarativeView: UImage { self }

    /// The two supported GTK picture scaling modes.
    public enum ContentMode: Sendable {
        /// Fills the picture allocation, matching GTK's native `fill` mode.
        case scaleToFill

        /// Fits the full texture inside the picture allocation, matching GTK's native `contain` mode.
        case scaleAspectFit
    }

    private let desiredImage = GTKImageDesiredState()
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var attachedRuntime: GTKMainActorRuntime?
    private var imageBindings: [LinuxGTKFluentPropertyBinding<GTKImagePublicationToken>] = []

    internal let _layoutIdentityToken = _LayoutObjectIdentityToken()
    internal lazy var _layoutConstraintStore = _LayoutConstraintStore(host: self)
    internal var _layoutTag = 0
    nonisolated(unsafe) internal var _layoutNativeHandles: [
        _LayoutConstraintReplacementKey: GTKConstraintHandle
    ] = [:]
    nonisolated(unsafe) internal var _layoutNativeOwnerTokens: [
        _LayoutConstraintReplacementKey: _LayoutObjectIdentityToken
    ] = [:]
    nonisolated(unsafe) internal var _layoutStateListeners: [UUID: StateListener] = [:]
    internal var _layoutLastMaterializationDiagnostic: _GTKLayoutMaterializationDiagnostic?

    /// Creates an empty image using `scaleToFill` with `canShrink` enabled.
    public override init() {
        super.init()
        configureNativeDefaultsAndRegister()
    }

    /// Creates an image that displays `image` without copying its texture wrapper.
    ///
    /// The exact texture wrapper is retained. A later assignment through ``image`` is idempotent
    /// when it uses the same wrapper.
    ///
    /// - Parameter image: The optional GTK texture to display. `nil` creates an empty picture.
    public init(_ image: GTKTexture?) {
        super.init()
        configureNativeDefaultsAndRegister()
        self.image = image
    }

    /// Creates an image whose displayed texture follows `image` one way.
    ///
    /// The current value applies immediately. Later State changes publish through the attached GTK
    /// runtime, detached changes are deferred, and the newest value applies on reattachment. The
    /// listener is owned by this image and canceled when this image is released.
    ///
    /// - Parameter image: The reference-semantic texture State to observe.
    public init(_ image: State<GTKTexture?>) {
        super.init()
        configureNativeDefaultsAndRegister()
        self.image = image.wrappedValue
        installImageBinding(image)
    }

    /// Loads a local image file and creates a picture for its texture.
    ///
    /// - Parameter path: The local file path accepted by `GTKTexture`.
    /// - Throws: The underlying `GTKTexture` loading error when the file cannot be decoded.
    public convenience init(contentsOfFile path: String) throws {
        self.init(try GTKTexture(contentsOfFile: path))
    }

    /// The exact GTK texture wrapper currently installed in the native picture.
    ///
    /// Setting this property applies the optional texture immediately. Assigning the same wrapper
    /// is idempotent, and assigning `nil` clears the native paintable.
    public var image: GTKTexture? {
        get { super.texture }
        set { setImageImmediately(newValue) }
    }

    /// Replaces the displayed texture in place and returns this image.
    ///
    /// Repeating the call with the same wrapper is idempotent. Passing `nil` clears the image.
    ///
    /// - Parameter image: The optional GTK texture to display.
    /// - Returns: This same `UImage` instance.
    @discardableResult
    public func image(_ image: GTKTexture?) -> Self {
        self.image = image
        return self
    }

    /// Loads and installs a local file texture in place.
    ///
    /// A successful load replaces the payload while preserving this `UImage` and its native
    /// `GtkPicture`. If loading fails, the current payload remains installed. Repeating the call
    /// with the same path loads and installs a newly created texture wrapper.
    ///
    /// - Parameter path: The local file path accepted by `GTKTexture`.
    /// - Returns: This same `UImage` instance after a successful load.
    /// - Throws: The underlying `GTKTexture` loading error when the file cannot be decoded.
    @discardableResult
    public func load(contentsOfFile path: String) throws -> Self {
        let texture = try GTKTexture(contentsOfFile: path)
        image = texture
        return self
    }

    /// Selects how GTK scales the current texture inside the picture allocation.
    ///
    /// Repeating the same mode is idempotent and preserves the widget and texture identities.
    ///
    /// - Parameter mode: `scaleToFill` maps to GTK `fill`; `scaleAspectFit` maps to GTK `contain`.
    /// - Returns: This same `UImage` instance.
    @discardableResult
    public func mode(_ mode: ContentMode) -> Self {
        switch mode {
        case .scaleToFill:
            contentFit = .fill
        case .scaleAspectFit:
            contentFit = .contain
        }
        return self
    }

    /// The integer tag used for GTK layout target resolution; it defaults to `0`.
    ///
    /// Changing the tag retries hierarchy-dependent target resolution. Reassigning the same tag
    /// is idempotent.
    public var tag: Int {
        get { _layoutTag }
        set {
            guard _layoutTag != newValue else { return }
            _layoutTag = newValue
            _layoutNotifyHierarchyChanged()
        }
    }

    /// Sets this image's GTK layout tag and returns this image.
    ///
    /// Repeating the same value is idempotent and does not trigger another hierarchy retry.
    ///
    /// - Parameter value: The integer tag used by layout target resolution.
    /// - Returns: This same `UImage` instance.
    @discardableResult
    public func tag(_ value: Int) -> Self {
        tag = value
        return self
    }

    package func _observeNextGTKImagePublicationCompletionForTesting(
        _ completion: @escaping @Sendable () -> Void
    ) {
        desiredImage.observeNextPublicationCompletion(completion)
    }

    private func configureNativeDefaultsAndRegister() {
        contentFit = .fill
        canShrink = true
        _GTKLayoutHostRegistry.shared.register(self)
    }

    private func setImageImmediately(_ texture: GTKTexture?) {
        desiredImage.set(texture)
        reconcileImage(texture)
    }

    private func reconcileImage(_ texture: GTKTexture?) {
        guard super.texture !== texture else { return }
        super.texture = texture
    }

    private func installImageBinding(_ state: State<GTKTexture?>) {
        let desiredImage = self.desiredImage
        let publicationBinding = LinuxGTKFluentPropertyBinding<GTKImagePublicationToken> {
            [weak self, desiredImage] _ in
            guard let self else { return }
            self.reconcileImage(desiredImage.snapshot)
        }
        imageBindings.append(publicationBinding)

        state.listen { [desiredImage, publicationBinding] _, newValue in
            let publication = desiredImage.setAndMakePublicationToken(newValue)
            publicationBinding.publish(publication)
        }
        .hold(in: stateBindingHolder)

        if let attachedRuntime {
            publicationBinding.attach(to: attachedRuntime)
            reconcileImage(desiredImage.snapshot)
        }
    }

    deinit {
        imageBindings.forEach { $0.invalidate() }
        _layoutStateListeners.values.forEach { $0.cancel() }
        _layoutStateListeners.removeAll()
        _layoutNativeHandles.removeAll()
        _layoutNativeOwnerTokens.removeAll()
        attachedRuntime = nil
    }
}

@MainActor
extension UImage: _GTKLayoutConstraintHost {
    var _gtkLayoutView: GTKView { self }

    var _layoutSoloMaterializationRequiresParentContext: Bool { true }
}

@MainActor
extension UImage: _GTKRuntimeAttachable {
    package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        if let attachedRuntime {
            precondition(
                attachedRuntime === runtime,
                "GTK image attached to a different runtime"
            )
            return
        }

        attachedRuntime = runtime
        imageBindings.forEach { $0.attach(to: runtime) }
        reconcileImage(desiredImage.snapshot)
    }

    package func _detachGTKRuntime() {
        guard attachedRuntime != nil else { return }
        imageBindings.forEach { $0.detach() }
        attachedRuntime = nil
    }
}

#endif
