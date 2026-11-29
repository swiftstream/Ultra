#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore
import UltraGTK

private typealias GTKStringPublicationCompletion = @Sendable () -> Void

private final class GTKStringPublicationToken: Sendable {
    private let completion: GTKStringPublicationCompletion?

    init(completion: GTKStringPublicationCompletion?) {
        self.completion = completion
    }

    deinit {
        completion?()
    }
}

private final class GTKDesiredString: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String
    private var nextPublicationCompletion: GTKStringPublicationCompletion?

    init(_ value: String) {
        self.value = value
    }

    func set(_ value: String) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func setAndMakePublicationToken(_ value: String) -> GTKStringPublicationToken {
        lock.lock()
        self.value = value
        let completion = nextPublicationCompletion
        nextPublicationCompletion = nil
        lock.unlock()
        return GTKStringPublicationToken(completion: completion)
    }

    func observeNextPublicationCompletion(
        _ completion: @escaping GTKStringPublicationCompletion
    ) {
        lock.lock()
        precondition(
            nextPublicationCompletion == nil,
            "GTK publication completion observer already installed"
        )
        nextPublicationCompletion = completion
        lock.unlock()
    }

    var snapshot: String {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private typealias GTKStackPublicationCompletion = @Sendable () -> Void

private final class GTKStackPublicationToken: Sendable {
    private let completion: GTKStackPublicationCompletion?

    init(completion: GTKStackPublicationCompletion?) {
        self.completion = completion
    }

    deinit {
        completion?()
    }
}

private final class GTKStackDesiredConfiguration: @unchecked Sendable {
    struct Snapshot: Sendable {
        let spacing: Int32
        let margin: Int32
        let centered: Bool
    }

    private let lock = NSLock()
    private var spacing: Int32 = 0
    private var margin: Int32 = 0
    private var centered = false
    private var nextPublicationCompletion: GTKStackPublicationCompletion?

    func setSpacing(_ value: Int32) {
        lock.lock()
        spacing = value
        lock.unlock()
    }

    func setMargin(_ value: Int32) {
        lock.lock()
        margin = value
        lock.unlock()
    }

    func setSpacingAndMakePublicationToken(_ value: Int32) -> GTKStackPublicationToken {
        lock.lock()
        spacing = value
        let completion = nextPublicationCompletion
        nextPublicationCompletion = nil
        lock.unlock()
        return GTKStackPublicationToken(completion: completion)
    }

    func setMarginAndMakePublicationToken(_ value: Int32) -> GTKStackPublicationToken {
        lock.lock()
        margin = value
        let completion = nextPublicationCompletion
        nextPublicationCompletion = nil
        lock.unlock()
        return GTKStackPublicationToken(completion: completion)
    }

    func setCentered() {
        lock.lock()
        centered = true
        lock.unlock()
    }

    func observeNextPublicationCompletion(
        _ completion: @escaping GTKStackPublicationCompletion
    ) {
        lock.lock()
        precondition(
            nextPublicationCompletion == nil,
            "GTK stack publication completion observer already installed"
        )
        nextPublicationCompletion = completion
        lock.unlock()
    }

    var snapshot: Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return Snapshot(spacing: spacing, margin: margin, centered: centered)
    }
}

private final class GTKButtonActionStorage: @unchecked Sendable {
    private let lock = NSLock()
    private weak var button: UButton?
    private var noArgumentHandler: (() -> Void)?
    private var selfHandler: ((UButton) -> Void)?

    func attach(_ button: UButton) {
        lock.lock()
        self.button = button
        lock.unlock()
    }

    @MainActor
    func set(noArgumentHandler: @escaping () -> Void) {
        lock.lock()
        self.noArgumentHandler = noArgumentHandler
        self.selfHandler = nil
        lock.unlock()
    }

    @MainActor
    func set(selfHandler: @escaping (UButton) -> Void) {
        lock.lock()
        self.noArgumentHandler = nil
        self.selfHandler = selfHandler
        lock.unlock()
    }

    @MainActor
    func invoke() {
        lock.lock()
        let noArgumentHandler = self.noArgumentHandler
        let selfHandler = self.selfHandler
        let button = self.button
        lock.unlock()

        if let noArgumentHandler {
            noArgumentHandler()
        } else if let selfHandler, let button {
            selfHandler(button)
        }
    }

    func clear() {
        lock.lock()
        noArgumentHandler = nil
        selfHandler = nil
        button = nil
        lock.unlock()
    }
}

@MainActor
open class UView: GTKFreeView, DeclarativeProtocol {
    public typealias V = UView

    public var declarativeView: UView { self }

    internal let _layoutIdentityToken = _LayoutObjectIdentityToken()
    internal lazy var _layoutConstraintStore = _LayoutConstraintStore(host: self)
    internal var _layoutTag = 0
    nonisolated(unsafe) internal var _layoutNativeHandles: [_LayoutConstraintReplacementKey: GTKConstraintHandle] = [:]
    nonisolated(unsafe) internal var _layoutNativeOwnerTokens: [_LayoutConstraintReplacementKey: _LayoutObjectIdentityToken] = [:]
    nonisolated(unsafe) internal var _layoutStateListeners: [UUID: StateListener] = [:]
    internal var _layoutLastMaterializationDiagnostic: _GTKLayoutMaterializationDiagnostic?

    private var attachedRuntime: GTKMainActorRuntime?

    public override init() {
        super.init()
        _GTKLayoutHostRegistry.shared.register(self)
    }

    public init(@BodyBuilder block: BodyBuilder.SingleView) {
        super.init()
        _GTKLayoutHostRegistry.shared.register(self)
        _appendBodyBuilderItem(block())
    }

    @discardableResult
    public func body(@BodyBuilder block: BodyBuilder.SingleView) -> Self {
        _appendBodyBuilderItem(block())
        return self
    }

    @discardableResult
    public func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> Self {
        body { block() }
    }

    public static func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> UView {
        UView(block: block)
    }

    public var tag: Int {
        get { _layoutTag }
        set {
            _layoutTag = newValue
            _layoutNotifyHierarchyChanged()
        }
    }

    @discardableResult
    public func tag(_ value: Int) -> Self {
        tag = value
        return self
    }

    package func _appendBodyBuilderItem(_ item: BodyBuilderItemable) {
        for child in item.bodyBuilderItem._flatten() {
            guard let view = child as? GTKView else {
                preconditionFailure("Ultra GTK view child is not a GTKView")
            }
            super.append(view)
        }
    }

    public override func _didAppendChild(_ child: GTKView) {
        _layoutNotifyHierarchyChanged()
        if let attachedRuntime,
           let attachable = child as? _GTKRuntimeAttachable {
            attachable._attachGTKRuntime(attachedRuntime)
        }
    }

    public override func _willRemoveChild(_ child: GTKView) {
        guard let target = child as? any _GTKLayoutConstraintHost else { return }
        _layoutReconcileDependents(beforeRemoving: target)
    }

    public override func _didRemoveChild(_ child: GTKView) {
        (child as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
        _layoutNotifyHierarchyChanged()
        if attachedRuntime != nil,
           let attachable = child as? _GTKRuntimeAttachable {
            attachable._detachGTKRuntime()
        }
    }

    deinit {
        _layoutStateListeners.values.forEach { $0.cancel() }
        _layoutStateListeners.removeAll()
        _layoutNativeHandles.removeAll()
        _layoutNativeOwnerTokens.removeAll()
        attachedRuntime = nil
    }
}

@MainActor
extension UView: _GTKRuntimeAttachable {
    package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        if let attachedRuntime {
            precondition(attachedRuntime === runtime, "GTK view attached to a different runtime")
            return
        }
        attachedRuntime = runtime
        for child in children {
            (child as? _GTKRuntimeAttachable)?._attachGTKRuntime(runtime)
        }
    }

    package func _detachGTKRuntime() {
        guard attachedRuntime != nil else { return }
        for child in children.reversed() {
            (child as? _GTKRuntimeAttachable)?._detachGTKRuntime()
        }
        attachedRuntime = nil
    }
}

@MainActor
open class UButton: GTKButton {
    private let actionStorage = GTKButtonActionStorage()
    private let desiredTitle = GTKDesiredString("")
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var attachedRuntime: GTKMainActorRuntime?
    private var signalConnection: GTKSignalConnection?
    private var titleBindings: [LinuxGTKFluentPropertyBinding<GTKStringPublicationToken>] = []

    public override init(_ label: String) {
        super.init(label)
        desiredTitle.set(label)
        actionStorage.attach(self)
    }

    public init(_ state: State<String>) {
        super.init(state.wrappedValue)
        desiredTitle.set(state.wrappedValue)
        actionStorage.attach(self)
        installTitleBinding(state)
    }

    @discardableResult
    public func title(_ value: String) -> Self {
        desiredTitle.set(value)
        label = value
        return self
    }

    @discardableResult
    public func title(_ state: State<String>) -> Self {
        installTitleBinding(state)
        return self
    }

    @discardableResult
    public func onAction(_ handler: @escaping () -> Void) -> Self {
        actionStorage.set(noArgumentHandler: handler)
        return self
    }

    @discardableResult
    public func onAction(_ handler: @escaping (UButton) -> Void) -> Self {
        actionStorage.set(selfHandler: handler)
        return self
    }

    private func installTitleBinding(_ state: State<String>) {
        let current = state.wrappedValue
        desiredTitle.set(current)
        label = current

        let desiredTitle = self.desiredTitle
        let binding = LinuxGTKFluentPropertyBinding<GTKStringPublicationToken> { [weak self, desiredTitle] _ in
            self?.label = desiredTitle.snapshot
        }
        titleBindings.append(binding)

        state.listen { _, newValue in
            let publication = desiredTitle.setAndMakePublicationToken(newValue)
            binding.publish(publication)
        }
        .hold(in: stateBindingHolder)

        if let attachedRuntime {
            binding.attach(to: attachedRuntime)
            applyDesiredTitle()
        }
    }

    private func applyDesiredTitle() {
        label = desiredTitle.snapshot
    }

    package func _observeNextGTKTitlePublicationCompletionForTesting(
        _ completion: @escaping @Sendable () -> Void
    ) {
        desiredTitle.observeNextPublicationCompletion(completion)
    }

    deinit {
        titleBindings.forEach { $0.invalidate() }
        signalConnection?.disconnect()
        signalConnection = nil
        actionStorage.clear()
        attachedRuntime = nil
    }
}

@MainActor
open class UText: GTKLabel {
    private let desiredText = GTKDesiredString("")
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var attachedRuntime: GTKMainActorRuntime?
    private var textBindings: [LinuxGTKFluentPropertyBinding<GTKStringPublicationToken>] = []

    public override init(_ text: String) {
        super.init(text)
        desiredText.set(text)
    }

    public init(_ state: State<String>) {
        super.init(state.wrappedValue)
        desiredText.set(state.wrappedValue)
        installTextBinding(state)
    }

    @discardableResult
    public func text(_ value: String) -> Self {
        desiredText.set(value)
        text = value
        return self
    }

    @discardableResult
    public func text(_ state: State<String>) -> Self {
        installTextBinding(state)
        return self
    }

    private func installTextBinding(_ state: State<String>) {
        let current = state.wrappedValue
        desiredText.set(current)
        text = current

        let desiredText = self.desiredText
        let binding = LinuxGTKFluentPropertyBinding<GTKStringPublicationToken> { [weak self, desiredText] _ in
            self?.text = desiredText.snapshot
        }
        textBindings.append(binding)

        state.listen { _, newValue in
            let publication = desiredText.setAndMakePublicationToken(newValue)
            binding.publish(publication)
        }
        .hold(in: stateBindingHolder)

        if let attachedRuntime {
            binding.attach(to: attachedRuntime)
            applyDesiredText()
        }
    }

    private func applyDesiredText() {
        text = desiredText.snapshot
    }

    package func _observeNextGTKTextPublicationCompletionForTesting(
        _ completion: @escaping @Sendable () -> Void
    ) {
        desiredText.observeNextPublicationCompletion(completion)
    }

    deinit {
        textBindings.forEach { $0.invalidate() }
        attachedRuntime = nil
    }
}

public typealias ULabel = UText

/// A first-class Linux/GTK text-input field with bidirectional `State<String>` text.
///
/// `UTextField` is one authoritative native `GtkEntry`. Declarative product text and
/// reactive text binding are Ultra semantics layered on that single native object; the
/// `text` property inherited from `GTKEntry` stays the direct native boundary and is
/// neither hidden nor overridden.
@MainActor
open class UTextField: GTKEntry {
    private let desiredText = GTKDesiredString("")
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var attachedRuntime: GTKMainActorRuntime?
    private var signalConnection: GTKSignalConnection?
    private var textBindings: [LinuxGTKFluentPropertyBinding<GTKStringPublicationToken>] = []
    private var boundStates: [State<String>] = []
    private var programmaticWriteDepth = 0

    /// Creates an empty text field backed by one authoritative native `GtkEntry`.
    ///
    /// The field carries no text and installs no listener. Apply either `text` overload
    /// with a `String` or a `State<String>` to configure product text.
    public override init() {
        super.init()
    }

    /// Creates a text field whose product text starts as `text`.
    ///
    /// The initial value is applied through the same product-owned write as the scalar
    /// `text` overload, so it installs no listener and publishes nothing to any `State`.
    ///
    /// - Parameter text: The initial scalar product text. Must not contain `U+0000`.
    public init(_ text: String) {
        super.init()
        applyDesiredText(text)
    }

    /// Creates a text field whose text is bidirectionally bound to `state`.
    ///
    /// Equivalent to default construction followed by the `State<String>` `text`
    /// overload: the current value is applied immediately and the binding then lives for
    /// the lifetime of the field.
    ///
    /// - Parameter state: The text to bind. Its current value must not contain `U+0000`.
    public init(_ state: State<String>) {
        super.init()
        installTextBinding(state)
    }

    /// Sets the scalar product text on this same native entry.
    ///
    /// The write is explicit and synchronous, so it also applies while the field is
    /// detached from a runtime. It updates the declarative desired text, then writes
    /// native text only when the current native text differs. Repeated same-value calls
    /// perform no native work, install no listener, and never publish back into a bound
    /// `State<String>`, because the GTK `changed` feedback of a product-owned write is
    /// suppressed.
    ///
    /// - Parameter value: The text to apply. Must not contain `U+0000`.
    /// - Returns: The same field.
    @discardableResult
    public func text(_ value: String) -> Self {
        applyDesiredText(value)
        return self
    }

    /// Binds `state` and the product text to track each other for the field's lifetime.
    ///
    /// The binding is bidirectional and the current value is applied immediately.
    /// Afterwards a `state` mutation updates native text while the field is
    /// runtime-attached, and a genuine native text change assigns every bound
    /// `State<String>` whose value differs from the observed native text.
    ///
    /// Repeated calls are additive: each call installs one more state listener and one
    /// more publication binding, and any bound state may drive the native text. A
    /// product-owned write never fans its own GTK `changed` feedback into a peer state.
    /// Listeners and bindings are retained by this field and live until it is
    /// deallocated.
    ///
    /// - Parameter state: The text to bind. Its value must not contain `U+0000`.
    /// - Returns: The same field.
    @discardableResult
    public func text(_ state: State<String>) -> Self {
        installTextBinding(state)
        return self
    }

    private func applyDesiredText(_ value: String) {
        desiredText.set(value)
        writeNativeTextIfChanged(value)
    }

    private func writeNativeTextFromDesiredSnapshot() {
        writeNativeTextIfChanged(desiredText.snapshot)
    }

    private func writeNativeTextIfChanged(_ value: String) {
        guard text != value else { return }
        programmaticWriteDepth += 1
        defer { programmaticWriteDepth -= 1 }
        text = value
    }

    private func publishNativeTextToStates() {
        guard programmaticWriteDepth == 0 else { return }
        let native = text
        desiredText.set(native)
        let states = boundStates
        for state in states where state.wrappedValue != native {
            state.wrappedValue = native
        }
    }

    private func installTextBinding(_ state: State<String>) {
        applyDesiredText(state.wrappedValue)

        let desiredText = self.desiredText
        let binding = LinuxGTKFluentPropertyBinding<GTKStringPublicationToken> { [weak self, desiredText] _ in
            guard let self else { return }
            self.writeNativeTextIfChanged(desiredText.snapshot)
        }
        textBindings.append(binding)
        boundStates.append(state)

        state.listen { _, newValue in
            let publication = desiredText.setAndMakePublicationToken(newValue)
            binding.publish(publication)
        }
        .hold(in: stateBindingHolder)

        if let attachedRuntime {
            binding.attach(to: attachedRuntime)
            writeNativeTextFromDesiredSnapshot()
        }
    }

    package func _observeNextGTKTextFieldPublicationCompletionForTesting(
        _ completion: @escaping @Sendable () -> Void
    ) {
        desiredText.observeNextPublicationCompletion(completion)
    }

    deinit {
        textBindings.forEach { $0.invalidate() }
        signalConnection?.disconnect()
        signalConnection = nil
        attachedRuntime = nil
    }
}

@MainActor
open class UStackView: GTKBox {
    private let desiredConfiguration = GTKStackDesiredConfiguration()
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var attachedRuntime: GTKMainActorRuntime?
    private var spacingBindings: [LinuxGTKFluentPropertyBinding<GTKStackPublicationToken>] = []
    private var marginBindings: [LinuxGTKFluentPropertyBinding<GTKStackPublicationToken>] = []

    package init(_ orientation: GTKBoxOrientation) {
        super.init(orientation: orientation)
    }

    public init() {
        super.init(orientation: .horizontal)
    }

    public init(@BodyBuilder block: BodyBuilder.SingleView) {
        super.init(orientation: .horizontal)
        _appendBodyBuilderItem(block())
    }

    @discardableResult
    public func spacing(_ value: CGFloat) -> Self {
        let converted = gtkNonNegativeInt32(value)
        desiredConfiguration.setSpacing(converted)
        super.spacing = converted
        return self
    }

    @discardableResult
    public func spacing(_ state: State<CGFloat>) -> Self {
        let converted = gtkNonNegativeInt32(state.wrappedValue)
        desiredConfiguration.setSpacing(converted)
        let configuration = desiredConfiguration
        let binding = LinuxGTKFluentPropertyBinding<GTKStackPublicationToken> { [weak self] _ in
            self?.applyDesiredSpacingFromSnapshot()
        }
        spacingBindings.append(binding)
        state.listen { _, newValue in
            let converted = gtkNonNegativeInt32(newValue)
            let publication = configuration.setSpacingAndMakePublicationToken(converted)
            binding.publish(publication)
        }
        .hold(in: stateBindingHolder)
        if let attachedRuntime {
            binding.attach(to: attachedRuntime)
            applyDesiredConfiguration()
        }
        return self
    }

    @discardableResult
    public func layoutMargin(_ value: CGFloat) -> Self {
        let converted = gtkNonNegativeInt32(value)
        desiredConfiguration.setMargin(converted)
        GTKLayout.setAllSidesMargin(converted, on: self)
        return self
    }

    @discardableResult
    public func layoutMargin(_ state: State<CGFloat>) -> Self {
        let converted = gtkNonNegativeInt32(state.wrappedValue)
        desiredConfiguration.setMargin(converted)
        let configuration = desiredConfiguration
        let binding = LinuxGTKFluentPropertyBinding<GTKStackPublicationToken> { [weak self] _ in
            self?.applyDesiredMarginFromSnapshot()
        }
        marginBindings.append(binding)
        state.listen { _, newValue in
            let converted = gtkNonNegativeInt32(newValue)
            let publication = configuration.setMarginAndMakePublicationToken(converted)
            binding.publish(publication)
        }
        .hold(in: stateBindingHolder)
        if let attachedRuntime {
            binding.attach(to: attachedRuntime)
            applyDesiredConfiguration()
        }
        return self
    }

    @discardableResult
    public func centerInSuperview() -> Self {
        desiredConfiguration.setCentered()
        GTKLayout.center(self)
        return self
    }

    @discardableResult
    public func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> Self {
        _appendBodyBuilderItem(block())
        return self
    }

    package func _appendBodyBuilderItem(_ item: BodyBuilderItemable) {
        for child in item.bodyBuilderItem._flatten() {
            guard let view = child as? GTKView else {
                preconditionFailure("Ultra GTK stack child is not a GTKView")
            }
            append(view)
        }
    }

    public override func _didAppendChild(_ child: GTKView) {
        if let attachable = child as? _GTKRuntimeAttachable,
           let attachedRuntime {
            attachable._attachGTKRuntime(attachedRuntime)
        }
        (child as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
    }

    public override func _didRemoveChild(_ child: GTKView) {
        if attachedRuntime != nil,
           let attachable = child as? _GTKRuntimeAttachable {
            attachable._detachGTKRuntime()
        }
        (child as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
    }

    private func applyDesiredConfiguration() {
        let snapshot = desiredConfiguration.snapshot
        super.spacing = snapshot.spacing
        GTKLayout.setAllSidesMargin(snapshot.margin, on: self)
        if snapshot.centered {
            GTKLayout.center(self)
        }
    }

    private func applyDesiredSpacingFromSnapshot() {
        let snapshot = desiredConfiguration.snapshot
        super.spacing = snapshot.spacing
    }

    private func applyDesiredMarginFromSnapshot() {
        let snapshot = desiredConfiguration.snapshot
        GTKLayout.setAllSidesMargin(snapshot.margin, on: self)
    }

    package func _observeNextGTKStackPublicationCompletionForTesting(
        _ completion: @escaping @Sendable () -> Void
    ) {
        desiredConfiguration.observeNextPublicationCompletion(completion)
    }

    deinit {
        spacingBindings.forEach { $0.invalidate() }
        marginBindings.forEach { $0.invalidate() }
        attachedRuntime = nil
    }
}

@MainActor
open class UVStack: UStackView {
    public override init() {
        super.init(.vertical)
    }

    public override init(@BodyBuilder block: BodyBuilder.SingleView) {
        super.init(.vertical)
        _appendBodyBuilderItem(block())
    }
}

@MainActor
open class UHStack: UStackView {
    public override init() {
        super.init(.horizontal)
    }

    public override init(@BodyBuilder block: BodyBuilder.SingleView) {
        super.init(.horizontal)
        _appendBodyBuilderItem(block())
    }
}

@MainActor
extension UStackView: _GTKRuntimeAttachable {
    package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        if let attachedRuntime {
            precondition(attachedRuntime === runtime, "GTK view attached to a different runtime")
            return
        }
        attachedRuntime = runtime
        spacingBindings.forEach { $0.attach(to: runtime) }
        marginBindings.forEach { $0.attach(to: runtime) }
        applyDesiredConfiguration()
        for child in children {
            (child as? _GTKRuntimeAttachable)?._attachGTKRuntime(runtime)
        }
    }

    package func _detachGTKRuntime() {
        guard attachedRuntime != nil else { return }
        for child in children.reversed() {
            (child as? _GTKRuntimeAttachable)?._detachGTKRuntime()
        }
        spacingBindings.forEach { $0.detach() }
        marginBindings.forEach { $0.detach() }
        attachedRuntime = nil
    }
}

@MainActor
extension UText: _GTKRuntimeAttachable {
    package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        if let attachedRuntime {
            precondition(attachedRuntime === runtime, "GTK text attached to a different runtime")
            return
        }
        attachedRuntime = runtime
        textBindings.forEach { $0.attach(to: runtime) }
        applyDesiredText()
    }

    package func _detachGTKRuntime() {
        textBindings.forEach { $0.detach() }
        attachedRuntime = nil
    }
}

@MainActor
extension UButton: _GTKRuntimeAttachable {
    package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        if let attachedRuntime {
            precondition(attachedRuntime === runtime, "GTK button attached to a different runtime")
            return
        }
        attachedRuntime = runtime
        titleBindings.forEach { $0.attach(to: runtime) }
        applyDesiredTitle()
        let actionStorage = actionStorage
        guard let signalConnection = GTKSignalConnection.connectClicked(
            to: self,
            runtime: runtime,
            callback: { [actionStorage] in
                actionStorage.invoke()
            }
        ) else {
            attachedRuntime = nil
            preconditionFailure("Failed to connect GTK button signal")
        }
        self.signalConnection = signalConnection
    }

    package func _detachGTKRuntime() {
        let signalConnection = self.signalConnection
        self.signalConnection = nil
        signalConnection?.disconnect()
        titleBindings.forEach { $0.detach() }
        attachedRuntime = nil
    }
}

@MainActor
extension UTextField: _GTKRuntimeAttachable {
    package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        if let attachedRuntime {
            precondition(attachedRuntime === runtime, "GTK text field attached to a different runtime")
            return
        }
        attachedRuntime = runtime
        textBindings.forEach { $0.attach(to: runtime) }
        writeNativeTextFromDesiredSnapshot()
        guard let signalConnection = GTKSignalConnection.connectChanged(
            to: self,
            runtime: runtime,
            callback: { [weak self] in
                self?.publishNativeTextToStates()
            }
        ) else {
            textBindings.forEach { $0.detach() }
            attachedRuntime = nil
            preconditionFailure("Failed to connect GTK text field signal")
        }
        self.signalConnection = signalConnection
    }

    package func _detachGTKRuntime() {
        guard attachedRuntime != nil else { return }
        let signalConnection = self.signalConnection
        self.signalConnection = nil
        signalConnection?.disconnect()
        textBindings.forEach { $0.detach() }
        attachedRuntime = nil
    }
}

package func gtkRoundedInt32OrNil(_ value: CGFloat) -> Int32? {
    guard value.isFinite else { return nil }
    let rounded = value.rounded()
    guard rounded >= CGFloat(Int32.min), rounded <= CGFloat(Int32.max) else {
        return nil
    }
    return Int32(rounded)
}

package func gtkPositiveInt32OrNil(_ value: CGFloat) -> Int32? {
    guard let converted = gtkRoundedInt32OrNil(value), converted > 0 else {
        return nil
    }
    return converted
}

package func gtkNonNegativeInt32OrNil(_ value: CGFloat) -> Int32? {
    guard let converted = gtkRoundedInt32OrNil(value), converted >= 0 else {
        return nil
    }
    return converted
}

package func gtkPositiveInt32(_ value: CGFloat) -> Int32 {
    guard let converted = gtkPositiveInt32OrNil(value) else {
        preconditionFailure("Expected a finite positive GTK integer")
    }
    return converted
}

package func gtkNonNegativeInt32(_ value: CGFloat) -> Int32 {
    guard let converted = gtkNonNegativeInt32OrNil(value) else {
        preconditionFailure("Expected a finite non-negative GTK integer")
    }
    return converted
}

#endif
