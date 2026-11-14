#if (!os(macOS) && !os(iOS) && !os(tvOS)) || ULTRA_TUI_BACKEND
@MainActor
internal final class _LayoutConstraintStore {
    private struct MaterializationContext: Equatable {
        let parentToken: _LayoutObjectIdentityToken?
        let destinationToken: _LayoutObjectIdentityToken?
    }

    private struct Record {
        let intent: _LayoutConstraintIntent
        var explicitRebindArmed = false
        var materializationContext: MaterializationContext?
    }

    private weak var host: (any _LayoutConstraintHost)?
    private var records: [Record] = []

    internal init(host: any _LayoutConstraintHost) {
        self.host = host
    }

    internal var count: Int {
        records.count
    }

    internal var intents: [_LayoutConstraintIntent] {
        records.map(\.intent)
    }

    internal func intent(
        for replacementKey: _LayoutConstraintReplacementKey
    ) -> _LayoutConstraintIntent? {
        records.first {
            $0.intent.replacementKey == replacementKey
        }?.intent
    }

    internal func emit(_ intent: _LayoutConstraintIntent) {
        precondition(
            intent.lifecycle != .removed,
            "A removed layout intent cannot be emitted."
        )

        if let index = records.firstIndex(where: {
            $0.intent.replacementKey == intent.replacementKey
        }) {
            let previous = records[index].intent
            if previous.lifecycle == .materialized {
                host?._layoutDisposeMaterialization(previous)
            }
            previous.remove()
            records.remove(at: index)
        }

        records.append(Record(intent: intent))
        attemptMaterialization(at: records.index(before: records.endIndex))
    }

    internal func removeAll() {
        guard !records.isEmpty else {
            return
        }

        for record in records {
            if record.intent.lifecycle == .materialized {
                host?._layoutDisposeMaterialization(record.intent)
            }
            record.intent.remove()
        }

        records.removeAll(keepingCapacity: false)
    }

    internal func deapplyAll() {
        for index in records.indices {
            let intent = records[index].intent
            guard intent.lifecycle != .removed else {
                continue
            }

            if intent.lifecycle == .materialized {
                host?._layoutDisposeMaterialization(intent)
            }

            intent.deapply()
            records[index].explicitRebindArmed = true
            records[index].materializationContext = nil
        }
    }

    internal func retryEligible() {
        for index in records.indices {
            switch records[index].intent.lifecycle {
            case .pendingContext, .pendingTarget:
                attemptMaterialization(at: index)
            case .deapplied where records[index].explicitRebindArmed:
                attemptMaterialization(at: index)
            case .materialized, .deapplied, .removed:
                break
            }
        }
    }

    internal func contextDidChange() {
        guard let host else {
            return
        }

        for index in records.indices {
            let intent = records[index].intent

            if intent.lifecycle == .materialized,
               (intent.kind != .solo || host._layoutSoloMaterializationRequiresParentContext),
               records[index].materializationContext != currentContext(for: intent) {
                host._layoutDisposeMaterialization(intent)
                if intent.kind == .solo {
                    intent.markPendingContext()
                } else {
                    intent.deapply()
                }
                records[index].explicitRebindArmed = false
                records[index].materializationContext = nil
            }

            switch intent.lifecycle {
            case .pendingContext, .pendingTarget:
                attemptMaterialization(at: index)
            case .deapplied where records[index].explicitRebindArmed:
                attemptMaterialization(at: index)
            case .materialized, .deapplied, .removed:
                break
            }
        }
    }

    private func attemptMaterialization(at index: Int) {
        guard records.indices.contains(index),
              let host
        else {
            return
        }

        let intent = records[index].intent

        switch intent.lifecycle {
        case .removed, .materialized:
            return
        case .deapplied where !records[index].explicitRebindArmed:
            return
        case .pendingContext, .pendingTarget, .deapplied:
            break
        }

        let destination: (any _LayoutConstraintHost)?

        switch intent.kind {
        case .solo:
            guard !host._layoutSoloMaterializationRequiresParentContext
                    || host._layoutParentHost != nil else {
                return
            }
            destination = resolvedHost(for: intent.destination)

        case .super:
            guard let parent = host._layoutParentHost else {
                return
            }
            destination = parent

        case .relative:
            guard host._layoutParentHost != nil else {
                return
            }

            guard let resolved = resolvedHost(for: intent.destination) else {
                intent.markPendingTarget()
                return
            }

            destination = resolved
        }

        guard host._layoutTryMaterialize(
            intent,
            destination: destination
        ) else {
            return
        }

        intent.markMaterialized()
        records[index].explicitRebindArmed = false
        records[index].materializationContext = currentContext(
            for: intent,
            resolvedDestination: destination
        )
    }

    private func resolvedHost(
        for target: _LayoutTargetIdentity
    ) -> (any _LayoutConstraintHost)? {
        guard let host else {
            return nil
        }

        switch target {
        case .object(let identity):
            return identity.object as? any _LayoutConstraintHost
        case .tag(let tag):
            return host._layoutResolveTag(tag)
        case .parent:
            return host._layoutParentHost
        case .selfTarget:
            return host
        case .noTarget:
            return nil
        }
    }

    private func currentContext(
        for intent: _LayoutConstraintIntent,
        resolvedDestination: (any _LayoutConstraintHost)? = nil
    ) -> MaterializationContext? {
        guard let host else {
            return nil
        }

        switch intent.kind {
        case .solo:
            if host._layoutSoloMaterializationRequiresParentContext {
                guard let parent = host._layoutParentHost else {
                    return nil
                }
                return MaterializationContext(
                    parentToken: parent._layoutIdentityToken,
                    destinationToken: host._layoutIdentityToken
                )
            }
            return MaterializationContext(
                parentToken: nil,
                destinationToken: host._layoutIdentityToken
            )

        case .super:
            guard let parent = host._layoutParentHost else {
                return nil
            }
            return MaterializationContext(
                parentToken: parent._layoutIdentityToken,
                destinationToken: parent._layoutIdentityToken
            )

        case .relative:
            guard let parent = host._layoutParentHost else {
                return nil
            }

            let destination = resolvedDestination
                ?? resolvedHost(for: intent.destination)

            guard let destination else {
                return nil
            }

            return MaterializationContext(
                parentToken: parent._layoutIdentityToken,
                destinationToken: destination._layoutIdentityToken
            )
        }
    }
}
#endif
