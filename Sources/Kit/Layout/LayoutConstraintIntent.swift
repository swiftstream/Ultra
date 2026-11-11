import Foundation

internal final class _LayoutObjectIdentityToken: Hashable {
    internal let id: UUID

    internal init(id: UUID = UUID()) {
        self.id = id
    }

    internal static func == (lhs: _LayoutObjectIdentityToken, rhs: _LayoutObjectIdentityToken) -> Bool {
        lhs.id == rhs.id
    }

    internal func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

internal final class _LayoutWeakObjectIdentity: Hashable {
    internal private(set) weak var object: AnyObject?
    internal let token: _LayoutObjectIdentityToken

    internal init(object: AnyObject, token: _LayoutObjectIdentityToken) {
        self.object = object
        self.token = token
    }

    internal static func == (lhs: _LayoutWeakObjectIdentity, rhs: _LayoutWeakObjectIdentity) -> Bool {
        lhs.token == rhs.token
    }

    internal func hash(into hasher: inout Hasher) {
        hasher.combine(token)
    }
}

internal enum _LayoutTargetIdentity: Hashable {
    case object(_LayoutWeakObjectIdentity)
    case tag(Int)
    case parent
    case selfTarget
    case noTarget
}

internal enum _LayoutConstraintKind: Hashable {
    case solo
    case `super`
    case relative
}

internal enum _LayoutConstraintLifecycle: Equatable {
    case pendingContext
    case pendingTarget
    case materialized
    case deapplied
    case removed
}

internal enum _LayoutConstraintReplacementKey: Hashable {
    case solo(source: _LayoutTargetIdentity, attribute: _LayoutAttribute, relation: _LayoutRelation)
    case `super`(source: _LayoutTargetIdentity, attribute: _LayoutAttribute, relation: _LayoutRelation)
    case relative(
        source: _LayoutTargetIdentity,
        destination: _LayoutTargetIdentity,
        sourceAttribute: _LayoutAttribute,
        destinationAttribute: _LayoutAttribute,
        relation: _LayoutRelation
    )

    internal init(
        kind: _LayoutConstraintKind,
        source: _LayoutTargetIdentity,
        sourceAttribute: _LayoutAttribute,
        relation: _LayoutRelation,
        destination: _LayoutTargetIdentity,
        destinationAttribute: _LayoutAttribute
    ) {
        switch kind {
        case .solo:
            self = .solo(source: source, attribute: sourceAttribute, relation: relation)
        case .super:
            self = .super(source: source, attribute: sourceAttribute, relation: relation)
        case .relative:
            self = .relative(
                source: source,
                destination: destination,
                sourceAttribute: sourceAttribute,
                destinationAttribute: destinationAttribute,
                relation: relation
            )
        }
    }
}

internal final class _LayoutConstraintIntent {
    internal let id: UUID
    internal let kind: _LayoutConstraintKind
    internal let source: _LayoutTargetIdentity
    internal let sourceAttribute: _LayoutAttribute
    internal let relation: _LayoutRelation
    internal let destination: _LayoutTargetIdentity
    internal let destinationAttribute: _LayoutAttribute
    internal let destinationRegion: _LayoutRegion
    internal let multiplier: CGFloat
    internal let constant: State<CGFloat>
    internal let strength: _LayoutStrength
    internal let replacementKey: _LayoutConstraintReplacementKey

    internal private(set) var lifecycle: _LayoutConstraintLifecycle
    internal private(set) var semanticRevision: UInt64
    internal private(set) var materializationGeneration: UInt64

    internal init(
        id: UUID = UUID(),
        kind: _LayoutConstraintKind,
        source: _LayoutTargetIdentity,
        sourceAttribute: _LayoutAttribute,
        relation: _LayoutRelation,
        destination: _LayoutTargetIdentity = .noTarget,
        destinationAttribute: _LayoutAttribute = .notAnAttribute,
        destinationRegion: _LayoutRegion = .bounds,
        multiplier: CGFloat = 1,
        constant: State<CGFloat>,
        strength: _LayoutStrength,
        lifecycle: _LayoutConstraintLifecycle = .pendingContext,
        semanticRevision: UInt64 = 0,
        materializationGeneration: UInt64 = 0
    ) {
        self.id = id
        self.kind = kind
        self.source = source
        self.sourceAttribute = sourceAttribute
        self.relation = relation
        self.destination = destination
        self.destinationAttribute = destinationAttribute
        self.destinationRegion = destinationRegion
        self.multiplier = multiplier
        self.constant = constant
        self.strength = strength
        self.replacementKey = _LayoutConstraintReplacementKey(
            kind: kind,
            source: source,
            sourceAttribute: sourceAttribute,
            relation: relation,
            destination: destination,
            destinationAttribute: destinationAttribute
        )
        self.lifecycle = lifecycle
        self.semanticRevision = semanticRevision
        self.materializationGeneration = materializationGeneration
    }

    internal func markPendingTarget() {
        guard lifecycle != .removed else { return }
        lifecycle = .pendingTarget
    }

    internal func markPendingContext() {
        guard lifecycle != .removed else { return }
        lifecycle = .pendingContext
    }

    internal func markMaterialized() {
        guard lifecycle != .removed else { return }
        materializationGeneration &+= 1
        lifecycle = .materialized
    }

    internal func deapply() {
        guard lifecycle != .removed else { return }
        materializationGeneration &+= 1
        lifecycle = .deapplied
    }

    internal func remove() {
        guard lifecycle != .removed else { return }
        materializationGeneration &+= 1
        lifecycle = .removed
    }
}
