#if (!os(macOS) && !os(iOS) && !os(tvOS)) || ULTRA_TUI_BACKEND
import Foundation

@MainActor
private extension DeclarativeProtocol {
    var _portableLayoutHost: any _LayoutConstraintHost {
        if let host = declarativeView as? any _LayoutConstraintHost {
            return host
        }

        if let host = self as? any _LayoutConstraintHost {
            return host
        }

        preconditionFailure(
            "Portable constraint APIs require an Ultra internal layout host."
        )
    }

    @discardableResult
    func _emitPortableConstraint(
        kind: _LayoutConstraintKind,
        sourceAttribute: _LayoutAttribute,
        relation: _LayoutRelation,
        destination: _LayoutTargetIdentity = .noTarget,
        destinationAttribute: _LayoutAttribute = .notAnAttribute,
        region: _LayoutRegion = .bounds,
        multiplier: CGFloat = 1,
        state: State<CGFloat>,
        strength: Float
    ) -> Self {
        let host = _portableLayoutHost
        let intent = _LayoutConstraintIntent(
            kind: kind,
            source: host._layoutTargetIdentity,
            sourceAttribute: sourceAttribute,
            relation: relation,
            destination: destination,
            destinationAttribute: destinationAttribute,
            destinationRegion: region,
            multiplier: multiplier,
            constant: state,
            strength: _LayoutStrength(strength)
        )

        host._layoutConstraintStore.emit(intent)
        return self
    }

    @discardableResult
    func _emitPortableConstraint(
        kind: _LayoutConstraintKind,
        sourceAttribute: _LayoutAttribute,
        destination: _LayoutTargetIdentity = .noTarget,
        destinationAttribute: _LayoutAttribute = .notAnAttribute,
        region: _LayoutRegion = .bounds,
        value: ConstraintValue
    ) -> Self {
        let semantic = value.constraintValue
        return _emitPortableConstraint(
            kind: kind,
            sourceAttribute: sourceAttribute,
            relation: semantic.semanticRelation,
            destination: destination,
            destinationAttribute: destinationAttribute,
            region: region,
            multiplier: semantic.multiplier,
            state: State<CGFloat>(wrappedValue: semantic.value),
            strength: semantic.strength.rawValue
        )
    }

    @discardableResult
    func _emitPortableStateConstraint(
        kind: _LayoutConstraintKind,
        sourceAttribute: _LayoutAttribute,
        destination: _LayoutTargetIdentity = .noTarget,
        destinationAttribute: _LayoutAttribute = .notAnAttribute,
        region: _LayoutRegion = .bounds,
        multiplier: CGFloat = 1,
        state: State<CGFloat>,
        strength: Float = 750
    ) -> Self {
        _emitPortableConstraint(
            kind: kind,
            sourceAttribute: sourceAttribute,
            relation: .equal,
            destination: destination,
            destinationAttribute: destinationAttribute,
            region: region,
            multiplier: multiplier,
            state: state,
            strength: strength
        )
    }

    var _portableParentIdentity: _LayoutTargetIdentity {
        .parent
    }

    func _portableTargetIdentity(
        _ target: PreConstraintViewable
    ) -> _LayoutTargetIdentity {
        _layoutTargetIdentity(for: target)
    }

    func _portableRegion(safeArea: Bool) -> _LayoutRegion {
        safeArea ? .safeContent : .bounds
    }
}

@MainActor
public extension DeclarativeProtocol {
    // MARK: - Lifecycle

    @discardableResult
    func removeAllConstraints() -> Self {
        _portableLayoutHost._layoutConstraintStore.removeAll()
        return self
    }

    @discardableResult
    func deapplyAllConstraints() -> Self {
        _portableLayoutHost._layoutConstraintStore.deapplyAll()
        return self
    }

    // MARK: - Solo

    @discardableResult
    func aspectRatio(_ multiplier: CGFloat = 1) -> Self {
        _emitPortableStateConstraint(
            kind: .solo,
            sourceAttribute: .width,
            destination: .selfTarget,
            destinationAttribute: .height,
            multiplier: multiplier,
            state: State<CGFloat>(wrappedValue: 0),
            strength: 750
        )
    }

    @discardableResult
    func width(
        _ value: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .solo,
            sourceAttribute: .width,
            multiplier: multiplier,
            state: value
        )
    }

    @discardableResult
    func width(_ value: ConstraintValue) -> Self {
        _emitPortableConstraint(
            kind: .solo,
            sourceAttribute: .width,
            value: value
        )
    }

    @discardableResult
    func height(
        _ value: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .solo,
            sourceAttribute: .height,
            multiplier: multiplier,
            state: value
        )
    }

    @discardableResult
    func height(_ value: ConstraintValue) -> Self {
        _emitPortableConstraint(
            kind: .solo,
            sourceAttribute: .height,
            value: value
        )
    }

    @discardableResult
    func size(
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        width(state, multiplier: multiplier)
            .height(state, multiplier: multiplier)
    }

    @discardableResult
    func size(_ value: ConstraintValue) -> Self {
        width(value).height(value)
    }

    @discardableResult
    func size(
        _ w: State<CGFloat>,
        _ h: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        width(w, multiplier: multiplier)
            .height(h, multiplier: multiplier)
    }

    @discardableResult
    func size(_ w: ConstraintValue, _ h: ConstraintValue) -> Self {
        width(w).height(h)
    }

    // MARK: - Super edges

    @discardableResult
    func edgesToSuperview(_ value: CGFloat = 0) -> Self {
        topToSuperview(value)
        leadingToSuperview(value)
        trailingToSuperview(value * -1)
        bottomToSuperview(value * -1)
        return self
    }

    @discardableResult
    func edgesToSuperview(h: CGFloat) -> Self {
        leadingToSuperview(h)
        trailingToSuperview(h * -1)
        return self
    }

    @discardableResult
    func edgesToSuperview(v: CGFloat) -> Self {
        topToSuperview(v)
        bottomToSuperview(v * -1)
        return self
    }

    @discardableResult
    func edgesToSuperview(h: CGFloat, v: CGFloat) -> Self {
        topToSuperview(v)
        leadingToSuperview(h)
        trailingToSuperview(h * -1)
        bottomToSuperview(v * -1)
        return self
    }

    @discardableResult
    func edgesToSuperview(_ value: State<CGFloat>) -> Self {
        topToSuperview(value)
        leadingToSuperview(value)
        trailingToSuperview(value.map { -1 * $0 })
        bottomToSuperview(value.map { -1 * $0 })
        return self
    }

    @discardableResult
    func edgesToSuperview(h: State<CGFloat>) -> Self {
        leadingToSuperview(h)
        trailingToSuperview(h.map { -1 * $0 })
        return self
    }

    @discardableResult
    func edgesToSuperview(v: State<CGFloat>) -> Self {
        topToSuperview(v)
        bottomToSuperview(v.map { -1 * $0 })
        return self
    }

    @discardableResult
    func edgesToSuperview(
        h: State<CGFloat>,
        v: State<CGFloat>
    ) -> Self {
        topToSuperview(v)
        leadingToSuperview(h)
        trailingToSuperview(h.map { -1 * $0 })
        bottomToSuperview(v.map { -1 * $0 })
        return self
    }

    @discardableResult
    func edgesToSuperview(
        top: CGFloat? = nil,
        leading: CGFloat? = nil,
        trailing: CGFloat? = nil,
        bottom: CGFloat? = nil
    ) -> Self {
        if let top {
            topToSuperview(top)
        }
        if let leading {
            leadingToSuperview(leading)
        }
        if let trailing {
            trailingToSuperview(trailing)
        }
        if let bottom {
            bottomToSuperview(bottom)
        }
        return self
    }

    @discardableResult
    func edgesToSuperview(
        top: State<CGFloat>? = nil,
        leading: State<CGFloat>? = nil,
        trailing: State<CGFloat>? = nil,
        bottom: State<CGFloat>? = nil,
        safeArea: Bool = false
    ) -> Self {
        if let top {
            topToSuperview(top, safeArea: safeArea)
        }
        if let leading {
            leadingToSuperview(leading, safeArea: safeArea)
        }
        if let trailing {
            trailingToSuperview(trailing, safeArea: safeArea)
        }
        if let bottom {
            bottomToSuperview(bottom, safeArea: safeArea)
        }
        return self
    }

    @discardableResult
    func topToSuperview(
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .super,
            sourceAttribute: .top,
            destination: _portableParentIdentity,
            destinationAttribute: .top,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func topToSuperview(
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .super,
            sourceAttribute: .top,
            destination: _portableParentIdentity,
            destinationAttribute: .top,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func leadingToSuperview(
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .super,
            sourceAttribute: .leading,
            destination: _portableParentIdentity,
            destinationAttribute: .leading,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func leadingToSuperview(
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .super,
            sourceAttribute: .leading,
            destination: _portableParentIdentity,
            destinationAttribute: .leading,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func trailingToSuperview(
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .super,
            sourceAttribute: .trailing,
            destination: _portableParentIdentity,
            destinationAttribute: .trailing,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func trailingToSuperview(
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .super,
            sourceAttribute: .trailing,
            destination: _portableParentIdentity,
            destinationAttribute: .trailing,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func bottomToSuperview(
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .super,
            sourceAttribute: .bottom,
            destination: _portableParentIdentity,
            destinationAttribute: .bottom,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func bottomToSuperview(
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .super,
            sourceAttribute: .bottom,
            destination: _portableParentIdentity,
            destinationAttribute: .bottom,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func centerXInSuperview(
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .super,
            sourceAttribute: .centerX,
            destination: _portableParentIdentity,
            destinationAttribute: .centerX,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func centerXInSuperview(
        _ value: ConstraintValue = CGFloat(0),
        side: DeclarativeConstraintXSide = .centerX,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .super,
            sourceAttribute: .centerX,
            destination: _portableParentIdentity,
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func centerYInSuperview(
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .super,
            sourceAttribute: .centerY,
            destination: _portableParentIdentity,
            destinationAttribute: .centerY,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func centerYInSuperview(
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .super,
            sourceAttribute: .centerY,
            destination: _portableParentIdentity,
            destinationAttribute: .centerY,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func centerInSuperview(
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        centerXInSuperview(
            state,
            multiplier: multiplier,
            safeArea: safeArea
        )
        .centerYInSuperview(
            state,
            multiplier: multiplier,
            safeArea: safeArea
        )
    }

    @discardableResult
    func centerInSuperview(
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        centerXInSuperview(value).centerYInSuperview(value)
    }

    @discardableResult
    func centerInSuperview(
        x: ConstraintValue,
        y: ConstraintValue
    ) -> Self {
        centerXInSuperview(x).centerYInSuperview(y)
    }

    @discardableResult
    func centerInSuperview(
        x: State<CGFloat>,
        y: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        centerXInSuperview(
            x,
            multiplier: multiplier,
            safeArea: safeArea
        )
        .centerYInSuperview(
            y,
            multiplier: multiplier,
            safeArea: safeArea
        )
    }

    @discardableResult
    func widthToSuperview(
        multipliedBy: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .super,
            sourceAttribute: .width,
            destination: _portableParentIdentity,
            destinationAttribute: .width,
            multiplier: multipliedBy,
            state: State<CGFloat>(wrappedValue: 0),
            strength: 1000
        )
    }

    @discardableResult
    func heightToSuperview(
        multipliedBy: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .super,
            sourceAttribute: .height,
            destination: _portableParentIdentity,
            destinationAttribute: .height,
            multiplier: multipliedBy,
            state: State<CGFloat>(wrappedValue: 0),
            strength: 1000
        )
    }

    // MARK: - Relative baselines

    @discardableResult
    func firstBaseline(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .firstBaseline,
            destination: _portableTargetIdentity(view),
            destinationAttribute: .firstBaseline,
            region: .bounds,
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func firstBaseline(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .firstBaseline,
            destination: _portableTargetIdentity(view),
            destinationAttribute: .firstBaseline,
            region: .bounds,
            value: value
        )
    }

    @discardableResult
    func lastBaseline(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .lastBaseline,
            destination: _portableTargetIdentity(view),
            destinationAttribute: .lastBaseline,
            region: .bounds,
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func lastBaseline(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .lastBaseline,
            destination: _portableTargetIdentity(view),
            destinationAttribute: .lastBaseline,
            region: .bounds,
            value: value
        )
    }

    // MARK: - Relative vertical edges

    @discardableResult
    func top(
        to side: DeclarativeConstraintYSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .top,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func top(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        top(
            to: .bottom,
            of: view,
            state,
            multiplier: multiplier,
            safeArea: safeArea
        )
    }

    @discardableResult
    func top(
        to side: DeclarativeConstraintYSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .top,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func top(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        top(
            to: .bottom,
            of: view,
            value,
            safeArea: safeArea
        )
    }

    @discardableResult
    func leading(
        to side: DeclarativeConstraintXSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .leading,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func leading(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        leading(
            to: .trailing,
            of: view,
            state,
            multiplier: multiplier,
            safeArea: safeArea
        )
    }

    @discardableResult
    func leading(
        to side: DeclarativeConstraintXSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .leading,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func leading(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        leading(
            to: .trailing,
            of: view,
            value,
            safeArea: safeArea
        )
    }

    @discardableResult
    func left(
        to side: DeclarativeConstraintXSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .left,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func left(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        left(
            to: .right,
            of: view,
            state,
            multiplier: multiplier,
            safeArea: safeArea
        )
    }

    @discardableResult
    func left(
        to side: DeclarativeConstraintXSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .left,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func left(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        left(
            to: .right,
            of: view,
            value,
            safeArea: safeArea
        )
    }

    @discardableResult
    func trailing(
        to side: DeclarativeConstraintXSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .trailing,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func trailing(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        trailing(
            to: .leading,
            of: view,
            state,
            multiplier: multiplier,
            safeArea: safeArea
        )
    }

    @discardableResult
    func trailing(
        to side: DeclarativeConstraintXSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .trailing,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func trailing(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        trailing(
            to: .leading,
            of: view,
            value,
            safeArea: safeArea
        )
    }

    @discardableResult
    func right(
        to side: DeclarativeConstraintXSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .right,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func right(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        right(
            to: .left,
            of: view,
            state,
            multiplier: multiplier,
            safeArea: safeArea
        )
    }

    @discardableResult
    func right(
        to side: DeclarativeConstraintXSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .right,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func right(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        right(
            to: .left,
            of: view,
            value,
            safeArea: safeArea
        )
    }

    @discardableResult
    func bottom(
        to side: DeclarativeConstraintYSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .bottom,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func bottom(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1,
        safeArea: Bool = false
    ) -> Self {
        bottom(
            to: .top,
            of: view,
            state,
            multiplier: multiplier,
            safeArea: safeArea
        )
    }

    @discardableResult
    func bottom(
        to side: DeclarativeConstraintYSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .bottom,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            region: _portableRegion(safeArea: safeArea),
            value: value
        )
    }

    @discardableResult
    func bottom(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0),
        safeArea: Bool = false
    ) -> Self {
        bottom(
            to: .top,
            of: view,
            value,
            safeArea: safeArea
        )
    }

    // MARK: - Relative centers

    @discardableResult
    func centerX(
        to side: DeclarativeConstraintCXSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .centerX,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func centerX(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        centerX(
            to: .x,
            of: view,
            state,
            multiplier: multiplier
        )
    }

    @discardableResult
    func centerX(
        to side: DeclarativeConstraintCXSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .centerX,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            value: value
        )
    }

    @discardableResult
    func centerX(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        centerX(to: .x, of: view, value)
    }

    @discardableResult
    func centerY(
        to side: DeclarativeConstraintCYSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .centerY,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func centerY(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        centerY(
            to: .y,
            of: view,
            state,
            multiplier: multiplier
        )
    }

    @discardableResult
    func centerY(
        to side: DeclarativeConstraintCYSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .centerY,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            value: value
        )
    }

    @discardableResult
    func centerY(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        centerY(to: .y, of: view, value)
    }

    @discardableResult
    func center(
        to view: PreConstraintViewable,
        _ value: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        centerX(to: view, value, multiplier: multiplier)
            .centerY(to: view, value, multiplier: multiplier)
    }

    @discardableResult
    func center(
        to view: PreConstraintViewable,
        _ value: ConstraintValue
    ) -> Self {
        centerX(to: view, value).centerY(to: view, value)
    }

    @discardableResult
    func center(
        to view: PreConstraintViewable,
        x: State<CGFloat>,
        y: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        centerX(to: view, x, multiplier: multiplier)
            .centerY(to: view, y, multiplier: multiplier)
    }

    @discardableResult
    func center(
        to view: PreConstraintViewable,
        x: State<CGFloat>,
        y: ConstraintValue,
        multiplier: CGFloat = 1
    ) -> Self {
        centerX(to: view, x, multiplier: multiplier)
            .centerY(to: view, y)
    }

    @discardableResult
    func center(
        to view: PreConstraintViewable,
        x: ConstraintValue,
        y: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        centerX(to: view, x)
            .centerY(to: view, y, multiplier: multiplier)
    }

    @discardableResult
    func center(
        to view: PreConstraintViewable,
        x: ConstraintValue = CGFloat(0),
        y: ConstraintValue = CGFloat(0)
    ) -> Self {
        centerX(to: view, x).centerY(to: view, y)
    }

    // MARK: - Relative dimensions

    @discardableResult
    func width(
        to side: DeclarativeConstraintDSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .width,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func width(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        width(
            to: .width,
            of: view,
            state,
            multiplier: multiplier
        )
    }

    @discardableResult
    func width(
        to side: DeclarativeConstraintDSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .width,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            value: value
        )
    }

    @discardableResult
    func width(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        width(to: .width, of: view, value)
    }

    @discardableResult
    func height(
        to side: DeclarativeConstraintDSide,
        of view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        _emitPortableStateConstraint(
            kind: .relative,
            sourceAttribute: .height,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            multiplier: multiplier,
            state: state
        )
    }

    @discardableResult
    func height(
        to view: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        height(
            to: .height,
            of: view,
            state,
            multiplier: multiplier
        )
    }

    @discardableResult
    func height(
        to side: DeclarativeConstraintDSide,
        of view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        _emitPortableConstraint(
            kind: .relative,
            sourceAttribute: .height,
            destination: _portableTargetIdentity(view),
            destinationAttribute: side.layoutAttribute,
            value: value
        )
    }

    @discardableResult
    func height(
        to view: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        height(to: .height, of: view, value)
    }

    @discardableResult
    func equalSize(
        to: PreConstraintViewable,
        _ value: ConstraintValue = CGFloat(0)
    ) -> Self {
        width(to: to, value).height(to: to, value)
    }

    @discardableResult
    func equalSize(
        to: PreConstraintViewable,
        _ state: State<CGFloat>,
        multiplier: CGFloat = 1
    ) -> Self {
        width(to: to, state, multiplier: multiplier)
            .height(to: to, state, multiplier: multiplier)
    }
}
#endif
