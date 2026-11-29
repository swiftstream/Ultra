#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore
import UltraGTK

private typealias GTKActivityIndicatorPublicationCompletion = @Sendable () -> Void

private final class GTKActivityIndicatorPublicationToken: Sendable {
    private let completion: GTKActivityIndicatorPublicationCompletion?

    init(completion: GTKActivityIndicatorPublicationCompletion?) {
        self.completion = completion
    }

    deinit {
        completion?()
    }
}

private final class GTKActivityIndicatorDesiredState: @unchecked Sendable {
    struct Snapshot: Sendable {
        let started: Bool
        let hidesWhenStopped: Bool
    }

    private let lock = NSLock()
    private var started = false
    private var hidesWhenStopped = true
    private var nextPublicationCompletion: GTKActivityIndicatorPublicationCompletion?

    func setStarted(_ value: Bool) {
        lock.lock()
        started = value
        lock.unlock()
    }

    func setHidesWhenStopped(_ value: Bool) {
        lock.lock()
        hidesWhenStopped = value
        lock.unlock()
    }

    func setStartedAndMakePublicationToken(
        _ value: Bool
    ) -> GTKActivityIndicatorPublicationToken {
        lock.lock()
        started = value
        let completion = nextPublicationCompletion
        nextPublicationCompletion = nil
        lock.unlock()
        return GTKActivityIndicatorPublicationToken(completion: completion)
    }

    func observeNextPublicationCompletion(
        _ completion: @escaping GTKActivityIndicatorPublicationCompletion
    ) {
        lock.lock()
        precondition(
            nextPublicationCompletion == nil,
            "GTK activity-indicator publication completion observer already installed"
        )
        nextPublicationCompletion = completion
        lock.unlock()
    }

    var snapshot: Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return Snapshot(started: started, hidesWhenStopped: hidesWhenStopped)
    }
}

@MainActor
open class UActivityIndicator: GTKSpinner, DeclarativeProtocol {
    public typealias V = UActivityIndicator

    public var declarativeView: UActivityIndicator { self }

    private let desiredState = GTKActivityIndicatorDesiredState()
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()
    private var attachedRuntime: GTKMainActorRuntime?
    private var startedBindings: [LinuxGTKFluentPropertyBinding<GTKActivityIndicatorPublicationToken>] = []

    public override init() {
        super.init()
        reconcile(desiredState.snapshot)
    }

    @discardableResult
    public func started(_ value: Bool) -> Self {
        desiredState.setStarted(value)
        reconcile(desiredState.snapshot)
        return self
    }

    @discardableResult
    public func started(_ binding: State<Bool>) -> Self {
        _ = started(binding.wrappedValue)

        let desiredState = self.desiredState
        let publicationBinding = LinuxGTKFluentPropertyBinding<GTKActivityIndicatorPublicationToken> {
            [weak self, desiredState] _ in
            self?.reconcile(desiredState.snapshot)
        }
        startedBindings.append(publicationBinding)

        binding.listen { [desiredState, publicationBinding] _, newValue in
            let publication = desiredState.setStartedAndMakePublicationToken(newValue)
            publicationBinding.publish(publication)
        }
        .hold(in: stateBindingHolder)

        if let attachedRuntime {
            publicationBinding.attach(to: attachedRuntime)
            reconcile(desiredState.snapshot)
        }

        return self
    }

    @discardableResult
    public func hidesWhenStopped(_ value: Bool = true) -> Self {
        desiredState.setHidesWhenStopped(value)
        let snapshot = desiredState.snapshot

        guard !snapshot.started else { return self }
        isVisible = !snapshot.hidesWhenStopped
        return self
    }

    @discardableResult
    public func animate() -> Self {
        started(true)
    }

    package func _observeNextGTKStartedPublicationCompletionForTesting(
        _ completion: @escaping @Sendable () -> Void
    ) {
        desiredState.observeNextPublicationCompletion(completion)
    }

    private func reconcile(_ snapshot: GTKActivityIndicatorDesiredState.Snapshot) {
        if snapshot.started {
            if snapshot.hidesWhenStopped {
                isVisible = true
            }
            start()
        } else {
            stop()
            if snapshot.hidesWhenStopped {
                isVisible = false
            }
        }
    }

    deinit {
        startedBindings.forEach { $0.invalidate() }
        attachedRuntime = nil
    }
}

extension UActivityIndicator: _GTKRuntimeAttachable {
    package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        if let attachedRuntime {
            precondition(
                attachedRuntime === runtime,
                "GTK activity indicator attached to a different runtime"
            )
            return
        }

        attachedRuntime = runtime
        startedBindings.forEach { $0.attach(to: runtime) }
        reconcile(desiredState.snapshot)
    }

    package func _detachGTKRuntime() {
        guard attachedRuntime != nil else { return }
        startedBindings.forEach { $0.detach() }
        attachedRuntime = nil
    }
}

@available(*, deprecated, renamed: "UActivityIndicator")
public typealias ActivityIndicator = UActivityIndicator

#endif
