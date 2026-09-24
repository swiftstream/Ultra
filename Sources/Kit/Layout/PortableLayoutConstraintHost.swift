#if !os(macOS) && !os(iOS) && !os(tvOS)
@MainActor
internal protocol _LayoutConstraintHost: AnyObject, PreConstraintViewable {
    var _layoutIdentityToken: _LayoutObjectIdentityToken { get }
    var _layoutConstraintStore: _LayoutConstraintStore { get }
    var _layoutParentHost: (any _LayoutConstraintHost)? { get }

    func _layoutResolveTag(_ tag: Int) -> (any _LayoutConstraintHost)?
    func _layoutTryMaterialize(
        _ intent: _LayoutConstraintIntent,
        destination: (any _LayoutConstraintHost)?
    ) -> Bool
    func _layoutDisposeMaterialization(_ intent: _LayoutConstraintIntent)
}

@MainActor
internal extension _LayoutConstraintHost {
    var _layoutTargetIdentity: _LayoutTargetIdentity {
        .object(
            _LayoutWeakObjectIdentity(
                object: self,
                token: _layoutIdentityToken
            )
        )
    }

    func _layoutRetryConstraints() {
        _layoutConstraintStore.retryEligible()
    }

    func _layoutContextDidChange() {
        _layoutConstraintStore.contextDidChange()
    }
}
#endif
