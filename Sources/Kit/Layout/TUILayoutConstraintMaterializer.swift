#if ULTRA_TUI_BACKEND && (os(macOS) || os(Linux))
import Foundation
import UltraTUIRuntime

@MainActor
internal enum TUILayoutMaterializationDiagnostic: Equatable {
    case unsupportedAttribute(_LayoutAttribute)
    case unsupportedDestinationAttribute(_LayoutAttribute)
    case invalidMultiplier
    case invalidStrength
    case disposedTarget
    case incompatibleHierarchy
    case invalidSoloTarget
}

@MainActor
extension UView: _LayoutConstraintHost {
    var _layoutParentHost: (any _LayoutConstraintHost)? {
        guard let parent, !parent.isDisposed else { return nil }
        return parent
    }

    func _layoutResolveTag(_ tag: Int) -> (any _LayoutConstraintHost)? {
        var scope = parent
        while let current = scope {
            if let match = _tuiFirstTaggedView(in: current, tag: tag) { return match }
            scope = current.parent
        }
        return nil
    }

    func _layoutTryMaterialize(
        _ intent: _LayoutConstraintIntent,
        destination: (any _LayoutConstraintHost)?
    ) -> Bool {
        _layoutLastMaterializationDiagnostic = nil
        guard !isDisposed else { _layoutLastMaterializationDiagnostic = .disposedTarget; return false }
        guard intent.multiplier.isFinite else { _layoutLastMaterializationDiagnostic = .invalidMultiplier; return false }
        guard !intent.strength.rawValue.isNaN, intent.strength.rawValue > 0 else { _layoutLastMaterializationDiagnostic = .invalidStrength; return false }
        guard let command = _tuiMakeCommand(for: intent, source: self, destination: destination as? UView, ordinal: 0) else { return false }
        _layoutMaterializedCommands[intent.id] = command
        _layoutInstallStateListener(for: intent)
        retainedRuntime?.viewTreeDidChange()
        return true
    }

    func _layoutDisposeMaterialization(_ intent: _LayoutConstraintIntent) {
        _layoutStateListeners.removeValue(forKey: intent.id)?.cancel()
        _layoutMaterializedCommands.removeValue(forKey: intent.id)
        retainedRuntime?.viewTreeDidChange()
    }

    func _layoutNotifyHierarchyChanged() {
        func refreshSubtree(_ view: UView) {
            view._layoutContextDidChange()
            for child in view.children where !child.isDisposed { refreshSubtree(child) }
        }
        var root = self
        while let parent = root.parent { root = parent }
        refreshSubtree(root)
        retainedRuntime?.viewTreeDidChange()
    }

    package func _layoutReconcileDependentsBeforeRemoval() {
        var root = self
        while let parent = root.parent { root = parent }
        func visit(_ source: UView) {
            for intent in source._layoutConstraintStore.intents
            where intent.lifecycle == .materialized && intent.kind == .relative {
                guard _tuiResolvedTarget(for: intent, on: source) === self else { continue }
                source._layoutDisposeMaterialization(intent)
                intent.markPendingTarget()
            }
            for child in source.children { visit(child) }
        }
        visit(root)
        retainedRuntime?.viewTreeDidChange()
    }

    package func _layoutCommandsForRuntime() -> [TUILayoutConstraintCommand] {
        _layoutConstraintStore.intents.compactMap { intent in
            guard intent.lifecycle == .materialized else { return nil }
            return _layoutMaterializedCommands[intent.id]
        }
    }

    private func _layoutInstallStateListener(for intent: _LayoutConstraintIntent) {
        guard _layoutStateListeners[intent.id] == nil else { return }
        _layoutStateListeners[intent.id] = intent.constant.listen { [weak self, weak intent] _, _ in
            guard let self, let intent else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated { self._layoutUpdateMaterializedCommand(for: intent) }
            } else {
                Task { @MainActor [weak self, weak intent] in
                    guard let self, let intent else { return }
                    self._layoutUpdateMaterializedCommand(for: intent)
                }
            }
        }
    }

    private func _layoutUpdateMaterializedCommand(for intent: _LayoutConstraintIntent) {
        guard intent.lifecycle == .materialized,
              let old = _layoutMaterializedCommands[intent.id] else { return }
        let target = _tuiResolvedTarget(for: intent, on: self)
        if let command = _tuiMakeCommand(for: intent, source: self, destination: target, ordinal: old.ordinal) {
            _layoutMaterializedCommands[intent.id] = command
        }
        retainedRuntime?.viewTreeDidChange()
    }
}

@MainActor
private func _tuiFirstTaggedView(in root: UView, tag: Int) -> UView? {
    guard !root.isDisposed else { return nil }
    if root.tag == tag { return root }
    for child in root.children {
        if let match = _tuiFirstTaggedView(in: child, tag: tag) { return match }
    }
    return nil
}

@MainActor
private func _tuiResolvedTarget(for intent: _LayoutConstraintIntent, on source: UView) -> UView? {
    switch intent.destination {
    case .object(let identity): return identity.object as? UView
    case .tag(let tag): return source._layoutResolveTag(tag) as? UView
    case .parent: return source.parent
    case .selfTarget: return source
    case .noTarget: return nil
    }
}

@MainActor
private func _tuiRoot(of view: UView) -> UView {
    var root = view
    while let parent = root.parent { root = parent }
    return root
}

@MainActor
private func _tuiAttributeExpression(
    _ attribute: _LayoutAttribute,
    view: UView
) -> TUILayoutLinearExpression? {
    let identity = view.tuiIdentity.rawValue
    func edge(_ value: TUILayoutEdge, _ scale: Double = 1) -> TUILayoutLinearExpression {
        .variable(TUILayoutVariableKey(identity: identity, edge: value), coefficient: scale)
    }
    switch attribute {
    case .left, .leading, .leftMargin, .leadingMargin: return edge(.left)
    case .right, .trailing, .rightMargin, .trailingMargin: return edge(.right)
    case .top, .topMargin, .firstBaseline: return edge(.top)
    case .bottom, .bottomMargin, .lastBaseline: return edge(.bottom)
    case .centerX, .centerXWithinMargins:
        var result = edge(.left, 0.5); result.add(edge(.right, 0.5)); return result
    case .centerY, .centerYWithinMargins:
        var result = edge(.top, 0.5); result.add(edge(.bottom, 0.5)); return result
    case .width:
        var result = edge(.right); result.add(edge(.left), scale: -1); return result
    case .height:
        var result = edge(.bottom); result.add(edge(.top), scale: -1); return result
    case .notAnAttribute: return nil
    }
}

@MainActor
private func _tuiMakeCommand(
    for intent: _LayoutConstraintIntent,
    source: UView,
    destination: UView?,
    ordinal: Int
) -> TUILayoutConstraintCommand? {
    guard let sourceExpression = _tuiAttributeExpression(intent.sourceAttribute, view: source) else {
        source._layoutLastMaterializationDiagnostic = .unsupportedAttribute(intent.sourceAttribute)
        return nil
    }
    if intent.destinationRegion == .safeContent || intent.destinationRegion == .bounds {
        // TUI currently has zero margins/insets; provenance remains on the common intent.
    }
    var equation = sourceExpression
    if intent.destination != .noTarget {
        guard let destination, !destination.isDisposed else {
            source._layoutLastMaterializationDiagnostic = .disposedTarget
            return nil
        }
        guard _tuiRoot(of: source) === _tuiRoot(of: destination) else {
            source._layoutLastMaterializationDiagnostic = .incompatibleHierarchy
            return nil
        }
        guard let destinationExpression = _tuiAttributeExpression(intent.destinationAttribute, view: destination) else {
            source._layoutLastMaterializationDiagnostic = .unsupportedDestinationAttribute(intent.destinationAttribute)
            return nil
        }
        equation.add(destinationExpression, scale: -Double(intent.multiplier))
    } else if intent.destinationAttribute != .notAnAttribute {
        source._layoutLastMaterializationDiagnostic = .unsupportedDestinationAttribute(intent.destinationAttribute)
        return nil
    }
    equation.constant -= Double(intent.constant.wrappedValue)
    let relation: TUILayoutRelation
    switch intent.relation {
    case .equal: relation = .equal
    case .lessThanOrEqual: relation = .lessThanOrEqual
    case .greaterThanOrEqual: relation = .greaterThanOrEqual
    }
    return TUILayoutConstraintCommand(
        expression: equation,
        relation: relation,
        strength: intent.strength.rawValue,
        ordinal: ordinal,
        identifier: "user",
        metadata: TUILayoutConstraintMetadata(
            sourceAttribute: String(describing: intent.sourceAttribute),
            destinationAttribute: String(describing: intent.destinationAttribute),
            destinationRegion: String(describing: intent.destinationRegion)
        )
    )
}

#endif
