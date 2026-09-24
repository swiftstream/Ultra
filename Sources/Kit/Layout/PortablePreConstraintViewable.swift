#if !os(macOS) && !os(iOS) && !os(tvOS)
@MainActor
public protocol PreConstraintViewable {}

extension Int: PreConstraintViewable {}

@MainActor
internal func _layoutTargetIdentity(
    for viewable: PreConstraintViewable?
) -> _LayoutTargetIdentity {
    guard let viewable else {
        return .noTarget
    }

    if let tag = viewable as? Int {
        return .tag(tag)
    }

    if let host = viewable as? any _LayoutConstraintHost {
        return host._layoutTargetIdentity
    }

    preconditionFailure(
        "Portable layout target must be an UIKitUltra layout host or Int tag."
    )
}
#endif
