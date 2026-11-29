#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import UltraTUIRuntime

@MainActor
private final class TUITextStateMutationLease {
    private var runtime: TUIRuntime?
    private var hasEnded = false

    init(runtime: TUIRuntime?) {
        if let runtime {
            runtime.beginSynchronousStateCallback()
            self.runtime = runtime
        }
    }

    func end() {
        guard !hasEnded else { return }
        hasEnded = true

        let runtime = self.runtime
        self.runtime = nil
        runtime?.endSynchronousStateCallback()
    }
}

@MainActor
private final class TUITextStateMutationBridge {
    private var leases: [TUITextStateMutationLease] = []

    func begin(runtime: TUIRuntime?) {
        leases.append(TUITextStateMutationLease(runtime: runtime))
    }

    func end() {
        guard let lease = leases.popLast() else { return }
        lease.end()
    }
}

@MainActor
public final class UText: UView {
    public private(set) var text: String
    private let stateBindingHolder = TempStatesHolder.stateBindingOwner()

    public init(_ value: String) {
        text = value
        super.init()
    }

    public convenience init(_ state: State<String>) {
        self.init(state.wrappedValue)
        let mutationBridge = TUITextStateMutationBridge()

        state.beginTrigger { [weak self, mutationBridge] in
            mutationBridge.begin(runtime: self?.retainedRuntime)
        }
        .hold(in: stateBindingHolder)

        state.listen { [weak self] _, newValue in
            guard let self, !self.isDisposed else { return }
            self.applyStateMutation { self.text = newValue }
        }
        .hold(in: stateBindingHolder)

        state.endTrigger { [mutationBridge] in mutationBridge.end() }
            .hold(in: stateBindingHolder)
    }

    public override func dispose() {
        stateBindingHolder.invalidateStates()
        super.dispose()
    }

    package override var retainedText: String? { text }
    package override var retainedIntrinsicHeight: Int { 1 }
}
#endif
