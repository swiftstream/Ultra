#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import UltraTUIRuntime
@MainActor
open class UStackView: UView {
    public let spacing: Int

    public init(spacing: Int = 1, @BodyBuilder content: BodyBuilder.SingleView) {
        self.spacing = min(max(spacing, 0), 16)
        super.init()
        for child in content().bodyBuilderItem._flatten() { _ = addChild(child) }
    }

    package override var retainedIntrinsicHeight: Int {
        guard !children.isEmpty else { return 0 }
        return children.reduce(0) { $0 + max(0, $1.retainedIntrinsicHeight) }
            + spacing * max(0, children.count - 1)
    }

}

@MainActor
public final class UVStack: UStackView {
    public override init(spacing: Int = 1, @BodyBuilder content: BodyBuilder.SingleView) {
        super.init(spacing: spacing, content: content)
    }
}
#endif
