#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
public protocol WrappedViewControllerable {
    var protocolView: UView { get }
    var protocolController: BaseViewController? { get }
}
#endif
#endif
