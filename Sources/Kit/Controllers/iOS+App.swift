#if os(iOS) || os(tvOS)
#if !ULTRA_TUI_BACKEND
import UIKit

/// The UIKit application root used by portable Ultra Apple applications.
///
/// This is a compatibility facade over the existing UIApplication-backed
/// BaseApp. Existing applications may continue subclassing BaseApp directly.
open class App: BaseApp {
    /// Starts UIApplication with the concrete @main subclass as its principal
    /// application class. BaseApp.init() makes that same instance the delegate.
    public static func main() {
        _ = UIApplicationMain(
            CommandLine.argc,
            CommandLine.unsafeArgv,
            NSStringFromClass(self),
            nil
        )
    }
}
#endif
#endif
