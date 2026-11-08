#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraCGTK
import UltraGTK
import UltraGTKBridge

@MainActor
internal enum _GTKLayoutMaterializationDiagnostic: Equatable {
    case specializedParent
    case nonFreeParent
    case unsupportedRegion(_LayoutRegion)
    case unsupportedAttribute(_LayoutAttribute)
    case nativeConflict(GTKConstraintConflictReason)
}

@MainActor
private final class _GTKWeakUView {
    weak var view: UView?

    init(_ view: UView) {
        self.view = view
    }
}

@MainActor
internal final class _GTKLayoutHostRegistry {
    static let shared = _GTKLayoutHostRegistry()

    private var entries: [UInt: _GTKWeakUView] = [:]

    func register(_ host: UView) {
        entries[_nativeKey(host)] = _GTKWeakUView(host)
    }

    func unregister(_ host: UView) {
        entries.removeValue(forKey: _nativeKey(host))
    }

    func host(for pointer: UnsafeMutablePointer<GtkWidget>) -> UView? {
        let key = UInt(bitPattern: pointer)
        guard let entry = entries[key] else {
            return nil
        }
        guard let host = entry.view else {
            entries.removeValue(forKey: key)
            return nil
        }
        return host
    }

    private func _nativeKey(_ view: GTKView) -> UInt {
        view.withNativeWidget { UInt(bitPattern: $0) }
    }
}

@MainActor
private func _gtkNativeParent(of view: GTKView) -> UnsafeMutablePointer<GtkWidget>? {
    view.withNativeWidget { pointer in
        gtk_widget_get_parent(UnsafeMutablePointer<GtkWidget>(pointer))
    }
}

@MainActor
private func _gtkAttribute(
    _ attribute: _LayoutAttribute
) -> GTKConstraintAttribute? {
    switch attribute {
    case .top: return .top
    case .topMargin: return .topMargin
    case .bottom: return .bottom
    case .bottomMargin: return .bottomMargin
    case .leading: return .leading
    case .leadingMargin: return .leadingMargin
    case .left: return .left
    case .leftMargin: return .leftMargin
    case .trailing: return .trailing
    case .trailingMargin: return .trailingMargin
    case .right: return .right
    case .rightMargin: return .rightMargin
    case .centerX: return .centerX
    case .centerXWithinMargins: return .centerXWithinMargins
    case .centerY: return .centerY
    case .centerYWithinMargins: return .centerYWithinMargins
    case .firstBaseline, .lastBaseline: return nil
    case .width: return .width
    case .height: return .height
    case .notAnAttribute: return nil
    }
}

@MainActor
private func _gtkRelation(
    _ relation: _LayoutRelation
) -> GTKConstraintRelation {
    switch relation {
    case .equal: return .equal
    case .lessThanOrEqual: return .lessThanOrEqual
    case .greaterThanOrEqual: return .greaterThanOrEqual
    }
}

@MainActor
private func _gtkTaggedHost(
    in view: GTKView,
    tag: Int
) -> UView? {
    if let host = view as? UView {
        if host.tag == tag {
            return host
        }
        for child in host.children {
            if let result = _gtkTaggedHost(in: child, tag: tag) {
                return result
            }
        }
        return nil
    }

    if let stack = view as? UStackView {
        for child in stack.children {
            if let result = _gtkTaggedHost(in: child, tag: tag) {
                return result
            }
        }
        return nil
    }

    if let freeView = view as? GTKFreeView {
        for child in freeView.children {
            if let result = _gtkTaggedHost(in: child, tag: tag) {
                return result
            }
        }
    }

    return nil
}

@MainActor
extension UView: _LayoutConstraintHost {
    private func _gtkSoloNativeOwner() -> UView {
        guard _gtkNativeParent(of: self) != nil else { return self }
        return (_layoutParentHost as? UView) ?? self
    }

    var _layoutParentHost: (any _LayoutConstraintHost)? {
        guard let nativeParent = _gtkNativeParent(of: self) else {
            return nil
        }

        guard let parent = _GTKLayoutHostRegistry.shared.host(for: nativeParent) else {
            if ultra_gtk_is_box(UnsafeMutableRawPointer(nativeParent)) != 0 {
                _layoutLastMaterializationDiagnostic = .specializedParent
            } else {
                _layoutLastMaterializationDiagnostic = .nonFreeParent
            }
            return nil
        }

        return parent
    }

    func _layoutResolveTag(_ tag: Int) -> (any _LayoutConstraintHost)? {
        var scope = _layoutParentHost as? UView
        while let current = scope {
            if let tagged = _gtkTaggedHost(in: current, tag: tag) {
                return tagged
            }
            scope = current._layoutParentHost as? UView
        }
        return nil
    }

    func _layoutTryMaterialize(
        _ intent: _LayoutConstraintIntent,
        destination: (any _LayoutConstraintHost)?
    ) -> Bool {
        guard intent.destinationRegion == .bounds else {
            _layoutLastMaterializationDiagnostic = .unsupportedRegion(
                intent.destinationRegion
            )
            return false
        }

        guard let targetAttribute = _gtkAttribute(intent.sourceAttribute) else {
            _layoutLastMaterializationDiagnostic = .unsupportedAttribute(
                intent.sourceAttribute
            )
            return false
        }

        let parent: UView
        let source: UView?
        let sourceAttribute: GTKConstraintAttribute

        switch intent.kind {
        case .solo:
            parent = _gtkSoloNativeOwner()
            switch intent.destination {
            case .noTarget:
                source = nil
                sourceAttribute = .none
            case .selfTarget:
                guard intent.destinationAttribute != .notAnAttribute else {
                    _layoutLastMaterializationDiagnostic = .unsupportedAttribute(
                        intent.destinationAttribute
                    )
                    return false
                }
                source = self
                guard let mapped = _gtkAttribute(intent.destinationAttribute) else {
                    _layoutLastMaterializationDiagnostic = .unsupportedAttribute(
                        intent.destinationAttribute
                    )
                    return false
                }
                sourceAttribute = mapped
            default:
                guard let destination = destination as? UView else {
                    _layoutLastMaterializationDiagnostic = .nativeConflict(
                        .sourceIsNotOwnedByParent
                    )
                    return false
                }
                source = destination
                guard let mapped = _gtkAttribute(intent.destinationAttribute) else {
                    _layoutLastMaterializationDiagnostic = .unsupportedAttribute(
                        intent.destinationAttribute
                    )
                    return false
                }
                sourceAttribute = mapped
            }

        case .super, .relative:
            guard let currentParent = _layoutParentHost as? UView else {
                return false
            }
            guard let destination = destination as? UView else {
                _layoutLastMaterializationDiagnostic = .nativeConflict(
                    .sourceIsNotOwnedByParent
                )
                return false
            }
            guard let mapped = _gtkAttribute(intent.destinationAttribute) else {
                _layoutLastMaterializationDiagnostic = .unsupportedAttribute(
                    intent.destinationAttribute
                )
                return false
            }
            parent = currentParent
            source = destination
            sourceAttribute = mapped
        }

        _layoutNativeHandles[intent.replacementKey]?.remove()
        _layoutNativeHandles.removeValue(forKey: intent.replacementKey)
        _layoutNativeOwnerTokens.removeValue(forKey: intent.replacementKey)

        do {
            let handle = try GTKConstraint.install(
                in: parent,
                target: self,
                targetAttribute: targetAttribute,
                relation: _gtkRelation(intent.relation),
                source: source,
                sourceAttribute: sourceAttribute,
                multiplier: Double(intent.multiplier),
                constant: Double(intent.constant.wrappedValue),
                strength: intent.strength.rawValue
            )
            _layoutNativeHandles[intent.replacementKey] = handle
            _layoutNativeOwnerTokens[intent.replacementKey] = parent._layoutIdentityToken
            _layoutInstallStateListener(for: intent)
            _layoutLastMaterializationDiagnostic = nil
            return true
        } catch let error as GTKConstraintError {
            if case .structuralConflict(let reason) = error {
                _layoutLastMaterializationDiagnostic = .nativeConflict(reason)
            }
            return false
        } catch {
            _layoutLastMaterializationDiagnostic = .nativeConflict(
                .nativeOperationFailed
            )
            return false
        }
    }

    func _layoutDisposeMaterialization(_ intent: _LayoutConstraintIntent) {
        _layoutStateListeners.removeValue(forKey: intent.id)?.cancel()
        _layoutNativeHandles.removeValue(forKey: intent.replacementKey)?.remove()
        _layoutNativeOwnerTokens.removeValue(forKey: intent.replacementKey)
    }

    func _layoutNotifyHierarchyChanged() {
        var current: UView? = self
        while let host = current {
            host._layoutRefreshSubtree()
            current = host._layoutParentHost as? UView
        }
    }

    func _layoutReconcileDependents(beforeRemoving target: UView) {
        func visit(_ view: UView) {
            for intent in view._layoutConstraintStore.intents
            where intent.lifecycle == .materialized && intent.kind == .relative {
                guard let resolved = view._layoutResolveDestination(for: intent),
                      resolved._layoutIdentityToken === target._layoutIdentityToken
                else {
                    continue
                }

                view._layoutDisposeMaterialization(intent)
                intent.markPendingTarget()
            }

            for child in view.children {
                guard let child = child as? UView,
                      child !== target
                else {
                    continue
                }
                visit(child)
            }
        }

        visit(self)
    }

    private func _layoutResolveDestination(
        for intent: _LayoutConstraintIntent
    ) -> UView? {
        switch intent.destination {
        case .object(let identity):
            return identity.object as? UView
        case .tag(let tag):
            return _layoutResolveTag(tag) as? UView
        case .parent:
            return _layoutParentHost as? UView
        case .selfTarget:
            return self
        case .noTarget:
            return nil
        }
    }

    private func _layoutRefreshSubtree() {
        _layoutContextDidChange()
        _layoutRetryConstraints()
        _layoutReconcileSoloNativeOwnership()
        for child in children {
            (child as? UView)?._layoutRefreshSubtree()
        }
    }

    private func _layoutReconcileSoloNativeOwnership() {
        let expectedOwner = _gtkSoloNativeOwner()
        for intent in _layoutConstraintStore.intents
        where intent.lifecycle == .materialized && intent.kind == .solo {
            let key = intent.replacementKey
            let handleActive = _layoutNativeHandles[key]?.isActive ?? false
            if handleActive,
               _layoutNativeOwnerTokens[key] === expectedOwner._layoutIdentityToken {
                continue
            }
            _layoutDisposeMaterialization(intent)
            _ = _layoutTryMaterialize(intent, destination: _layoutResolveDestination(for: intent))
        }
    }

    private func _layoutInstallStateListener(for intent: _LayoutConstraintIntent) {
        guard _layoutStateListeners[intent.id] == nil else {
            return
        }

        _layoutStateListeners[intent.id] = intent.constant.listen { [weak self, weak intent] _, _ in
            guard let self, let intent else {
                return
            }

            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self._layoutUpdateNativeMaterialization(for: intent)
                }
            } else {
                Task { @MainActor [weak self, weak intent] in
                    guard let self, let intent else {
                        return
                    }
                    self._layoutUpdateNativeMaterialization(for: intent)
                }
            }
        }
    }

    private func _layoutUpdateNativeMaterialization(
        for intent: _LayoutConstraintIntent
    ) {
        guard let handle = _layoutNativeHandles[intent.replacementKey],
              handle.isActive
        else {
            return
        }

        do {
            try handle.update(constant: Double(intent.constant.wrappedValue))
            _layoutLastMaterializationDiagnostic = nil
        } catch let error as GTKConstraintError {
            if case .structuralConflict(let reason) = error {
                _layoutLastMaterializationDiagnostic = .nativeConflict(reason)
            }
        } catch {
            _layoutLastMaterializationDiagnostic = .nativeConflict(
                .nativeOperationFailed
            )
        }
    }
}

#endif
