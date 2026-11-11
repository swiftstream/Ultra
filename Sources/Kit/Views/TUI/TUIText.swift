#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
@MainActor
public final class UText: UView {
    public private(set) var text: String

    public init(_ value: String) {
        text = value
        super.init()
    }

    public convenience init(_ state: State<String>) {
        self.init(state.wrappedValue)
        state.beginTrigger { [weak self] in self?.beginStateMutation() }.hold(in: self)
        state.listen { [weak self] _, newValue in
            guard let self, !self.isDisposed else { return }
            self.applyStateMutation { self.text = newValue }
        }.hold(in: self)
        state.endTrigger { [weak self] in self?.endStateMutation() }.hold(in: self)
    }

    package override var retainedText: String? { text }
    package override var retainedIntrinsicHeight: Int { 1 }
}
#endif
