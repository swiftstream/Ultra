#if os(Linux) && ULTRA_QT_BACKEND

import Foundation
import Glibc
import UltraQtRuntime

@MainActor
private enum _QtAppBuilderRootKind: Equatable {
    case windows
    case windowTabGroups
}

@MainActor
private final class _QtAppBuilderRootLifecycle {
    private(set) var rootsById: [AnyHashable: AppBuilderItem] = [:]
    private(set) var emptyRoot: AppBuilderItem?

    var retainedRootCount: Int {
        rootsById.count + (emptyRoot == nil ? 0 : 1)
    }

    func reconcile(
        snapshot: _AppBuilderForEachSnapshot,
        isCurrent: @escaping () -> Bool,
        install: (AppBuilderItem, @escaping () -> Bool) throws -> Void,
        retire: (AppBuilderItem) throws -> Void
    ) throws {
        guard isCurrent() else { return }
        let nextRootIds = Set(snapshot.entries.map(\.id))

        if let emptyRoot, !snapshot.entries.isEmpty {
            guard isCurrent() else { return }
            try retire(emptyRoot)
            self.emptyRoot = nil
            guard isCurrent() else { return }
        }

        for (id, root) in Array(rootsById) where !nextRootIds.contains(id) {
            guard isCurrent() else { return }
            try retire(root)
            rootsById.removeValue(forKey: id)
            guard isCurrent() else { return }
        }

        for entry in snapshot.entries {
            guard isCurrent() else { return }
            if let existingRoot = rootsById[entry.id],
               !_qtAppBuilderRootsHaveSameIdentity(existingRoot, entry.root) {
                try retire(existingRoot)
                rootsById.removeValue(forKey: entry.id)
                guard isCurrent() else { return }
            }
            guard rootsById[entry.id] == nil else { continue }
            rootsById[entry.id] = entry.root
            try install(entry.root, isCurrent)
            guard isCurrent() else { return }
        }

        if snapshot.entries.isEmpty, emptyRoot == nil, let nextEmptyRoot = snapshot.emptyRoot {
            guard isCurrent() else { return }
            emptyRoot = nextEmptyRoot
            try install(nextEmptyRoot, isCurrent)
            guard isCurrent() else { return }
        }
    }

    func clear(retire: (AppBuilderItem) throws -> Void) throws {
        for (id, root) in Array(rootsById) {
            try retire(root)
            rootsById.removeValue(forKey: id)
        }
        if let emptyRoot {
            try retire(emptyRoot)
            self.emptyRoot = nil
        }
    }
}

@MainActor
private func _qtAppBuilderRootsHaveSameIdentity(_ lhs: AppBuilderItem, _ rhs: AppBuilderItem) -> Bool {
    return switch (lhs, rhs) {
    case (.none, .none):
        true
    case let (.windows(left), .windows(right)):
        left.count == right.count && zip(left, right).allSatisfy { pair in pair.0 === pair.1 }
    case let (.windowTabGroup(left), .windowTabGroup(right)):
        left === right
    case let (.dynamicForEach(left), .dynamicForEach(right)):
        left === right
    case let (.items(left), .items(right)):
        left.count == right.count
            && zip(left, right).allSatisfy { pair in
                _qtAppBuilderRootsHaveSameIdentity(pair.0, pair.1)
            }
    default:
        false
    }
}

@MainActor
open class App {
    public required init() {}

    @AppBuilder
    open var body: AppBuilderContent { Window() }

    nonisolated public class func main() {
        MainActor.preconditionIsolated()
        MainActor.assumeIsolated {
            let app = Self.init()
            let exitCode = app.run()
            if exitCode != 0 {
                exit(exitCode)
            }
        }
    }

    @MainActor
    private final class DynamicAppRoots {
        struct PendingSnapshot {
            let revision: UInt64
            let snapshot: _AppBuilderForEachSnapshot
        }

        let collection: any _AppBuilderForEachRuntime
        let lifecycle = _QtAppBuilderRootLifecycle()
        let generation: UUID
        var reconciliationRevision: UInt64 = 0
        var listenerStopped = false
        var isReconciling = false
        var pendingSnapshot: PendingSnapshot?

        init(collection: any _AppBuilderForEachRuntime, generation: UUID) {
            self.collection = collection
            self.generation = generation
        }
    }

    package struct _QtAppBuilderRootsSnapshotForTesting {
        package let windowCount: Int
        package let windowTabGroupCount: Int
        package let dynamicCollectionCount: Int
        package let rootKind: String?
        package let materializedWindowCount: Int
    }

    package struct _QtDynamicAppRootsSnapshotForTesting {
        package let collectionId: ObjectIdentifier
        package let generation: UUID
        package let reconciliationRevision: UInt64
        package let listenerStopped: Bool
        package let retainedRootCount: Int
    }

    private var didRun = false
    private var retainedWindows: [Window] = []
    private var retainedWindowTabGroups: [any _QtWindowTabGroupRuntimeBinding] = []
    private var rootKind: _QtAppBuilderRootKind?
    private var dynamicAppRoots: [ObjectIdentifier: DynamicAppRoots] = [:]
    private var dynamicRootItemForShutdown: AppBuilderItem?
    private var appBuilderRuntimeFailure: Error?
    private var isExecutingApplication = false
    private var groupTeardownAttemptsForTesting: [ObjectIdentifier: Int] = [:]

    package var _beforeExecForTesting: (() -> Void)?
    package var _afterExecForTesting: (() -> Void)?
    package var _qtAppBuilderLifecycleEventForTesting:
        ((String, ObjectIdentifier?, _QtAppBuilderRootsSnapshotForTesting) -> Void)?
    package var _qtBeforeAppDestroyForTesting: ((_QtAppBuilderRootsSnapshotForTesting) -> Void)?

    package var _materializedQtWindowCountForTesting: Int {
        retainedWindows.count
    }

    package var _materializedQtWindowTabGroupCountForTesting: Int {
        retainedWindowTabGroups.count
    }

    package var _materializedQtTabWindowCountForTesting: Int {
        retainedWindowTabGroups.reduce(0) { $0 + $1._qtMaterializedWindowCount }
    }

    package var _qtAppBuilderRootsSnapshotForTesting: _QtAppBuilderRootsSnapshotForTesting {
        makeRootsSnapshotForTesting()
    }

    package func _qtDynamicAppRootsSnapshotForTesting(
        for collectionId: ObjectIdentifier
    ) -> _QtDynamicAppRootsSnapshotForTesting? {
        guard let state = dynamicAppRoots[collectionId] else { return nil }
        return _QtDynamicAppRootsSnapshotForTesting(
            collectionId: collectionId,
            generation: state.generation,
            reconciliationRevision: state.reconciliationRevision,
            listenerStopped: state.listenerStopped,
            retainedRootCount: state.lifecycle.retainedRootCount
        )
    }

    package func _qtDynamicRootGenerationForTesting(for collectionId: ObjectIdentifier) -> UUID? {
        guard let state = dynamicAppRoots[collectionId], !state.listenerStopped else { return nil }
        return state.generation
    }

    package func _qtGroupTeardownAttemptsForTesting(for groupId: ObjectIdentifier) -> Int {
        groupTeardownAttemptsForTesting[groupId, default: 0]
    }

    package func run() -> Int32 {
        precondition(!didRun, "Ultra Qt App can run only once per process")
        didRun = true

        let root = body.appBuilderContent._qtRoot()
        switch root {
        case .windows(let windows):
            retainedWindows = windows
        case .windowTabGroups(let groups):
            retainedWindowTabGroups = groups.compactMap { $0 as? any _QtWindowTabGroupRuntimeBinding }
            guard retainedWindowTabGroups.count == groups.count else {
                preconditionFailure("Qt AppBuilder received a WindowTabGroup without the Qt runtime binding")
            }
        case .dynamicRoots(let item):
            dynamicRootItemForShutdown = item
        case .invalid(let message):
            preconditionFailure(message)
        }

        let createStatus = UltraQtRuntimeFoundation.appCreate()
        guard createStatus == UltraQtRuntimeStatus.ok else {
            preconditionFailure(
                "Ultra Qt QApplication creation failed with UltraQtRuntime status \(createStatus)"
            )
        }

        do {
            if let dynamicRootItemForShutdown {
                try installAppBuilderItem(dynamicRootItemForShutdown)
                if let appBuilderRuntimeFailure { throw appBuilderRuntimeFailure }
            } else {
                for window in retainedWindows {
                    try window._installQtWindow()
                }
                for group in retainedWindowTabGroups {
                    try group._qtInstallRuntime()
                }
                for window in retainedWindows {
                    try window._showQtWindow()
                }
                for group in retainedWindowTabGroups {
                    try group._qtShowRuntime()
                }
            }

            let hasNativeWindows = !retainedWindows.isEmpty
                || retainedWindowTabGroups.contains { $0._qtMaterializedWindowCount > 0 }
            if hasNativeWindows {
                _beforeExecForTesting?()
            } else {
                let quitStatus = UltraQtRuntimeFoundation.appRequestQuit()
                guard quitStatus == UltraQtRuntimeStatus.ok else {
                    throw _QtRuntimeFailure(
                        operation: "Ultra Qt zero-window queued quit",
                        status: quitStatus
                    )
                }
            }

            isExecutingApplication = true
            let execution = UltraQtRuntimeFoundation.appExec()
            isExecutingApplication = false
            guard execution.status == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(
                    operation: "Ultra Qt QApplication::exec",
                    status: execution.status
                )
            }
            _afterExecForTesting?()
            if let appBuilderRuntimeFailure { throw appBuilderRuntimeFailure }

            let teardownFailures = teardownRetainedRoots()
            guard teardownFailures.isEmpty else {
                preconditionFailure(
                    "Ultra Qt root teardown failed; QApplication remains live: "
                        + teardownFailures.joined(separator: "; ")
                )
            }

            _qtBeforeAppDestroyForTesting?(makeRootsSnapshotForTesting())
            let destroyStatus = UltraQtRuntimeFoundation.appDestroy()
            guard destroyStatus == UltraQtRuntimeStatus.ok else {
                preconditionFailure(
                    "Ultra Qt QApplication destruction failed with UltraQtRuntime status \(destroyStatus)"
                )
            }
            return execution.exitCode
        } catch {
            isExecutingApplication = false
            let originalFailure = String(describing: error)
            let teardownFailures = teardownRetainedRoots()
            guard teardownFailures.isEmpty else {
                preconditionFailure(
                    "Ultra Qt App failed: \(originalFailure). Rollback also failed; "
                        + "QApplication was retained to avoid destroying it with live QWidget handles: "
                        + teardownFailures.joined(separator: "; ")
                )
            }

            _qtBeforeAppDestroyForTesting?(makeRootsSnapshotForTesting())
            let destroyStatus = UltraQtRuntimeFoundation.appDestroy()
            preconditionFailure(
                "Ultra Qt App failed: \(originalFailure). Rollback completed; "
                    + "appDestroy status was \(destroyStatus)"
            )
        }
    }

    private func installAppBuilderItem(
        _ item: AppBuilderItem,
        whileOwned isOwned: () -> Bool = { true }
    ) throws {
        guard isOwned(), appBuilderRuntimeFailure == nil else { return }
        switch item {
        case .none:
            break
        case .windows(let windows):
            guard !windows.isEmpty else { break }
            try reserveRootKind(.windows)
            for window in windows {
                guard isOwned(), appBuilderRuntimeFailure == nil else { return }
                if !retainedWindows.contains(where: { $0 === window }) {
                    retainedWindows.append(window)
                }
                try window._installQtWindow()
                guard isOwned(), appBuilderRuntimeFailure == nil else { return }
                try window._showQtWindow()
                recordLifecycleEvent("windowInstalled", identity: ObjectIdentifier(window))
            }
        case .windowTabGroup(let root):
            try reserveRootKind(.windowTabGroups)
            guard let group = root as? any _QtWindowTabGroupRuntimeBinding else {
                throw _QtRuntimeFailure(
                    operation: "Qt AppBuilder WindowTabGroup root has no Qt runtime binding",
                    status: nil
                )
            }
            if !retainedWindowTabGroups.contains(where: { $0 === group }) {
                retainedWindowTabGroups.append(group)
            }
            try group._qtInstallRuntime()
            guard isOwned(), appBuilderRuntimeFailure == nil else { return }
            try group._qtShowRuntime()
            recordLifecycleEvent("windowTabGroupInstalled", identity: ObjectIdentifier(group))
        case .dynamicForEach(let collection):
            installDynamicAppRoots(collection, whileOwned: isOwned)
        case .items(let values):
            for value in values {
                guard isOwned(), appBuilderRuntimeFailure == nil else { return }
                try installAppBuilderItem(value, whileOwned: isOwned)
            }
        }
    }

    private func installDynamicAppRoots(
        _ collection: _AnyAppBuilderForEach,
        whileOwned isOwned: () -> Bool
    ) {
        guard isOwned(), appBuilderRuntimeFailure == nil else { return }
        guard let collection = collection as? any _AppBuilderForEachRuntime else {
            recordAppBuilderFailure(
                _QtRuntimeFailure(
                    operation: "Qt AppBuilder ForEach has no runtime implementation",
                    status: nil
                )
            )
            return
        }
        let key = ObjectIdentifier(collection)
        guard dynamicAppRoots[key] == nil else { return }
        let state = DynamicAppRoots(collection: collection, generation: UUID())
        dynamicAppRoots[key] = state
        collection.start { [weak self, weak collection] snapshot in
            guard let self, let collection else { return }
            self.reconcileDynamicAppRoots(
                collection,
                state: state,
                snapshot: snapshot
            )
        }
    }

    private func reconcileDynamicAppRoots(
        _ collection: any _AppBuilderForEachRuntime,
        state: DynamicAppRoots,
        snapshot: _AppBuilderForEachSnapshot
    ) {
        let key = ObjectIdentifier(collection)
        guard let current = dynamicAppRoots[key],
              current === state,
              current.collection === collection,
              !current.listenerStopped,
              current.generation == state.generation,
              appBuilderRuntimeFailure == nil else { return }

        precondition(
            state.reconciliationRevision < .max,
            "Qt AppBuilder dynamic root reconciliation revision exhausted"
        )
        state.reconciliationRevision += 1
        let revision = state.reconciliationRevision
        state.pendingSnapshot = .init(revision: revision, snapshot: snapshot)
        guard !state.isReconciling else { return }

        state.isReconciling = true
        defer { state.isReconciling = false }
        while let pending = state.pendingSnapshot {
            state.pendingSnapshot = nil
            guard let current = dynamicAppRoots[key],
                  current === state,
                  current.collection === collection,
                  current.generation == state.generation,
                  !current.listenerStopped,
                  appBuilderRuntimeFailure == nil else { return }

            let isCurrent: () -> Bool = { [weak self, weak collection] in
                guard let self,
                      let collection,
                      let active = self.dynamicAppRoots[key] else { return false }
                return active === state
                    && active.collection === collection
                    && active.generation == state.generation
                    && active.reconciliationRevision == pending.revision
                    && !active.listenerStopped
                    && self.appBuilderRuntimeFailure == nil
            }

            do {
                try state.lifecycle.reconcile(
                    snapshot: pending.snapshot,
                    isCurrent: isCurrent,
                    install: { [weak self] root, isOwned in
                        guard let self, isOwned() else { return }
                        try self.installAppBuilderItem(root, whileOwned: isOwned)
                    },
                    retire: { [weak self] root in
                        guard let self else { return }
                        try self.releaseAppBuilderRoot(root)
                    }
                )
            } catch {
                state.pendingSnapshot = nil
                recordAppBuilderFailure(error)
                return
            }
        }
    }

    private func releaseAppBuilderRoot(_ item: AppBuilderItem) throws {
        switch item {
        case .none:
            break
        case .windows(let windows):
            for window in windows.reversed() where retainedWindows.contains(where: { $0 === window }) {
                recordLifecycleEvent("windowTeardownStarted", identity: ObjectIdentifier(window))
                let status = window._teardownQtWindow()
                guard status == UltraQtRuntimeStatus.ok else {
                    throw _QtRuntimeFailure(operation: "Qt AppBuilder Window teardown", status: status)
                }
                retainedWindows.removeAll { $0 === window }
                updateRootKindAfterRetirement()
                recordLifecycleEvent("windowRetired", identity: ObjectIdentifier(window))
            }
        case .windowTabGroup(let root):
            guard let group = root as? any _QtWindowTabGroupRuntimeBinding else { break }
            let identity = ObjectIdentifier(group)
            groupTeardownAttemptsForTesting[identity, default: 0] += 1
            recordLifecycleEvent("windowTabGroupTeardownStarted", identity: identity)
            let status = group._qtTeardownRuntime()
            guard status == UltraQtRuntimeStatus.ok else {
                throw _QtRuntimeFailure(operation: "Qt AppBuilder WindowTabGroup teardown", status: status)
            }
            retainedWindowTabGroups.removeAll { $0 === group }
            updateRootKindAfterRetirement()
            recordLifecycleEvent("windowTabGroupRetired", identity: identity)
        case .dynamicForEach(let value):
            guard let collection = value as? any _AppBuilderForEachRuntime else { break }
            let key = ObjectIdentifier(collection)
            guard let state = dynamicAppRoots[key], state.collection === collection else { break }
            stopDynamicAppBuilderCollection(state, key: key)
            try state.lifecycle.clear(retire: releaseAppBuilderRoot)
            dynamicAppRoots.removeValue(forKey: key)
            recordLifecycleEvent("dynamicCollectionRetired", identity: key)
        case .items(let values):
            for value in values.reversed() {
                try releaseAppBuilderRoot(value)
            }
        }
    }

    private func stopDynamicAppBuilderCollection(_ state: DynamicAppRoots, key: ObjectIdentifier) {
        guard !state.listenerStopped else { return }
        state.listenerStopped = true
        state.pendingSnapshot = nil
        state.collection.stop()
        recordLifecycleEvent("dynamicCollectionStopped", identity: key)
    }

    private func stopAllDynamicAppBuilderCollections() {
        let states = Array(dynamicAppRoots)
        for (_, state) in states {
            state.listenerStopped = true
            state.pendingSnapshot = nil
        }
        for (key, state) in states {
            state.collection.stop()
            recordLifecycleEvent("dynamicCollectionStopped", identity: key)
        }
    }

    private func recordAppBuilderFailure(_ error: Error) {
        guard appBuilderRuntimeFailure == nil else { return }
        appBuilderRuntimeFailure = error
        guard isExecutingApplication else { return }
        let status = UltraQtRuntimeFoundation.appRequestQuit()
        if status != UltraQtRuntimeStatus.ok && status != UltraQtRuntimeStatus.alreadyDestroyed {
            appBuilderRuntimeFailure = _QtRuntimeFailure(
                operation: "Qt AppBuilder failure quit request (original: \(error))",
                status: status
            )
        }
    }

    private func reserveRootKind(_ kind: _QtAppBuilderRootKind) throws {
        if let rootKind, rootKind != kind {
            throw _QtRuntimeFailure(
                operation: "Qt AppBuilder cannot mix Window roots with WindowTabGroup roots",
                status: nil
            )
        }
        rootKind = kind
    }

    private func updateRootKindAfterRetirement() {
        if retainedWindows.isEmpty && retainedWindowTabGroups.isEmpty {
            rootKind = nil
        }
    }

    private func teardownRetainedRoots() -> [String] {
        var failures: [String] = []
        stopAllDynamicAppBuilderCollections()

        if let dynamicRootItemForShutdown {
            do {
                try releaseAppBuilderRoot(dynamicRootItemForShutdown)
                self.dynamicRootItemForShutdown = nil
            } catch {
                failures.append("Dynamic AppBuilder root teardown failed: \(error)")
                return failures
            }
        }

        for (key, state) in Array(dynamicAppRoots) {
            do {
                try state.lifecycle.clear(retire: releaseAppBuilderRoot)
                dynamicAppRoots.removeValue(forKey: key)
            } catch {
                failures.append("Dynamic AppBuilder collection teardown failed: \(error)")
                return failures
            }
        }

        var seenGroups: Set<ObjectIdentifier> = []
        for group in retainedWindowTabGroups.reversed() {
            let identity = ObjectIdentifier(group)
            guard seenGroups.insert(identity).inserted else { continue }
            groupTeardownAttemptsForTesting[identity, default: 0] += 1
            recordLifecycleEvent("windowTabGroupTeardownStarted", identity: identity)
            let status = group._qtTeardownRuntime()
            if status == UltraQtRuntimeStatus.ok {
                retainedWindowTabGroups.removeAll { $0 === group }
                updateRootKindAfterRetirement()
                recordLifecycleEvent("windowTabGroupRetired", identity: identity)
            } else {
                failures.append("WindowTabGroup teardown returned UltraQtRuntime status \(status)")
            }
        }

        var seenWindows: Set<ObjectIdentifier> = []
        for window in retainedWindows.reversed() {
            let identity = ObjectIdentifier(window)
            guard seenWindows.insert(identity).inserted else { continue }
            recordLifecycleEvent("windowTeardownStarted", identity: identity)
            let status = window._teardownQtWindow()
            if status == UltraQtRuntimeStatus.ok {
                retainedWindows.removeAll { $0 === window }
                updateRootKindAfterRetirement()
                recordLifecycleEvent("windowRetired", identity: identity)
            } else {
                failures.append("Window teardown returned UltraQtRuntime status \(status)")
            }
        }

        if failures.isEmpty {
            dynamicAppRoots.removeAll(keepingCapacity: false)
            updateRootKindAfterRetirement()
        }
        return failures
    }

    private func makeRootsSnapshotForTesting() -> _QtAppBuilderRootsSnapshotForTesting {
        _QtAppBuilderRootsSnapshotForTesting(
            windowCount: retainedWindows.count,
            windowTabGroupCount: retainedWindowTabGroups.count,
            dynamicCollectionCount: dynamicAppRoots.count,
            rootKind: rootKind.map { kind in
                switch kind {
                case .windows: "windows"
                case .windowTabGroups: "windowTabGroups"
                }
            },
            materializedWindowCount: retainedWindows.count
                + retainedWindowTabGroups.reduce(0) { $0 + $1._qtMaterializedWindowCount }
        )
    }

    private func recordLifecycleEvent(_ event: String, identity: ObjectIdentifier?) {
        _qtAppBuilderLifecycleEventForTesting?(event, identity, makeRootsSnapshotForTesting())
    }
}

#endif
