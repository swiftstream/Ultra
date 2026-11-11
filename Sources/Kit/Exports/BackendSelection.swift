#if ULTRA_TUI_REQUESTED
#if os(macOS)
#if ULTRA_TUI_BACKEND
import UltraTUIRuntime
#else
#error("UltraTUI was requested but no supported Level-A TUI backend is selected on macOS.")
#endif
#elseif os(Linux)
#if ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND
#error("UltraTUI cannot be combined with UltraGTK or UltraQt.")
#elseif ULTRA_TUI_BACKEND
import UltraTUIRuntime
#else
#error("UltraTUI was requested but no supported Level-A TUI backend is selected on Linux.")
#endif
#elseif os(Windows)
#error("UltraTUI is unsupported on Windows in Level-A.")
#elseif os(iOS) || os(tvOS)
#error("UltraTUI is unsupported on iOS/tvOS in Level-A.")
#else
#error("UltraTUI is unsupported on this host.")
#endif
#elseif os(Linux)
#if ULTRA_GTK_BACKEND && ULTRA_QT_BACKEND
#error("Ultra Linux backend traits UltraGTK and UltraQt are mutually conflicting; select exactly one.")
#elseif ULTRA_GTK_BACKEND
import UltraGTK
#elseif ULTRA_QT_BACKEND
import UltraQtRuntime
#else
#error("Ultra Linux requires explicit SwiftPM trait selection: UltraGTK or UltraQt.")
#endif
#elseif os(Windows)
import UltraWinRuntime
#endif
