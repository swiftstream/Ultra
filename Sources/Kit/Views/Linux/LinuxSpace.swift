#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCore

@available(*, deprecated, renamed: "USpace")
@MainActor
public func Space() -> UView { USpace() }

@MainActor
public func USpace() -> UView { UView() }
@available(*, deprecated, renamed: "UHSpace")
@MainActor public func HSpace(_ width: CGFloat) -> UView { UHSpace(width) }
@available(*, deprecated, renamed: "UHSpace")
@MainActor public func HSpace(_ width: State<CGFloat>) -> UView { UHSpace(width) }

@MainActor public func UHSpace(_ width: CGFloat) -> UView { UView().width(width) }
@MainActor public func UHSpace(_ width: State<CGFloat>) -> UView { UView().width(width) }

@available(*, deprecated, renamed: "UVSpace")
@MainActor public func VSpace(_ height: CGFloat) -> UView { UVSpace(height) }
@available(*, deprecated, renamed: "UVSpace")
@MainActor public func VSpace(_ height: State<CGFloat>) -> UView { UVSpace(height) }

@MainActor public func UVSpace(_ height: CGFloat) -> UView { UView().height(height) }
@MainActor public func UVSpace(_ height: State<CGFloat>) -> UView { UView().height(height) }
#endif
