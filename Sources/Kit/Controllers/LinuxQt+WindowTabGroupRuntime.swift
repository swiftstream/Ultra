#if os(Linux) && ULTRA_QT_BACKEND

import Foundation
import UltraQtRuntime

@MainActor
private enum _QtWindowTabRuntimeTokenSource {
    private static var nextValue: UInt64 = 1

    static func allocate() -> UInt64? {
        guard nextValue != 0, nextValue < UInt64.max else { return nil }
        defer { nextValue += 1 }
        return nextValue
    }
}

@MainActor
package protocol _QtWindowTabCallbackRouteTarget: AnyObject {
    func _qtReceiveNativeEvent(_ event: UltraQtTabEventSnapshot)
}

@MainActor
package struct _QtWindowTabGroupTestingSnapshot {
    package struct Window {
        package let logicalId: UUID
        package let token: UInt64
        package let generation: UInt64
        package let handle: UltraQtTabWindowHandle?
        package let nativeInstanceId: UInt64?
        package let nativeTabIds: [AnyHashable]
        package let selectedTabId: AnyHashable?
        package let isVisible: Bool?
        package let hasPendingClose: Bool?
    }

    package struct Tab {
        package let logicalId: AnyHashable
        package let token: UInt64
        package let generation: UInt64
        package let handle: UltraQtTabHandle?
        package let title: String
        package let pageInstanceId: UInt64?
    }

    package let rootToken: UInt64
    package let runtimeGeneration: UInt64
    package let desiredGeneration: UInt64
    package let lastCloseEventSequence: UInt64
    package let rootHandle: UltraQtTabRootHandle?
    package let windows: [UUID: Window]
    package let tabs: [AnyHashable: Tab]
    package let retiredWindowCounts: [UUID: Int]
    package let retiredTabCounts: [AnyHashable: Int]
}

@MainActor
private final class _QtWindowTabWeakRouteTarget {
    weak var value: (any _QtWindowTabCallbackRouteTarget)?

    init(_ value: any _QtWindowTabCallbackRouteTarget) {
        self.value = value
    }
}

@MainActor
private enum _QtWindowTabCallbackRouter {
    private static var nextContextToken: UInt64 = 1
    private static var targets: [UInt64: _QtWindowTabWeakRouteTarget] = [:]

    static func register(_ target: any _QtWindowTabCallbackRouteTarget) -> UInt64? {
        guard nextContextToken != 0, nextContextToken < UInt64.max else { return nil }
        let token = nextContextToken
        nextContextToken += 1
        targets[token] = _QtWindowTabWeakRouteTarget(target)
        return token
    }

    static func unregister(_ token: UInt64) {
        guard token != 0 else { return }
        targets.removeValue(forKey: token)
    }

    static func route(_ token: UInt64, event: UltraQtTabEventSnapshot) {
        guard token != 0 else { return }
        guard let target = targets[token]?.value else {
            targets.removeValue(forKey: token)
            return
        }
        target._qtReceiveNativeEvent(event)
    }
}

@MainActor
private enum _QtWindowTabCallbackTrampoline {
    static let callback: UltraQtTabRuntime.EventCallback = { contextToken, eventPointer in
        guard let event = UltraQtTabEventSnapshot(copying: eventPointer) else { return }
        MainActor.assumeIsolated {
            _QtWindowTabCallbackRouter.route(contextToken, event: event)
        }
    }
}

/// Native Qt presentations are a projection of the owning group's source and layout.
@MainActor
package final class _QtWindowTabGroupRuntime<Id: Hashable>:
    _QtWindowTabCallbackRouteTarget {
    private final class WindowPresentation {
        let logicalId: UUID
        let token: UInt64
        let generation: UInt64
        var handle: UltraQtTabWindowHandle?

        init(logicalId: UUID, token: UInt64, generation: UInt64, handle: UltraQtTabWindowHandle?) {
            self.logicalId = logicalId
            self.token = token
            self.generation = generation
            self.handle = handle
        }
    }

    private final class TabPresentation {
        let logicalId: AnyHashable
        let token: UInt64
        let generation: UInt64
        var title: String
        var handle: UltraQtTabHandle?

        init(
            logicalId: AnyHashable,
            token: UInt64,
            generation: UInt64,
            title: String,
            handle: UltraQtTabHandle?
        ) {
            self.logicalId = logicalId
            self.token = token
            self.generation = generation
            self.title = title
            self.handle = handle
        }
    }

    private weak var owner: WindowTabGroup<Id>?
    private var root: UltraQtTabRootHandle?
    private var rootToken: UInt64 = 0
    private var runtimeGeneration: UInt64 = 0
    private var callbackContextToken: UInt64 = 0
    private var windows: [UUID: WindowPresentation] = [:]
    private var tabs: [AnyHashable: TabPresentation] = [:]
    private var windowGenerationById: [UUID: UInt64] = [:]
    private var tabGenerationById: [AnyHashable: UInt64] = [:]
    private var retiredWindowCounts: [UUID: Int] = [:]
    private var retiredTabCounts: [AnyHashable: Int] = [:]
    private var isTerminal = false
    private var isReconciling = false
    private var pendingReconcile = false
    private var desiredGeneration: UInt64 = 0
    private var isShown = false
    private struct NativeWindowIdentity: Equatable {
        let logicalId: UUID
        let token: UInt64
        let generation: UInt64
    }
    private var lastActivationTarget: NativeWindowIdentity?
    private struct PendingNativeObservation {
        let event: UltraQtTabEventSnapshot
        let rootToken: UInt64
        let runtimeGeneration: UInt64
        let desiredGeneration: UInt64
        let closePlanId: UUID?
    }
    private var pendingNativeObservations: [UInt64: PendingNativeObservation] = [:]
    private var settledNativeObservations: [UltraQtTabEventSnapshot] = []
    private var settlementCallbackDepths: [UInt32] = []
    private var settledNativeActivationObservations: [UltraQtTabEventSnapshot] = []
    private var activationSettlementCallbackDepths: [UInt32] = []
    private var lastReceivedActivationEventSequence: UInt64 = 0
    private var lastReceivedCloseEventSequence: UInt64 = 0

    init(owner: WindowTabGroup<Id>) {
        self.owner = owner
    }

    var windowCount: Int { windows.count }

    func install() throws {
        guard root == nil, !isTerminal else {
            throw _QtRuntimeFailure(operation: "Qt WindowTabGroup runtime installed more than once", status: nil)
        }
        guard let rootToken = _QtWindowTabRuntimeTokenSource.allocate(),
              let runtimeGeneration = _QtWindowTabRuntimeTokenSource.allocate() else {
            throw _QtRuntimeFailure(operation: "Qt WindowTabGroup token space exhausted", status: nil)
        }
        self.rootToken = rootToken
        self.runtimeGeneration = runtimeGeneration

        guard let callbackContextToken = _QtWindowTabCallbackRouter.register(self) else {
            throw _QtRuntimeFailure(operation: "Qt tab callback context token space exhausted", status: nil)
        }
        self.callbackContextToken = callbackContextToken

        let result = UltraQtTabRuntime.rootCreate(
            rootToken: rootToken,
            runtimeGeneration: runtimeGeneration,
            callbackContextToken: callbackContextToken,
            callback: _QtWindowTabCallbackTrampoline.callback
        )
        guard result.status == UltraQtRuntimeStatus.ok, let root = result.handle else {
            _QtWindowTabCallbackRouter.unregister(callbackContextToken)
            self.callbackContextToken = 0
            throw _QtRuntimeFailure(operation: "Qt tab root creation", status: result.status)
        }
        self.root = root
        do {
            try reconcile(owner?._qtSnapshot())
        } catch {
            _ = teardown()
            throw error
        }
    }

    func desiredStateDidChange() {
        guard !isTerminal else { return }
        advanceDesiredGeneration()
        if isReconciling {
            pendingReconcile = true
            return
        }
        do {
            try reconcile(owner?._qtSnapshot())
        } catch {
            preconditionFailure("Qt WindowTabGroup reconciliation failed: \(error)")
        }
    }

    func showWindows() throws {
        isShown = true
        guard let snapshot = owner?._qtSnapshot() else {
            throw _QtRuntimeFailure(operation: "Qt WindowTabGroup show without a live owner", status: nil)
        }
        try showWindows(for: snapshot)
    }

    private func showWindows(for snapshot: _QtWindowTabGroupSnapshot<Id>) throws {
        for presentation in windows.values {
            let status = UltraQtTabRuntime.windowShow(presentation.handle)
            guard status == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(operation: "Qt tab window show", status: status)
            }
        }
        try requestDesiredActivation(for: snapshot)
    }

    func teardown() -> Int32 {
        guard root != nil else { return UltraQtRuntimeStatus.ok }
        guard !isTerminal else { return UltraQtRuntimeStatus.invalidHandle }
        isTerminal = true
        owner?._qtCancelAllNativeClosePlans()
        pendingNativeObservations.removeAll(keepingCapacity: false)
        settledNativeObservations.removeAll(keepingCapacity: false)
        settledNativeActivationObservations.removeAll(keepingCapacity: false)
        settlementCallbackDepths.removeAll(keepingCapacity: false)
        activationSettlementCallbackDepths.removeAll(keepingCapacity: false)
        lastReceivedActivationEventSequence = 0
        lastReceivedCloseEventSequence = 0
        lastActivationTarget = nil
        _QtWindowTabCallbackRouter.unregister(callbackContextToken)
        callbackContextToken = 0
        runtimeGeneration = nextGeneration(runtimeGeneration)
        advanceDesiredGeneration()

        let rootStatus = UltraQtTabRuntime.rootBeginTeardown(root)
        guard rootStatus == UltraQtRuntimeStatus.ok else { return rootStatus }

        for (windowId, presentation) in windows {
            for (tabId, tab) in tabs where tabIsAttached(to: presentation, tab: tab) {
                let removeStatus = UltraQtTabRuntime.windowRemove(presentation.handle, tab: tab.handle)
                guard removeStatus == UltraQtRuntimeStatus.ok else { return removeStatus }
                _ = windowId
                _ = tabId
            }
        }
        for tab in tabs.values {
            let destroyStatus = UltraQtTabRuntime.tabDestroy(&tab.handle)
            guard destroyStatus == UltraQtRuntimeStatus.ok else { return destroyStatus }
        }
        tabs.removeAll(keepingCapacity: false)

        for presentation in windows.values {
            let retireStatus = UltraQtTabRuntime.windowRetire(presentation.handle)
            guard retireStatus == UltraQtRuntimeStatus.ok else { return retireStatus }
            let destroyStatus = UltraQtTabRuntime.windowDestroy(&presentation.handle)
            guard destroyStatus == UltraQtRuntimeStatus.ok else { return destroyStatus }
        }
        windows.removeAll(keepingCapacity: false)

        let destroyRootStatus = UltraQtTabRuntime.rootDestroy(&root)
        guard destroyRootStatus == UltraQtRuntimeStatus.ok else { return destroyRootStatus }
        return UltraQtRuntimeStatus.ok
    }

    package func takeSettledNativeObservations() -> [UltraQtTabEventSnapshot] {
        defer { settledNativeObservations.removeAll(keepingCapacity: false) }
        return settledNativeObservations
    }

    package func takeSettlementCallbackDepthsForTesting() -> [UInt32] {
        defer { settlementCallbackDepths.removeAll(keepingCapacity: false) }
        return settlementCallbackDepths
    }

    package func takeSettledNativeActivationObservationsForTesting() -> [UltraQtTabEventSnapshot] {
        defer { settledNativeActivationObservations.removeAll(keepingCapacity: false) }
        return settledNativeActivationObservations
    }

    package func takeActivationSettlementCallbackDepthsForTesting() -> [UInt32] {
        defer { activationSettlementCallbackDepths.removeAll(keepingCapacity: false) }
        return activationSettlementCallbackDepths
    }

    package func lastReceivedActivationEventSequenceForTesting() -> UInt64 {
        lastReceivedActivationEventSequence
    }

    package func testingSnapshot() -> _QtWindowTabGroupTestingSnapshot? {
        guard !isTerminal else { return nil }
        var windowSnapshots: [UUID: _QtWindowTabGroupTestingSnapshot.Window] = [:]
        for presentation in windows.values {
            let count = UltraQtTabRuntime.windowTabCount(presentation.handle)
            guard count.status == UltraQtRuntimeStatus.ok else { return nil }
            var tabIds: [AnyHashable] = []
            for index in 0..<count.count {
                guard let tab = tabAt(index: index, in: presentation) else { return nil }
                tabIds.append(tab.logicalId)
            }
            let current = UltraQtTabRuntime.windowCurrentIndex(presentation.handle)
            guard current.status == UltraQtRuntimeStatus.ok else { return nil }
            let selectedTabId = current.index >= 0
                ? tabAt(index: current.index, in: presentation)?.logicalId
                : nil
            let nativeInstance = UltraQtTabRuntime.windowNativeInstanceId(presentation.handle)
            let visibility = UltraQtTabRuntime.windowIsVisible(presentation.handle)
            let pendingClose = UltraQtTabRuntime.windowHasPendingClose(presentation.handle)
            windowSnapshots[presentation.logicalId] = .init(
                logicalId: presentation.logicalId,
                token: presentation.token,
                generation: presentation.generation,
                handle: presentation.handle,
                nativeInstanceId: nativeInstance.status == UltraQtRuntimeStatus.ok
                    ? nativeInstance.id
                    : nil,
                nativeTabIds: tabIds,
                selectedTabId: selectedTabId,
                isVisible: visibility.status == UltraQtRuntimeStatus.ok
                    ? visibility.isVisible
                    : nil,
                hasPendingClose: pendingClose.status == UltraQtRuntimeStatus.ok
                    ? pendingClose.hasPendingClose
                    : nil
            )
        }

        var tabSnapshots: [AnyHashable: _QtWindowTabGroupTestingSnapshot.Tab] = [:]
        for presentation in tabs.values {
            let pageInstance = UltraQtTabRuntime.tabPageInstanceId(presentation.handle)
            tabSnapshots[presentation.logicalId] = .init(
                logicalId: presentation.logicalId,
                token: presentation.token,
                generation: presentation.generation,
                handle: presentation.handle,
                title: presentation.title,
                pageInstanceId: pageInstance.status == UltraQtRuntimeStatus.ok
                    ? pageInstance.id
                    : nil
            )
        }
        return .init(
            rootToken: rootToken,
            runtimeGeneration: runtimeGeneration,
            desiredGeneration: desiredGeneration,
            lastCloseEventSequence: lastReceivedCloseEventSequence,
            rootHandle: root,
            windows: windowSnapshots,
            tabs: tabSnapshots,
            retiredWindowCounts: retiredWindowCounts,
            retiredTabCounts: retiredTabCounts
        )
    }

    package func _qtReceiveNativeEvent(_ event: UltraQtTabEventSnapshot) {
        guard !isTerminal, let root,
              event.rootToken == rootToken,
              event.runtimeGeneration == runtimeGeneration else { return }
        guard let kind = event.kind else {
            reconcileLatestAfterStaleObservation()
            return
        }

        if kind == .settlementReady {
            settleQueuedObservation(event)
            return
        }

        guard event.eventSequence != 0,
              pendingNativeObservations[event.eventSequence] == nil,
              nativeIdentitiesResolve(event) else {
            reconcileLatestAfterStaleObservation()
            return
        }
        let observedDesiredGeneration = desiredGeneration
        if kind == .windowActivated {
            lastReceivedActivationEventSequence = event.eventSequence
        }
        if kind == .closeRequested || kind == .windowCloseRequested {
            lastReceivedCloseEventSequence = event.eventSequence
        }
        var closePlanId: UUID?
        if kind == .closeRequested || kind == .windowCloseRequested {
            guard let targetWindow = window(for: event) else {
                reconcileLatestAfterStaleObservation()
                return
            }
            let targetTabId = kind == .closeRequested ? tab(for: event)?.logicalId : nil
            closePlanId = owner?._qtPrepareNativeClose(
                event,
                desiredGeneration: observedDesiredGeneration,
                windowId: targetWindow.logicalId,
                tabId: targetTabId
            )
        }
        pendingNativeObservations[event.eventSequence] = PendingNativeObservation(
            event: event,
            rootToken: rootToken,
            runtimeGeneration: runtimeGeneration,
            desiredGeneration: observedDesiredGeneration,
            closePlanId: closePlanId
        )
        let status = UltraQtTabRuntime.rootQueueSettlement(
            root,
            eventSequence: event.eventSequence
        )
        guard status == UltraQtRuntimeStatus.ok else {
            pendingNativeObservations.removeValue(forKey: event.eventSequence)
            if kind == .closeRequested || kind == .windowCloseRequested {
                if let closePlanId {
                    owner?._qtCancelNativeClosePlan(closePlanId)
                }
                // Close is fail-closed. For a window close, the bridge clears
                // only this event's pending latch after this callback returns.
                return
            }
            preconditionFailure("Qt tab settlement queue failed with UltraQtRuntime status \(status)")
        }
    }

    private func settleQueuedObservation(_ event: UltraQtTabEventSnapshot) {
        guard let root,
              let pending = pendingNativeObservations[event.eventSequence],
              event.rootToken == rootToken,
              event.runtimeGeneration == runtimeGeneration,
              pending.rootToken == rootToken,
              pending.runtimeGeneration == runtimeGeneration else { return }

        let callbackDepth = UltraQtTabRuntime.rootCallbackDepth(root)
        guard callbackDepth.status == UltraQtRuntimeStatus.ok else {
            preconditionFailure("Qt queued settlement callback-depth query failed with UltraQtRuntime status \(callbackDepth.status)")
        }
        if pendingNativeObservations[event.eventSequence]?.event.kind == .windowActivated {
            activationSettlementCallbackDepths.append(callbackDepth.depth)
        } else {
            settlementCallbackDepths.append(callbackDepth.depth)
        }
        guard callbackDepth.depth == 0 else {
            let status = UltraQtTabRuntime.rootQueueSettlement(
                root,
                eventSequence: event.eventSequence
            )
            guard status == UltraQtRuntimeStatus.ok else {
                preconditionFailure("Qt deferred settlement queue failed with UltraQtRuntime status \(status)")
            }
            return
        }

        pendingNativeObservations.removeValue(forKey: event.eventSequence)
        guard nativeIdentitiesResolve(pending.event) else {
            if let closePlanId = pending.closePlanId {
                owner?._qtCancelNativeClosePlan(closePlanId)
            }
            reconcileLatestAfterStaleObservation()
            return
        }
        if pending.event.kind == .windowCloseRequested || pending.event.kind == .closeRequested {
            let isWindowClose = pending.event.kind == .windowCloseRequested
            if let closePlanId = pending.closePlanId,
               pending.desiredGeneration == desiredGeneration,
               owner?._qtCommitNativeClosePlan(
                   closePlanId,
                   event: pending.event,
                   currentDesiredGeneration: desiredGeneration
               ) == true {
                settledNativeObservations.append(pending.event)
                return
            }
            if let closePlanId = pending.closePlanId {
                owner?._qtCancelNativeClosePlan(closePlanId)
            }
            if isWindowClose, let window = window(for: pending.event) {
                let status = UltraQtTabRuntime.windowCancelPendingClose(window.handle)
                guard status == UltraQtRuntimeStatus.ok else {
                    preconditionFailure("Qt pending window-close cancellation failed with UltraQtRuntime status \(status)")
                }
            }
            settledNativeObservations.append(pending.event)
            if pending.desiredGeneration != desiredGeneration || pending.closePlanId != nil {
                reconcileLatestAfterStaleObservation()
            }
            return
        }
        guard pending.desiredGeneration == desiredGeneration else {
            if pending.event.kind == .windowActivated {
                // Reconciliation must re-project the latest desired activation.
                lastActivationTarget = nil
            }
            reconcileLatestAfterStaleObservation()
            return
        }
        switch pending.event.kind {
        case .currentChanged:
            guard let window = window(for: pending.event),
                  let tab = tab(for: pending.event),
                  tabIsAttached(to: window, tab: tab) else {
                reconcileLatestAfterStaleObservation()
                return
            }
            owner?._qtCommitNativeSelection(tab.logicalId, in: window.logicalId)
        case .windowActivated:
            guard let window = window(for: pending.event),
                  pending.event.tabToken == 0 else {
                reconcileLatestAfterStaleObservation()
                return
            }
            lastActivationTarget = NativeWindowIdentity(
                logicalId: window.logicalId,
                token: window.token,
                generation: window.generation
            )
            settledNativeActivationObservations.append(pending.event)
            owner?._qtCommitNativeActiveWindow(window.logicalId)
        case .moved:
            guard let window = window(for: pending.event),
                  let orderedTabIds = nativeOrder(in: window) else {
                reconcileLatestAfterStaleObservation()
                return
            }
            owner?._qtCommitNativeOrder(orderedTabIds, in: window.logicalId)
        case .windowTabTransferred:
            guard let source = sourceWindow(for: pending.event),
                  let destination = destinationWindow(for: pending.event),
                  let tab = tab(for: pending.event),
                  tabIsAttached(to: source, tab: tab),
                  source.logicalId != destination.logicalId,
                  nativeIndex(of: tab, in: source) == Int(pending.event.sourceIndex),
                  pending.event.destinationIndex >= 0 else {
                reconcileLatestAfterStaleObservation()
                return
            }
            let destinationTabCount = UltraQtTabRuntime.windowTabCount(destination.handle)
            guard destinationTabCount.status == UltraQtRuntimeStatus.ok,
                  pending.event.destinationIndex <= destinationTabCount.count else {
                reconcileLatestAfterStaleObservation()
                return
            }
            owner?._qtCommitNativeMove(
                tab.logicalId,
                from: source.logicalId,
                to: destination.logicalId,
                at: Int(pending.event.destinationIndex)
            )
        case .tabTornOut:
            guard let source = sourceWindow(for: pending.event),
                  let tab = tab(for: pending.event),
                  tabIsAttached(to: source, tab: tab),
                  nativeIndex(of: tab, in: source) == Int(pending.event.sourceIndex),
                  pending.event.destinationWindowToken == 0,
                  pending.event.destinationWindowGeneration == 0 else {
                reconcileLatestAfterStaleObservation()
                return
            }
            owner?._qtCommitNativeTearOut(tab.logicalId, from: source.logicalId)
        case .closeRequested, .windowCloseRequested:
            break
        case .settlementReady, .none:
            break
        }
    }

    private func nativeIdentitiesResolve(_ event: UltraQtTabEventSnapshot) -> Bool {
        switch event.kind {
        case .windowTabTransferred:
            return sourceWindow(for: event) != nil
                && destinationWindow(for: event) != nil
                && tab(for: event) != nil
        case .tabTornOut:
            return sourceWindow(for: event) != nil && tab(for: event) != nil
                && event.destinationWindowToken == 0
                && event.destinationWindowGeneration == 0
        case .currentChanged, .moved, .closeRequested, .windowCloseRequested,
             .windowActivated, .settlementReady, .none:
            break
        }
        guard window(for: event) != nil else { return false }
        if event.tabToken == 0 {
            return event.tabGeneration == 0
        }
        return tab(for: event) != nil
    }

    private func window(for event: UltraQtTabEventSnapshot) -> WindowPresentation? {
        guard event.windowToken != 0, event.windowGeneration != 0 else { return nil }
        return windows.values.first {
            $0.token == event.windowToken && $0.generation == event.windowGeneration
        }
    }

    private func tab(for event: UltraQtTabEventSnapshot) -> TabPresentation? {
        guard event.tabToken != 0, event.tabGeneration != 0 else { return nil }
        return tabs.values.first {
            $0.token == event.tabToken && $0.generation == event.tabGeneration
        }
    }

    private func sourceWindow(for event: UltraQtTabEventSnapshot) -> WindowPresentation? {
        guard event.sourceWindowToken != 0, event.sourceWindowGeneration != 0 else {
            return nil
        }
        return windows.values.first {
            $0.token == event.sourceWindowToken
                && $0.generation == event.sourceWindowGeneration
        }
    }

    private func destinationWindow(for event: UltraQtTabEventSnapshot) -> WindowPresentation? {
        guard event.destinationWindowToken != 0,
              event.destinationWindowGeneration != 0 else { return nil }
        return windows.values.first {
            $0.token == event.destinationWindowToken
                && $0.generation == event.destinationWindowGeneration
        }
    }

    private func nativeOrder(in window: WindowPresentation) -> [AnyHashable]? {
        guard let handle = window.handle else { return nil }
        let count = UltraQtTabRuntime.windowTabCount(handle)
        guard count.status == UltraQtRuntimeStatus.ok else { return nil }
        var result: [AnyHashable] = []
        result.reserveCapacity(Int(count.count))
        for index in 0..<count.count {
            guard let tab = tabAt(index: index, in: window) else { return nil }
            result.append(tab.logicalId)
        }
        return result
    }

    private func reconcileLatestAfterStaleObservation() {
        do {
            try reconcile(owner?._qtSnapshot())
        } catch {
            preconditionFailure("Qt stale-event reconciliation failed: \(error)")
        }
    }

    private func reconcile(_ snapshot: _QtWindowTabGroupSnapshot<Id>?) throws {
        guard let root, let snapshot else {
            throw _QtRuntimeFailure(operation: "Qt WindowTabGroup reconciliation without a live owner/root", status: nil)
        }
        guard !isTerminal else {
            throw _QtRuntimeFailure(operation: "Qt WindowTabGroup reconciliation after terminal teardown", status: nil)
        }
        guard !isReconciling else {
            pendingReconcile = true
            return
        }
        let callbackDepth = UltraQtTabRuntime.rootCallbackDepth(root)
        guard callbackDepth.status == UltraQtRuntimeStatus.ok else {
            throw _QtRuntimeFailure(operation: "Qt tab root callback-depth query", status: callbackDepth.status)
        }
        guard callbackDepth.depth == 0 else {
            pendingReconcile = true
            return
        }

        isReconciling = true
        defer {
            isReconciling = false
            if pendingReconcile {
                pendingReconcile = false
                do {
                    try reconcile(owner?._qtSnapshot())
                } catch {
                    preconditionFailure("Qt WindowTabGroup deferred reconciliation failed: \(error)")
                }
            }
        }

        try ensureWindows(for: snapshot)
        try ensureTabs(for: snapshot)
        try placeTabs(for: snapshot)
        try retireRemovedTabs(registeredIds: Set(snapshot.tabs.keys))
        try retireRemovedWindows(desiredIds: Set(snapshot.windows.map(\.id)))
        try applySelection(for: snapshot)
        if isShown {
            try showWindows(for: snapshot)
        }
    }

    private func requestDesiredActivation(
        for snapshot: _QtWindowTabGroupSnapshot<Id>
    ) throws {
        guard let activeWindowId = snapshot.activeWindowId else {
            lastActivationTarget = nil
            return
        }
        guard let presentation = windows[activeWindowId],
              let handle = presentation.handle else {
            throw _QtRuntimeFailure(operation: "Qt active window has no native presentation", status: nil)
        }
        let target = NativeWindowIdentity(
            logicalId: presentation.logicalId,
            token: presentation.token,
            generation: presentation.generation
        )
        guard lastActivationTarget != target else { return }
        let status = UltraQtTabRuntime.windowRequestActivation(handle)
        guard status == UltraQtRuntimeStatus.ok else {
            throw _QtRuntimeFailure(operation: "Qt active window raise/activation request", status: status)
        }
        // This records a submitted platform request, not compositor acceptance.
        lastActivationTarget = target
    }

    private func ensureWindows(for snapshot: _QtWindowTabGroupSnapshot<Id>) throws {
        guard let root else { throw _QtRuntimeFailure(operation: "Qt tab root missing", status: nil) }
        for window in snapshot.windows where windows[window.id] == nil {
            guard let token = _QtWindowTabRuntimeTokenSource.allocate() else {
                throw _QtRuntimeFailure(operation: "Qt tab window token space exhausted", status: nil)
            }
            let generation = nextGeneration(windowGenerationById[window.id] ?? 0)
            windowGenerationById[window.id] = generation
            let result = UltraQtTabRuntime.windowCreate(
                root: root,
                windowToken: token,
                windowGeneration: generation
            )
            guard result.status == UltraQtRuntimeStatus.ok, let handle = result.handle else {
                throw _QtRuntimeFailure(operation: "Qt tab window creation", status: result.status)
            }
            windows[window.id] = WindowPresentation(
                logicalId: window.id,
                token: token,
                generation: generation,
                handle: handle
            )
        }
    }

    private func ensureTabs(for snapshot: _QtWindowTabGroupSnapshot<Id>) throws {
        guard let root else { throw _QtRuntimeFailure(operation: "Qt tab root missing", status: nil) }
        for (tabId, tab) in snapshot.tabs {
            if let existing = tabs[tabId] {
                let title = tab.titleValue ?? ""
                if existing.title != title {
                    let status = UltraQtTabRuntime.tabSetTitle(existing.handle, title: title)
                    guard status == UltraQtRuntimeStatus.ok else {
                        throw _QtRuntimeFailure(operation: "Qt tab title update", status: status)
                    }
                    existing.title = title
                }
                continue
            }

            guard let token = _QtWindowTabRuntimeTokenSource.allocate() else {
                throw _QtRuntimeFailure(operation: "Qt tab token space exhausted", status: nil)
            }
            let generation = nextGeneration(tabGenerationById[tabId] ?? 0)
            tabGenerationById[tabId] = generation
            let result = UltraQtTabRuntime.tabCreate(
                root: root,
                tabToken: token,
                tabGeneration: generation,
                title: tab.titleValue ?? ""
            )
            guard result.status == UltraQtRuntimeStatus.ok, let handle = result.handle else {
                throw _QtRuntimeFailure(operation: "Qt tab page creation", status: result.status)
            }
            tabs[tabId] = TabPresentation(
                logicalId: tabId,
                token: token,
                generation: generation,
                title: tab.titleValue ?? "",
                handle: handle
            )
        }
    }

    private func placeTabs(for snapshot: _QtWindowTabGroupSnapshot<Id>) throws {
        var desiredWindowByTab: [AnyHashable: UUID] = [:]
        for window in snapshot.windows {
            for tabId in window.tabIds {
                desiredWindowByTab[tabId] = window.id
            }
        }

        for presentation in windows.values {
            let count = UltraQtTabRuntime.windowTabCount(presentation.handle)
            guard count.status == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(operation: "Qt tab window count", status: count.status)
            }
            guard count.count > 0 else { continue }
            var index = count.count - 1
            while index >= 0 {
                guard let attachedTab = tabAt(index: index, in: presentation) else {
                    throw _QtRuntimeFailure(operation: "Qt tab native order did not resolve", status: UltraQtRuntimeStatus.invalidArgument)
                }
                if desiredWindowByTab[attachedTab.logicalId] != presentation.logicalId {
                    let status = UltraQtTabRuntime.windowRemove(presentation.handle, tab: attachedTab.handle)
                    guard status == UltraQtRuntimeStatus.ok else {
                        throw _QtRuntimeFailure(operation: "Qt tab detach for reconciliation", status: status)
                    }
                }
                index -= 1
            }
        }

        for window in snapshot.windows {
            guard let presentation = windows[window.id] else {
                throw _QtRuntimeFailure(operation: "Qt desired window has no native presentation", status: nil)
            }
            for (desiredIndex, tabId) in window.tabIds.enumerated() {
                guard let tab = tabs[tabId] else {
                    throw _QtRuntimeFailure(operation: "Qt desired tab has no native page", status: nil)
                }
                if tabIsAttached(to: presentation, tab: tab) {
                    let currentIndex = nativeIndex(of: tab, in: presentation)
                    if currentIndex >= 0, currentIndex != desiredIndex {
                        let moveStatus = UltraQtTabRuntime.windowMove(
                            presentation.handle,
                            from: Int32(currentIndex),
                            to: Int32(desiredIndex)
                        )
                        guard moveStatus == UltraQtRuntimeStatus.ok else {
                            throw _QtRuntimeFailure(operation: "Qt tab order reconciliation", status: moveStatus)
                        }
                    }
                } else {
                    let insertStatus = UltraQtTabRuntime.windowInsert(
                        presentation.handle,
                        tab: tab.handle,
                        at: Int32(desiredIndex)
                    )
                    guard insertStatus == UltraQtRuntimeStatus.ok else {
                        throw _QtRuntimeFailure(operation: "Qt tab placement reconciliation", status: insertStatus)
                    }
                }
            }
        }
    }

    private func applySelection(for snapshot: _QtWindowTabGroupSnapshot<Id>) throws {
        for window in snapshot.windows {
            guard let presentation = windows[window.id] else {
                throw _QtRuntimeFailure(operation: "Qt selection window missing", status: nil)
            }
            let index: Int32
            if let selectedTabId = window.selectedTabId,
               let position = window.tabIds.firstIndex(of: selectedTabId) {
                index = Int32(position)
            } else {
                index = -1
            }
            let status = UltraQtTabRuntime.windowSetCurrentIndex(presentation.handle, index)
            guard status == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(operation: "Qt selection reconciliation", status: status)
            }
        }
    }

    private func retireRemovedTabs(registeredIds: Set<AnyHashable>) throws {
        let removed = tabs.keys.filter { !registeredIds.contains($0) }
        for id in removed {
            guard let tab = tabs[id] else { continue }
            for presentation in windows.values where tabIsAttached(to: presentation, tab: tab) {
                let removeStatus = UltraQtTabRuntime.windowRemove(presentation.handle, tab: tab.handle)
                guard removeStatus == UltraQtRuntimeStatus.ok else {
                    throw _QtRuntimeFailure(operation: "Qt removed tab detach", status: removeStatus)
                }
            }
            let destroyStatus = UltraQtTabRuntime.tabDestroy(&tab.handle)
            guard destroyStatus == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(operation: "Qt removed tab destruction", status: destroyStatus)
            }
            retiredTabCounts[id, default: 0] += 1
            tabs.removeValue(forKey: id)
        }
    }

    private func retireRemovedWindows(desiredIds: Set<UUID>) throws {
        let removed = windows.keys.filter { !desiredIds.contains($0) }
        for id in removed {
            guard let presentation = windows[id] else { continue }
            let count = UltraQtTabRuntime.windowTabCount(presentation.handle)
            guard count.status == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(operation: "Qt obsolete window tab count", status: count.status)
            }
            guard count.count == 0 else {
                throw _QtRuntimeFailure(operation: "Qt obsolete window still owns native tabs", status: UltraQtRuntimeStatus.widgetsLive)
            }
            let retireStatus = UltraQtTabRuntime.windowRetire(presentation.handle)
            guard retireStatus == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(operation: "Qt obsolete window retirement", status: retireStatus)
            }
            retiredWindowCounts[id, default: 0] += 1
            let destroyStatus = UltraQtTabRuntime.windowDestroy(&presentation.handle)
            guard destroyStatus == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(operation: "Qt obsolete window destruction", status: destroyStatus)
            }
            windows.removeValue(forKey: id)
        }
    }

    private func tabAt(index: Int32, in window: WindowPresentation) -> TabPresentation? {
        guard let handle = window.handle else { return nil }
        let identity = UltraQtTabRuntime.windowTabIdentity(handle, at: index)
        guard identity.status == UltraQtRuntimeStatus.ok else { return nil }
        return tabs.values.first {
            $0.token == identity.token && $0.generation == identity.generation
        }
    }

    private func nativeIndex(of tab: TabPresentation, in window: WindowPresentation) -> Int {
        guard let handle = window.handle else { return -1 }
        let count = UltraQtTabRuntime.windowTabCount(handle)
        guard count.status == UltraQtRuntimeStatus.ok else { return -1 }
        for index in 0..<count.count {
            let identity = UltraQtTabRuntime.windowTabIdentity(handle, at: index)
            guard identity.status == UltraQtRuntimeStatus.ok else { return -1 }
            if identity.token == tab.token && identity.generation == tab.generation {
                return Int(index)
            }
        }
        return -1
    }

    private func tabIsAttached(to window: WindowPresentation, tab: TabPresentation) -> Bool {
        guard let tabHandle = tab.handle else { return false }
        let attached = UltraQtTabRuntime.tabIsAttached(tabHandle)
        guard attached.status == UltraQtRuntimeStatus.ok, attached.isAttached else { return false }
        // Attachment is root-local; actual window ownership is verified by the page order.
        return nativeIndex(of: tab, in: window) >= 0
    }

    private func nextGeneration(_ current: UInt64) -> UInt64 {
        precondition(current < UInt64.max, "Qt WindowTabGroup generation space exhausted")
        return current + 1
    }

    private func advanceDesiredGeneration() {
        precondition(desiredGeneration < UInt64.max, "Qt WindowTabGroup desired generation space exhausted")
        desiredGeneration += 1
    }
}

#endif
