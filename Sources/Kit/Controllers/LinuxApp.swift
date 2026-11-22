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
    private var didMaterializeWindows = false

    package func run() -> Int32 {
        let application = GTKApplication()
        activeApplication = application
        _ = application.onActivate { [weak self] application in
            guard let self, !self.didMaterializeWindows else { return }
            self.didMaterializeWindows = true

            let windows = self.body.appBuilderContent._windows()
            self.retainedWindows = windows
            for window in windows {
                let nativeWindow = application.makeWindow()
                window._installGTKHierarchy(
                    into: nativeWindow,
                    runtime: application.runtime
                )
                nativeWindow.present()
            }
        }

        let status = application.run()
        retainedWindows.forEach { $0._teardownGTKHierarchy() }
        retainedWindows.removeAll(keepingCapacity: false)
        didMaterializeWindows = false
        activeApplication = nil
        return status
    }

    package var _materializedGTKWindowCount: Int {
        retainedWindows.count
    }

    package func _quit() {
        activeApplication?.quit()
    }
}

#endif
