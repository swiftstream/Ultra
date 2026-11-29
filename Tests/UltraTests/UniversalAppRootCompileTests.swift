#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

private struct UniversalProbeProject: Identable {
    static var idKey: KeyPath<Self, UUID> { \.id }

    let id: UUID
    let name: String

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

private struct UniversalProbeWorkspace: Identable {
    static var idKey: KeyPath<Self, Int> { \.id }

    let id: Int
    let layout: UState<WindowTabLayout<UUID>>
    let openProjects: State<[UniversalProbeProject]>

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

#if os(macOS)
private struct UniversalProbeNestedWorkspace: Identable {
    static var idKey: KeyPath<Self, Int> { \.id }

    let id: Int
    let openProjects: State<[UniversalProbeProject]>

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}
#endif

private enum UniversalWorkspaceStore {
    static func restore() -> [UniversalProbeWorkspace] {
        [workspace(1), workspace(2)]
    }

    static func workspace(_ id: Int) -> UniversalProbeWorkspace {
        let projects = (0..<4).map { index in
            UniversalProbeProject(id: UUID(), name: "Workspace \(id) project \(index)")
        }
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = WindowTabLayout<UUID>(
            windows: [
                .init(
                    id: firstWindowId,
                    tabIds: [projects[0].id, projects[1].id],
                    selectedTabId: projects[1].id
                ),
                .init(
                    id: secondWindowId,
                    tabIds: [projects[2].id, projects[3].id],
                    selectedTabId: projects[2].id
                )
            ],
            activeWindowId: secondWindowId
        )
        return UniversalProbeWorkspace(
            id: id,
            layout: UState(wrappedValue: layout),
            openProjects: State(wrappedValue: projects)
        )
    }
}

@MainActor
private func universalProbeRoots(
    for workspace: UniversalProbeWorkspace,
    didBuild: ((WindowTabGroup<UUID>) -> Void)? = nil
) -> WindowTabGroup<UUID> {
    let group = WindowTabGroup(workspace.layout) {
        ForEach(workspace.openProjects) { project in
            WindowTab(id: project.id) {
                UView()
            }
            .title(project.name)
        }
    } emptyWindow: { windowId in
        UView()
    }
    didBuild?(group)
    return group
}

#if os(macOS)
@MainActor
private func universalProbeRoot(
    didBuild: ((WindowTabGroup<UUID>) -> Void)? = nil
) -> WindowTabGroup<UUID> {
    let group = WindowTabGroup(WindowTabLayout<UUID>.empty) {}
    didBuild?(group)
    return group
}

@MainActor
private func universalProbeMaterializingGroup(
    for project: UniversalProbeProject,
    onMaterializationEvent: @escaping (WindowTabGroupEvent) -> Void
) -> WindowTabGroup<UUID> {
    let layout = WindowTabLayout<UUID>.singleWindow([project.id])
    return WindowTabGroup(layout) {
        WindowTab(id: project.id) {
            UView()
        }
        .title(project.name)
    }
    .onMaterializationEvent(onMaterializationEvent)
}

@MainActor
private func universalProbeNestedRoot(
    for workspace: UniversalProbeNestedWorkspace,
    didBuildGroup: ((WindowTabGroup<UUID>) -> Void)? = nil,
    didBuildRuntime: ((any _AppBuilderForEachRuntime) -> Void)? = nil
) -> AppBuilderContent {
    let innerCollection = ForEach(workspace.openProjects) { _ in
        universalProbeRoot(didBuild: didBuildGroup)
    } empty: {
        Window {
            UView()
        }
    }
    guard let runtime = innerCollection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime else {
        preconditionFailure("Nested AppBuilder ForEach must expose its runtime")
    }
    didBuildRuntime?(runtime)
    return _AppContent(appBuilderContent: .dynamicForEach(runtime))
}

@MainActor
private func universalProbeReentrantNestedRoot(
    for workspace: UniversalProbeNestedWorkspace,
    onMaterializationEvent: @escaping (WindowTabGroupEvent) -> Void,
    didBuildGroup: ((WindowTabGroup<UUID>) -> Void)? = nil,
    didBuildRuntime: ((any _AppBuilderForEachRuntime) -> Void)? = nil
) -> AppBuilderContent {
    let innerCollection = ForEach(workspace.openProjects) { project in
        let group = universalProbeMaterializingGroup(
            for: project,
            onMaterializationEvent: onMaterializationEvent
        )
        didBuildGroup?(group)
        return group
    } empty: {
        Window {
            UView()
        }
    }
    guard let runtime = innerCollection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime else {
        preconditionFailure("Nested AppBuilder ForEach must expose its runtime")
    }
    didBuildRuntime?(runtime)
    return _AppContent(appBuilderContent: .dynamicForEach(runtime))
}
#endif

#if os(macOS)
@MainActor
private final class UniversalProbeApp: App {
    @State var workspaces: [UniversalProbeWorkspace] = UniversalWorkspaceStore.restore()

    @AppBuilder
    override var body: AppBuilderContent {
        ForEach($workspaces) { workspace in
            universalProbeRoots(for: workspace)
        } empty: {
            Window {
                UView()
            }
        }
    }
}
#endif

@MainActor
final class UniversalAppRootCompileTests: XCTestCase {
#if os(macOS)
    private static let rootBookkeeping = _MacAppBuilderRootBookkeeping()
#endif

    func testUniversalWindowTabGroupAndEmptyWindowInitializerCompile() {
        let firstWindowId = UUID()
        let layout = WindowTabLayout<UUID>.singleWindow([], windowId: firstWindowId)
        let group = WindowTabGroup(layout) {
            WindowTab(id: UUID()) { UView() }
        } emptyWindow: { windowId in
            UView()
        }
        XCTAssertEqual(group.layoutState.wrappedValue.activeWindowId, firstWindowId)

        let stateBoundGroup = WindowTabGroup(UState(wrappedValue: layout)) {
            WindowTab(id: UUID())
        } emptyWindow: { _ in
            UView()
        }
        XCTAssertEqual(stateBoundGroup.layoutState.wrappedValue.windows.map(\.id), [firstWindowId])
    }

    func testRestoredWorkspacePreservesTwoWindowTabIdentityAndSelection() {
        let workspace = UniversalWorkspaceStore.restore()[0]
        XCTAssertEqual(workspace.layout.wrappedValue.windows.count, 2)
        XCTAssertEqual(workspace.layout.wrappedValue.windows.map(\.tabIds), [
            Array(workspace.openProjects.wrappedValue[0...1].map(\.id)),
            Array(workspace.openProjects.wrappedValue[2...3].map(\.id))
        ])
        XCTAssertEqual(
            workspace.layout.wrappedValue.windows.map(\.selectedTabId),
            [workspace.openProjects.wrappedValue[1].id, workspace.openProjects.wrappedValue[2].id]
        )
        XCTAssertEqual(
            workspace.layout.wrappedValue.activeWindowId,
            workspace.layout.wrappedValue.windows[1].id
        )
        let group = universalProbeRoots(for: workspace)
        XCTAssertTrue(group.layoutState === workspace.layout)
    }

#if os(macOS)
    func testDynamicAppBuilderForEachPreservesRootsAndSwitchesWelcomeBranch() {
        let initial = UniversalWorkspaceStore.restore()
        let source = State(wrappedValue: initial)
        let collection = ForEach(source) { workspace in
            universalProbeRoots(for: workspace)
        } empty: {
            Window {
                UView()
            }
        }
        let runtime = try! XCTUnwrap(
            collection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime
        )
        let lifecycle = _MacAppBuilderRootLifecycle()
        var snapshots: [_AppBuilderForEachSnapshot] = []
        var installed: [AppBuilderItem] = []
        var retired: [AppBuilderItem] = []

        runtime.start { snapshot in
            snapshots.append(snapshot)
            lifecycle.reconcile(
                snapshot: snapshot,
                isCurrent: { true },
                install: { root, _ in installed.append(root) },
                retire: { retired.append($0) }
            )
        }
        defer { runtime.stop() }

        func group(in item: AppBuilderItem) -> WindowTabGroup<UUID>? {
            switch item {
            case .windowTabGroups(let groups):
                return groups.first as? WindowTabGroup<UUID>
            case .items(let items):
                return items.lazy.compactMap(group).first
            default:
                return nil
            }
        }

        XCTAssertEqual(snapshots.last?.entries.count, 2)
        let firstRoot = try! XCTUnwrap(group(in: snapshots[0].entries[0].root))
        let secondRoot = try! XCTUnwrap(group(in: snapshots[0].entries[1].root))

        source.wrappedValue = [initial[1], initial[0]]
        XCTAssertTrue(group(in: snapshots.last!.entries[0].root) === secondRoot)
        XCTAssertTrue(group(in: snapshots.last!.entries[1].root) === firstRoot)
        XCTAssertEqual(installed.count, 2)
        XCTAssertTrue(retired.isEmpty)

        let third = UniversalWorkspaceStore.workspace(3)
        source.wrappedValue = [initial[1], initial[0], third]
        XCTAssertEqual(snapshots.last?.entries.count, 3)
        XCTAssertEqual(installed.count, 3)

        source.wrappedValue = [initial[1], third]
        XCTAssertEqual(snapshots.last?.entries.count, 2)
        XCTAssertEqual(retired.count, 1)
        XCTAssertTrue(group(in: retired[0]) === firstRoot)

        source.wrappedValue = []
        XCTAssertEqual(snapshots.last?.entries.count, 0)
        XCTAssertEqual(installed.count, 4)
        XCTAssertEqual(retired.count, 3)
        func containsWindowRoot(_ item: AppBuilderItem) -> Bool {
            switch item {
            case .windows:
                return true
            case .items(let items):
                return items.contains(where: containsWindowRoot)
            default:
                return false
            }
        }
        guard installed.last.map(containsWindowRoot) == true else {
            return XCTFail("The empty AppBuilder branch must install the welcome Window")
        }

        source.wrappedValue = [initial[1]]
        XCTAssertEqual(snapshots.last?.entries.count, 1)
        XCTAssertEqual(installed.count, 5)
        XCTAssertEqual(retired.count, 4)

        source.wrappedValue = []
        XCTAssertEqual(snapshots.last?.entries.count, 0)
        XCTAssertEqual(installed.count, 6)
        XCTAssertEqual(retired.count, 5)
        guard installed.last.map(containsWindowRoot) == true else {
            return XCTFail("The 1-to-0 transition must restore the welcome Window")
        }
    }

    func testAppDynamicRootsReleaseBookkeepingAndSupportReinsertion() throws {
        let app = Self.rootBookkeeping
        let baseline = app._snapshotForTesting
        let initial = UniversalWorkspaceStore.workspace(41)
        let source = State(wrappedValue: [initial])
        var builtGroups: [WindowTabGroup<UUID>] = []
        let collection = ForEach(source) { _ in
            universalProbeRoot(didBuild: { builtGroups.append($0) })
        } empty: {
            Window {
                UView()
            }
        }
        let runtime = try XCTUnwrap(
            collection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime
        )
        let root = AppBuilderItem.dynamicForEach(runtime)
        app._installForTesting(root)
        defer {
            app._releaseForTesting(root)
        }

        let firstGroup = try XCTUnwrap(builtGroups.first)
        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, baseline.dynamicCollections + 1)
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, baseline.windowTabGroups + 1)
        XCTAssertEqual(app._snapshotForTesting.retiredRootCount, baseline.retiredRootCount)

        source.wrappedValue = []
        let afterRemoval = app._snapshotForTesting
        XCTAssertEqual(afterRemoval.dynamicCollections, baseline.dynamicCollections + 1)
        XCTAssertEqual(afterRemoval.windows, baseline.windows + 1)
        XCTAssertEqual(afterRemoval.windowTabGroups, baseline.windowTabGroups)
        XCTAssertEqual(afterRemoval.retiredRootCount, baseline.retiredRootCount + 1)

        source.wrappedValue = [initial]
        let reinsertedGroup = try XCTUnwrap(builtGroups.last)
        let afterReinsertion = app._snapshotForTesting
        XCTAssertFalse(reinsertedGroup === firstGroup)
        XCTAssertEqual(afterReinsertion.windows, baseline.windows)
        XCTAssertEqual(afterReinsertion.windowTabGroups, baseline.windowTabGroups + 1)
        XCTAssertEqual(afterReinsertion.retiredRootCount, baseline.retiredRootCount + 2)

        app._releaseForTesting(root)
        let afterRelease = app._snapshotForTesting
        XCTAssertEqual(afterRelease.dynamicCollections, baseline.dynamicCollections)
        XCTAssertEqual(afterRelease.windows, baseline.windows)
        XCTAssertEqual(afterRelease.windowTabGroups, baseline.windowTabGroups)
        XCTAssertEqual(afterRelease.retiredRootCount, baseline.retiredRootCount + 3)
    }

    func testEmptyDynamicAppBuilderInstallsWelcomeWindow() throws {
        let app = Self.rootBookkeeping
        let baseline = app._snapshotForTesting
        let source = State<[UniversalProbeWorkspace]>(wrappedValue: [])
        let collection = ForEach(source) { _ in
            universalProbeRoot()
        } empty: {
            Window {
                UView()
            }
        }
        let runtime = try XCTUnwrap(
            collection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime
        )
        let root = AppBuilderItem.dynamicForEach(runtime)
        app._installForTesting(root)
        defer { app._releaseForTesting(root) }

        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, baseline.dynamicCollections + 1)
        XCTAssertEqual(app._snapshotForTesting.windows, baseline.windows + 1)
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, baseline.windowTabGroups)

        app._releaseForTesting(root)
        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, baseline.dynamicCollections)
        XCTAssertEqual(app._snapshotForTesting.windows, baseline.windows)
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, baseline.windowTabGroups)
        XCTAssertEqual(app._snapshotForTesting.retiredRootCount, baseline.retiredRootCount + 1)
    }

    func testNestedDynamicRootReleaseStopsOldRuntimeAndCreatesLiveReplacement() throws {
        let app = Self.rootBookkeeping
        let baseline = app._snapshotForTesting
        let firstProject = UniversalProbeProject(id: UUID(), name: "First")
        let secondProject = UniversalProbeProject(id: UUID(), name: "Second")
        let thirdProject = UniversalProbeProject(id: UUID(), name: "Third")
        let innerSource = State(wrappedValue: [firstProject])
        let workspace = UniversalProbeNestedWorkspace(id: 9, openProjects: innerSource)
        let outerSource = State(wrappedValue: [workspace])
        var builtGroups: [WindowTabGroup<UUID>] = []
        var innerRuntimes: [any _AppBuilderForEachRuntime] = []
        let outerCollection = ForEach(outerSource) { currentWorkspace in
            universalProbeNestedRoot(
                for: currentWorkspace,
                didBuildGroup: { builtGroups.append($0) },
                didBuildRuntime: { innerRuntimes.append($0) }
            )
        } empty: {
            Window {
                UView()
            }
        }
        let outerRuntime = try XCTUnwrap(
            outerCollection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime
        )
        let root = AppBuilderItem.dynamicForEach(outerRuntime)
        app._installForTesting(root)
        defer {
            app._releaseForTesting(root)
        }

        let oldGroup = try XCTUnwrap(builtGroups.first)
        let oldInnerRuntime = try XCTUnwrap(innerRuntimes.first)
        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, baseline.dynamicCollections + 2)
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, baseline.windowTabGroups + 1)

        outerSource.wrappedValue = []
        let afterOuterRemoval = app._snapshotForTesting
        XCTAssertEqual(afterOuterRemoval.dynamicCollections, baseline.dynamicCollections + 1)
        XCTAssertEqual(afterOuterRemoval.windows, baseline.windows + 1)
        XCTAssertEqual(afterOuterRemoval.windowTabGroups, baseline.windowTabGroups)
        XCTAssertEqual(afterOuterRemoval.retiredRootCount, baseline.retiredRootCount + 2)

        innerSource.wrappedValue = [secondProject]
        XCTAssertEqual(app._snapshotForTesting.windows, baseline.windows + 1)
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, baseline.windowTabGroups)
        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, baseline.dynamicCollections + 1)
        XCTAssertEqual(app._snapshotForTesting.retiredRootCount, afterOuterRemoval.retiredRootCount)

        outerSource.wrappedValue = [workspace]
        let newGroup = try XCTUnwrap(builtGroups.last)
        XCTAssertFalse(newGroup === oldGroup)
        XCTAssertGreaterThan(innerRuntimes.count, 1)
        let afterReinsertion = app._snapshotForTesting
        XCTAssertEqual(afterReinsertion.dynamicCollections, baseline.dynamicCollections + 2)
        XCTAssertEqual(afterReinsertion.windowTabGroups, baseline.windowTabGroups + 1)
        XCTAssertEqual(afterReinsertion.retiredRootCount, afterOuterRemoval.retiredRootCount + 1)

        innerSource.wrappedValue = [secondProject, thirdProject]
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, baseline.windowTabGroups + 2)
        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, baseline.dynamicCollections + 2)
        XCTAssertEqual(app._snapshotForTesting.retiredRootCount, afterReinsertion.retiredRootCount)

        outerSource.wrappedValue = []
        let afterSecondRemoval = app._snapshotForTesting
        XCTAssertEqual(afterSecondRemoval.dynamicCollections, baseline.dynamicCollections + 1)
        XCTAssertEqual(afterSecondRemoval.windows, baseline.windows + 1)
        XCTAssertEqual(afterSecondRemoval.windowTabGroups, baseline.windowTabGroups)
        XCTAssertEqual(afterSecondRemoval.retiredRootCount, afterReinsertion.retiredRootCount + 3)

        // The old inner runtime is retained by this test, but its stopped listener
        // cannot add roots or retire the replacement cycle's roots.
        XCTAssertTrue(innerRuntimes.first === oldInnerRuntime)
        withExtendedLifetime(oldInnerRuntime) {
            innerSource.wrappedValue = [thirdProject]
        }
        XCTAssertEqual(app._snapshotForTesting.windows, baseline.windows + 1)
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, baseline.windowTabGroups)
        XCTAssertEqual(app._snapshotForTesting.retiredRootCount, afterSecondRemoval.retiredRootCount)

        app._releaseForTesting(root)
        let afterRelease = app._snapshotForTesting
        XCTAssertEqual(afterRelease.dynamicCollections, baseline.dynamicCollections)
        XCTAssertEqual(afterRelease.windows, baseline.windows)
        XCTAssertEqual(afterRelease.windowTabGroups, baseline.windowTabGroups)
    }

    func testDynamicRootRetirementIsReentrantAndNewestRevisionWins() throws {
        let app = Self.rootBookkeeping
        let baseline = app._snapshotForTesting
        let firstProject = UniversalProbeProject(id: UUID(), name: "Reentrant")
        let secondProject = UniversalProbeProject(id: UUID(), name: "After removal")
        let innerSource = State<[UniversalProbeProject]>(wrappedValue: [])
        let workspace = UniversalProbeNestedWorkspace(id: 91, openProjects: innerSource)
        let outerSource = State(wrappedValue: [workspace])
        var groups: [WindowTabGroup<UUID>] = []
        var innerRuntimes: [any _AppBuilderForEachRuntime] = []
        var materializationEventCount = 0
        var shouldRetireDuringActivation = true

        let outerCollection = ForEach(outerSource) { currentWorkspace in
            universalProbeReentrantNestedRoot(
                for: currentWorkspace,
                onMaterializationEvent: { _ in
                    materializationEventCount += 1
                    guard shouldRetireDuringActivation else { return }
                    shouldRetireDuringActivation = false
                    // This recursively updates the same inner collection while
                    // its earlier reconciliation is still installing the group.
                    innerSource.wrappedValue = []
                    // The outer collection is retired before the original
                    // group activation callback has returned.
                    outerSource.wrappedValue = []
                },
                didBuildGroup: { groups.append($0) },
                didBuildRuntime: { innerRuntimes.append($0) }
            )
        } empty: {
            Window {
                UView()
            }
        }
        let outerRuntime = try XCTUnwrap(
            outerCollection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime
        )
        let root = AppBuilderItem.dynamicForEach(outerRuntime)
        app._installForTesting(root)
        defer { app._releaseForTesting(root) }

        let oldInnerRuntime = try XCTUnwrap(innerRuntimes.first)
        let oldGeneration = try XCTUnwrap(app._dynamicGenerationForTesting(for: oldInnerRuntime))
        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, baseline.dynamicCollections + 2)
        XCTAssertEqual(app._snapshotForTesting.windows, baseline.windows + 1)

        innerSource.wrappedValue = [firstProject]

        let oldGroup = try XCTUnwrap(groups.first)
        let oldWindowId = try XCTUnwrap(oldGroup.layoutState.wrappedValue.windows.first?.id)
        XCTAssertEqual(materializationEventCount, 1)
        XCTAssertEqual(outerSource.wrappedValue, [])
        XCTAssertNil(app._dynamicGenerationForTesting(for: oldInnerRuntime))
        XCTAssertEqual(oldGroup.materializationState(for: oldWindowId), .unrequested)

        let afterReentrantRemoval = app._snapshotForTesting
        XCTAssertEqual(afterReentrantRemoval.dynamicCollections, baseline.dynamicCollections + 1)
        XCTAssertEqual(afterReentrantRemoval.windows, baseline.windows + 1)
        XCTAssertEqual(afterReentrantRemoval.windowTabGroups, baseline.windowTabGroups)
        XCTAssertEqual(afterReentrantRemoval.retiredRootCount, baseline.retiredRootCount + 4)

        // The removed listener cannot resurrect its group. The later reinsertion
        // constructs a new inner collection, record generation, and group root.
        innerSource.wrappedValue = [secondProject]
        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, afterReentrantRemoval.dynamicCollections)
        XCTAssertEqual(app._snapshotForTesting.windows, afterReentrantRemoval.windows)
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, afterReentrantRemoval.windowTabGroups)
        XCTAssertEqual(app._snapshotForTesting.retiredRootCount, afterReentrantRemoval.retiredRootCount)

        outerSource.wrappedValue = [workspace]

        let newInnerRuntime = try XCTUnwrap(innerRuntimes.last)
        let newGeneration = try XCTUnwrap(app._dynamicGenerationForTesting(for: newInnerRuntime))
        let newGroup = try XCTUnwrap(groups.last)
        XCTAssertFalse(newInnerRuntime === oldInnerRuntime)
        XCTAssertNotEqual(newGeneration, oldGeneration)
        XCTAssertFalse(newGroup === oldGroup)
        XCTAssertEqual(app._snapshotForTesting.dynamicCollections, baseline.dynamicCollections + 2)
        XCTAssertEqual(app._snapshotForTesting.windows, baseline.windows)
        XCTAssertEqual(app._snapshotForTesting.windowTabGroups, baseline.windowTabGroups + 1)

        app._releaseForTesting(root)
        let afterRelease = app._snapshotForTesting
        XCTAssertEqual(afterRelease.dynamicCollections, baseline.dynamicCollections)
        XCTAssertEqual(afterRelease.windows, baseline.windows)
        XCTAssertEqual(afterRelease.windowTabGroups, baseline.windowTabGroups)
    }
#endif
}
#endif
