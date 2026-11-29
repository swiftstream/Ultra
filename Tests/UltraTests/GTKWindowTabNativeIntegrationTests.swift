#if ULTRA_GTK_TESTS

import Foundation
import UltraCore
import UltraCGTK
import UltraGTK
import UltraGTKBridge
import XCTest
@testable import Ultra

private func runGTKWindowTabGroupApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.window-tab-group.integration-tests",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

@MainActor
private func emitGTKWindowCloseRequest(_ window: GTKWindow) {
    window.withNativeWidget { pointer in
        gtk_window_close(UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: GtkWindow.self))
    }
}

@MainActor
private final class GTKCountingEmptyWindowView: GTKBox, _GTKRuntimeAttachable {
    var attachCount = 0
    var detachCount = 0

    func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        attachCount += 1
    }

    func _detachGTKRuntime() {
        detachCount += 1
    }
}

@MainActor
private func emitGTKNotebookCreateWindow(_ notebook: GTKNotebook, page: GTKView) -> OpaquePointer? {
    notebook.withNativeNotebook { pointer in
        ultra_gtk_notebook_test_emit_create_window(
            pointer,
            UnsafeMutableRawPointer(page.withNativeWidget { $0 })
                .assumingMemoryBound(to: GtkWidget.self)
        )
    }
}

@MainActor
private func gtkNativeRoot(of notebook: GTKNotebook) -> OpaquePointer? {
    notebook.withNativeNotebook { pointer in
        let widget = UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: GtkWidget.self)
        return gtk_widget_get_root(widget)
    }
}

@MainActor
private func gtkTopLevelWindowCount() -> Int {
    guard let model = gtk_window_get_toplevels() else { return 0 }
    return Int(g_list_model_get_n_items(model))
}

@MainActor
private final class GTKWindowTabGroupRootTestApp: App {
    var bodyCount = 0
    var observedRetainedRoot = false

    override var body: AppBuilderContent {
        bodyCount += 1
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1])) {
            WindowTab(id: 1) { GTKBox() }
        }
        _ = group.onMaterializationEvent { [weak self] event in
            guard case .materializationChanged(
                windowId: _,
                state: .materializedNative(connection: .connected)
            ) = event else { return }
            self?.observedRetainedRoot = self?._materializedGTKWindowCount == 1
                && self?._retainsGTKWindowTabGroupRoot == true
            self?._quit()
        }
        return group
    }
}

@MainActor
private final class GTKMultipleWindowTabGroupRootTestApp: App {
    let first = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1])) {
        WindowTab(id: 1) { GTKBox() }
    }
    let second = WindowTabGroup(WindowTabLayout<Int>.singleWindow([2])) {
        WindowTab(id: 2) { GTKBox() }
    }
    var bodyCount = 0
    var observedBothRootsRetained = false

    override var body: AppBuilderContent {
        bodyCount += 1
        _ = first.onMaterializationEvent { [weak self] event in
            guard case .materializationChanged(_, .materializedNative(connection: .connected)) = event else {
                return
            }
            self?.finishIfBothRootsAreMaterialized()
        }
        _ = second.onMaterializationEvent { [weak self] event in
            guard case .materializationChanged(_, .materializedNative(connection: .connected)) = event else {
                return
            }
            self?.finishIfBothRootsAreMaterialized()
        }
        return AppBuilder.buildBlock(first, second)
    }

    private func finishIfBothRootsAreMaterialized() {
        guard first._gtkMaterializedWindowCount == 1,
              second._gtkMaterializedWindowCount == 1 else { return }
        observedBothRootsRetained = _retainsGTKWindowTabGroupRoot
            && _materializedGTKWindowCount == 2
        _quit()
    }
}

@MainActor
final class GTKWindowTabNativeIntegrationTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \.id }
        let id: Int
        let title: String
        var domainValue: String = ""
    }

    func testA02AppBuilderValidEmptyRawGroupAndConflictRoots() async {
        gtk_init()
        let empty = AppBuilderItem.none._gtkRoot()
        guard case .windows(let noWindows) = empty else {
            return XCTFail("An empty GTK AppBuilder root must be a valid raw-window root")
        }
        XCTAssertTrue(noWindows.isEmpty)

        let emptyWindowList = AppBuilderItem.windows([])._gtkRoot()
        guard case .windows(let emptyWindows) = emptyWindowList else {
            return XCTFail("An empty Window list must remain valid")
        }
        XCTAssertTrue(emptyWindows.isEmpty)

        let rawWindow = Window()
        guard case .windows(let rawWindows) = AppBuilderItem.windows([rawWindow])._gtkRoot() else {
            return XCTFail("A raw Window root must remain valid")
        }
        XCTAssertEqual(rawWindows.count, 1)
        XCTAssertTrue(rawWindows[0] === rawWindow)

        let group = WindowTabGroup(WindowTabLayout<Int>.empty) {}
        guard case .windowTabGroups(let parsedGroups) = AppBuilderItem.windowTabGroup(group)._gtkRoot() else {
            return XCTFail("A GTK WindowTabGroup root must be accepted")
        }
        XCTAssertEqual(parsedGroups.count, 1)
        XCTAssertTrue(parsedGroups[0] === group)

        let mixed = AppBuilderItem.items([
            .windows([rawWindow]),
            .items([.windowTabGroup(group)])
        ])._gtkRoot()
        guard case .invalid(let mixedReason) = mixed else {
            return XCTFail("Mixed raw windows and a group must fail before allocation")
        }
        XCTAssertTrue(mixedReason.contains("cannot mix"))

        let secondGroup = WindowTabGroup(WindowTabLayout<Int>.empty) {}
        let multiple = AppBuilderItem.items([
            .windowTabGroup(group),
            .items([.windowTabGroup(secondGroup)])
        ])._gtkRoot()
        guard case .windowTabGroups(let multipleRoots) = multiple else {
            return XCTFail("Multiple WindowTabGroup roots must be accepted")
        }
        XCTAssertEqual(multipleRoots.count, 2)
    }

    func testPublicDynamicAppBuilderForEachAndEmptyWindowLowerToGTKRoots() async {
        let app = GTKDynamicWorkspaceRootCompileApp()
        guard case .dynamicRoots = app.body.appBuilderContent._gtkRoot() else {
            return XCTFail("A GTK AppBuilder ForEach root must retain its reactive collection")
        }
    }

    func testMultipleGTKWindowTabRootsMaterializeIndependentlyAndTearDownOnce() async {
        gtk_init()
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let first = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1], windowId: firstWindowId)) {
            WindowTab(id: 1) { GTKBox() }
        }
        let second = WindowTabGroup(WindowTabLayout<Int>.singleWindow([2], windowId: secondWindowId)) {
            WindowTab(id: 2) { GTKBox() }
        }
        let root = AppBuilderItem.items([
            .windowTabGroup(first),
            .items([.windowTabGroup(second)])
        ])._gtkRoot()
        guard case .windowTabGroups(let roots) = root else {
            return XCTFail("Multiple WindowTabGroup roots must be retained")
        }
        XCTAssertEqual(roots.count, 2)

        let status = runGTKWindowTabGroupApp { application in
            first._bindGTKRuntime(to: application)
            second._bindGTKRuntime(to: application)
            first.activate()
            second.activate()

            XCTAssertEqual(first._gtkMaterializedWindowCount, 1)
            XCTAssertEqual(second._gtkMaterializedWindowCount, 1)
            XCTAssertNotNil(first._gtkNotebook(for: firstWindowId))
            XCTAssertNotNil(second._gtkNotebook(for: secondWindowId))
            XCTAssertNotEqual(
                first._gtkRuntimeNotebookGroupNameForTesting,
                second._gtkRuntimeNotebookGroupNameForTesting
            )

            first._teardownGTKRuntime()
            first._teardownGTKRuntime()
            second._teardownGTKRuntime()
            second._teardownGTKRuntime()
            XCTAssertEqual(first._gtkRuntimeTeardownCountForTesting, 1)
            XCTAssertEqual(second._gtkRuntimeTeardownCountForTesting, 1)
            XCTAssertEqual(first._gtkMaterializedWindowCount, 0)
            XCTAssertEqual(second._gtkMaterializedWindowCount, 0)
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testGTKAppRuntimeRetainsEveryWindowTabRootAndTearsEachDownOnce() async {
        gtk_init()
        let app = GTKMultipleWindowTabGroupRootTestApp()

        XCTAssertEqual(app.run(), 0)
        XCTAssertEqual(app.bodyCount, 1)
        XCTAssertTrue(app.observedBothRootsRetained)
        XCTAssertFalse(app._retainsGTKWindowTabGroupRoot)
        XCTAssertEqual(app.first._gtkRuntimeTeardownCountForTesting, 1)
        XCTAssertEqual(app.second._gtkRuntimeTeardownCountForTesting, 1)
        XCTAssertEqual(app.first._gtkMaterializedWindowCount, 0)
        XCTAssertEqual(app.second._gtkMaterializedWindowCount, 0)
    }

    func testGTKAppBuilderFlatDynamicRootsRestoreWelcomeAndStopRemovedWorkspaceUpdates() async {
        gtk_init()
        let app = GTKFlatDynamicAppBuilderRuntimeTestApp()
        let workspace = GTKAppBuilderWorkspace(
            id: 1,
            projects: State(wrappedValue: [GTKAppBuilderProject(id: 11)])
        )
        var scheduledRuntime = false
        app._didInstallGTKAppBuilderRootsForTesting = { application in
            guard application.runtime.scheduleNativeIdle({
                let emptySnapshot = app._appBuilderRootsSnapshotForTesting
                XCTAssertEqual(emptySnapshot.windowCount, 1)
                XCTAssertEqual(emptySnapshot.windowTabGroupCount, 0)
                XCTAssertEqual(emptySnapshot.dynamicCollectionCount, 1)
                XCTAssertEqual(emptySnapshot.rootKind, "windows")
                XCTAssertEqual(app.welcomeWindows.count, 1)

                app.workspaces.wrappedValue = [workspace]
                let profileGroup = app.groups[0]
                let profileSnapshot = app._appBuilderRootsSnapshotForTesting
                XCTAssertEqual(profileSnapshot.windowCount, 0, "The welcome Window must be destroyed before the profile group is retained")
                XCTAssertEqual(profileSnapshot.windowTabGroupCount, 1)
                XCTAssertEqual(profileSnapshot.dynamicCollectionCount, 1)
                XCTAssertEqual(profileSnapshot.rootKind, "windowTabGroups")
                XCTAssertEqual(profileGroup._gtkMaterializedWindowCount, 1)
                XCTAssertEqual(profileGroup._gtkRuntimeTeardownCountForTesting, 0)

                app.workspaces.wrappedValue = []
                let welcomeSnapshot = app._appBuilderRootsSnapshotForTesting
                XCTAssertEqual(profileGroup._gtkRuntimeTeardownCountForTesting, 1)
                XCTAssertEqual(welcomeSnapshot.windowCount, 1)
                XCTAssertEqual(welcomeSnapshot.windowTabGroupCount, 0)
                XCTAssertEqual(welcomeSnapshot.dynamicCollectionCount, 1)
                XCTAssertEqual(welcomeSnapshot.rootKind, "windows")
                XCTAssertEqual(app.welcomeWindows.count, 2)

                workspace.projects.wrappedValue = [GTKAppBuilderProject(id: 12)]
                XCTAssertEqual(app.groups.count, 1, "The retired workspace source must not rebuild a native root")
                XCTAssertEqual(profileGroup._gtkRuntimeTeardownCountForTesting, 1)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowCount, 1)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
                app._quit()
            }) != nil else {
                XCTFail("The flat AppBuilder transition must be scheduled on the live GTK runtime")
                app._quit()
                return
            }
            scheduledRuntime = true
        }

        XCTAssertEqual(app.run(), 0)
        XCTAssertTrue(scheduledRuntime)
        XCTAssertEqual(app.groups.count, 1)
        XCTAssertEqual(app.groups[0]._gtkRuntimeTeardownCountForTesting, 1)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 0)
        XCTAssertNil(app._appBuilderRootsSnapshotForTesting.rootKind)
        XCTAssertEqual(app._materializedGTKWindowCount, 0)
    }

    func testGTKAppBuilderReentrantOuterRemovalDuringGroupMaterialization() async {
        gtk_init()
        let app = GTKNestedDynamicAppBuilderRuntimeTestApp()
        let workspace = GTKAppBuilderWorkspace(
            id: 2,
            projects: State(wrappedValue: [])
        )
        app.workspaces.wrappedValue = [workspace]
        var shouldRemoveOuterWorkspace = true
        var eventCountsByGroup: [ObjectIdentifier: Int] = [:]
        var firstInnerCollectionId: ObjectIdentifier?
        var firstInnerGeneration: UUID?
        var replacementGroupForShutdown: WindowTabGroup<Int>?
        app.onGroupMaterialization = { [weak app] group, event in
            guard let app else { return }
            let groupId = ObjectIdentifier(group)
            eventCountsByGroup[groupId, default: 0] += 1
            guard shouldRemoveOuterWorkspace,
                  case .materializationChanged(
                    windowId: _,
                    state: .materializedNative(connection: .connected)
                  ) = event else { return }
            shouldRemoveOuterWorkspace = false

            // Remove the parent workspace while the child's native presentation
            // is being installed from its AppBuilder collection callback.
            app.workspaces.wrappedValue = []
            XCTAssertEqual(group._gtkRuntimeTeardownCountForTesting, 1)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 0)
            XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
            XCTAssertEqual(app._materializedGTKWindowCount, 0)
            XCTAssertEqual(app._gtkDynamicRootGenerationForTesting(for: firstInnerCollectionId!), nil)
        }
        app._didStopGTKDynamicCollectionForTesting = { collectionId in
            app.stoppedCollectionIdentities.append(collectionId)
            if let activeGroup = app.latestGroup {
                XCTAssertEqual(
                    activeGroup._gtkRuntimeTeardownCountForTesting,
                    0,
                    "Every AppBuilder collection listener must stop before child native roots are torn down"
                )
            }
        }
        app._didInstallGTKAppBuilderRootsForTesting = { application in
            guard application.runtime.scheduleNativeIdle({
                let initial = app._appBuilderRootsSnapshotForTesting
                XCTAssertEqual(initial.windowCount, 0)
                XCTAssertEqual(initial.windowTabGroupCount, 0)
                XCTAssertEqual(initial.dynamicCollectionCount, 2)
                XCTAssertNil(initial.rootKind)

                XCTAssertEqual(app.nestedCollectionIdentities.count, 1)
                firstInnerCollectionId = app.nestedCollectionIdentities[0]
                firstInnerGeneration = app._gtkDynamicRootGenerationForTesting(for: firstInnerCollectionId!)
                XCTAssertNotNil(firstInnerGeneration)

                workspace.projects.wrappedValue = [GTKAppBuilderProject(id: 21)]
                XCTAssertFalse(shouldRemoveOuterWorkspace)
                XCTAssertEqual(app.workspaces.wrappedValue, [])
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 1)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowCount, 0)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
                XCTAssertNil(app._appBuilderRootsSnapshotForTesting.rootKind)
                XCTAssertEqual(app._materializedGTKWindowCount, 0)
                XCTAssertTrue(app.stoppedCollectionIdentities.contains(firstInnerCollectionId!))
                XCTAssertNil(app._gtkDynamicRootGenerationForTesting(for: firstInnerCollectionId!))

                workspace.projects.wrappedValue = [GTKAppBuilderProject(id: 22)]
                XCTAssertEqual(app.groupReferences.count, 1, "The stopped inner collection must ignore source changes after outer removal")
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
                XCTAssertNil(app._gtkDynamicRootGenerationForTesting(for: firstInnerCollectionId!))
                let firstGroupId = app.groupReferences[0].identity
                XCTAssertEqual(eventCountsByGroup[firstGroupId], 2, "A terminal root must deliver no later materialization event")

                app.workspaces.wrappedValue = [workspace]
                guard let replacementGroup = app.latestGroup else {
                    XCTFail("Reinserting the workspace must create a fresh GTK WindowTabGroup")
                    app._quit()
                    return
                }
                replacementGroupForShutdown = replacementGroup
                XCTAssertEqual(app.nestedCollectionIdentities.count, 2)
                let replacementCollectionId = app.nestedCollectionIdentities[1]
                XCTAssertNotEqual(firstInnerCollectionId, replacementCollectionId)
                let replacementGeneration = app._gtkDynamicRootGenerationForTesting(for: replacementCollectionId)
                XCTAssertNotNil(replacementGeneration)
                XCTAssertNotEqual(firstInnerGeneration, replacementGeneration)
                XCTAssertEqual(replacementGroup._gtkMaterializedWindowCount, 1)
                XCTAssertEqual(replacementGroup._gtkRuntimeTeardownCountForTesting, 0)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 2)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)

                // Shutdown must stop both remaining listeners before releasing this group.
                app._quit()
            }) != nil else {
                XCTFail("The nested AppBuilder transitions must be scheduled on the live GTK runtime")
                app._quit()
                return
            }
        }

        XCTAssertEqual(app.run(), 0)
        XCTAssertEqual(app.groupReferences.count, 2)
        XCTAssertNil(app.groupReferences[0].value, "A retired child group must not remain retained after callback unwinding")
        XCTAssertEqual(replacementGroupForShutdown?._gtkRuntimeTeardownCountForTesting, 1)
        XCTAssertEqual(replacementGroupForShutdown?._gtkMaterializedWindowCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 0)
        XCTAssertNil(app._appBuilderRootsSnapshotForTesting.rootKind)

        app.workspaces.wrappedValue = []
        workspace.projects.wrappedValue = [GTKAppBuilderProject(id: 23)]
        XCTAssertEqual(app.groupReferences.count, 2, "Stopped roots must not revive after App.run shuts down")
        XCTAssertEqual(replacementGroupForShutdown?._gtkRuntimeTeardownCountForTesting, 1)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 0)
    }

    func testGTKAppBuilderTerminalReconciliationStopsMultiWindowFrameAfterFirstConnection() async {
        gtk_init()
        let baselineTopLevelWindowCount = gtkTopLevelWindowCount()
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: firstWindowId, tabIds: [1], selectedTabId: 1),
            .init(id: secondWindowId, tabIds: [2], selectedTabId: 2)
        ], activeWindowId: firstWindowId)
        let workspace = GTKTerminalWorkspace(id: 101, layout: State(wrappedValue: layout))
        let app = GTKMultiWindowTerminalApp()
        var liveApplication: GTKApplication?
        var outerCollectionId: ObjectIdentifier?
        var outerCollectionGeneration: UUID?
        var originalGroupReferenceToken: UUID?
        var originalNotebookGroupName: String?
        var originalPresentationAllocationCount: Int?
        var originalEventCountAtTerminal: Int?
        var originalEvents: [WindowTabGroupEvent] = []
        var replacementEvents: [WindowTabGroupEvent] = []
        var didRemoveOriginalWorkspace = false

        app.onGroupMaterialization = { [weak app] group, event in
            guard let app else { return }
            guard let referenceToken = app.groupReferences.first(where: { $0.value === group })?.generationToken else {
                XCTFail("Every live dynamic group must have a stable test reference token")
                return
            }
            if originalGroupReferenceToken == nil { originalGroupReferenceToken = referenceToken }
            if referenceToken == originalGroupReferenceToken {
                originalEvents.append(event)
            } else {
                replacementEvents.append(event)
            }

            guard !didRemoveOriginalWorkspace,
                  referenceToken == originalGroupReferenceToken,
                  case .materializationChanged(
                    windowId: let eventWindowId,
                    state: .materializedNative(connection: .connected)
                  ) = event,
                  eventWindowId == firstWindowId else { return }
            didRemoveOriginalWorkspace = true
            originalNotebookGroupName = group._gtkRuntimeNotebookGroupNameForTesting
            originalPresentationAllocationCount = group._gtkPresentationAllocationCount
            XCTAssertEqual(originalPresentationAllocationCount, 1,
                           "Only W1 may be allocated before its first connection callback")

            app.workspaces.wrappedValue = []

            XCTAssertEqual(group._gtkRuntimeTeardownCountForTesting, 1)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 0)
            originalEventCountAtTerminal = originalEvents.count
            XCTAssertEqual(originalEvents.filter {
                if case .materializationChanged(_, .materializedNative(connection: .connected)) = $0 {
                    return true
                }
                return false
            }.count, 1, "Only W1 may connect before terminal teardown")
            XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
            XCTAssertEqual(app._materializedGTKWindowCount, 0)
            XCTAssertEqual(gtkTopLevelWindowCount(), baselineTopLevelWindowCount,
                           "Terminal teardown must remove the only presentation allocated so far")

            guard let liveApplication else {
                XCTFail("The running GTK application must be available to verify after stack unwind")
                return
            }
            XCTAssertNotNil(liveApplication.runtime.scheduleNativeIdle {
                XCTAssertTrue(didRemoveOriginalWorkspace)
                XCTAssertEqual(originalEvents.count, originalEventCountAtTerminal ?? -1,
                               "No materialization callback may occur after terminal teardown")
                XCTAssertEqual(originalEvents.filter {
                    if case .materializationChanged(_, .materializedNative(connection: .connected)) = $0 {
                        return true
                    }
                    return false
                }, [
                    .materializationChanged(
                        windowId: firstWindowId,
                        state: .materializedNative(connection: .connected)
                    )
                ], "Only W1 may reach connected state")
                XCTAssertEqual(originalPresentationAllocationCount, 1,
                               "W2 must not allocate a presentation after teardown")
                XCTAssertEqual(app.tabContentBuildCounts[1] ?? 0, 0,
                               "W1 selected content must not materialize after teardown")
                XCTAssertEqual(app.tabContentBuildCounts[2] ?? 0, 0,
                               "W2 selected content must not materialize after teardown")
                XCTAssertNil(app.groupReferences.first?.value,
                             "The removed workspace must release its retired group after callback unwind")
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 1)
                XCTAssertEqual(app._gtkDynamicRootGenerationForTesting(for: outerCollectionId!),
                               outerCollectionGeneration,
                               "The live outer collection keeps its own generation while its item is absent")
                XCTAssertEqual(app._materializedGTKWindowCount, 0)
                XCTAssertEqual(gtkTopLevelWindowCount(), baselineTopLevelWindowCount,
                               "No native GTK window from the removed group may remain")

                // A removed workspace's own state source must not revive the retired root.
                workspace.layout.wrappedValue = .singleWindow([2])
                XCTAssertEqual(app.groupReferences.count, 1)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
                XCTAssertEqual(app._materializedGTKWindowCount, 0)
                XCTAssertEqual(gtkTopLevelWindowCount(), baselineTopLevelWindowCount)

                workspace.layout.wrappedValue = layout
                app.workspaces.wrappedValue = [workspace]
                XCTAssertEqual(app.groupReferences.count, 2,
                               "Reinsertion must build a fresh WindowTabGroup root")
                guard let replacement = app.groupReferences.last?.value else {
                    XCTFail("Reinserted workspace must own a live replacement group")
                    app._quit()
                    return
                }
                app.replacementGroupForShutdown = replacement
                XCTAssertNotEqual(app.groupReferences.last?.generationToken,
                                  originalGroupReferenceToken,
                                  "Reinsertion must create a distinct group generation")
                XCTAssertNotEqual(replacement._gtkRuntimeNotebookGroupNameForTesting,
                                  originalNotebookGroupName,
                                  "Reinsertion must bind a fresh GTK runtime scope")
                XCTAssertEqual(replacement._gtkMaterializedWindowCount, 2)
                XCTAssertEqual(replacement._gtkPresentationAllocationCount, 2)
                XCTAssertEqual(app._materializedGTKWindowCount, 2)
                XCTAssertEqual(replacementEvents.filter {
                    if case .materializationChanged(_, .materializedNative(connection: .connected)) = $0 {
                        return true
                    }
                    return false
                }.count, 2, "Both logical windows must connect in the fresh generation")
                XCTAssertEqual(app.tabContentBuildCounts[1], 1)
                XCTAssertEqual(app.tabContentBuildCounts[2], 1)
                XCTAssertEqual(gtkTopLevelWindowCount(), baselineTopLevelWindowCount + 2)
                app._quit()
            })
        }

        app._didInstallGTKAppBuilderRootsForTesting = { application in
            liveApplication = application
            outerCollectionId = app.outerCollectionIdentities.last
            guard let outerCollectionId else {
                XCTFail("The App.run dynamic workspace collection must be registered")
                app._quit()
                return
            }
            outerCollectionGeneration = app._gtkDynamicRootGenerationForTesting(for: outerCollectionId)
            XCTAssertNotNil(outerCollectionGeneration)
            XCTAssertNotNil(application.runtime.scheduleNativeIdle {
                app.workspaces.wrappedValue = [workspace]
            })
        }

        XCTAssertEqual(app.run(), 0)
        XCTAssertTrue(didRemoveOriginalWorkspace)
        XCTAssertEqual(originalEvents.count, originalEventCountAtTerminal ?? -1)
        XCTAssertEqual(originalEvents.filter {
            if case .materializationChanged(_, .materializedNative(connection: .connected)) = $0 {
                return true
            }
            return false
        }, [
            .materializationChanged(
                windowId: firstWindowId,
                state: .materializedNative(connection: .connected)
            )
        ])
        XCTAssertEqual(replacementEvents.filter {
            if case .materializationChanged(_, .materializedNative(connection: .connected)) = $0 {
                return true
            }
            return false
        }.count, 2)
        XCTAssertEqual(app.replacementGroupForShutdown?._gtkRuntimeTeardownCountForTesting, 1,
                       "App.run shutdown must tear down the replacement runtime exactly once")
        XCTAssertEqual(app.replacementGroupForShutdown?._gtkMaterializedWindowCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 0)
        XCTAssertNil(app._appBuilderRootsSnapshotForTesting.rootKind)
        XCTAssertEqual(gtkTopLevelWindowCount(), baselineTopLevelWindowCount)
        app.workspaces.wrappedValue = []
        workspace.layout.wrappedValue = .empty
        XCTAssertEqual(app.groupReferences.count, 2,
                       "Stopped App.run sources must not create another root after shutdown")
    }

    func testGTKAppBuilderEmptyWindowBuilderRemovalDestroysPublishedPresentation() async {
        gtk_init()
        let baselineTopLevelWindowCount = gtkTopLevelWindowCount()
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: firstWindowId, tabIds: [1], selectedTabId: 1),
            .init(id: secondWindowId, tabIds: [2], selectedTabId: 2)
        ], activeWindowId: firstWindowId)
        let workspace = GTKTerminalWorkspace(id: 102, layout: State(wrappedValue: layout))
        let app = GTKMultiWindowTerminalApp()
        var liveApplication: GTKApplication?
        var didRemoveWorkspace = false
        var allocationCountBeforeRemoval: Int?
        var materializationEventCountAtTerminal: Int?
        var materializationEvents: [WindowTabGroupEvent] = []
        app.onGroupMaterialization = { _, event in materializationEvents.append(event) }
        app.onEmptyWindowBuild = { [weak app] windowId in
            guard let app, !didRemoveWorkspace else { return }
            didRemoveWorkspace = true
            XCTAssertEqual(windowId, firstWindowId)
            guard let group = app.groupReferences.first?.value else {
                XCTFail("The new group must be owned while its emptyWindow builder runs")
                return
            }
            allocationCountBeforeRemoval = group._gtkPresentationAllocationCount
            XCTAssertEqual(allocationCountBeforeRemoval, 1)

            app.workspaces.wrappedValue = []

            XCTAssertEqual(group._gtkRuntimeTeardownCountForTesting, 1)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 0)
            XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
            XCTAssertEqual(app._materializedGTKWindowCount, 0)
            materializationEventCountAtTerminal = materializationEvents.count
            XCTAssertEqual(materializationEvents.filter {
                if case .materializationChanged(_, .materializedNative(connection: .connected)) = $0 {
                    return true
                }
                return false
            }.count, 0, "No committed presentation may connect after builder-triggered teardown")
            XCTAssertEqual(gtkTopLevelWindowCount(), baselineTopLevelWindowCount,
                           "Teardown must see and destroy the presentation published before user code")

            guard let liveApplication else {
                XCTFail("The running GTK application must be available to verify after builder unwind")
                return
            }
            XCTAssertNotNil(liveApplication.runtime.scheduleNativeIdle {
                XCTAssertTrue(didRemoveWorkspace)
                XCTAssertEqual(app.emptyWindowBuildIds, [firstWindowId])
                XCTAssertEqual(allocationCountBeforeRemoval, 1,
                               "W2 must not be allocated after the builder retires the root")
                XCTAssertEqual(materializationEvents.count, materializationEventCountAtTerminal ?? -1,
                               "No materialization callback may run after builder-triggered teardown")
                XCTAssertEqual(materializationEvents.filter {
                    if case .materializationChanged(_, .materializedNative(connection: .connected)) = $0 {
                        return true
                    }
                    return false
                }.count, 0)
                XCTAssertEqual(app.tabContentBuildCounts[1] ?? 0, 0)
                XCTAssertEqual(app.tabContentBuildCounts[2] ?? 0, 0)
                XCTAssertNil(app.groupReferences.first?.value)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
                XCTAssertEqual(app._materializedGTKWindowCount, 0)
                XCTAssertEqual(gtkTopLevelWindowCount(), baselineTopLevelWindowCount,
                               "The local committed presentation must not survive callback unwind")
                app._quit()
            })
        }
        app._didInstallGTKAppBuilderRootsForTesting = { application in
            liveApplication = application
            XCTAssertNotNil(application.runtime.scheduleNativeIdle {
                app.workspaces.wrappedValue = [workspace]
            })
        }

        XCTAssertEqual(app.run(), 0)
        XCTAssertTrue(didRemoveWorkspace)
        XCTAssertEqual(allocationCountBeforeRemoval, 1)
        XCTAssertEqual(materializationEvents.count, materializationEventCountAtTerminal ?? -1)
        XCTAssertEqual(materializationEvents.filter {
            if case .materializationChanged(_, .materializedNative(connection: .connected)) = $0 {
                return true
            }
            return false
        }.count, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 0)
        XCTAssertEqual(gtkTopLevelWindowCount(), baselineTopLevelWindowCount)
    }

    func testGTKAppBuilderSameCollectionRecursiveUpdateKeepsLatestSnapshot() async {
        gtk_init()
        let workspace = GTKAppBuilderWorkspace(id: 8, projects: State(wrappedValue: []))
        let app = GTKNestedDynamicAppBuilderRuntimeTestApp()
        app.workspaces.wrappedValue = [workspace]
        var didUpdateRecursively = false
        var innerCollectionId: ObjectIdentifier?
        var collectionGeneration: UUID?
        var finalGroupForShutdown: WindowTabGroup<Int>?
        app.onGroupMaterialization = { [weak app] group, event in
            guard let app else { return }
            guard !didUpdateRecursively,
                  app.groupReferences.first?.value === group,
                  case .materializationChanged(
                    windowId: _,
                    state: .materializedNative(connection: .connected)
                  ) = event else { return }
            didUpdateRecursively = true

            // The newer source snapshot arrives recursively while this group is
            // still inside its own synchronous GTK activation callback.
            workspace.projects.wrappedValue = [GTKAppBuilderProject(id: 32)]

            XCTAssertEqual(group._gtkRuntimeTeardownCountForTesting, 1)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 0)
            XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)
            XCTAssertEqual(app._gtkDynamicRootGenerationForTesting(for: innerCollectionId!), collectionGeneration)
            XCTAssertEqual(app.latestGroup?.layoutState.wrappedValue.tabIds, [32])
            XCTAssertEqual(app.latestGroup?._gtkMaterializedWindowCount, 1)
        }
        app._didStopGTKDynamicCollectionForTesting = { _ in
            if let activeGroup = app.latestGroup {
                XCTAssertEqual(
                    activeGroup._gtkRuntimeTeardownCountForTesting,
                    0,
                    "Every AppBuilder collection listener must stop before child native roots are torn down"
                )
            }
        }
        app._didInstallGTKAppBuilderRootsForTesting = { application in
            guard application.runtime.scheduleNativeIdle({
                XCTAssertEqual(app.nestedCollectionIdentities.count, 1)
                innerCollectionId = app.nestedCollectionIdentities[0]
                collectionGeneration = app._gtkDynamicRootGenerationForTesting(for: innerCollectionId!)
                XCTAssertNotNil(collectionGeneration)

                workspace.projects.wrappedValue = [GTKAppBuilderProject(id: 31)]

                XCTAssertTrue(didUpdateRecursively)
                XCTAssertEqual(app.groupReferences.count, 2)
                XCTAssertNil(app.groupReferences[0].value, "The superseded root must be released after its callback unwinds")
                guard let finalGroup = app.latestGroup else {
                    XCTFail("The latest recursive snapshot must install its WindowTabGroup")
                    app._quit()
                    return
                }
                finalGroupForShutdown = finalGroup
                XCTAssertEqual(finalGroup.layoutState.wrappedValue.tabIds, [32])
                XCTAssertEqual(finalGroup._gtkPageTabIds(for: finalGroup.layoutState.wrappedValue.windows[0].id), [AnyHashable(32)])
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 1)
                XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 2)
                XCTAssertEqual(app._gtkDynamicRootGenerationForTesting(for: innerCollectionId!), collectionGeneration)
                app._quit()
            }) != nil else {
                XCTFail("The recursive AppBuilder update must be scheduled on the live GTK runtime")
                app._quit()
                return
            }
        }

        XCTAssertEqual(app.run(), 0)
        XCTAssertEqual(finalGroupForShutdown?._gtkRuntimeTeardownCountForTesting, 1)
        XCTAssertEqual(finalGroupForShutdown?._gtkMaterializedWindowCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.windowTabGroupCount, 0)
        XCTAssertEqual(app._appBuilderRootsSnapshotForTesting.dynamicCollectionCount, 0)
        XCTAssertNil(app._appBuilderRootsSnapshotForTesting.rootKind)
    }

    func testGTKGroupCreatesOneNotebookAndMaterializesOnlySelectedContent() async {
        gtk_init()
        var selectedBuildCount = 0
        var deferredBuildCount = 0
        let firstId = UUID()
        let layout = WindowTabLayout<Int>(
            windows: [.init(id: firstId, tabIds: [1, 2], selectedTabId: 1)],
            activeWindowId: firstId
        )
        let titleState = State<String?>(wrappedValue: "Initial")
        let first = WindowTab(id: 1) {
            selectedBuildCount += 1
            return GTKBox()
        }
        let second = WindowTab(id: 2) {
            deferredBuildCount += 1
            return GTKBox()
        }
        _ = first.title(titleState)
        let group = WindowTabGroup(layout) { first; second }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()

            XCTAssertEqual(group._gtkMaterializedWindowCount, 1)
            XCTAssertEqual(group._gtkPageTabIds(for: firstId), [AnyHashable(1), AnyHashable(2)])
            XCTAssertEqual(group._gtkSelectedTabId(for: firstId), AnyHashable(1))
            XCTAssertEqual(selectedBuildCount, 1)
            XCTAssertEqual(deferredBuildCount, 0)
            XCTAssertEqual(first.tabLabel.text, "Initial")

            titleState.wrappedValue = "Updated"
            XCTAssertEqual(first.titleValue, "Updated")
            XCTAssertEqual(first.tabLabel.text, "Updated")

            _ = group.selectTab(2, in: firstId)
            XCTAssertEqual(group._gtkSelectedTabId(for: firstId), AnyHashable(2))
            XCTAssertEqual(selectedBuildCount, 1)
            XCTAssertEqual(deferredBuildCount, 1)
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testA01GroupAwareOperationsRespectSourceMembershipAndCloseScope() async {
        gtk_init()
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = WindowTabLayout<Int>(
            windows: [
                .init(id: firstWindowId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: secondWindowId, tabIds: [3], selectedTabId: 3)
            ],
            activeWindowId: firstWindowId
        )
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        var discarded: [UUID] = []
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onMaterializationEvent { event in
            if case .windowDiscarded(let windowId, let sessionIdentifier) = event {
                XCTAssertNil(sessionIdentifier)
                discarded.append(windowId)
            }
        }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)

            _ = group.selectTab(3, in: firstWindowId)
            _ = group.moveTab(2, from: secondWindowId, to: firstWindowId, at: 0)
            _ = group.detachTab(3, from: firstWindowId, into: UUID())
            XCTAssertEqual(group.layoutState.wrappedValue, layout)

            _ = group.moveTab(2, from: firstWindowId, to: secondWindowId, at: 0)
            XCTAssertEqual(group._gtkPageTabIds(for: secondWindowId), [AnyHashable(2), AnyHashable(3)])
            XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == secondWindowId })?.tabIds, [2, 3])

            let detachedId = UUID()
            _ = group.detachTab(3, from: secondWindowId, into: detachedId)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 3)
            XCTAssertEqual(group._gtkPageTabIds(for: detachedId), [AnyHashable(3)])

            _ = group.mergeWindow(detachedId, into: firstWindowId)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)
            XCTAssertEqual(group._gtkPageTabIds(for: firstWindowId), [AnyHashable(1), AnyHashable(3)])
            XCTAssertEqual(discarded.filter { $0 == detachedId }.count, 1)

            _ = group.requestCloseTab(1, in: secondWindowId)
            XCTAssertTrue(group.layoutState.wrappedValue.tabIds.contains(1), "A group mismatch must be a no-op")
            _ = group.requestCloseTab(1)
            XCTAssertFalse(group.layoutState.wrappedValue.tabIds.contains(1))
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testEmptyLogicalWindowRetainsNotebookThroughDynamicTabsAndClosesExplicitly() async {
        gtk_init()
        let windowId = UUID()
        let source = State<[Item]>(wrappedValue: [])
        let placeholder = GTKBox()
        let collection = ForEach(source) { item in
            WindowTab(id: item.id) { GTKBox() }
                .title(item.title)
        }
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([], windowId: windowId)) {
            collection
        } emptyWindow: { _ in
            placeholder
        }
        var closePolicyCalls = 0
        _ = group.onCloseRequest { _, _ in
            closePolicyCalls += 1
            return .allow
        }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let nativeWindow = group._gtkWindow(for: windowId)!
            let notebook = group._gtkNotebook(for: windowId)!
            XCTAssertEqual(group._gtkMaterializedWindowCount, 1)
            XCTAssertEqual(notebook.pageCount, 0)
            XCTAssertTrue(group._gtkShowsEmptyWindowContent(for: windowId))
            XCTAssertTrue(group._gtkEmptyWindowView(for: windowId) === placeholder)
            XCTAssertNil(group._gtkSelectedTabId(for: windowId))

            source.wrappedValue = [Item(id: 1, title: "First")]
            XCTAssertTrue(group._gtkWindow(for: windowId) === nativeWindow)
            XCTAssertTrue(group._gtkNotebook(for: windowId) === notebook)
            XCTAssertFalse(group._gtkShowsEmptyWindowContent(for: windowId))
            XCTAssertEqual(notebook.pageCount, 1)
            XCTAssertEqual(group._gtkSelectedTabId(for: windowId), AnyHashable(1))

            source.wrappedValue = []
            XCTAssertTrue(group._gtkWindow(for: windowId) === nativeWindow)
            XCTAssertTrue(group._gtkNotebook(for: windowId) === notebook)
            XCTAssertTrue(group._gtkShowsEmptyWindowContent(for: windowId))
            XCTAssertTrue(group._gtkEmptyWindowView(for: windowId) === placeholder)
            XCTAssertEqual(notebook.pageCount, 0)
            XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [windowId])
            XCTAssertEqual(group.layoutState.wrappedValue.windows[0].tabIds, [])
            XCTAssertNil(group.layoutState.wrappedValue.windows[0].selectedTabId)

            emitGTKWindowCloseRequest(nativeWindow)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertTrue(group.layoutState.wrappedValue.windows.isEmpty)
                XCTAssertNil(group._gtkWindow(for: windowId))
                XCTAssertEqual(closePolicyCalls, 0, "An empty presentation has no tab close policy to ask")
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testEmptyWindowConnectsSemanticTearoutAcrossNotebookTransitions() async {
        gtk_init()
        let windowId = UUID()
        let source = State<[Item]>(wrappedValue: [])
        let placeholder = GTKCountingEmptyWindowView()
        let firstContent = GTKBox()
        let secondContent = GTKBox()
        let contentById = [1: firstContent, 2: secondContent]
        var emptyWindowBuildIds: [UUID] = []
        var emptyWindowViews: [UUID: GTKCountingEmptyWindowView] = [windowId: placeholder]
        var materializedWindowIds: [UUID] = []
        var firstDestinationWindowForTeardown: GTKWindow?
        var firstDestinationPlaceholderForTeardown: GTKCountingEmptyWindowView?
        var secondDestinationPlaceholderForTeardown: GTKCountingEmptyWindowView?
        func buildEmptyWindow(for targetWindowId: UUID) -> GTKCountingEmptyWindowView {
            emptyWindowBuildIds.append(targetWindowId)
            if let existing = emptyWindowViews[targetWindowId] { return existing }
            let view = GTKCountingEmptyWindowView()
            emptyWindowViews[targetWindowId] = view
            return view
        }
        let collection = ForEach(source) { item in
            WindowTab(id: item.id) { contentById[item.id]! }
                .title(item.title)
        }
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([], windowId: windowId)) {
            collection
        } emptyWindow: { targetWindowId in
            buildEmptyWindow(for: targetWindowId)
        }
        _ = group.onMaterializationEvent { event in
            guard case .materializationChanged(
                let materializedWindowId,
                .materializedNative(connection: .connected)
            ) = event else { return }
            materializedWindowIds.append(materializedWindowId)
        }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            guard let nativeWindow = group._gtkWindow(for: windowId),
                  let sourceNotebook = group._gtkNotebook(for: windowId) else {
                XCTFail("The initially empty logical window must materialize")
                application.quit()
                return
            }
            XCTAssertTrue(group._gtkShowsEmptyWindowContent(for: windowId))
            XCTAssertTrue(group._gtkEmptyWindowView(for: windowId) === placeholder)
            XCTAssertEqual(emptyWindowBuildIds, [windowId])

            source.wrappedValue = [Item(id: 1, title: "First")]
            source.wrappedValue = [Item(id: 1, title: "First"), Item(id: 2, title: "Second")]
            _ = group.selectTab(2, in: windowId)
            _ = group.selectTab(1, in: windowId)

            guard let firstTab = group._gtkRegisteredTab(for: AnyHashable(1)) as? WindowTab<Int>,
                  let secondTab = group._gtkRegisteredTab(for: AnyHashable(2)) as? WindowTab<Int> else {
                XCTFail("Both dynamically inserted tabs must be registered")
                application.quit()
                return
            }
            let firstPage = firstTab.pageHost
            let firstLabel = firstTab.tabLabel
            let secondPage = secondTab.pageHost
            let secondLabel = secondTab.tabLabel
            XCTAssertTrue(firstTab.isMaterialized)
            XCTAssertTrue(secondTab.isMaterialized)
            XCTAssertTrue(firstPage.children.contains(where: { $0 === firstContent }))
            XCTAssertTrue(secondPage.children.contains(where: { $0 === secondContent }))
            XCTAssertTrue(group._gtkWindow(for: windowId) === nativeWindow)
            XCTAssertTrue(group._gtkNotebook(for: windowId) === sourceNotebook)
            XCTAssertFalse(group._gtkShowsEmptyWindowContent(for: windowId))
            XCTAssertEqual(sourceNotebook.pageCount, 2)
            XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == windowId })?.tabIds, [1, 2])

            @MainActor
            func performSemanticTearout(
                _ tabId: Int,
                tab: WindowTab<Int>,
                completion: @escaping @MainActor @Sendable (UUID, OpaquePointer, GTKNotebook) -> Void
            ) {
                guard let returnedDestination = emitGTKNotebookCreateWindow(sourceNotebook, page: tab.pageHost),
                      let destinationId = group._gtkProvisionalWindowId(for: AnyHashable(tabId)),
                      let destinationNotebook = group._gtkProvisionalNotebook(for: AnyHashable(tabId)) else {
                    XCTFail("The native create-window signal must reach Ultra's semantic tear-out connection")
                    application.quit()
                    return
                }
                XCTAssertEqual(returnedDestination, destinationNotebook.withNativeNotebook { $0 })
                XCTAssertFalse(
                    emptyWindowBuildIds.contains(destinationId),
                    "A provisional tear-out must not build emptyWindow content"
                )
                guard let provisionalNativeWindow = gtkNativeRoot(of: destinationNotebook) else {
                    XCTFail("The provisional notebook must remain attached to its provisional GTKWindow")
                    application.quit()
                    return
                }
                sourceNotebook.detachTab(tab.pageHost)
                XCTAssertGreaterThanOrEqual(destinationNotebook.insertPage(tab.pageHost, label: tab.tabLabel, at: 0), 0)
                guard application.runtime.scheduleNativeIdle({
                    XCTAssertEqual(group.layoutState.wrappedValue.window(containing: tabId)?.id, destinationId)
                    XCTAssertTrue(destinationNotebook.index(of: tab.pageHost) >= 0)
                    XCTAssertTrue(tab.pageHost === (tabId == 1 ? firstPage : secondPage))
                    XCTAssertTrue(tab.tabLabel === (tabId == 1 ? firstLabel : secondLabel))
                    completion(destinationId, provisionalNativeWindow, destinationNotebook)
                }) != nil else {
                    XCTFail("The GTK runtime must schedule native tear-out settlement")
                    application.quit()
                    return
                }
            }

            performSemanticTearout(1, tab: firstTab) { firstDestinationId, provisionalNativeWindow, firstDestinationNotebook in
                guard let firstDestinationWindow = group._gtkWindow(for: firstDestinationId),
                      let firstDestinationPlaceholder = emptyWindowViews[firstDestinationId] else {
                    XCTFail("A committed tear-out must retain its window and resolve destination emptyWindow content")
                    application.quit()
                    return
                }
                firstDestinationWindowForTeardown = firstDestinationWindow
                firstDestinationPlaceholderForTeardown = firstDestinationPlaceholder
                XCTAssertEqual(Set(source.wrappedValue.map(\.id)), Set([1, 2]), "Tear-out changes placement while the source still owns both open tabs")
                XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == windowId })?.tabIds, [2])
                XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == firstDestinationId })?.tabIds, [1])
                XCTAssertEqual(Set(group.layoutState.wrappedValue.tabIds), Set([1, 2]))
                XCTAssertTrue(firstPage.children.contains(where: { $0 === firstContent }))
                XCTAssertTrue(group._gtkWindow(for: windowId) === nativeWindow)
                XCTAssertTrue(group._gtkNotebook(for: windowId) === sourceNotebook)
                XCTAssertEqual(firstDestinationWindow.withNativeWidget { $0 }, provisionalNativeWindow)
                XCTAssertTrue(group._gtkNotebook(for: firstDestinationId) === firstDestinationNotebook)
                XCTAssertEqual(emptyWindowBuildIds.filter { $0 == firstDestinationId }.count, 1)
                XCTAssertEqual(group._gtkEmptyWindowView(for: firstDestinationId) === firstDestinationPlaceholder, true)
                XCTAssertFalse(group._gtkShowsEmptyWindowContent(for: firstDestinationId))
                XCTAssertEqual(firstDestinationNotebook.pageCount, 1)
                XCTAssertEqual(firstDestinationPlaceholder.attachCount, 0, "A stored placeholder must stay detached while the promoted destination has a tab")
                XCTAssertEqual(firstDestinationPlaceholder.detachCount, 0)

                _ = group.moveTab(2, to: firstDestinationId, at: 1)
                XCTAssertTrue(group._gtkShowsEmptyWindowContent(for: windowId))
                XCTAssertTrue(group._gtkEmptyWindowView(for: windowId) === placeholder)
                XCTAssertEqual(sourceNotebook.pageCount, 0)
                XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == windowId })?.tabIds, [])

                _ = group.moveTab(2, to: windowId, at: 0)
                XCTAssertFalse(group._gtkShowsEmptyWindowContent(for: windowId))
                XCTAssertEqual(sourceNotebook.pageCount, 1)
                XCTAssertTrue(sourceNotebook.index(of: secondPage) >= 0)
                _ = group.moveTab(1, to: windowId, at: 0)
                XCTAssertEqual(sourceNotebook.pageCount, 2)
                XCTAssertTrue(sourceNotebook.index(of: firstPage) >= 0)
                XCTAssertTrue(firstPage.children.contains(where: { $0 === firstContent }))
                XCTAssertTrue(secondPage.children.contains(where: { $0 === secondContent }))

                XCTAssertTrue(group._gtkShowsEmptyWindowContent(for: firstDestinationId))
                XCTAssertTrue(group._gtkEmptyWindowView(for: firstDestinationId) === firstDestinationPlaceholder)
                XCTAssertTrue(group._gtkWindow(for: firstDestinationId) === firstDestinationWindow)
                XCTAssertTrue(group._gtkNotebook(for: firstDestinationId) === firstDestinationNotebook)
                XCTAssertEqual(firstDestinationNotebook.pageCount, 0)
                XCTAssertEqual(firstDestinationPlaceholder.attachCount, 1)
                XCTAssertEqual(firstDestinationPlaceholder.detachCount, 0)

                _ = group.moveTab(2, to: firstDestinationId, at: 0)
                XCTAssertFalse(group._gtkShowsEmptyWindowContent(for: firstDestinationId))
                XCTAssertTrue(group._gtkWindow(for: firstDestinationId) === firstDestinationWindow)
                XCTAssertTrue(group._gtkNotebook(for: firstDestinationId) === firstDestinationNotebook)
                XCTAssertEqual(firstDestinationNotebook.pageCount, 1)
                XCTAssertEqual(firstDestinationPlaceholder.attachCount, 1)
                XCTAssertEqual(firstDestinationPlaceholder.detachCount, 1)

                _ = group.moveTab(2, to: windowId, at: 1)
                XCTAssertTrue(group._gtkShowsEmptyWindowContent(for: firstDestinationId))
                XCTAssertTrue(group._gtkEmptyWindowView(for: firstDestinationId) === firstDestinationPlaceholder)
                XCTAssertTrue(group._gtkWindow(for: firstDestinationId) === firstDestinationWindow)
                XCTAssertTrue(group._gtkNotebook(for: firstDestinationId) === firstDestinationNotebook)
                XCTAssertEqual(firstDestinationNotebook.pageCount, 0)
                XCTAssertEqual(firstDestinationPlaceholder.attachCount, 2)
                XCTAssertEqual(firstDestinationPlaceholder.detachCount, 1)
                XCTAssertEqual(emptyWindowBuildIds.filter { $0 == firstDestinationId }.count, 1)
                XCTAssertEqual(
                    group._gtkNativeEventTrace.filter {
                        $0 == "committed-signals-connected:\(firstDestinationId.uuidString):5"
                    }.count,
                    1,
                    "Promotion must install committed GTK signals once; trace: \(group._gtkNativeEventTrace)"
                )
                XCTAssertEqual(
                    group._gtkNativeEventTrace.filter { $0 == "tearout-connected:\(firstDestinationId.uuidString)" }.count,
                    1,
                    "Notebook visibility changes must not duplicate the semantic tear-out connection; trace: \(group._gtkNativeEventTrace)"
                )
                XCTAssertEqual(materializedWindowIds.filter { $0 == firstDestinationId }.count, 1)

                performSemanticTearout(2, tab: secondTab) { secondDestinationId, provisionalNativeWindow, secondDestinationNotebook in
                    guard let secondDestinationWindow = group._gtkWindow(for: secondDestinationId),
                          let secondDestinationPlaceholder = emptyWindowViews[secondDestinationId] else {
                        XCTFail("A second committed tear-out must resolve its reserved destination placeholder")
                        application.quit()
                        return
                    }
                    secondDestinationPlaceholderForTeardown = secondDestinationPlaceholder
                    XCTAssertEqual(secondDestinationWindow.withNativeWidget { $0 }, provisionalNativeWindow)
                    XCTAssertTrue(group._gtkNotebook(for: secondDestinationId) === secondDestinationNotebook)
                    XCTAssertEqual(emptyWindowBuildIds.filter { $0 == secondDestinationId }.count, 1)
                    XCTAssertFalse(group._gtkShowsEmptyWindowContent(for: secondDestinationId))
                    XCTAssertEqual(secondDestinationNotebook.pageCount, 1)
                    XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == windowId })?.tabIds, [1])
                    XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == secondDestinationId })?.tabIds, [2])
                    XCTAssertTrue(secondDestinationNotebook.index(of: secondPage) >= 0)
                    XCTAssertTrue(secondPage.children.contains(where: { $0 === secondContent }))
                    XCTAssertTrue(group._gtkWindow(for: windowId) === nativeWindow)
                    XCTAssertTrue(group._gtkNotebook(for: windowId) === sourceNotebook)

                    _ = group.moveTab(1, to: secondDestinationId, at: 1)
                    XCTAssertTrue(group._gtkShowsEmptyWindowContent(for: windowId))
                    XCTAssertTrue(group._gtkEmptyWindowView(for: windowId) === placeholder)
                    XCTAssertEqual(sourceNotebook.pageCount, 0)
                    XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == windowId })?.tabIds, [])
                    XCTAssertEqual(Set(group.layoutState.wrappedValue.tabIds), Set([1, 2]))
                    XCTAssertEqual(Set(source.wrappedValue.map(\.id)), Set([1, 2]))

                    guard let abortedDestinationId = group._gtkRequestTearoutForTesting(AnyHashable(1)) else {
                        XCTFail("A pending tear-out must allocate a provisional presentation before it aborts")
                        application.quit()
                        return
                    }
                    let builderIdsBeforeAbort = emptyWindowBuildIds
                    XCTAssertFalse(emptyWindowBuildIds.contains(abortedDestinationId))
                    _ = application.runtime.scheduleNativeIdle {
                        XCTAssertEqual(emptyWindowBuildIds, builderIdsBeforeAbort)
                        XCTAssertNil(group._gtkProvisionalWindowId(for: AnyHashable(1)))
                        XCTAssertNil(group._gtkWindow(for: abortedDestinationId))
                        XCTAssertEqual(secondDestinationPlaceholder.attachCount, 0, "An unshown placeholder is never attached during teardown")
                        XCTAssertEqual(secondDestinationPlaceholder.detachCount, 0)
                        XCTAssertEqual(emptyWindowBuildIds.filter { $0 == secondDestinationId }.count, 1)
                        XCTAssertEqual(materializedWindowIds.filter { $0 == secondDestinationId }.count, 1)

                        group._teardownGTKRuntime()
                        XCTAssertEqual(group._gtkRuntimeTeardownCountForTesting, 1)
                        XCTAssertEqual(group._gtkMaterializedWindowCount, 0)
                        XCTAssertEqual(firstDestinationPlaceholderForTeardown?.attachCount, 2)
                        XCTAssertEqual(firstDestinationPlaceholderForTeardown?.detachCount, 2)
                        XCTAssertEqual(secondDestinationPlaceholderForTeardown?.attachCount, 0)
                        XCTAssertEqual(secondDestinationPlaceholderForTeardown?.detachCount, 0)
                        XCTAssertEqual(placeholder.attachCount, 3)
                        XCTAssertEqual(placeholder.detachCount, 3)
                        XCTAssertNil(firstDestinationWindowForTeardown?.withNativeWidget { pointer in
                            gtk_window_get_child(
                                UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: GtkWindow.self)
                            )
                        })
                        application.quit()
                    }
                }
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testDirectLayoutWritesKeepRegisteredSourceTabsUntilExplicitClose() async {
        gtk_init()
        let windowId = UUID()
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, title: "First"),
            Item(id: 2, title: "Second")
        ])
        let sourceChanges = State<[[Int]]>(wrappedValue: [])
        let sourceChangeHolder = TempStatesHolder()
        source.listen { _, newValue in
            sourceChanges.wrappedValue.append(newValue.map(\.id))
        }.hold(in: sourceChangeHolder)
        let layout = UState<WindowTabLayout<Int>>(wrappedValue: .singleWindow([1, 2], windowId: windowId))
        let collection = ForEach(source) { item in
            WindowTab(id: item.id) { GTKBox() }
                .title(item.title)
        }
        let group = WindowTabGroup(layout) { collection }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            guard let notebook = group._gtkNotebook(for: windowId),
                  let firstTab = group._gtkRegisteredTab(for: AnyHashable(1)),
                  let secondTab = group._gtkRegisteredTab(for: AnyHashable(2)) else {
                XCTFail("Both source tabs must be registered before a layout placement write")
                application.quit()
                return
            }
            let firstSourceEventCount = sourceChanges.wrappedValue.count
            layout.wrappedValue = WindowTabLayout(windows: [
                .init(id: windowId, tabIds: [1], selectedTabId: 1)
            ], activeWindowId: windowId)

            XCTAssertEqual(sourceChanges.wrappedValue.count, firstSourceEventCount)
            XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
            XCTAssertTrue(group._gtkRegisteredTab(for: AnyHashable(1)) === firstTab)
            XCTAssertTrue(group._gtkRegisteredTab(for: AnyHashable(2)) === secondTab)
            XCTAssertEqual(layout.wrappedValue.windows.first(where: { $0.id == windowId })?.tabIds, [1, 2])
            XCTAssertEqual(notebook.pageCount, 2)

            let closeEventCount = sourceChanges.wrappedValue.count
            _ = group.requestCloseTab(2)
            XCTAssertEqual(sourceChanges.wrappedValue.count, closeEventCount + 1)
            XCTAssertEqual(sourceChanges.wrappedValue.last, [1])
            XCTAssertEqual(source.wrappedValue.map(\.id), [1])
            XCTAssertTrue(group._gtkRegisteredTab(for: AnyHashable(1)) === firstTab)
            XCTAssertNil(group._gtkRegisteredTab(for: AnyHashable(2)))
            XCTAssertEqual(layout.wrappedValue.tabIds, [1])
            XCTAssertEqual(notebook.pageCount, 1)
            XCTAssertEqual(group._gtkPageTabIds(for: windowId), [AnyHashable(1)])

            group._teardownGTKRuntime()
            sourceChangeHolder.invalidateStates()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testA03SourceIdentityOrderUpdatesAndSuppressedFeedback() async {
        gtk_init()
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, title: "One"),
            Item(id: 2, title: "Two")
        ])
        var configuredIds: [Int] = []
        let collection = WindowTabForEach(
            source,
            configure: { item, tab in
                configuredIds.append(item.id)
                return tab
            },
            update: { item, tab in
                _ = tab.title(item.title)
            }
        )
        let group = WindowTabGroup(WindowTabLayout<Int>.empty) { collection }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let windowId = group.layoutState.wrappedValue.windows[0].id
            let originalTabs = collection.currentTabs

            source.wrappedValue = [
                Item(id: 2, title: "Two updated"),
                Item(id: 1, title: "One"),
                Item(id: 3, title: "Three")
            ]
            let updatedTabs = collection.currentTabs
            XCTAssertEqual(configuredIds, [1, 2, 3])
            XCTAssertTrue(originalTabs[0].1 === updatedTabs[1].1)
            XCTAssertEqual((updatedTabs[0].1 as? WindowTab<Int>)?.titleValue, "Two updated")
            XCTAssertEqual(group._gtkPageTabIds(for: windowId), [
                AnyHashable(2), AnyHashable(1), AnyHashable(3)
            ])

            source.wrappedValue = [Item(id: 2, title: "Two final"), Item(id: 3, title: "Three")]
            XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [2, 3])
            XCTAssertEqual(group._gtkPageTabIds(for: windowId), [AnyHashable(2), AnyHashable(3)])
            XCTAssertEqual((collection.currentTabs[0].1 as? WindowTab<Int>)?.titleValue, "Two final")
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testA19RetryTypedOutcomesAndCloseMaterializationEvents() async {
        gtk_init()
        let windowId = UUID()
        let layout = WindowTabLayout<Int>.singleWindow([7], windowId: windowId)
        let tab = WindowTab(id: 7) { GTKBox() }
        var closeDecision: WindowTabCloseDecision = .deny
        var closeRequestCount = 0
        var events: [WindowTabGroupEvent] = []
        let group = WindowTabGroup(layout) { tab }
        _ = group.onMaterializationEvent { events.append($0) }
        XCTAssertEqual(group.materializationState(for: windowId), .unrequested)
        XCTAssertEqual(group.retryMaterialization(for: windowId), .requested)
        XCTAssertEqual(group.materializationState(for: windowId), .unrequested)
        XCTAssertTrue(events.contains(.materializationChanged(windowId: windowId, state: .unrequested)))
        _ = group
            .onCloseRequest { _, _ in
                closeRequestCount += 1
                return closeDecision
            }

        XCTAssertEqual(group.retryMaterialization(for: UUID()), .windowNotFound)
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            XCTAssertEqual(group.retryMaterialization(for: windowId), .alreadyMaterialized)
            XCTAssertEqual(group.materializationState(for: windowId), .materializedNative(connection: .connected))
            XCTAssertEqual(closeRequestCount, 0)

            _ = tab.canClose(false)
            _ = group.requestCloseTab(7)
            XCTAssertEqual(closeRequestCount, 0, "A locally denied close must not call the group handler")
            _ = tab.canClose(true)
            _ = group.requestCloseTab(7)
            XCTAssertEqual(closeRequestCount, 1)
            XCTAssertTrue(group.layoutState.wrappedValue.tabIds.contains(7))

            closeDecision = .allow
            _ = group.requestCloseTab(7)
            XCTAssertEqual(closeRequestCount, 2)
            XCTAssertTrue(group.layoutState.wrappedValue.tabIds.isEmpty)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 1)
            XCTAssertEqual(group.materializationState(for: windowId), .materializedNative(connection: .connected))
            XCTAssertTrue(events.contains(.materializationChanged(
                windowId: windowId,
                state: .materializedNative(connection: .connected)
            )))
            XCTAssertEqual(events.filter {
                if case .windowDiscarded(let id, nil) = $0 { return id == windowId }
                return false
            }.count, 0)
            let terminalEventCount = events.count
            group._teardownGTKRuntime()
            group.layoutState.wrappedValue = .empty
            XCTAssertEqual(events.count, terminalEventCount, "Terminal teardown must suppress stale callbacks")
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testA16ZeroGroupNaturalExitHasNoWindowOrHiddenHold() async {
        gtk_init()
        let app = GTKWindowTabGroupRootTestApp()
        XCTAssertEqual(app.run(), 0)
        XCTAssertEqual(app.bodyCount, 1)
        XCTAssertTrue(app.observedRetainedRoot)
        XCTAssertEqual(app._materializedGTKWindowCount, 0)
        XCTAssertFalse(app._retainsGTKWindowTabGroupRoot)

        let emptyApp = GTKEmptyWindowTabGroupTestApp()
        XCTAssertEqual(emptyApp.run(), 0, "A zero-group root must use GApplication's natural zero-window exit")
        XCTAssertEqual(emptyApp.bodyCount, 1)
        XCTAssertEqual(emptyApp._materializedGTKWindowCount, 0)
    }

    func testA04TwoExactPresentationPairsAndSelectedLazyContent() async {
        gtk_init()
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        var builds: [Int: Int] = [:]
        let tabs = (1...3).map { id in
            WindowTab(id: id) {
                builds[id, default: 0] += 1
                return GTKBox()
            }
        }
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: firstWindowId, tabIds: [1, 2], selectedTabId: 2),
            .init(id: secondWindowId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: firstWindowId)
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)
            let firstNotebook = group._gtkNotebook(for: firstWindowId)!
            let secondNotebook = group._gtkNotebook(for: secondWindowId)!
            XCTAssertFalse(firstNotebook === secondNotebook)
            XCTAssertFalse(group._gtkWindow(for: firstWindowId)! === group._gtkWindow(for: secondWindowId)!)
            XCTAssertEqual(firstNotebook.pageCount, 2)
            XCTAssertEqual(secondNotebook.pageCount, 1)
            XCTAssertEqual(group._gtkPageTabIds(for: firstWindowId), [AnyHashable(1), AnyHashable(2)])
            XCTAssertEqual(builds[1], nil)
            XCTAssertEqual(builds[2], 1)
            XCTAssertEqual(builds[3], 1)
            XCTAssertTrue(firstNotebook.isTabReorderable(tabs[0].pageHost))
            XCTAssertTrue(firstNotebook.isTabDetachable(tabs[0].pageHost))
            _ = application.runtime.scheduleNativeIdle { application.quit() }
        }
        XCTAssertEqual(status, 0)
    }

    func testA05NativeReorderAndSelectionReconcileToLayoutAndSource() async {
        gtk_init()
        let source = State<[Item]>(wrappedValue: [Item(id: 1, title: "One"), Item(id: 2, title: "Two"), Item(id: 3, title: "Three")])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let layout = UState(wrappedValue: WindowTabLayout<Int>.singleWindow([1, 2, 3]))
        let group = WindowTabGroup(layout) { collection }
        XCTAssertTrue(group.layoutState === layout)

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let windowId = group.layoutState.wrappedValue.windows[0].id
            let notebook = group._gtkNotebook(for: windowId)!
            let page = group._gtkNativePage(for: AnyHashable(2))!
            notebook.reorderPage(page, to: 0)
            notebook.currentPageIndex = 1
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(group.layoutState.wrappedValue.windows[0].tabIds, [2, 1, 3])
                XCTAssertEqual(group.layoutState.wrappedValue.windows[0].selectedTabId, 1)
                XCTAssertEqual(layout.wrappedValue.windows[0].tabIds, [2, 1, 3])
                XCTAssertEqual(layout.wrappedValue.windows[0].selectedTabId, 1)
                XCTAssertEqual(source.wrappedValue.map(\.id), [2, 1, 3])
                XCTAssertEqual(notebook.page(at: 0), Optional(page.withNativeWidget { $0 }))
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA06RemoveOnlyRestoresAndAddedRemovedEitherOrderCommitOnce() async {
        gtk_init()
        let sourceWindowId = UUID()
        let destinationWindowId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: sourceWindowId, tabIds: [1, 2], selectedTabId: 1),
            .init(id: destinationWindowId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: sourceWindowId)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let firstPage = tabs[0].pageHost
        let firstLabel = tabs[0].tabLabel
        let secondPage = tabs[1].pageHost
        let secondLabel = tabs[1].tabLabel
        let discardedSourceCount = State<Int>(wrappedValue: 0)
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onMaterializationEvent { event in
            if case .windowDiscarded(let id, nil) = event, id == sourceWindowId { discardedSourceCount.wrappedValue += 1 }
        }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let sourceNotebook = group._gtkNotebook(for: sourceWindowId)!
            let destinationNotebook = group._gtkNotebook(for: destinationWindowId)!
            sourceNotebook.detachTab(firstPage)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertTrue(group.layoutState.wrappedValue.tabIds.contains(1), "page-removed alone must not close a registered tab")
                XCTAssertEqual(sourceNotebook.index(of: firstPage), 0, "remove-only observation converges the exact host back")
                XCTAssertEqual(discardedSourceCount.wrappedValue, 0)

                sourceNotebook.detachTab(firstPage)
                XCTAssertGreaterThanOrEqual(destinationNotebook.insertPage(firstPage, label: firstLabel, at: 0), 0)
                _ = application.runtime.scheduleNativeIdle {
                    XCTAssertEqual(group.layoutState.wrappedValue.window(containing: 1)?.id, destinationWindowId)
                    XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == destinationWindowId })?.tabIds, [1, 3])
                    XCTAssertGreaterThanOrEqual(destinationNotebook.index(of: firstPage), 0)
                    XCTAssertTrue(tabs[0].tabLabel === firstLabel)
                    XCTAssertEqual(discardedSourceCount.wrappedValue, 0, "a source that retains tab 2 is not discarded")

                    sourceNotebook.detachTab(secondPage)
                    XCTAssertGreaterThanOrEqual(destinationNotebook.insertPage(secondPage, label: secondLabel, at: 0), 0)
                    group._gtkReplaySignalOrderForTesting(AnyHashable(2), signals: ["page-added", "page-removed"], in: destinationWindowId)
                    _ = application.runtime.scheduleNativeIdle {
                        XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == destinationWindowId })?.tabIds, [2, 1, 3])
                        XCTAssertEqual(destinationNotebook.index(of: secondPage), 0)
                        XCTAssertTrue(tabs[1].tabLabel === secondLabel)
                        XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == sourceWindowId })?.tabIds, [])
                        XCTAssertEqual(discardedSourceCount.wrappedValue, 0, "Moving the final tab preserves the logical source window")
                        XCTAssertNotNil(group._gtkWindow(for: sourceWindowId))
                        application.quit()
                    }
                }
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA07CallerMoveBeforeSettleWinsWithoutNativeResurrection() async {
        gtk_init()
        let sourceId = UUID()
        let destinationId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: sourceId, tabIds: [1, 2], selectedTabId: 1),
            .init(id: destinationId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: sourceId)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let source = group._gtkNotebook(for: sourceId)!
            let destination = group._gtkNotebook(for: destinationId)!
            source.detachTab(tabs[0].pageHost)
            XCTAssertGreaterThanOrEqual(destination.insertPage(tabs[0].pageHost, label: tabs[0].tabLabel, at: 0), 0)
            group.layoutState.wrappedValue = layout.moving(1, to: sourceId, at: 1)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == sourceId })?.tabIds, [2, 1])
                XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == destinationId })?.tabIds, [3])
                XCTAssertEqual(source.index(of: tabs[0].pageHost), 1)
                XCTAssertEqual(destination.index(of: tabs[0].pageHost), -1)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA08SingletonMoveToExistingGroupDiscardsSourceExactlyOnce() async {
        gtk_init()
        let singletonId = UUID()
        let destinationId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: singletonId, tabIds: [1], selectedTabId: 1),
            .init(id: destinationId, tabIds: [2], selectedTabId: 2)
        ], activeWindowId: singletonId)
        let tabs = [WindowTab(id: 1) { GTKBox() }, WindowTab(id: 2) { GTKBox() }]
        let discards = State<[UUID]>(wrappedValue: [])
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1] }
        _ = group.onMaterializationEvent { if case .windowDiscarded(let id, nil) = $0 { discards.wrappedValue.append(id) } }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let source = group._gtkNotebook(for: singletonId)!
            let destination = group._gtkNotebook(for: destinationId)!
            source.detachTab(tabs[0].pageHost)
            _ = destination.insertPage(tabs[0].pageHost, label: tabs[0].tabLabel, at: 0)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == singletonId })?.tabIds, [])
                XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == destinationId })?.tabIds, [1, 2])
                XCTAssertGreaterThanOrEqual(destination.index(of: tabs[0].pageHost), 0)
                XCTAssertEqual(discards.wrappedValue.filter { $0 == singletonId }.count, 0)
                XCTAssertNotNil(group._gtkWindow(for: singletonId))
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA09ProgrammaticMoveDetachMergeRetainsExactPageContentAndLabel() async {
        gtk_init()
        let firstId = UUID()
        let secondId = UUID()
        let detachedId = UUID()
        var buildCount = 0
        let root = GTKBox()
        let first = WindowTab(id: 1) { buildCount += 1; return root }
        let second = WindowTab(id: 2) { GTKBox() }
        let third = WindowTab(id: 3) { GTKBox() }
        let group = WindowTabGroup(WindowTabLayout<Int>(windows: [
            .init(id: firstId, tabIds: [1, 2], selectedTabId: 1),
            .init(id: secondId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: firstId)) { first; second; third }
        let page = first.pageHost
        let label = first.tabLabel

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            _ = group.moveTab(1, from: firstId, to: secondId, at: 0)
            XCTAssertTrue(page === first.pageHost)
            XCTAssertTrue(label === first.tabLabel)
            XCTAssertTrue(group._gtkNotebook(for: secondId)!.index(of: page) >= 0)
            _ = group.detachTab(3, from: secondId, into: detachedId)
            _ = group.mergeWindow(detachedId, into: firstId)
            XCTAssertTrue(group._gtkNotebook(for: secondId)!.index(of: page) >= 0)
            XCTAssertFalse(group._gtkNotebook(for: firstId)!.index(of: page) >= 0,
                            "Merging a different detached group must preserve the tab's current destination")
            XCTAssertEqual(first.pageHost.children.count, 1)
            XCTAssertTrue(first.pageHost.children[0] === root)
            XCTAssertEqual(buildCount, 1)
            _ = application.runtime.scheduleNativeIdle { application.quit() }
        }
        XCTAssertEqual(status, 0)
    }

    func testA10ExactProvisionalArrivalCommitsReservedGroupOnceWithoutEarlyEvent() async {
        gtk_init()
        let sourceId = UUID()
        let otherId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: sourceId, tabIds: [1, 2], selectedTabId: 1),
            .init(id: otherId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: sourceId)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let events = State<[WindowTabGroupEvent]>(wrappedValue: [])
        let closeRequests = State<[Int]>(wrappedValue: [])
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onCloseRequest { id, _ in
            closeRequests.wrappedValue.append(id)
            return .deny
        }.onMaterializationEvent { events.wrappedValue.append($0) }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let page = tabs[0].pageHost
            let label = tabs[0].tabLabel
            let source = group._gtkNotebook(for: sourceId)!
            guard let reservedId = group._gtkRequestTearoutForTesting(AnyHashable(1)),
                  let provisional = group._gtkProvisionalNotebook(for: AnyHashable(1)) else {
                XCTFail("A valid multi-tab semantic request must reserve a provisional native destination")
                application.quit()
                return
            }
            XCTAssertFalse(group.layoutState.wrappedValue.windows.contains(where: { $0.id == reservedId }))
            XCTAssertFalse(events.wrappedValue.contains(.materializationChanged(windowId: reservedId, state: .materializedNative(connection: .connected))))
            source.detachTab(page)
            XCTAssertGreaterThanOrEqual(provisional.insertPage(page, label: label, at: 0), 0)
            XCTAssertTrue(group.layoutState.wrappedValue.windows.contains(where: { $0.id == reservedId }) == false)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(group.layoutState.wrappedValue.window(containing: 1)?.id, reservedId)
                XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == reservedId })?.tabIds, [1])
                XCTAssertTrue(group._gtkNotebook(for: reservedId) === provisional)
                XCTAssertEqual(provisional.index(of: page), 0)
                XCTAssertTrue(tabs[0].tabLabel === label)
                XCTAssertEqual(events.wrappedValue.filter { $0 == .materializationChanged(windowId: reservedId, state: .materializedNative(connection: .connected)) }.count, 1)

                let promotedWindow = group._gtkWindow(for: reservedId)!
                let layoutBeforeClose = group.layoutState.wrappedValue
                emitGTKWindowCloseRequest(promotedWindow)
                XCTAssertEqual(closeRequests.wrappedValue, [1], "The promoted native window must route close through Ultra's veto")
                XCTAssertEqual(group.layoutState.wrappedValue, layoutBeforeClose)
                XCTAssertTrue(group._gtkWindow(for: reservedId) === promotedWindow)
                XCTAssertEqual(group._gtkMaterializedWindowCount, 3)

                provisional.detachTab(page)
                XCTAssertGreaterThanOrEqual(source.insertPage(page, label: label, at: 0), 0)
                _ = application.runtime.scheduleNativeIdle {
                    XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == sourceId })?.tabIds, [1, 2])
                    XCTAssertNotEqual(group.layoutState.wrappedValue.window(containing: 1)?.id, reservedId)
                    XCTAssertTrue(group._gtkNotebook(for: sourceId) === source)
                    XCTAssertGreaterThanOrEqual(source.index(of: page), 0)
                    XCTAssertTrue(tabs[0].pageHost === page)
                    XCTAssertTrue(tabs[0].tabLabel === label)
                    XCTAssertEqual(group.layoutState.wrappedValue.windows.first(where: { $0.id == reservedId })?.tabIds, [])
                    XCTAssertNotNil(group._gtkNotebook(for: reservedId))
                    XCTAssertNotNil(group._gtkWindow(for: reservedId))
                    XCTAssertEqual(group._gtkMaterializedWindowCount, 3)
                    XCTAssertEqual(events.wrappedValue.filter { $0 == .windowDiscarded(windowId: reservedId, sessionIdentifier: nil) }.count, 0)
                    XCTAssertEqual(events.wrappedValue.filter { $0 == .materializationChanged(windowId: reservedId, state: .materializedNative(connection: .connected)) }.count, 1)
                    application.quit()
                }

            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA11NoExactArrivalAbortsWithoutPublicEventOrCommittedGroup() async {
        gtk_init()
        let sourceId = UUID()
        let otherId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: sourceId, tabIds: [1, 2], selectedTabId: 1),
            .init(id: otherId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: sourceId)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let events = State<[WindowTabGroupEvent]>(wrappedValue: [])
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onMaterializationEvent { events.wrappedValue.append($0) }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let before = group._gtkMaterializedWindowCount
            let allocationsBefore = group._gtkPresentationAllocationCount
            let reserved = group._gtkRequestTearoutForTesting(AnyHashable(1))!
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(group._gtkMaterializedWindowCount, before)
                XCTAssertEqual(group._gtkPresentationAllocationCount, allocationsBefore + 1, "The provisional presentation is allocated once then retired after no arrival")
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(1)))
                XCTAssertNil(group._gtkWindow(for: reserved))
                XCTAssertFalse(group.layoutState.wrappedValue.windows.contains(where: { $0.id == reserved }))
                XCTAssertFalse(events.wrappedValue.contains(.materializationChanged(windowId: reserved, state: .materializedNative(connection: .connected))))
                XCTAssertTrue(group.layoutState.wrappedValue.tabIds.contains(1))
                XCTAssertEqual(group._gtkNotebook(for: sourceId)!.index(of: tabs[0].pageHost), 0)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA12ArrivedPageRollsBackBeforeStaleProvisionalDestroy() async {
        gtk_init()
        let sourceId = UUID()
        let destinationId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: sourceId, tabIds: [1, 2], selectedTabId: 1),
            .init(id: destinationId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: sourceId)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let reserved = group._gtkRequestTearoutForTesting(AnyHashable(1))!
            let provisional = group._gtkProvisionalNotebook(for: AnyHashable(1))!
            let page = tabs[0].pageHost
            let label = tabs[0].tabLabel
            group._gtkNotebook(for: sourceId)!.detachTab(page)
            XCTAssertGreaterThanOrEqual(provisional.insertPage(page, label: label, at: 0), 0)
            group.layoutState.wrappedValue = layout.moving(1, to: destinationId, at: 1)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(1)))
                XCTAssertNil(group._gtkWindow(for: reserved))
                XCTAssertFalse(group.layoutState.wrappedValue.windows.contains(where: { $0.id == reserved }))
                XCTAssertEqual(group.layoutState.wrappedValue.window(containing: 1)?.id, destinationId)
                XCTAssertEqual(group._gtkNotebook(for: destinationId)!.index(of: page), 1)
                XCTAssertTrue(tabs[0].tabLabel === label)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA13SourceDeletionAfterArrivalNeverResurrectsTheTab() async {
        gtk_init()
        let source = State<[Item]>(wrappedValue: [Item(id: 1, title: "One"), Item(id: 2, title: "Two")])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1, 2])) { collection }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let sourceId = group.layoutState.wrappedValue.windows[0].id
            let reserved = group._gtkRequestTearoutForTesting(AnyHashable(1))!
            let page = group._gtkNativePage(for: AnyHashable(1))!
            let label = (collection.currentTabs.first(where: { $0.0 == AnyHashable(1) })?.1 as? WindowTab<Int>)!.tabLabel
            let provisional = group._gtkProvisionalNotebook(for: AnyHashable(1))!
            group._gtkNotebook(for: sourceId)!.detachTab(page)
            XCTAssertGreaterThanOrEqual(provisional.insertPage(page, label: label, at: 0), 0)
            source.wrappedValue = [Item(id: 2, title: "Two")]
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(source.wrappedValue.map(\.id), [2])
                XCTAssertFalse(group.layoutState.wrappedValue.tabIds.contains(1))
                XCTAssertNil(group._gtkNativePage(for: AnyHashable(1)))
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(1)))
                XCTAssertNil(group._gtkWindow(for: reserved))
                XCTAssertFalse(group.layoutState.wrappedValue.windows.contains(where: { $0.id == reserved }))
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA14DuplicateStaleTokenMergeAndTerminalTeardownAreFenced() async {
        gtk_init()
        let sourceId = UUID()
        let destinationId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: sourceId, tabIds: [1, 2], selectedTabId: 1),
            .init(id: destinationId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: sourceId)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let events = State<[WindowTabGroupEvent]>(wrappedValue: [])
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onMaterializationEvent { events.wrappedValue.append($0) }
        let status = runGTKWindowTabGroupApp { application in
            let keepAlive = application.makeWindow()
            keepAlive.setChild(GTKBox())
            keepAlive.present()
            group._bindGTKRuntime(to: application)
            group.activate()
            let reserved = group._gtkRequestTearoutForTesting(AnyHashable(1))!
            let staleToken = group._gtkTearoutTokenForTesting(AnyHashable(1))!
            XCTAssertEqual(group._gtkRequestTearoutForTesting(AnyHashable(1)), reserved, "Duplicate request reuses the exact provisional destination")
            let page = tabs[0].pageHost
            _ = group.mergeWindow(sourceId, into: destinationId)
            group._gtkReplayTearoutSettlementForTesting(staleToken)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertFalse(group.layoutState.wrappedValue.windows.contains(where: { $0.id == reserved }))
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(1)))
                XCTAssertEqual(group._gtkNotebook(for: destinationId)!.index(of: page), 1)

                _ = group._gtkRequestTearoutForTesting(AnyHashable(2))
                let pending = group._gtkProvisionalNotebook(for: AnyHashable(2))!
                group._gtkNotebook(for: destinationId)!.detachTab(tabs[1].pageHost)
                _ = pending.insertPage(tabs[1].pageHost, label: tabs[1].tabLabel, at: 0)
                let eventCountBeforeTerminalTeardown = events.wrappedValue.count
                group._teardownGTKRuntime()
                XCTAssertEqual(group._gtkMaterializedWindowCount, 0)
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(2)))
                _ = application.runtime.scheduleNativeIdle {
                    XCTAssertEqual(events.wrappedValue.count, eventCountBeforeTerminalTeardown, "Terminal teardown admits no delayed public callback")
                    XCTAssertFalse(group.layoutState.wrappedValue.windows.contains(where: { $0.id == reserved }))
                    application.quit()
                }
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA15SingletonRootTearoutIsNilWithoutAllocationAndDetachIsNoOp() async {
        gtk_init()
        let windowId = UUID()
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1], windowId: windowId)) {
            WindowTab(id: 1) { GTKBox() }
        }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let before = group._gtkMaterializedWindowCount
            let allocationsBefore = group._gtkPresentationAllocationCount
            XCTAssertNil(group._gtkRequestTearoutForTesting(AnyHashable(1)))
            let newId = UUID()
            _ = group.detachTab(1, from: windowId, into: newId)
            XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [windowId])
            XCTAssertEqual(group._gtkMaterializedWindowCount, before)
            XCTAssertEqual(group._gtkPresentationAllocationCount, allocationsBefore, "A singleton root request must be rejected before presentation allocation")
            XCTAssertNil(group._gtkWindow(for: newId))
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testA17GroupCloseVetoLaterTabHandledAndExplicitCloseAreAtomic() async {
        gtk_init()
        let windowId = UUID()
        let otherId = UUID()
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: windowId, tabIds: [1, 2], selectedTabId: 1),
            .init(id: otherId, tabIds: [3], selectedTabId: 3)
        ], activeWindowId: windowId)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let decisions = State<[Int: WindowTabCloseDecision]>(wrappedValue: [1: .allow, 2: .deny])
        let requests = State<[Int]>(wrappedValue: [])
        let mutateEarlierClosePermission = State<Bool>(wrappedValue: false)
        let group = WindowTabGroup(layout) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onCloseRequest { id, _ in
            requests.wrappedValue.append(id)
            if id == 2 && mutateEarlierClosePermission.wrappedValue { _ = tabs[0].canClose(false) }
            return decisions.wrappedValue[id] ?? .allow
        }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let window = group._gtkWindow(for: windowId)!
            emitGTKWindowCloseRequest(window)
            XCTAssertEqual(requests.wrappedValue, [1, 2], "The later-tab veto is evaluated after the earlier allow")
            XCTAssertEqual(group.layoutState.wrappedValue, layout)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)

            decisions.wrappedValue = [1: .handled, 2: .allow]
            emitGTKWindowCloseRequest(window)
            XCTAssertEqual(requests.wrappedValue, [1, 2, 1, 2])
            XCTAssertEqual(group.layoutState.wrappedValue, layout)

            decisions.wrappedValue = [1: .allow, 2: .allow]
            mutateEarlierClosePermission.wrappedValue = true
            emitGTKWindowCloseRequest(window)
            XCTAssertEqual(requests.wrappedValue, [1, 2, 1, 2, 1, 2])
            XCTAssertEqual(group.layoutState.wrappedValue, layout, "A callback that revokes an earlier tab's close permission vetoes the whole group")
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)

            mutateEarlierClosePermission.wrappedValue = false
            _ = tabs[0].canClose(true)
            decisions.wrappedValue = [1: .handled, 2: .allow]
            _ = group.requestCloseTab(1)
            XCTAssertEqual(requests.wrappedValue.last, 1)
            XCTAssertEqual(group.layoutState.wrappedValue, layout, "An explicit handled close must not mutate layout")
            _ = application.runtime.scheduleNativeIdle { application.quit() }
        }
        XCTAssertEqual(status, 0)
    }

    func testA18AllowedGroupCloseRemovesOnlyItsPresentationSourceAndEmitsNilDiscard() async {
        gtk_init()
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, title: "One", domainValue: "remove-with-presentation"),
            Item(id: 2, title: "Two", domainValue: "remove-with-presentation"),
            Item(id: 3, title: "Keep", domainValue: "domain-preserved")
        ])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: UUID(), tabIds: [1, 2], selectedTabId: 1),
            .init(id: UUID(), tabIds: [3], selectedTabId: 3)
        ], activeWindowId: nil)
        let closingId = layout.windows[0].id
        let remainingId = layout.windows[1].id
        let events = State<[WindowTabGroupEvent]>(wrappedValue: [])
        let group = WindowTabGroup(layout) { collection }
        _ = group.onCloseRequest { _, _ in .allow }
            .onMaterializationEvent { events.wrappedValue.append($0) }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            emitGTKWindowCloseRequest(group._gtkWindow(for: closingId)!)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(source.wrappedValue.map(\.id), [3])
                XCTAssertEqual(source.wrappedValue.first?.domainValue, "domain-preserved")
                XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [remainingId])
                XCTAssertEqual(group._gtkMaterializedWindowCount, 1)
                XCTAssertNil(group._gtkWindow(for: closingId))
                XCTAssertNotNil(group._gtkWindow(for: remainingId))
                XCTAssertEqual(events.wrappedValue.filter { $0 == .windowDiscarded(windowId: closingId, sessionIdentifier: nil) }.count, 1)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testP04SelectedCrossWindowTransferSettlesBeforeIncidentalSourceSelection() async {
        gtk_init()
        let sourceId = UUID()
        let destinationId = UUID()
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, title: "One"), Item(id: 2, title: "Two"), Item(id: 3, title: "Three"),
            Item(id: 4, title: "Four"), Item(id: 5, title: "Five")
        ])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: sourceId, tabIds: [2, 1, 3], selectedTabId: 2),
            .init(id: destinationId, tabIds: [4, 5], selectedTabId: 4)
        ], activeWindowId: sourceId)
        let group = WindowTabGroup(layout) { collection }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let sourceNotebook = group._gtkNotebook(for: sourceId)!
            let destinationNotebook = group._gtkNotebook(for: destinationId)!
            let movedPage = group._gtkNativePage(for: AnyHashable(2))!
            let movedTab = group._gtkRegisteredTab(for: AnyHashable(2)) as! _GTKWindowTab
            let movedLabel = movedTab.tabLabel

            // Match GTK's selected-page DnD ordering: selecting the source neighbor
            // is signaled before removal; the destination append and final selection
            // happen before either native idle can settle.
            let traceOffset = group._gtkNativeEventTrace.count
            sourceNotebook.detachTab(movedPage)
            XCTAssertGreaterThanOrEqual(destinationNotebook.insertPage(movedPage, label: movedLabel, at: 2), 0)
            destinationNotebook.currentPageIndex = 2

            let synchronousTrace = Array(group._gtkNativeEventTrace.dropFirst(traceOffset))
            let sourceSwitch = synchronousTrace.firstIndex(of: "signal-exit:switch-page:0")
            let sourceRemoval = synchronousTrace.firstIndex(of: "signal-exit:page-removed:0")
            let destinationAdd = synchronousTrace.firstIndex(of: "signal-exit:page-added:2")
            let destinationSwitch = synchronousTrace.lastIndex(of: "signal-exit:switch-page:2")
            XCTAssertNotNil(sourceSwitch, "expected GTK to report the incidental source-neighbor selection: \(synchronousTrace)")
            XCTAssertNotNil(sourceRemoval, "expected GTK page removal: \(synchronousTrace)")
            XCTAssertNotNil(destinationAdd, "expected GTK destination append: \(synchronousTrace)")
            XCTAssertNotNil(destinationSwitch, "expected GTK final destination selection: \(synchronousTrace)")
            if let sourceSwitch, let sourceRemoval, let destinationAdd, let destinationSwitch {
                XCTAssertLessThan(sourceSwitch, sourceRemoval, "source-neighbor switch-page must precede detach: \(synchronousTrace)")
                XCTAssertLessThan(sourceRemoval, destinationAdd, "detach must precede destination append: \(synchronousTrace)")
                XCTAssertLessThan(destinationAdd, destinationSwitch, "destination append must precede final selection: \(synchronousTrace)")
            }
            XCTAssertFalse(synchronousTrace.contains(where: { $0.hasPrefix("native-idle:") }))

            _ = application.runtime.scheduleNativeIdle {
                let settled = group.layoutState.wrappedValue
                XCTAssertEqual(settled.windows.first(where: { $0.id == sourceId })?.tabIds, [1, 3], "the moved page must not be restored by incidental source selection")
                XCTAssertEqual(settled.windows.first(where: { $0.id == destinationId })?.tabIds, [4, 5, 2])
                XCTAssertEqual(settled.windows.first(where: { $0.id == destinationId })?.selectedTabId, 2)
                XCTAssertEqual(settled.activeWindowId, destinationId, "the later destination selection must remain active after the earlier source-neighbor signal")
                XCTAssertEqual(destinationNotebook.page(at: Int32(destinationNotebook.currentPageIndex)), Optional(movedPage.withNativeWidget { $0 }), "the destination notebook must natively select the moved page")
                XCTAssertEqual(group._gtkPageTabIds(for: sourceId), [AnyHashable(1), AnyHashable(3)])
                XCTAssertEqual(group._gtkPageTabIds(for: destinationId), [AnyHashable(4), AnyHashable(5), AnyHashable(2)])
                XCTAssertEqual(destinationNotebook.index(of: movedPage), 2)
                XCTAssertTrue(group._gtkNativePage(for: AnyHashable(2)) === movedPage)
                XCTAssertTrue((group._gtkRegisteredTab(for: AnyHashable(2)) as? _GTKWindowTab)?.tabLabel === movedLabel)
                XCTAssertEqual(source.wrappedValue.map(\.id), [1, 3, 4, 5, 2])
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testP04LaterNativeSelectionAfterCrossWindowTransferRemainsActive() async {
        gtk_init()
        let sourceId = UUID()
        let destinationId = UUID()
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, title: "One"), Item(id: 2, title: "Two"), Item(id: 3, title: "Three"),
            Item(id: 4, title: "Four"), Item(id: 5, title: "Five")
        ])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let layout = WindowTabLayout<Int>(windows: [
            .init(id: sourceId, tabIds: [2, 1, 3], selectedTabId: 2),
            .init(id: destinationId, tabIds: [4, 5], selectedTabId: 4)
        ], activeWindowId: sourceId)
        let group = WindowTabGroup(layout) { collection }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let sourceNotebook = group._gtkNotebook(for: sourceId)!
            let destinationNotebook = group._gtkNotebook(for: destinationId)!
            let movedPage = group._gtkNativePage(for: AnyHashable(2))!
            let movedTab = group._gtkRegisteredTab(for: AnyHashable(2)) as! _GTKWindowTab

            sourceNotebook.detachTab(movedPage)
            XCTAssertGreaterThanOrEqual(destinationNotebook.insertPage(movedPage, label: movedTab.tabLabel, at: 2), 0)
            destinationNotebook.currentPageIndex = 2
            sourceNotebook.currentPageIndex = 1

            _ = application.runtime.scheduleNativeIdle {
                let settled = group.layoutState.wrappedValue
                XCTAssertEqual(settled.activeWindowId, sourceId, "the last real GTK selection in the batch must remain active")
                XCTAssertEqual(settled.windows.first(where: { $0.id == sourceId })?.selectedTabId, 3)
                XCTAssertEqual(settled.windows.first(where: { $0.id == destinationId })?.selectedTabId, 2)
                XCTAssertEqual(sourceNotebook.page(at: Int32(sourceNotebook.currentPageIndex)), Optional(group._gtkNativePage(for: AnyHashable(3))!.withNativeWidget { $0 }))
                XCTAssertEqual(destinationNotebook.page(at: Int32(destinationNotebook.currentPageIndex)), Optional(movedPage.withNativeWidget { $0 }))
                XCTAssertEqual(group._gtkPageTabIds(for: sourceId), [AnyHashable(1), AnyHashable(3)])
                XCTAssertEqual(group._gtkPageTabIds(for: destinationId), [AnyHashable(4), AnyHashable(5), AnyHashable(2)])
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA20NativeSignalObservationSettlesOnlyAfterSignalStackReturns() async {
        gtk_init()
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1, 2])) {
            WindowTab(id: 1) { GTKBox() }
            WindowTab(id: 2) { GTKBox() }
        }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let windowId = group.layoutState.wrappedValue.windows[0].id
            let notebook = group._gtkNotebook(for: windowId)!
            notebook.reorderPage(group._gtkNativePage(for: AnyHashable(2))!, to: 0)
            let synchronousTrace = group._gtkNativeEventTrace
            XCTAssertTrue(synchronousTrace.contains(where: { $0.hasPrefix("signal-exit:page-reordered") }))
            XCTAssertFalse(synchronousTrace.contains(where: { $0.hasPrefix("native-idle:") }), "The native idle cannot run before the signal stack unwinds")
            _ = application.runtime.scheduleNativeIdle {
                let settledTrace = group._gtkNativeEventTrace
                let signalExit = settledTrace.lastIndex(where: { $0.hasPrefix("signal-exit:") })!
                let nativeIdle = settledTrace.firstIndex(where: { $0.hasPrefix("native-idle:") })!
                XCTAssertLessThan(signalExit, nativeIdle)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }
}

@MainActor
private final class GTKEmptyWindowTabGroupTestApp: App {
    var bodyCount = 0

    override var body: AppBuilderContent {
        bodyCount += 1
        return WindowTabGroup(WindowTabLayout<Int>.empty) {}
    }
}

private struct GTKProbeProject: Identable {
    static var idKey: KeyPath<Self, UUID> { \.id }
    let id: UUID
    let name: String
}

private struct GTKProbeWorkspace: Identable {
    static var idKey: KeyPath<Self, Int> { \.id }
    let id: Int
    let layout: UState<WindowTabLayout<UUID>>
    let openProjects: UltraCore.State<[GTKProbeProject]>

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

@MainActor
private final class GTKDynamicWorkspaceRootCompileApp: App {
    @UltraCore.State var workspaces: [GTKProbeWorkspace] = []

    @AppBuilder
    override var body: AppBuilderContent {
        ForEach($workspaces) { workspace in
            WindowTabGroup(workspace.layout) {
                ForEach(workspace.openProjects) { project in
                    WindowTab(id: project.id) { GTKBox() }
                        .title(project.name)
                }
            } emptyWindow: { _ in
                GTKBox()
            }
        } empty: {
            Window { GTKBox() }
        }
    }
}

private struct GTKAppBuilderProject: Identable {
    static var idKey: KeyPath<Self, Int> { \.id }
    let id: Int
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

private struct GTKAppBuilderWorkspace: Identable {
    static var idKey: KeyPath<Self, Int> { \.id }
    let id: Int
    let projects: UltraCore.State<[GTKAppBuilderProject]>
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

@MainActor
private final class GTKFlatDynamicAppBuilderRuntimeTestApp: App {
    let workspaces = State<[GTKAppBuilderWorkspace]>(wrappedValue: [])
    var groups: [WindowTabGroup<Int>] = []
    var welcomeWindows: [Window] = []
    var tabContentBuildCount = 0

    @AppBuilder
    override var body: AppBuilderContent {
        ForEach(
            workspaces,
            content: { workspace in
                let projectIds = workspace.projects.wrappedValue.map(\.id)
                let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow(projectIds)) {
                    ForEach(workspace.projects) { project in
                        WindowTab(id: project.id) {
                            self.buildProjectContent()
                        }
                    }
                }
                let _ = self.groups.append(group)
                group
            },
            empty: {
                let welcome = Window { GTKBox() }
                let _ = self.welcomeWindows.append(welcome)
                welcome
            }
        )
    }

    private func buildProjectContent() -> GTKBox {
        tabContentBuildCount += 1
        return GTKBox()
    }
}

@MainActor
private final class GTKWeakWindowTabGroupReference {
    weak var value: WindowTabGroup<Int>?
    let identity: ObjectIdentifier
    let generationToken = UUID()

    init(_ group: WindowTabGroup<Int>) {
        value = group
        identity = ObjectIdentifier(group)
    }
}

@MainActor
private func gtkNestedAppBuilderRoot(
    for workspace: GTKAppBuilderWorkspace,
    didBuildGroup: @escaping (WindowTabGroup<Int>) -> Void,
    didBuildCollection: (ObjectIdentifier) -> Void,
    onMaterializationEvent: @escaping (WindowTabGroup<Int>, WindowTabGroupEvent) -> Void
) -> AppBuilderContent {
    let collection = ForEach(
        workspace.projects,
        content: { project in
            let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([project.id])) {
                WindowTab(id: project.id) { GTKBox() }
            }
            let _ = group.onMaterializationEvent { [weak group] event in
                guard let group else { return }
                onMaterializationEvent(group, event)
            }
            let _ = didBuildGroup(group)
            group
        },
        empty: {
            _AppContent(appBuilderContent: .none)
        }
    )
    guard let runtime = collection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime else {
        preconditionFailure("Nested GTK AppBuilder ForEach must expose its runtime")
    }
    didBuildCollection(ObjectIdentifier(runtime))
    return _AppContent(appBuilderContent: .dynamicForEach(runtime))
}

@MainActor
private final class GTKNestedDynamicAppBuilderRuntimeTestApp: App {
    let workspaces = State<[GTKAppBuilderWorkspace]>(wrappedValue: [])
    var groupReferences: [GTKWeakWindowTabGroupReference] = []
    var nestedCollectionIdentities: [ObjectIdentifier] = []
    var stoppedCollectionIdentities: [ObjectIdentifier] = []
    var onGroupMaterialization: ((WindowTabGroup<Int>, WindowTabGroupEvent) -> Void)?

    var latestGroup: WindowTabGroup<Int>? { groupReferences.last?.value }

    @AppBuilder
    override var body: AppBuilderContent {
        ForEach(
            workspaces,
            content: { workspace in
                gtkNestedAppBuilderRoot(
                    for: workspace,
                    didBuildGroup: { [weak self] in self?.groupReferences.append(GTKWeakWindowTabGroupReference($0)) },
                    didBuildCollection: { [weak self] in self?.nestedCollectionIdentities.append($0) },
                    onMaterializationEvent: { [weak self] group, event in
                        self?.onGroupMaterialization?(group, event)
                    }
                )
            },
            empty: {
                _AppContent(appBuilderContent: .none)
            }
        )
    }
}

private struct GTKTerminalWorkspace: Identable {
    static var idKey: KeyPath<Self, Int> { \.id }
    let id: Int
    let layout: UltraCore.State<WindowTabLayout<Int>>

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

@MainActor
private final class GTKMultiWindowTerminalApp: App {
    let workspaces = UltraCore.State<[GTKTerminalWorkspace]>(wrappedValue: [])
    var groupReferences: [GTKWeakWindowTabGroupReference] = []
    var outerCollectionIdentities: [ObjectIdentifier] = []
    var emptyWindowBuildIds: [UUID] = []
    var tabContentBuildCounts: [Int: Int] = [:]
    var replacementGroupForShutdown: WindowTabGroup<Int>?
    var onGroupMaterialization: ((WindowTabGroup<Int>, WindowTabGroupEvent) -> Void)?
    var onEmptyWindowBuild: ((UUID) -> Void)?

    override var body: AppBuilderContent {
        let collection = ForEach(
            workspaces,
            content: { workspace in
                let group = WindowTabGroup(workspace.layout) {
                    WindowTab(id: 1) { self.buildTabContent(id: 1) }
                    WindowTab(id: 2) { self.buildTabContent(id: 2) }
                } emptyWindow: { windowId in
                    self.buildEmptyWindowContent(for: windowId)
                }
                let _ = group.onMaterializationEvent { [weak self, weak group] event in
                    guard let self, let group else { return }
                    self.onGroupMaterialization?(group, event)
                }
                let _ = self.groupReferences.append(GTKWeakWindowTabGroupReference(group))
                group
            },
            empty: {
                _AppContent(appBuilderContent: .none)
            }
        )
        guard let runtime = collection._appBuilderForEachCollection as? any _AppBuilderForEachRuntime else {
            preconditionFailure("GTK terminal regression must use the AppBuilder dynamic collection runtime")
        }
        outerCollectionIdentities.append(ObjectIdentifier(runtime))
        return _AppContent(appBuilderContent: .dynamicForEach(runtime))
    }

    private func buildTabContent(id: Int) -> GTKBox {
        tabContentBuildCounts[id, default: 0] += 1
        return GTKBox()
    }

    private func buildEmptyWindowContent(for windowId: UUID) -> GTKBox {
        emptyWindowBuildIds.append(windowId)
        onEmptyWindowBuild?(windowId)
        return GTKBox()
    }
}

#endif
