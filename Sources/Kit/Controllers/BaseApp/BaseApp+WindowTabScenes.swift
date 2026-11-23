#if os(iOS) || os(tvOS)
#if !ULTRA_TUI_BACKEND
import UIKit

extension BaseApp {
    var _hasWindowTabGroupPresentationRoot: Bool {
        _windowTabGroupRoot != nil
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func _connectWindowTabGroup(
        scene: UIWindowScene,
        session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UIWindow? {
        guard let runtime = _windowTabGroupRoot as? any _IOSWindowTabSceneRuntime else { return nil }
        return runtime.connect(scene: scene, session: session, options: options)
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func _windowTabGroupRestorationActivity(for sessionIdentifier: String) -> NSUserActivity? {
        guard let runtime = _windowTabGroupRoot as? any _IOSWindowTabSceneRuntime else { return nil }
        return runtime.restorationActivity(for: sessionIdentifier)
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func _windowTabGroupDidDisconnect(sessionIdentifier: String) {
        ( _windowTabGroupRoot as? any _IOSWindowTabSceneRuntime )?
            .disconnect(sessionIdentifier: sessionIdentifier)
    }

    @available(iOS 13.0, tvOS 13.0, *)
    func _windowTabGroupDidDiscard(sessionIdentifier: String) {
        ( _windowTabGroupRoot as? any _IOSWindowTabSceneRuntime )?
            .discard(sessionIdentifier: sessionIdentifier)
    }
}
#endif
#endif
