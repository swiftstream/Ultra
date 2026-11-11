#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit

public class Color {
    let light, dark: NSColor

    private let _themeBindingHolder = TempStatesHolder()

    @MainActor
    var themeBindingHolder: TempStatesHolder {
        _themeBindingHolder
    }
    
    typealias ChangeHandler = @MainActor (NSColor) -> Void
    @MainActor
    var changeHandler: ChangeHandler?
    
    @MainActor
    public func onChange(_ handler: @escaping @MainActor (NSColor) -> Void) {
        changeHandler = handler
    }
    
    @MainActor
    public init (_ color: NSColor) {
        light = color
        dark = light
        _setup()
    }
    
    @MainActor
    public init (_ color: Color) {
        light = color.light
        dark = light
        _setup()
    }
    
    @MainActor
    public init (light: NSColor, dark: NSColor) {
        self.light = light
        self.dark = dark
        _setup()
    }
    
    @MainActor
    public static func white(_ white: CGFloat = 1, alpha: CGFloat = 1) -> Color {
        .init(NSColor(white: white, alpha: alpha))
    }
    
    @MainActor
    public static func black(_ black: CGFloat = 1, alpha: CGFloat = 1) -> Color {
        .init(NSColor(white: 1 - black, alpha: alpha))
    }
    
    @MainActor
    public init (light: Color, dark: Color) {
        self.light = light.light
        self.dark = dark.light
        _setup()
    }
    
    @MainActor
    private func _setup() {
        guard !Bundle.main.bundlePath.hasSuffix(".appex"),
              let app = NSApp as? App else { return }
        app.$theme.listen { [weak self] old, new in
            guard old != new else { return }
            guard let self = self else { return }
            switch new {
            case .dark:
                self.changeHandler?(self.dark)
            case .light:
                self.changeHandler?(self.light)
            }
        }
        .hold(in: themeBindingHolder)
    }
    
    @MainActor
    public var current: NSColor {
        guard !Bundle.main.bundlePath.hasSuffix(".appex") else { return light }
        guard let app = NSApp as? App else { return light }
        switch app.theme {
        case .dark:
            return dark
        case .light:
            return light
        }
    }
    
    @MainActor
    public class var black: Color {
        .init(NSColor.black)
    }

    @MainActor
    public class var darkGray: Color {
        .init(NSColor.darkGray)
    }

    @MainActor
    public class var lightGray: Color {
        .init(NSColor.lightGray)
    }

    @MainActor
    public class var white: Color {
        .init(NSColor.white)
    }

    @MainActor
    public class var gray: Color {
        .init(NSColor.gray)
    }

    @MainActor
    public class var red: Color {
        .init(NSColor.red)
    }

    @MainActor
    public class var green: Color {
        .init(NSColor.green)
    }

    @MainActor
    public class var blue: Color {
        .init(NSColor.blue)
    }

    @MainActor
    public class var cyan: Color {
        .init(NSColor.cyan)
    }

    @MainActor
    public class var yellow: Color {
        .init(NSColor.yellow)
    }

    @MainActor
    public class var magenta: Color {
        .init(NSColor.magenta)
    }

    @MainActor
    public class var orange: Color {
        .init(NSColor.orange)
    }

    @MainActor
    public class var purple: Color {
        .init(NSColor.purple)
    }

    @MainActor
    public class var brown: Color {
        .init(NSColor.brown)
    }

    @MainActor
    public class var clear: Color {
        .init(NSColor.clear)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var labelColor: Color {
        .init(NSColor.labelColor)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var secondaryLabelColor: Color {
        .init(NSColor.secondaryLabelColor)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var tertiaryLabelColor: Color {
        .init(NSColor.tertiaryLabelColor)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var quaternaryLabelColor: Color {
        .init(NSColor.quaternaryLabelColor)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var linkColor: Color {
        .init(NSColor.linkColor)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var placeholderTextColor: Color {
        .init(NSColor.placeholderTextColor)
    }

    @MainActor
    public class var windowFrameTextColor: Color {
        .init(NSColor.windowFrameTextColor)
    }

    @MainActor
    public class var selectedMenuItemTextColor: Color {
        .init(NSColor.selectedMenuItemTextColor)
    }

    @MainActor
    public class var alternateSelectedControlTextColor: Color {
        .init(NSColor.alternateSelectedControlTextColor)
    }

    @MainActor
    public class var headerTextColor: Color {
        .init(NSColor.headerTextColor)
    }

    @available(OSX 10.14, *)
    @MainActor
    public class var separatorColor: Color {
        .init(NSColor.separatorColor)
    }

    @MainActor
    public class var gridColor: Color {
        .init(NSColor.gridColor)
    }

    @MainActor
    public class var windowBackgroundColor: Color {
        .init(NSColor.windowBackgroundColor)
    }

    @available(OSX 10.8, *)
    @MainActor
    public class var underPageBackgroundColor: Color {
        .init(NSColor.underPageBackgroundColor)
    }

    @MainActor
    public class var controlBackgroundColor: Color {
        .init(NSColor.controlBackgroundColor)
    }

    @available(OSX 10.14, *)
    @MainActor
    public class var selectedContentBackgroundColor: Color {
        .init(NSColor.selectedContentBackgroundColor)
    }

    @available(OSX 10.14, *)
    @MainActor
    public class var unemphasizedSelectedContentBackgroundColor: Color {
        .init(NSColor.unemphasizedSelectedContentBackgroundColor)
    }

    @available(OSX 10.13, *)
    @MainActor
    public class var findHighlightColor: Color {
        .init(NSColor.findHighlightColor)
    }

    @MainActor
    public class var textColor: Color {
        .init(NSColor.textColor)
    }

    @MainActor
    public class var textBackgroundColor: Color {
        .init(NSColor.textBackgroundColor)
    }

    @MainActor
    public class var selectedTextColor: Color {
        .init(NSColor.selectedTextColor)
    }

    @MainActor
    public class var selectedTextBackgroundColor: Color {
        .init(NSColor.selectedTextBackgroundColor)
    }

    @available(OSX 10.14, *)
    @MainActor
    public class var unemphasizedSelectedTextBackgroundColor: Color {
        .init(NSColor.unemphasizedSelectedTextBackgroundColor)
    }

    @available(OSX 10.14, *)
    @MainActor
    public class var unemphasizedSelectedTextColor: Color {
        .init(NSColor.unemphasizedSelectedTextColor)
    }

    @MainActor
    public class var controlColor: Color {
        .init(NSColor.controlColor)
    }

    @MainActor
    public class var controlTextColor: Color {
        .init(NSColor.controlTextColor)
    }

    @MainActor
    public class var selectedControlColor: Color {
        .init(NSColor.selectedControlColor)
    }

    @MainActor
    public class var selectedControlTextColor: Color {
        .init(NSColor.selectedControlTextColor)
    }

    @MainActor
    public class var disabledControlTextColor: Color {
        .init(NSColor.disabledControlTextColor)
    }

    @MainActor
    public class var keyboardFocusIndicatorColor: Color {
        .init(NSColor.keyboardFocusIndicatorColor)
    }

    @available(OSX 10.12.2, *)
    @MainActor
    public class var scrubberTexturedBackground: Color {
        .init(NSColor.scrubberTexturedBackground)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemRed: Color {
        .init(NSColor.systemRed)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemGreen: Color {
        .init(NSColor.systemGreen)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemBlue: Color {
        .init(NSColor.systemBlue)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemOrange: Color {
        .init(NSColor.systemOrange)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemYellow: Color {
        .init(NSColor.systemYellow)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemBrown: Color {
        .init(NSColor.systemBrown)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemPink: Color {
        .init(NSColor.systemPink)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemPurple: Color {
        .init(NSColor.systemPurple)
    }

    @available(OSX 10.10, *)
    @MainActor
    public class var systemGray: Color {
        .init(NSColor.systemGray)
    }

    @available(OSX 10.12, *)
    @MainActor
    public class var systemTeal: Color {
        .init(NSColor.systemTeal)
    }

    @available(OSX 10.15, *)
    @MainActor
    public class var systemIndigo: Color {
        .init(NSColor.systemIndigo)
    }

    @available(OSX 10.14, *)
    @MainActor
    public class var controlAccentColor: Color {
        .init(NSColor.controlAccentColor)
    }

    @MainActor
    public class var highlightColor: Color {
        .init(NSColor.highlightColor)
    }

    @MainActor
    public class var shadowColor: Color {
        .init(NSColor.shadowColor)
    }
}

@MainActor
public func /(lhs: Int, rhs: Int) -> Color {
    Color(light: lhs.color, dark: rhs.color)
}

@MainActor
public func /(lhs: Int, rhs: Color) -> Color {
    Color(light: lhs.color, dark: rhs)
}

@MainActor
public func /(lhs: Color, rhs: Int) -> Color {
    Color(light: lhs, dark: rhs.color)
}

@MainActor
public func /(lhs: Color, rhs: Color) -> Color {
    Color(light: lhs, dark: rhs)
}
//public func /(lhs: NSColor, rhs: NSColor) -> NSColor {
//    // TODO: implement dynamic color
//    NSColor(name: "") { appearance in
//        print("NSColor appearance")
//       switch appearance.bestMatch(from: [.aqua, .darkAqua]) {
//       case NSAppearance.Name.darkAqua:
//           return rhs
//       case NSAppearance.Name.aqua:
//           return lhs
//       default:
//            return lhs
//       }
//    }
//
//    var dynamicColor = NSAppearance.current.name == NSAppearance.Name.darkAqua ? rhs : lhs
//    (App.shared as! App).onChange { theme in
//        switch theme {
//        case .light:
//            dynamicColor = lhs
//            print("switched to light")
//        case .dark:
//            dynamicColor = rhs
//            print("switched to dark")
//        }
//    }
//    return dynamicColor
    
//        NSColor(name: NSColor.Name.init("red")) { appearance -> NSColor in
//        print("appearance.name.rawValue: \(appearance.name.rawValue)")
//        return appearance.name.rawValue == "NSAppearanceNameDarkAqua"/*NSAppearance.Name.darkAqua.rawValue*/ ? rhs : lhs
//    }
//    if #available(macOS 10.15, *) {
//        return NSColor { $0.userInterfaceStyle == .dark ? rhs : lhs }
//    } else {
//        return lhs
//    }
//}
//class DynamicColor: NSColor {
//    let light, dark: NSColor
//
//    init (light: NSColor, dark: NSColor) {
//        self.light = light
//        self.dark = dark
//    }
//
//    required init?(coder: NSCoder) {
//        fatalError("init(coder:) has not been implemented")
//    }
//
//    required init(red: Float, green: Float, blue: Float, alpha: Float) {
//        fatalError("init(_colorLiteralRed:green:blue:alpha:) has not been implemented")
//    }
//
//    required init?(pasteboardPropertyList propertyList: Any, ofType type: NSPasteboard.PasteboardType) {
//        fatalError("init(pasteboardPropertyList:ofType:) has not been implemented")
//    }
//}
#else
import UIKit

public func /(lhs: UIColor, rhs: UIColor) -> UIColor {
    if #available(iOS 13.0, *) {
        return UIColor { $0.userInterfaceStyle == .dark ? rhs : lhs }
    } else {
        return lhs
    }
}
#endif
#endif
#endif
