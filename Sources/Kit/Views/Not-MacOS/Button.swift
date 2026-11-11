#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if !os(macOS)
import UIKit
import UltraCore

open class UButton: UIButton, AnyDeclarativeProtocol, DeclarativeProtocolInternal {
    public var declarativeView: UButton { self }
    public lazy var properties = Properties<UButton>()
    lazy var _properties = PropertiesInternal()

    private var legacyContentInsets = UIEdgeInsets.zero
    private var legacyTitleInsets = UIEdgeInsets.zero
    private var legacyImageInsets = UIEdgeInsets.zero

    private var usesLegacyInsets: Bool {
        if #available(iOS 15.0, tvOS 15.0, *) {
            return configuration == nil
        }
        return true
    }

    @available(iOS, deprecated: 15.0)
    @available(tvOS, deprecated: 15.0)
    open override func contentRect(forBounds bounds: CGRect) -> CGRect {
        guard usesLegacyInsets else { return super.contentRect(forBounds: bounds) }
        return bounds.inset(by: legacyContentInsets)
    }

    @available(iOS, deprecated: 15.0)
    @available(tvOS, deprecated: 15.0)
    open override func titleRect(forContentRect contentRect: CGRect) -> CGRect {
        let rect = super.titleRect(forContentRect: contentRect)
        guard usesLegacyInsets else { return rect }
        return rect.offsetBy(
            dx: (legacyTitleInsets.left - legacyTitleInsets.right) / 2,
            dy: (legacyTitleInsets.top - legacyTitleInsets.bottom) / 2
        )
    }

    @available(iOS, deprecated: 15.0)
    @available(tvOS, deprecated: 15.0)
    open override func imageRect(forContentRect contentRect: CGRect) -> CGRect {
        let rect = super.imageRect(forContentRect: contentRect)
        guard usesLegacyInsets else { return rect }
        return rect.offsetBy(
            dx: (legacyImageInsets.left - legacyImageInsets.right) / 2,
            dy: (legacyImageInsets.top - legacyImageInsets.bottom) / 2
        )
    }

    open override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        guard usesLegacyInsets else { return size }
        return CGSize(
            width: size.width + legacyContentInsets.left + legacyContentInsets.right,
            height: size.height + legacyContentInsets.top + legacyContentInsets.bottom
        )
    }

    open override func sizeThatFits(_ size: CGSize) -> CGSize {
        let fittedSize = super.sizeThatFits(size)
        guard usesLegacyInsets else { return fittedSize }
        return CGSize(
            width: fittedSize.width + legacyContentInsets.left + legacyContentInsets.right,
            height: fittedSize.height + legacyContentInsets.top + legacyContentInsets.bottom
        )
    }
    
    @Ultra.State public var height: CGFloat = 0
    @Ultra.State public var width: CGFloat = 0
    @Ultra.State public var top: CGFloat = 0
    @Ultra.State public var leading: CGFloat = 0
    @Ultra.State public var left: CGFloat = 0
    @Ultra.State public var trailing: CGFloat = 0
    @Ultra.State public var right: CGFloat = 0
    @Ultra.State public var bottom: CGFloat = 0
    @Ultra.State public var centerX: CGFloat = 0
    @Ultra.State public var centerY: CGFloat = 0
    
    var __height: Ultra.State<CGFloat> { $height }
    var __width: Ultra.State<CGFloat> { $width }
    var __top: Ultra.State<CGFloat> { $top }
    var __leading: Ultra.State<CGFloat> { $leading }
    var __left: Ultra.State<CGFloat> { $left }
    var __trailing: Ultra.State<CGFloat> { $trailing }
    var __right: Ultra.State<CGFloat> { $right }
    var __bottom: Ultra.State<CGFloat> { $bottom }
    var __centerX: Ultra.State<CGFloat> { $centerX }
    var __centerY: Ultra.State<CGFloat> { $centerY }
    
    // MARK: States
    
    var titleNormal: Ultra.State<NSAttributedString>?
    var titleHighlighted: Ultra.State<NSAttributedString>?
    var titleDisabled: Ultra.State<NSAttributedString>?
    var titleSelected: Ultra.State<NSAttributedString>?
    var titleFocused: Ultra.State<NSAttributedString>?
    var titleApplication: Ultra.State<NSAttributedString>?
    var titleReserved: Ultra.State<NSAttributedString>?
    
    private var titleChangeTransition: UIView.AnimationOptions?
    
    open override func setTitle(_ title: String?, for state: UIControl.State) {
        guard let transition = titleChangeTransition else {
            super.setTitle(title, for: state)
            return
        }
        UIView.transition(with: self, duration: 0.25, options: transition, animations: {
            super.setTitle(title, for: state)
        }, completion: nil)
    }
    
    open override func setAttributedTitle(_ title: NSAttributedString?, for state: UIControl.State) {
        guard let transition = titleChangeTransition else {
            super.setAttributedTitle(title, for: state)
            return
        }
        UIView.transition(with: self, duration: 0.25, options: transition, animations: {
            super.setAttributedTitle(title, for: state)
        }, completion: nil)
    }
    
    @discardableResult
    public func titleChangeTransition(_ value: UIView.AnimationOptions) -> Self {
        titleChangeTransition = value
        return self
    }
    
    // MARK: Initialization

    private var actionHandler: (() -> Void)?
    private var actionSelfHandler: ((UButton) -> Void)?
    private var hasPrimaryActionTarget = false
    
    public convenience init (_ string: AnyString...) {
        self.init(type: .custom)
        _setup()
        title(string)
    }
    
    public convenience init (_ strings: [AnyString]) {
        self.init(type: .custom)
        _setup()
        title(strings)
    }
    
    public convenience init (_ localized: LocalizedString...) {
        self.init(type: .custom)
        _setup()
        title(localized)
    }
    
    public convenience init (_ localized: [LocalizedString]) {
        self.init(type: .custom)
        _setup()
        title(localized)
    }
    
    public convenience init<A: AnyString>(_ state: Ultra.State<A>) {
        self.init(type: .custom)
        _setup()
        title(state)
    }
    
    public convenience init (@AnyStringBuilder stateString: @escaping AnyStringBuilder.Handler) {
        self.init(type: .custom)
        _setup()
        title(stateString: stateString)
    }
    
    public override init(frame: CGRect) {
        super.init(frame: frame)
        _setup()
    }
    
    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func _setup() {
        translatesAutoresizingMaskIntoConstraints = false
        if !hasPrimaryActionTarget {
            addTarget(self, action: #selector(handlePrimaryAction), for: .primaryActionTriggered)
            hasPrimaryActionTarget = true
        }
        if #available(iOS 17.0, tvOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self?, previousTraitCollection) in
                guard let self else { return }
                self.properties.traitCollectionDidChangeHandlers.values.forEach { $0(self.traitCollection) }
            }
        }
    }

    @objc
    private func handlePrimaryAction() {
        actionHandler?()
        actionSelfHandler?(self)
    }

    /// Replaces the no-argument action callback. It runs before the self-argument callback when the native primary action is triggered.
    @discardableResult
    public func onAction(_ handler: @escaping () -> Void) -> Self {
        actionHandler = handler
        return self
    }

    /// Replaces the callback that receives this button. It runs after the no-argument callback when the native primary action is triggered.
    @discardableResult
    public func onAction(_ handler: @escaping (UButton) -> Void) -> Self {
        actionSelfHandler = handler
        return self
    }
    
    open override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if #available(iOS 13.0, *) {
            if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
                properties.traitCollectionDidChangeHandlers.values.forEach { $0(traitCollection) }
            }
        }
    }
    
    open override func layoutSubviews() {
        super.layoutSubviews()
        onLayoutSubviews()
    }
    
    open override func didMoveToSuperview() {
        super.didMoveToSuperview()
        movedToSuperview()
    }
    
    open override var isHighlighted: Bool {
        didSet {
            if originalBackground == nil {
                originalBackground = backgroundColor
            }
            if isHighlighted {
                backgroundColor = backgroundHighlighted ?? backgroundColor
            } else {
                backgroundColor = originalBackground ?? backgroundColor
            }
        }
    }
    
    // MARK: Background Highlighted
    
    var originalBackground: UIColor?
    var backgroundHighlighted: UIColor?
    
    @discardableResult
    public func backgroundHighlighted(_ color: UIColor, _ state: UIControl.State = .normal) -> Self {
        backgroundHighlighted = color
        return self
    }
    
    @discardableResult
    public func backgroundHighlighted(_ number: Int, _ state: UIControl.State = .normal) -> Self {
        backgroundHighlighted(number.color)
    }
    
    // MARK: Title
    
    @discardableResult
    public func title(_ value: LocalizedString..., for state: UIControl.State = .normal) -> Self {
        title(value, state)
    }
    
    @discardableResult
    public func title(_ value: [LocalizedString], _ state: UIControl.State = .normal) -> Self {
        setAttributedTitle(.init(string: String(value)), for: state)
        return self
    }
    
    @discardableResult
    public func title(_ value: AnyString..., for state: UIControl.State = .normal) -> Self {
        title(value, state)
    }
    
    @discardableResult
    public func title(_ value: [AnyString], _ state: UIControl.State = .normal) -> Self {
        setAttributedTitle(value.attributedString, for: state)
        return self
    }
    
    @discardableResult
    public func title<A: AnyString>(_ bind: Ultra.State<A>, _ state: UIControl.State = .normal) -> Self {
        setAttributedTitle(bind.wrappedValue.attributedString, for: state)
        let st: Ultra.State<NSAttributedString>
        switch state {
        case .application:
            st = titleApplication ?? .init(wrappedValue: bind.wrappedValue.attributedString)
        case .disabled:
            st = titleDisabled ?? .init(wrappedValue: bind.wrappedValue.attributedString)
        case .focused:
            st = titleFocused ?? .init(wrappedValue: bind.wrappedValue.attributedString)
        case .highlighted:
            st = titleHighlighted ?? .init(wrappedValue: bind.wrappedValue.attributedString)
        case .normal:
            st = titleNormal ?? .init(wrappedValue: bind.wrappedValue.attributedString)
        case .reserved:
            st = titleReserved ?? .init(wrappedValue: bind.wrappedValue.attributedString)
        case .selected:
            st = titleSelected ?? .init(wrappedValue: bind.wrappedValue.attributedString)
        default:
            st = .init(wrappedValue: bind.wrappedValue.attributedString)
        }
        bind.listen { [weak self, weak st] new in
            st?.wrappedValue = new.attributedString
            self?.setAttributedTitle(new.attributedString, for: state)
        }
        .hold(in: stateBindingHolder)

        return self
    }
    
    @discardableResult
    public func title(@AnyStringBuilder stateString: @escaping AnyStringBuilder.Handler) -> Self {
        title(stateString())
    }
    
    // MARK: Title Color
    
    @discardableResult
    public func color(_ color: UIColor, _ state: UIControl.State = .normal) -> Self {
        setTitleColor(color, for: state)
        return self
    }
    
    @discardableResult
    public func color(_ number: Int, _ state: UIControl.State = .normal) -> Self {
        color(number.color, state)
    }
    
    @discardableResult
    public func color(_ binding: Ultra.State<UIColor>, _ state: UIControl.State = .normal) -> Self {
        binding.listen { [weak self] in
            self?.color($0, state)
        }
        .hold(in: stateBindingHolder)
        return color(binding.wrappedValue, state)
    }
    
    @discardableResult
    public func color(_ binding: Ultra.State<Int>, _ state: UIControl.State = .normal) -> Self {
        binding.listen { [weak self] in
            self?.color($0, state)
        }
        .hold(in: stateBindingHolder)
        return color(binding.wrappedValue, state)
    }
    
    // MARK: Image
    
    @discardableResult
    public func image(_ image: UIImage?, _ state: UIControl.State = .normal) -> Self {
        setImage(image, for: state)
        return self
    }
    
    @discardableResult
    public func image(_ imageName: String, _ state: UIControl.State = .normal) -> Self {
        image(UIImage(named: imageName), state)
    }
    
    @discardableResult
    public func image(_ binding: Ultra.State<UIImage>, _ state: UIControl.State = .normal) -> Self {
        binding.listen { [weak self] in
            self?.image($0, state)
        }
        .hold(in: stateBindingHolder)
        return image(binding.wrappedValue, state)
    }
    
    // MARK: Background Image
    
    @discardableResult
    public func backgroundImage(_ image: UIImage?, _ state: UIControl.State = .normal) -> Self {
        setBackgroundImage(image, for: state)
        return self
    }
    
    @discardableResult
    public func backgroundImage(_ imageName: String, _ state: UIControl.State = .normal) -> Self {
        backgroundImage(UIImage(named: imageName), state)
    }
    
    @discardableResult
    public func backgroundImage(_ binding: Ultra.State<UIImage>, _ state: UIControl.State = .normal) -> Self {
        binding.listen { [weak self] in
            self?.backgroundImage($0, state)
        }
        .hold(in: stateBindingHolder)

        return backgroundImage(binding.wrappedValue, state)
    }
    
    @discardableResult
    public func lineBreakMode(_ mode: NSLineBreakMode) -> Self {
        titleLabel?.lineBreakMode = mode
        return self
    }
    
    @discardableResult
    public func alignment(_ alignment: NSTextAlignment) -> Self {
        titleLabel?.textAlignment = alignment
        return self
    }
    
    // MARK: Mode
    
    @discardableResult
    public func mode(_ mode: UIView.ContentMode) -> Self {
        contentMode = mode
        return self
    }
    
    // MARK: Scale Factor
    
    @discardableResult
    public func minimumScaleFactor(_ value: CGFloat) -> Self {
        titleLabel?.minimumScaleFactor = value
        return self
    }
    
    // MARK: Insets
    
    /// Replaces the content inset family in place and returns this button for fluent chaining. Repeated calls replace the prior value. When `UIButton.Configuration` is nil, the insets preserve legacy UIKit content geometry and invalidate layout and intrinsic size; a non-nil configuration keeps its native geometry and ignores these insets.
    @discardableResult
    public func contentInsets(_ insets: UIEdgeInsets) -> Self {
        legacyContentInsets = insets
        setNeedsLayout()
        invalidateIntrinsicContentSize()
        return self
    }
    
    /// Replaces the content inset family with the supplied top, left, right, and bottom values in place. Each parameter defaults to zero; repeated calls replace the prior family. When `UIButton.Configuration` is nil, this preserves legacy UIKit content geometry and invalidates layout and intrinsic size; a non-nil configuration keeps its native geometry and ignores these insets.
    @discardableResult
    public func contentInsets(top: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0, bottom: CGFloat = 0) -> Self {
        contentInsets(.init(top: top, left: left, bottom: bottom, right: right))
    }
    
    /// Replaces the title inset family in place and returns this button for fluent chaining. Repeated calls replace the prior value. When `UIButton.Configuration` is nil, the insets preserve legacy UIKit title geometry and invalidate layout; a non-nil configuration keeps its native geometry and ignores these insets.
    @discardableResult
    public func titleInsets(_ insets: UIEdgeInsets) -> Self {
        legacyTitleInsets = insets
        setNeedsLayout()
        return self
    }
    
    /// Replaces the title inset family with the supplied top, left, right, and bottom values in place. Each parameter defaults to zero; repeated calls replace the prior family. When `UIButton.Configuration` is nil, this preserves legacy UIKit title geometry and invalidates layout; a non-nil configuration keeps its native geometry and ignores these insets.
    @discardableResult
    public func titleInsets(top: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0, bottom: CGFloat = 0) -> Self {
        titleInsets(.init(top: top, left: left, bottom: bottom, right: right))
    }
    
    /// Replaces the image inset family in place and returns this button for fluent chaining. Repeated calls replace the prior value. When `UIButton.Configuration` is nil, the insets preserve legacy UIKit image geometry and invalidate layout; a non-nil configuration keeps its native geometry and ignores these insets.
    @discardableResult
    public func imageInsets(_ insets: UIEdgeInsets) -> Self {
        legacyImageInsets = insets
        setNeedsLayout()
        return self
    }
    
    /// Replaces the image inset family with the supplied top, left, right, and bottom values in place. Each parameter defaults to zero; repeated calls replace the prior family. When `UIButton.Configuration` is nil, this preserves legacy UIKit image geometry and invalidates layout; a non-nil configuration keeps its native geometry and ignores these insets.
    @discardableResult
    public func imageInsets(top: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0, bottom: CGFloat = 0) -> Self {
        imageInsets(.init(top: top, left: left, bottom: bottom, right: right))
    }
}

extension UButton: _Fontable {
    func _setFont(_ v: UIFont?) {
        titleLabel?.font = v
    }
}

extension UButton: _Enableable {
    func _setEnabled(_ v: Bool) {
        isEnabled = v
    }
}
#endif
#endif
#endif
