#if !ULTRA_TUI_REQUESTED
#error("The UltraTUI overlay requires the UltraTUI SwiftPM trait.")
#elseif !ULTRA_TUI_BACKEND
#error("The UltraTUI overlay is supported only on macOS and Linux in Level-A.")
#endif

/// Marker proving that the opt-in overlay shares Ultra's retained U* graph.
enum UltraTUIBackendOverlayMarker {}
