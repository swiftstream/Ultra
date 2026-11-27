#if os(Linux) && ULTRA_GTK_BACKEND

import Glibc
import UltraGTK

@MainActor
open class App {
    public required init() {}

    @AppBuilder
    open var body: AppBuilderContent { Window() }

    nonisolated public class func main() {
        MainActor.preconditionIsolated()
        MainActor.assumeIsolated {
            let app = Self.init()
            let status = app.run()
            if status != 0 {
                exit(status)
            }
        }
    }

    private var activeApplication: GTKApplication?
    private var retainedWindows: [Window] = []
    private var retainedWindowTabGroup: (any _GTKWindowTabGroupRuntimeBinding)?
    private var didMaterializeWindows = false

    package func run() -> Int32 {
        let application = GTKApplication()
        activeApplication = application
        _ = application.onActivate { [weak self] application in
            guard let self, !self.didMaterializeWindows else { return }
            self.didMaterializeWindows = true

            switch self.body.appBuilderContent._gtkRoot() {
            case .invalid(let reason):
                preconditionFailure(reason)
            case .windows(let windows):
                self.retainedWindows = windows
                for window in windows {
                    let nativeWindow = application.makeWindow()
                    window._installGTKHierarchy(
                        into: nativeWindow,
                        runtime: application.runtime
                    )
                    nativeWindow.present()
                }
            case .windowTabGroup(let root):
                guard let group = root as? any _GTKWindowTabGroupRuntimeBinding else {
                    preconditionFailure("GTK AppBuilder WindowTabGroup root has no GTK runtime binding")
                }
                self.retainedWindowTabGroup = group
                group._bindGTKRuntime(to: application)
                group.activate()
            }
        }

        let status = application.run()
        retainedWindowTabGroup?._teardownGTKRuntime()
        retainedWindowTabGroup = nil
        retainedWindows.forEach { $0._teardownGTKHierarchy() }
        retainedWindows.removeAll(keepingCapacity: false)
        didMaterializeWindows = false
        activeApplication = nil
        return status
    }

    package var _materializedGTKWindowCount: Int {
        retainedWindows.count + (retainedWindowTabGroup?._gtkMaterializedWindowCount ?? 0)
    }

    package var _retainsGTKWindowTabGroupRoot: Bool {
        retainedWindowTabGroup != nil
    }

    package func _quit() {
        activeApplication?.quit()
    }
}

#endif
