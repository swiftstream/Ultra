#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
//
//  _Scene.swift
//  UIKit-Plus
//
//  Created by Mihael Isaev on 11.09.2020.
//

#if !os(macOS)
import UIKit

@available(iOS 13.0, *)
class _Scene: UIWindowScene {}
#endif
#endif
#endif
