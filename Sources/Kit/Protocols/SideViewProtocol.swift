#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

protocol SideViewProtocol {
    var view: BaseView { get }
}
#endif
#endif
