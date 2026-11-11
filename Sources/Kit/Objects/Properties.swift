#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public class Properties<V> {
    #if os(macOS)
    @MainActor
    init() {
        _tint = State(wrappedValue: .clear)
        _background = State(wrappedValue: .clear)
        _borderColor = State(wrappedValue: .clear)
        _shadowColor = State(wrappedValue: .clear)
        _color = State(wrappedValue: .clear)
        _textColor = State(wrappedValue: .clear)
    }
    #endif
    var tag: Int = -1
    
    @State var alpha: CGFloat = 1
    var alphaState: State<CGFloat> { _alpha }
    
    @State var opacity: Float = 1
    var opacityState: State<Float> { _opacity }
    
    @State var hidden: Bool = false
    var hiddenState: State<Bool> { _hidden }
    
    @State var userInteraction: Bool = false
    var userInteractionState: State<Bool> { _userInteraction }
    
    #if os(macOS)
    @State var tint: UColor
    #else
    @State var tint: UColor = .clear
    #endif
    var tintState: State<UColor> { _tint }
    
    #if os(macOS)
    @State var background: UColor
    #else
    @State var background: UColor = .clear
    #endif
    var backgroundState: State<UColor> { _background }
    
    #if os(macOS)
    @State var borderColor: UColor
    #else
    @State var borderColor: UColor = .clear
    #endif
    var borderColorState: State<UColor> { _borderColor }
    
    #if os(macOS)
    @State var shadowColor: UColor
    #else
    @State var shadowColor: UColor = .clear
    #endif
    var shadowColorState: State<UColor> { _shadowColor }
    
    #if os(macOS)
    @State var color: UColor
    #else
    @State var color: UColor = .clear
    #endif
    var colorState: State<UColor> { _color }
    
    #if os(macOS)
    @State var textColor: UColor
    #else
    @State var textColor: UColor = .clear
    #endif
    var textColorState: State<UColor> { _textColor }
    
    #if !os(macOS)
    enum TraitCollectionHandlerType {
        case borderColor, shadowColor
    }
    var traitCollectionDidChangeHandlers: [TraitCollectionHandlerType: (UITraitCollection) -> Void] = [:]
    #endif
    
    var hovered: Bool = false
    #if os(macOS)
    var isFlipped: Bool = false
    #endif
    
    public typealias FormatCharactersClosure = @MainActor (_ textField: V, _ range: NSRange, _ replacement: String) -> Void
    public typealias ChangeCharactersClosure = @MainActor (_ textField: V, _ range: NSRange, _ replacement: String) -> Bool
    public typealias EmptyBoolClosure = @MainActor () -> Bool
    public typealias BoolClosure = @MainActor (V) -> Bool
    public typealias EmptyVoidClosure = @MainActor () -> Void
    public typealias VoidClosure = @MainActor (V) -> Void
    
    var _shouldBeginEditing: BoolClosure = { _ in return true }
    var _didBeginEditing: [VoidClosure] = []
    var _shouldEndEditing: BoolClosure = { _ in return true }
    var _didEndEditing: [VoidClosure] = []
    var _shouldFormatCharacters: FormatCharactersClosure?
    var _shouldChangeCharacters: ChangeCharactersClosure?
    var _shouldClear: BoolClosure = { _ in return true }
    var _shouldReturnVoid: () -> Void = {}
    var _shouldReturn: BoolClosure = { _ in return true }
    var _editingDidBegin: [VoidClosure] = []
    var _editingChanged: [VoidClosure] = []
    var _editingDidEnd: [VoidClosure] = []
    #if os(macOS)
    var _textFieldAction: [VoidClosure] = []
    var _textFieldEmptyAction: [EmptyVoidClosure] = []
    #endif
}
#endif
#endif
