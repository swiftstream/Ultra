#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import UltraTUIRuntime

@MainActor
public protocol AppBuilderContent {
    var appBuilderContent: AppBuilderItem { get }
}

@MainActor
public enum AppBuilderItem {
    case none
    case windows([Window])
    case items([AppBuilderItem])

    package func _windows() -> [Window] {
        switch self {
        case .none: return []
        case .windows(let windows): return windows
        case .items(let items): return items.flatMap { $0._windows() }
        }
    }
}

@MainActor
private struct _AppBuilderContent: AppBuilderContent {
    let appBuilderContent: AppBuilderItem
}

@resultBuilder
public struct AppBuilder {
    public typealias Result = AppBuilderContent
    public typealias Block = @MainActor () -> Result
    @MainActor public static func buildBlock() -> Result { _AppBuilderContent(appBuilderContent: .none) }
    @MainActor public static func buildBlock(_ values: AppBuilderContent...) -> Result { buildBlock(values) }
    @MainActor public static func buildBlock(_ values: [AppBuilderContent]) -> Result {
        _AppBuilderContent(appBuilderContent: .items(values.map(\.appBuilderContent)))
    }
    @MainActor public static func buildIf(_ value: AppBuilderContent?) -> Result {
        guard let value else { return _AppBuilderContent(appBuilderContent: .none) }
        return _AppBuilderContent(appBuilderContent: .items([value.appBuilderContent]))
    }
    @MainActor public static func buildEither(first value: AppBuilderContent) -> Result {
        _AppBuilderContent(appBuilderContent: .items([value.appBuilderContent]))
    }
    @MainActor public static func buildEither(second value: AppBuilderContent) -> Result {
        _AppBuilderContent(appBuilderContent: .items([value.appBuilderContent]))
    }
}

@MainActor
open class App {
    public required init() {}
    @AppBuilder open var body: AppBuilderContent { Window(UView()) }

    open func run() {
        guard let window = body.appBuilderContent._windows().first else { return }
        TerminalHost(root: window.root).run()
    }
}
#endif
