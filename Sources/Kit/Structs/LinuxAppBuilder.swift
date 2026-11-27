#if os(Linux) && (ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND)

@MainActor
public protocol AppBuilderContent {
    var appBuilderContent: AppBuilderItem { get }
}

@MainActor
public enum AppBuilderItem {
    case none
    case windows([Window])
#if ULTRA_GTK_BACKEND
    case windowTabGroup(any AnyWindowTabGroup)
#endif
    case items([AppBuilderItem])

    package func _windows() -> [Window] {
        switch self {
        case .none:
            return []
        case .windows(let windows):
            return windows
#if ULTRA_GTK_BACKEND
        case .windowTabGroup:
            return []
#endif
        case .items(let items):
            return items.flatMap { $0._windows() }
        }
    }

#if ULTRA_GTK_BACKEND
    @MainActor
    package func _gtkRoot() -> _GTKAppBuilderRoot {
        var windows: [Window] = []
        var groups: [any AnyWindowTabGroup] = []

        func collect(_ item: AppBuilderItem) {
            switch item {
            case .none:
                break
            case .windows(let values):
                windows.append(contentsOf: values)
            case .windowTabGroup(let group):
                groups.append(group)
            case .items(let values):
                values.forEach(collect)
            }
        }

        collect(self)
        if groups.count > 1 {
            return .invalid("GTK AppBuilder accepts at most one WindowTabGroup root")
        }
        if !groups.isEmpty && !windows.isEmpty {
            return .invalid("GTK AppBuilder cannot mix Window roots with a WindowTabGroup root")
        }
        if let group = groups.first { return .windowTabGroup(group) }
        return .windows(windows)
    }
#endif
}

#if ULTRA_GTK_BACKEND
@MainActor
package enum _GTKAppBuilderRoot {
    case windows([Window])
    case windowTabGroup(any AnyWindowTabGroup)
    case invalid(String)
}
#endif

@MainActor
struct _AppContent: AppBuilderContent {
    let appBuilderContent: AppBuilderItem
}

@resultBuilder
public struct AppBuilder {
    public typealias Block = @MainActor () -> AppBuilderContent

    @MainActor
    public static func buildBlock() -> AppBuilderContent {
        _AppContent(appBuilderContent: .none)
    }

    @MainActor
    public static func buildBlock(_ attrs: AppBuilderContent...) -> AppBuilderContent {
        buildBlock(attrs)
    }

    @MainActor
    public static func buildBlock(_ attrs: [AppBuilderContent]) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items(attrs.map { $0.appBuilderContent }))
    }

    @MainActor
    public static func buildIf(_ content: AppBuilderContent?) -> AppBuilderContent {
        guard let content else { return _AppContent(appBuilderContent: .none) }
        return _AppContent(appBuilderContent: .items([content.appBuilderContent]))
    }

    @MainActor
    public static func buildEither(first content: AppBuilderContent) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items([content.appBuilderContent]))
    }

    @MainActor
    public static func buildEither(second content: AppBuilderContent) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items([content.appBuilderContent]))
    }
}

#endif
