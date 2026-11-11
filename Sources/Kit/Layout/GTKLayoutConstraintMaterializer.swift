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
internal protocol _GTKLayoutConstraintHost: _LayoutConstraintHost {
    var _gtkLayoutView: GTKView { get }
    var _layoutTag: Int { get }
    var _layoutNativeHandles: [
        _LayoutConstraintReplacementKey: GTKConstraintHandle
    ] { get set }
    var _layoutNativeOwnerTokens: [
        _LayoutConstraintReplacementKey: _LayoutObjectIdentityToken
    ] { get set }
    var _layoutStateListeners: [UUID: StateListener] { get set }
    var _layoutLastMaterializationDiagnostic: _GTKLayoutMaterializationDiagnostic? { get set }
}

@MainActor
private final class _GTKWeakLayoutHost {
    weak var host: (any _GTKLayoutConstraintHost)?

    init(_ host: any _GTKLayoutConstraintHost) {
        self.host = host
    }
}

@MainActor
internal final class _GTKLayoutHostRegistry {
    static let shared = _GTKLayoutHostRegistry()

    private var entries: [UInt: _GTKWeakLayoutHost] = [:]

    func register(_ host: any _GTKLayoutConstraintHost) {
        entries[_nativeKey(host._gtkLayoutView)] = _GTKWeakLayoutHost(host)
    }

    func unregister(_ host: any _GTKLayoutConstraintHost) {
        let key = _nativeKey(host._gtkLayoutView)
        guard let registered = entries[key]?.host,
              registered._layoutIdentityToken === host._layoutIdentityToken else {
            return
        }
        entries.removeValue(forKey: key)
    }

    func host(for pointer: UnsafeMutablePointer<GtkWidget>) -> (any _GTKLayoutConstraintHost)? {
        let key = UInt(bitPattern: pointer)
        guard let entry = entries[key] else {
            return nil
        }
        guard let host = entry.host else {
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
private func _gtkLayoutChildren(of view: GTKView) -> [GTKView] {
    if let freeView = view as? GTKFreeView {
        return freeView.children
    }
    if let stack = view as? UStackView {
        return stack.children
    }
    return []
}

@MainActor
private func _gtkTaggedHost(
    in view: GTKView,
    tag: Int
) -> (any _GTKLayoutConstraintHost)? {
    if let host = view as? any _GTKLayoutConstraintHost,
       host._layoutTag == tag {
        return host
    }

    for child in _gtkLayoutChildren(of: view) {
        if let result = _gtkTaggedHost(in: child, tag: tag) {
            return result
        }
    }

    return nil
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

private enum _GTKPortableConstraintStrength {
    case normalized(Float)
    case required
}

private func _gtkPortableConstraintStrength(
    _ strength: Float
) -> _GTKPortableConstraintStrength? {
    guard !strength.isNaN, strength > 0 else {
        return nil
    }
    return strength < 1000 ? .normalized(strength) : .required
}

@MainActor
private func _gtkSoloNativeOwner(
    for host: any _GTKLayoutConstraintHost
) -> any _GTKLayoutConstraintHost {
    guard _gtkNativeParent(of: host._gtkLayoutView) != nil else {
        return host
    }
    return (host._layoutParentHost as? any _GTKLayoutConstraintHost) ?? host
}

@MainActor
private func _gtkResolvedTarget(
    for intent: _LayoutConstraintIntent,
    on host: any _GTKLayoutConstraintHost
) -> (any _GTKLayoutConstraintHost)? {
    switch intent.destination {
    case .object(let identity):
        return identity.object as? any _GTKLayoutConstraintHost
    case .tag(let tag):
        return host._layoutResolveTag(tag) as? any _GTKLayoutConstraintHost
    case .parent:
        return host._layoutParentHost as? any _GTKLayoutConstraintHost
    case .selfTarget:
        return host
    case .noTarget:
        return nil
    }
}

@MainActor
private func _gtkRefreshSubtree(_ host: any _GTKLayoutConstraintHost) {
    host._layoutContextDidChange()
    host._layoutRetryConstraints()
    (host as? UView)?._layoutReconcileSoloNativeOwnership()

    guard let freeView = host._gtkLayoutView as? GTKFreeView else {
        return
    }
    for child in freeView.children {
        guard let childHost = child as? any _GTKLayoutConstraintHost else {
            continue
        }
        _gtkRefreshSubtree(childHost)
    }
}

@MainActor
extension UView: _GTKLayoutConstraintHost {
    var _gtkLayoutView: GTKView { self }

    func _layoutReconcileDependents(beforeRemoving target: any _GTKLayoutConstraintHost) {
        func visit(_ host: any _GTKLayoutConstraintHost) {
            for intent in host._layoutConstraintStore.intents
            where intent.lifecycle == .materialized && intent.kind == .relative {
                guard let resolved = _gtkResolvedTarget(for: intent, on: host),
                      resolved._layoutIdentityToken === target._layoutIdentityToken
                else {
                    continue
                }

                host._layoutDisposeMaterialization(intent)
                intent.markPendingTarget()
            }

            guard let freeView = host._gtkLayoutView as? GTKFreeView else {
                return
            }
            for child in freeView.children {
                guard let childHost = child as? any _GTKLayoutConstraintHost,
                      childHost._layoutIdentityToken !== target._layoutIdentityToken else {
                    continue
                }
                visit(childHost)
            }
        }

        visit(self)
    }

    func _layoutReconcileSoloNativeOwnership() {
        let expectedOwner = _gtkSoloNativeOwner(for: self)
        for intent in _layoutConstraintStore.intents
        where intent.lifecycle == .materialized && intent.kind == .solo {
            let key = intent.replacementKey
            let handleActive = _layoutNativeHandles[key]?.isActive ?? false
            if handleActive,
               _layoutNativeOwnerTokens[key] === expectedOwner._layoutIdentityToken {
                continue
            }
            _layoutDisposeMaterialization(intent)
            _ = _layoutTryMaterialize(
                intent,
                destination: _gtkResolvedTarget(for: intent, on: self)
            )
        }
    }
}

@MainActor
extension _GTKLayoutConstraintHost {
    var _layoutParentHost: (any _LayoutConstraintHost)? {
        guard let nativeParent = _gtkNativeParent(of: _gtkLayoutView) else {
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
        var scope = _layoutParentHost as? any _GTKLayoutConstraintHost
        while let current = scope {
            if let tagged = _gtkTaggedHost(in: current._gtkLayoutView, tag: tag) {
                return tagged
            }
            scope = current._layoutParentHost as? any _GTKLayoutConstraintHost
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

        let parentHost: any _GTKLayoutConstraintHost
        let parent: GTKFreeView
        let source: GTKView?
        let sourceAttribute: GTKConstraintAttribute

        switch intent.kind {
        case .solo:
            parentHost = _gtkSoloNativeOwner(for: self)
            guard let freeView = parentHost._gtkLayoutView as? GTKFreeView else {
                _layoutLastMaterializationDiagnostic = .nonFreeParent
                return false
            }
            parent = freeView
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
                source = _gtkLayoutView
                guard let mapped = _gtkAttribute(intent.destinationAttribute) else {
                    _layoutLastMaterializationDiagnostic = .unsupportedAttribute(
                        intent.destinationAttribute
                    )
                    return false
                }
                sourceAttribute = mapped
            default:
                guard let destination = destination as? any _GTKLayoutConstraintHost else {
                    _layoutLastMaterializationDiagnostic = .nativeConflict(
                        .sourceIsNotOwnedByParent
                    )
                    return false
                }
                source = destination._gtkLayoutView
                guard let mapped = _gtkAttribute(intent.destinationAttribute) else {
                    _layoutLastMaterializationDiagnostic = .unsupportedAttribute(
                        intent.destinationAttribute
                    )
                    return false
                }
                sourceAttribute = mapped
            }

        case .super, .relative:
            guard let currentParent = _layoutParentHost as? any _GTKLayoutConstraintHost else {
                return false
            }
            guard let freeView = currentParent._gtkLayoutView as? GTKFreeView else {
                _layoutLastMaterializationDiagnostic = .nonFreeParent
                return false
            }
            guard let destination = destination as? any _GTKLayoutConstraintHost else {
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
            parentHost = currentParent
            parent = freeView
            source = destination._gtkLayoutView
            sourceAttribute = mapped
        }

        guard let strength = _gtkPortableConstraintStrength(intent.strength.rawValue) else {
            _layoutLastMaterializationDiagnostic = .nativeConflict(.invalidStrength)
            return false
        }

        _layoutNativeHandles[intent.replacementKey]?.remove()
        _layoutNativeHandles.removeValue(forKey: intent.replacementKey)
        _layoutNativeOwnerTokens.removeValue(forKey: intent.replacementKey)

        do {
            let handle: GTKConstraintHandle
            switch strength {
            case .normalized(let value):
                handle = try GTKConstraint.install(
                    in: parent,
                    target: _gtkLayoutView,
                    targetAttribute: targetAttribute,
                    relation: _gtkRelation(intent.relation),
                    source: source,
                    sourceAttribute: sourceAttribute,
                    multiplier: Double(intent.multiplier),
                    constant: Double(intent.constant.wrappedValue),
                    strength: value
                )
            case .required:
                handle = try GTKConstraint.install(
                    in: parent,
                    target: _gtkLayoutView,
                    targetAttribute: targetAttribute,
                    relation: _gtkRelation(intent.relation),
                    source: source,
                    sourceAttribute: sourceAttribute,
                    multiplier: Double(intent.multiplier),
                    constant: Double(intent.constant.wrappedValue),
                    nativeStrength: .required
                )
            }
            _layoutNativeHandles[intent.replacementKey] = handle
            _layoutNativeOwnerTokens[intent.replacementKey] = parentHost._layoutIdentityToken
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
        _gtkRefreshSubtree(self)
        var current = _layoutParentHost as? any _GTKLayoutConstraintHost
        while let host = current {
            _gtkRefreshSubtree(host)
            current = host._layoutParentHost as? any _GTKLayoutConstraintHost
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
