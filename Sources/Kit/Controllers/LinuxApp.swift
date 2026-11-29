#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import Glibc
import UltraGTK

@MainActor
private final class _GTKAppBuilderRootLifecycle {
    private var rootsById: [AnyHashable: AppBuilderItem] = [:]
    private var emptyRoot: AppBuilderItem?

    func reconcile(
        snapshot: _AppBuilderForEachSnapshot,
        isCurrent: @escaping () -> Bool,
        install: (AppBuilderItem, @escaping () -> Bool) -> Void,
        retire: (AppBuilderItem) -> Void
    ) {
        guard isCurrent() else { return }
        let nextRootIds = Set(snapshot.entries.map(\.id))

        if let emptyRoot, !snapshot.entries.isEmpty {
            self.emptyRoot = nil
            retire(emptyRoot)
            guard isCurrent() else { return }
        }

        for (id, root) in Array(rootsById) where !nextRootIds.contains(id) {
            rootsById.removeValue(forKey: id)
            retire(root)
            guard isCurrent() else { return }
        }

        for entry in snapshot.entries {
            guard isCurrent() else { return }
            guard rootsById[entry.id] == nil else { continue }
            rootsById[entry.id] = entry.root
            install(entry.root, isCurrent)
            guard isCurrent() else { return }
        }

        if snapshot.entries.isEmpty, emptyRoot == nil, let nextEmptyRoot = snapshot.emptyRoot {
            guard isCurrent() else { return }
            emptyRoot = nextEmptyRoot
            install(nextEmptyRoot, isCurrent)
            guard isCurrent() else { return }
        }
    }

    func clear(release: (AppBuilderItem) -> Void) {
        let roots = Array(rootsById.values)
        let emptyRoot = self.emptyRoot
        rootsById.removeAll(keepingCapacity: false)
        self.emptyRoot = nil

        roots.forEach(release)
        if let emptyRoot { release(emptyRoot) }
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
            let status = app.run()
            if status != 0 {
                exit(status)
            }
        }
    }

    private var activeApplication: GTKApplication?
    private var retainedWindows: [Window] = []
    private var retainedWindowTabGroups: [any _GTKWindowTabGroupRuntimeBinding] = []
    private enum RootKind: Equatable { case windows, windowTabGroups }
    @MainActor
    private final class DynamicAppRoots {
        let collection: any _AppBuilderForEachRuntime
        let lifecycle: _GTKAppBuilderRootLifecycle
        let generation: UUID
        var reconciliationRevision: UInt64 = 0
        var listenerStopped = false

        init(collection: any _AppBuilderForEachRuntime, generation: UUID) {
            self.collection = collection
            self.lifecycle = _GTKAppBuilderRootLifecycle()
            self.generation = generation
        }
    }
    private var rootKind: RootKind?
    private var dynamicAppRoots: [ObjectIdentifier: DynamicAppRoots] = [:]
    private var dynamicRootItemForShutdown: AppBuilderItem?
    private var didMaterializeWindows = false

    package struct _GTKAppBuilderRootsSnapshotForTesting {
        package let windowCount: Int
        package let windowTabGroupCount: Int
        package let dynamicCollectionCount: Int
        package let rootKind: String?
    }

    package var _appBuilderRootsSnapshotForTesting: _GTKAppBuilderRootsSnapshotForTesting {
        _GTKAppBuilderRootsSnapshotForTesting(
            windowCount: retainedWindows.count,
            windowTabGroupCount: retainedWindowTabGroups.count,
            dynamicCollectionCount: dynamicAppRoots.count,
            rootKind: rootKind.map { kind in
                switch kind {
                case .windows: "windows"
                case .windowTabGroups: "windowTabGroups"
                }
            }
        )
    }

    package func _gtkDynamicRootGenerationForTesting(for collectionId: ObjectIdentifier) -> UUID? {
        guard let state = dynamicAppRoots[collectionId], !state.listenerStopped else { return nil }
        return state.generation
    }

    package var _didInstallGTKAppBuilderRootsForTesting: ((GTKApplication) -> Void)?
    package var _didStopGTKDynamicCollectionForTesting: ((ObjectIdentifier) -> Void)?

    package func run() -> Int32 {
        let application = GTKApplication()
        activeApplication = application
        _ = application.onActivate { [weak self] application in
            guard let self, !self.didMaterializeWindows else { return }
            self.didMaterializeWindows = true

            switch self.body.appBuilderContent._gtkRoot() {
            case .invalid(let reason):
                preconditionFailure(reason)
            case .windows(let windows):
                self.retainedWindows = windows
                for window in windows {
                    let nativeWindow = application.makeWindow()
                    window._installGTKHierarchy(
                        into: nativeWindow,
                        runtime: application.runtime
                    )
                    nativeWindow.present()
                }
            case .windowTabGroups(let roots):
                let windowTabGroups = roots.map { root -> any _GTKWindowTabGroupRuntimeBinding in
                    guard let group = root as? any _GTKWindowTabGroupRuntimeBinding else {
                        preconditionFailure("GTK AppBuilder WindowTabGroup root has no GTK runtime binding")
                    }
                    return group
                }
                self.retainedWindowTabGroups = windowTabGroups
                windowTabGroups.forEach {
                    $0._bindGTKRuntime(to: application)
                    $0.activate()
                }
            case .dynamicRoots(let item):
                self.dynamicRootItemForShutdown = item
                self.installAppBuilderItem(item, application: application)
            }
            self._didInstallGTKAppBuilderRootsForTesting?(application)
        }

        let status = application.run()
        for key in Array(dynamicAppRoots.keys) {
            stopDynamicAppBuilderCollection(for: key)
        }
        if let dynamicRootItemForShutdown {
            releaseAppBuilderRoot(dynamicRootItemForShutdown)
            self.dynamicRootItemForShutdown = nil
        }
        for key in Array(dynamicAppRoots.keys) {
            releaseRemainingDynamicAppBuilderRoots(for: key)
        }
        retainedWindowTabGroups.reversed().forEach { $0._teardownGTKRuntime() }
        retainedWindowTabGroups.removeAll(keepingCapacity: false)
        retainedWindows.forEach { $0._deactivateGTKRoot() }
        retainedWindows.removeAll(keepingCapacity: false)
        rootKind = nil
        didMaterializeWindows = false
        activeApplication = nil
        _didInstallGTKAppBuilderRootsForTesting = nil
        _didStopGTKDynamicCollectionForTesting = nil
        return status
    }

    package var _materializedGTKWindowCount: Int {
        retainedWindows.count + retainedWindowTabGroups.reduce(0) {
            $0 + $1._gtkMaterializedWindowCount
        }
    }

    package var _retainsGTKWindowTabGroupRoot: Bool {
        !retainedWindowTabGroups.isEmpty
    }

    package func _quit() {
        activeApplication?.quit()
    }

    private func installAppBuilderItem(
        _ item: AppBuilderItem,
        application: GTKApplication,
        whileOwned isOwned: () -> Bool = { true }
    ) {
        guard isOwned() else { return }
        switch item {
        case .none:
            break
        case .windows(let windows):
            guard !windows.isEmpty else { break }
            reserveRootKind(.windows)
            for window in windows {
                guard isOwned() else { return }
                retainedWindows.append(window)
                let nativeWindow = application.makeWindow()
                window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)
                guard isOwned() else { return }
                nativeWindow.present()
            }
        case .windowTabGroup(let root):
            reserveRootKind(.windowTabGroups)
            guard let group = root as? any _GTKWindowTabGroupRuntimeBinding else {
                preconditionFailure("GTK AppBuilder WindowTabGroup root has no GTK runtime binding")
            }
            retainedWindowTabGroups.append(group)
            group._bindGTKRuntime(to: application)
            guard isOwned() else { return }
            group.activate()
            guard isOwned() else { return }
        case .dynamicForEach(let collection):
            installDynamicAppRoots(collection, application: application, whileOwned: isOwned)
        case .items(let values):
            for value in values {
                guard isOwned() else { return }
                installAppBuilderItem(value, application: application, whileOwned: isOwned)
            }
        }
    }

    private func installDynamicAppRoots(
        _ collection: _AnyAppBuilderForEach,
        application: GTKApplication,
        whileOwned isOwned: () -> Bool
    ) {
        guard isOwned() else { return }
        guard let collection = collection as? any _AppBuilderForEachRuntime else {
            preconditionFailure("GTK AppBuilder ForEach has no runtime implementation")
        }
        let key = ObjectIdentifier(collection)
        guard dynamicAppRoots[key] == nil else { return }
        let generation = UUID()
        let state = DynamicAppRoots(collection: collection, generation: generation)
        dynamicAppRoots[key] = state
        collection.start { [weak self, weak collection] snapshot in
            guard let self, let collection else { return }
            self.reconcileDynamicAppRoots(
                collection,
                generation: generation,
                snapshot: snapshot,
                application: application
            )
        }
    }

    private func reconcileDynamicAppRoots(
        _ collection: any _AppBuilderForEachRuntime,
        generation: UUID,
        snapshot: _AppBuilderForEachSnapshot,
        application: GTKApplication
    ) {
        let key = ObjectIdentifier(collection)
        guard let state = dynamicAppRoots[key],
              state.collection === collection,
              state.generation == generation,
              !state.listenerStopped else { return }
        precondition(state.reconciliationRevision < .max, "Dynamic root reconciliation revision exhausted")
        state.reconciliationRevision += 1
        let revision = state.reconciliationRevision
        let isCurrent: () -> Bool = { [weak self, weak collection] in
            guard let self,
                  let collection,
                  let current = self.dynamicAppRoots[key] else { return false }
            return current === state
                && current.collection === collection
                && current.generation == generation
                && current.reconciliationRevision == revision
                && !current.listenerStopped
        }

        state.lifecycle.reconcile(
            snapshot: snapshot,
            isCurrent: isCurrent,
            install: { [weak self] root, isOwned in
                guard let self, isOwned() else { return }
                self.installAppBuilderItem(root, application: application, whileOwned: isOwned)
            },
            retire: releaseAppBuilderRoot
        )
    }

    private func releaseAppBuilderRoot(_ item: AppBuilderItem) {
        switch item {
        case .none:
            break
        case .windows(let windows):
            retainedWindows.removeAll { window in windows.contains(where: { $0 === window }) }
            windows.forEach { $0._deactivateGTKRoot() }
        case .windowTabGroup(let root):
            guard let group = root as? any _GTKWindowTabGroupRuntimeBinding else { break }
            retainedWindowTabGroups.removeAll { $0 === group }
            group._teardownGTKRuntime()
        case .dynamicForEach(let value):
            guard let collection = value as? any _AppBuilderForEachRuntime else { break }
            let key = ObjectIdentifier(collection)
            guard let state = dynamicAppRoots[key], state.collection === collection else { break }
            dynamicAppRoots.removeValue(forKey: key)
            stopDynamicAppBuilderCollection(state, key: key)
            state.lifecycle.clear(release: releaseAppBuilderRoot)
        case .items(let values):
            values.forEach(releaseAppBuilderRoot)
        }
        if retainedWindows.isEmpty && retainedWindowTabGroups.isEmpty {
            rootKind = nil
        }
    }

    private func stopDynamicAppBuilderCollection(for key: ObjectIdentifier) {
        guard let state = dynamicAppRoots[key] else { return }
        stopDynamicAppBuilderCollection(state, key: key)
    }

    private func stopDynamicAppBuilderCollection(
        _ state: DynamicAppRoots,
        key: ObjectIdentifier
    ) {
        guard !state.listenerStopped else { return }
        state.listenerStopped = true
        state.collection.stop()
        _didStopGTKDynamicCollectionForTesting?(key)
    }

    private func releaseRemainingDynamicAppBuilderRoots(for key: ObjectIdentifier) {
        guard let state = dynamicAppRoots.removeValue(forKey: key) else { return }
        stopDynamicAppBuilderCollection(state, key: key)
        state.lifecycle.clear(release: releaseAppBuilderRoot)
    }

    private func reserveRootKind(_ kind: RootKind) {
        if let rootKind {
            precondition(rootKind == kind, "GTK AppBuilder cannot mix Window roots with WindowTabGroup roots")
        } else {
            rootKind = kind
        }
    }
}

#endif
