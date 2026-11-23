#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
//
//  AppBuilder.swift
//  UIKit-Plus
//
//  Created by Mihael Isaev on 10.09.2020.
//

#if !os(macOS)
import UIKit

@MainActor
public protocol AppBuilderContent {
    var appBuilderContent: AppBuilderItem { get }
}

public enum AppBuilderItem {
    case none
    case lifecycle(LifecycleBuilderProtocol)
    case mainScene(BaseApp.MainScene)
    case scene(BaseApp.Scene)
    /// The opt-in, topology-backed application presentation root.
    case windowTabGroup(AnyWindowTabGroup)
    #if os(iOS)
    case shortcuts(BaseApp.Shortcuts)
    #endif
    case items([AppBuilderItem])
}

struct _AppContent: AppBuilderContent {
    let appBuilderContent: AppBuilderItem
}

@resultBuilder public struct AppBuilder {
    public typealias Block = () -> AppBuilderContent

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
        guard let content = content else { return _AppContent(appBuilderContent: .none) }
        return _AppContent(appBuilderContent: .items([content.appBuilderContent]))
    }

    @MainActor
    public static func buildEither(first: AppBuilderContent) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items([first.appBuilderContent]))
    }

    @MainActor
    public static func buildEither(second: AppBuilderContent) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items([second.appBuilderContent]))
    }
}
#endif
#endif
#endif
