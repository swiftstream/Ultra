#if ULTRA_GTK_TESTS

import Foundation
import UltraCore
import UltraCGTK
import UltraGTK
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
private final class GTKWindowTabGroupRootTestApp: App {
    var bodyCount = 0
    var observedRetainedRoot = false

    override var body: AppBuilderContent {
        bodyCount += 1
        let group = WindowTabGroup(WindowTabTopology<Int>.singleGroup([1])) {
            WindowTab(id: 1) { GTKBox() }
        }
        _ = group.onMaterializationEvent { [weak self] event in
            guard case .materializationChanged(
                groupID: _,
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

        let group = WindowTabGroup(WindowTabTopology<Int>.empty) {}
        guard case .windowTabGroup(let parsedGroup) = AppBuilderItem.windowTabGroup(group)._gtkRoot() else {
            return XCTFail("A single GTK WindowTabGroup root must be accepted")
        }
        XCTAssertTrue((parsedGroup as? WindowTabGroup<Int>) === group)

        let mixed = AppBuilderItem.items([
            .windows([rawWindow]),
            .items([.windowTabGroup(group)])
        ])._gtkRoot()
        guard case .invalid(let mixedReason) = mixed else {
            return XCTFail("Mixed raw windows and a group must fail before allocation")
        }
        XCTAssertTrue(mixedReason.contains("cannot mix"))

        let secondGroup = WindowTabGroup(WindowTabTopology<Int>.empty) {}
        let multiple = AppBuilderItem.items([
            .windowTabGroup(group),
            .items([.windowTabGroup(secondGroup)])
        ])._gtkRoot()
        guard case .invalid(let multipleReason) = multiple else {
            return XCTFail("Multiple group roots must fail before allocation")
        }
        XCTAssertTrue(multipleReason.contains("at most one"))
    }

    func testGTKGroupCreatesOneNotebookAndMaterializesOnlySelectedContent() async {
        gtk_init()
        var selectedBuildCount = 0
        var deferredBuildCount = 0
        let firstID = UUID()
        let topology = WindowTabTopology<Int>(
            groups: [.init(id: firstID, tabIDs: [1, 2], selectedTabID: 1)],
            activeGroupID: firstID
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
        let group = WindowTabGroup(topology) { first; second }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()

            XCTAssertEqual(group._gtkMaterializedWindowCount, 1)
            XCTAssertEqual(group._gtkPageTabIDs(for: firstID), [AnyHashable(1), AnyHashable(2)])
            XCTAssertEqual(group._gtkSelectedTabID(for: firstID), AnyHashable(1))
            XCTAssertEqual(selectedBuildCount, 1)
            XCTAssertEqual(deferredBuildCount, 0)
            XCTAssertEqual(first.tabLabel.text, "Initial")

            titleState.wrappedValue = "Updated"
            XCTAssertEqual(first.titleValue, "Updated")
            XCTAssertEqual(first.tabLabel.text, "Updated")

            _ = group.selectTab(2, in: firstID)
            XCTAssertEqual(group._gtkSelectedTabID(for: firstID), AnyHashable(2))
            XCTAssertEqual(selectedBuildCount, 1)
            XCTAssertEqual(deferredBuildCount, 1)
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testA01GroupAwareOperationsRespectSourceMembershipAndCloseScope() async {
        gtk_init()
        let firstGroupID = UUID()
        let secondGroupID = UUID()
        let topology = WindowTabTopology<Int>(
            groups: [
                .init(id: firstGroupID, tabIDs: [1, 2], selectedTabID: 1),
                .init(id: secondGroupID, tabIDs: [3], selectedTabID: 3)
            ],
            activeGroupID: firstGroupID
        )
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        var discarded: [UUID] = []
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onMaterializationEvent { event in
            if case .groupDiscarded(let groupID, let sessionIdentifier) = event {
                XCTAssertNil(sessionIdentifier)
                discarded.append(groupID)
            }
        }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)

            _ = group.selectTab(3, in: firstGroupID)
            _ = group.moveTab(2, from: secondGroupID, to: firstGroupID, at: 0)
            _ = group.detachTab(3, from: firstGroupID, into: UUID())
            XCTAssertEqual(group.topologyState.wrappedValue, topology)

            _ = group.moveTab(2, from: firstGroupID, to: secondGroupID, at: 0)
            XCTAssertEqual(group._gtkPageTabIDs(for: secondGroupID), [AnyHashable(2), AnyHashable(3)])
            XCTAssertEqual(group.topologyState.wrappedValue.groups.first(where: { $0.id == secondGroupID })?.tabIDs, [2, 3])

            let detachedID = UUID()
            _ = group.detachTab(3, from: secondGroupID, into: detachedID)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 3)
            XCTAssertEqual(group._gtkPageTabIDs(for: detachedID), [AnyHashable(3)])

            _ = group.mergeGroup(detachedID, into: firstGroupID)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)
            XCTAssertEqual(group._gtkPageTabIDs(for: firstGroupID), [AnyHashable(1), AnyHashable(3)])
            XCTAssertEqual(discarded.filter { $0 == detachedID }.count, 1)

            _ = group.requestCloseTab(1, in: secondGroupID)
            XCTAssertTrue(group.topologyState.wrappedValue.tabIDs.contains(1), "A group mismatch must be a no-op")
            _ = group.requestCloseTab(1)
            XCTAssertFalse(group.topologyState.wrappedValue.tabIDs.contains(1))
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)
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
        var configuredIDs: [Int] = []
        let collection = WindowTabForEach(
            source,
            configure: { item, tab in
                configuredIDs.append(item.id)
                return tab
            },
            update: { item, tab in
                _ = tab.title(item.title)
            }
        )
        let group = WindowTabGroup(WindowTabTopology<Int>.empty) { collection }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let groupID = group.topologyState.wrappedValue.groups[0].id
            let originalTabs = collection.currentTabs

            source.wrappedValue = [
                Item(id: 2, title: "Two updated"),
                Item(id: 1, title: "One"),
                Item(id: 3, title: "Three")
            ]
            let updatedTabs = collection.currentTabs
            XCTAssertEqual(configuredIDs, [1, 2, 3])
            XCTAssertTrue(originalTabs[0].1 === updatedTabs[1].1)
            XCTAssertEqual((updatedTabs[0].1 as? WindowTab<Int>)?.titleValue, "Two updated")
            XCTAssertEqual(group._gtkPageTabIDs(for: groupID), [
                AnyHashable(2), AnyHashable(1), AnyHashable(3)
            ])

            source.wrappedValue = [Item(id: 2, title: "Two final"), Item(id: 3, title: "Three")]
            XCTAssertEqual(group.topologyState.wrappedValue.tabIDs, [2, 3])
            XCTAssertEqual(group._gtkPageTabIDs(for: groupID), [AnyHashable(2), AnyHashable(3)])
            XCTAssertEqual((collection.currentTabs[0].1 as? WindowTab<Int>)?.titleValue, "Two final")
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testA19RetryTypedOutcomesAndCloseMaterializationEvents() async {
        gtk_init()
        let groupID = UUID()
        let topology = WindowTabTopology<Int>.singleGroup([7], groupID: groupID)
        let tab = WindowTab(id: 7) { GTKBox() }
        var closeDecision: WindowTabCloseDecision = .deny
        var closeRequestCount = 0
        var events: [WindowTabGroupEvent] = []
        let group = WindowTabGroup(topology) { tab }
        _ = group.onMaterializationEvent { events.append($0) }
        XCTAssertEqual(group.materializationState(for: groupID), .unrequested)
        XCTAssertEqual(group.retryMaterialization(for: groupID), .requested)
        XCTAssertEqual(group.materializationState(for: groupID), .unrequested)
        XCTAssertTrue(events.contains(.materializationChanged(groupID: groupID, state: .unrequested)))
        _ = group
            .onCloseRequest { _, _ in
                closeRequestCount += 1
                return closeDecision
            }

        XCTAssertEqual(group.retryMaterialization(for: UUID()), .groupNotFound)
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            XCTAssertEqual(group.retryMaterialization(for: groupID), .alreadyMaterialized)
            XCTAssertEqual(group.materializationState(for: groupID), .materializedNative(connection: .connected))
            XCTAssertEqual(closeRequestCount, 0)

            _ = tab.canClose(false)
            _ = group.requestCloseTab(7)
            XCTAssertEqual(closeRequestCount, 0, "A locally denied close must not call the group handler")
            _ = tab.canClose(true)
            _ = group.requestCloseTab(7)
            XCTAssertEqual(closeRequestCount, 1)
            XCTAssertTrue(group.topologyState.wrappedValue.tabIDs.contains(7))

            closeDecision = .allow
            _ = group.requestCloseTab(7)
            XCTAssertEqual(closeRequestCount, 2)
            XCTAssertTrue(group.topologyState.wrappedValue.tabIDs.isEmpty)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 0)
            XCTAssertTrue(events.contains(.materializationChanged(
                groupID: groupID,
                state: .unrequested
            )))
            XCTAssertTrue(events.contains(.materializationChanged(
                groupID: groupID,
                state: .materializedNative(connection: .connected)
            )))
            XCTAssertEqual(events.filter {
                if case .groupDiscarded(let id, nil) = $0 { return id == groupID }
                return false
            }.count, 1)
            let terminalEventCount = events.count
            group._teardownGTKRuntime()
            group.topologyState.wrappedValue = .empty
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
        let firstGroupID = UUID()
        let secondGroupID = UUID()
        var builds: [Int: Int] = [:]
        let tabs = (1...3).map { id in
            WindowTab(id: id) {
                builds[id, default: 0] += 1
                return GTKBox()
            }
        }
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: firstGroupID, tabIDs: [1, 2], selectedTabID: 2),
            .init(id: secondGroupID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: firstGroupID)
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)
            let firstNotebook = group._gtkNotebook(for: firstGroupID)!
            let secondNotebook = group._gtkNotebook(for: secondGroupID)!
            XCTAssertFalse(firstNotebook === secondNotebook)
            XCTAssertFalse(group._gtkWindow(for: firstGroupID)! === group._gtkWindow(for: secondGroupID)!)
            XCTAssertEqual(firstNotebook.pageCount, 2)
            XCTAssertEqual(secondNotebook.pageCount, 1)
            XCTAssertEqual(group._gtkPageTabIDs(for: firstGroupID), [AnyHashable(1), AnyHashable(2)])
            XCTAssertEqual(builds[1], nil)
            XCTAssertEqual(builds[2], 1)
            XCTAssertEqual(builds[3], 1)
            XCTAssertTrue(firstNotebook.isTabReorderable(tabs[0].pageHost))
            XCTAssertTrue(firstNotebook.isTabDetachable(tabs[0].pageHost))
            _ = application.runtime.scheduleNativeIdle { application.quit() }
        }
        XCTAssertEqual(status, 0)
    }

    func testA05NativeReorderAndSelectionReconcileToTopologyAndSource() async {
        gtk_init()
        let source = State<[Item]>(wrappedValue: [Item(id: 1, title: "One"), Item(id: 2, title: "Two"), Item(id: 3, title: "Three")])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let group = WindowTabGroup(WindowTabTopology<Int>.singleGroup([1, 2, 3])) { collection }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let groupID = group.topologyState.wrappedValue.groups[0].id
            let notebook = group._gtkNotebook(for: groupID)!
            let page = group._gtkNativePage(for: AnyHashable(2))!
            notebook.reorderPage(page, to: 0)
            notebook.currentPageIndex = 1
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(group.topologyState.wrappedValue.groups[0].tabIDs, [2, 1, 3])
                XCTAssertEqual(group.topologyState.wrappedValue.groups[0].selectedTabID, 1)
                XCTAssertEqual(source.wrappedValue.map(\.id), [2, 1, 3])
                XCTAssertEqual(notebook.page(at: 0), Optional(page.withNativeWidget { $0 }))
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA06RemoveOnlyRestoresAndAddedRemovedEitherOrderCommitOnce() async {
        gtk_init()
        let sourceGroupID = UUID()
        let destinationGroupID = UUID()
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: sourceGroupID, tabIDs: [1, 2], selectedTabID: 1),
            .init(id: destinationGroupID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: sourceGroupID)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let firstPage = tabs[0].pageHost
        let firstLabel = tabs[0].tabLabel
        let secondPage = tabs[1].pageHost
        let secondLabel = tabs[1].tabLabel
        let discardedSourceCount = State<Int>(wrappedValue: 0)
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onMaterializationEvent { event in
            if case .groupDiscarded(let id, nil) = event, id == sourceGroupID { discardedSourceCount.wrappedValue += 1 }
        }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let sourceNotebook = group._gtkNotebook(for: sourceGroupID)!
            let destinationNotebook = group._gtkNotebook(for: destinationGroupID)!
            sourceNotebook.detachTab(firstPage)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertTrue(group.topologyState.wrappedValue.tabIDs.contains(1), "page-removed alone must not close a registered tab")
                XCTAssertEqual(sourceNotebook.index(of: firstPage), 0, "remove-only observation converges the exact host back")
                XCTAssertEqual(discardedSourceCount.wrappedValue, 0)

                sourceNotebook.detachTab(firstPage)
                XCTAssertGreaterThanOrEqual(destinationNotebook.insertPage(firstPage, label: firstLabel, at: 0), 0)
                _ = application.runtime.scheduleNativeIdle {
                    XCTAssertEqual(group.topologyState.wrappedValue.group(containing: 1)?.id, destinationGroupID)
                    XCTAssertEqual(group.topologyState.wrappedValue.groups.first(where: { $0.id == destinationGroupID })?.tabIDs, [1, 3])
                    XCTAssertGreaterThanOrEqual(destinationNotebook.index(of: firstPage), 0)
                    XCTAssertTrue(tabs[0].tabLabel === firstLabel)
                    XCTAssertEqual(discardedSourceCount.wrappedValue, 0, "a source that retains tab 2 is not discarded")

                    sourceNotebook.detachTab(secondPage)
                    XCTAssertGreaterThanOrEqual(destinationNotebook.insertPage(secondPage, label: secondLabel, at: 0), 0)
                    group._gtkReplaySignalOrderForTesting(AnyHashable(2), signals: ["page-added", "page-removed"], in: destinationGroupID)
                    _ = application.runtime.scheduleNativeIdle {
                        XCTAssertEqual(group.topologyState.wrappedValue.groups.first(where: { $0.id == destinationGroupID })?.tabIDs, [2, 1, 3])
                        XCTAssertEqual(destinationNotebook.index(of: secondPage), 0)
                        XCTAssertTrue(tabs[1].tabLabel === secondLabel)
                        XCTAssertNil(group.topologyState.wrappedValue.groups.first(where: { $0.id == sourceGroupID }))
                        XCTAssertEqual(discardedSourceCount.wrappedValue, 1, "The empty source group is discarded exactly once after the settled commit")
                        XCTAssertNil(group._gtkWindow(for: sourceGroupID))
                        application.quit()
                    }
                }
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA07CallerMoveBeforeSettleWinsWithoutNativeResurrection() async {
        gtk_init()
        let sourceID = UUID()
        let destinationID = UUID()
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: sourceID, tabIDs: [1, 2], selectedTabID: 1),
            .init(id: destinationID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: sourceID)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let source = group._gtkNotebook(for: sourceID)!
            let destination = group._gtkNotebook(for: destinationID)!
            source.detachTab(tabs[0].pageHost)
            XCTAssertGreaterThanOrEqual(destination.insertPage(tabs[0].pageHost, label: tabs[0].tabLabel, at: 0), 0)
            group.topologyState.wrappedValue = topology.moving(1, to: sourceID, at: 1)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(group.topologyState.wrappedValue.groups.first(where: { $0.id == sourceID })?.tabIDs, [2, 1])
                XCTAssertEqual(group.topologyState.wrappedValue.groups.first(where: { $0.id == destinationID })?.tabIDs, [3])
                XCTAssertEqual(source.index(of: tabs[0].pageHost), 1)
                XCTAssertEqual(destination.index(of: tabs[0].pageHost), -1)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA08SingletonMoveToExistingGroupDiscardsSourceExactlyOnce() async {
        gtk_init()
        let singletonID = UUID()
        let destinationID = UUID()
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: singletonID, tabIDs: [1], selectedTabID: 1),
            .init(id: destinationID, tabIDs: [2], selectedTabID: 2)
        ], activeGroupID: singletonID)
        let tabs = [WindowTab(id: 1) { GTKBox() }, WindowTab(id: 2) { GTKBox() }]
        let discards = State<[UUID]>(wrappedValue: [])
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1] }
        _ = group.onMaterializationEvent { if case .groupDiscarded(let id, nil) = $0 { discards.wrappedValue.append(id) } }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let source = group._gtkNotebook(for: singletonID)!
            let destination = group._gtkNotebook(for: destinationID)!
            source.detachTab(tabs[0].pageHost)
            _ = destination.insertPage(tabs[0].pageHost, label: tabs[0].tabLabel, at: 0)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertNil(group.topologyState.wrappedValue.groups.first(where: { $0.id == singletonID }))
                XCTAssertEqual(group.topologyState.wrappedValue.groups.first(where: { $0.id == destinationID })?.tabIDs, [1, 2])
                XCTAssertGreaterThanOrEqual(destination.index(of: tabs[0].pageHost), 0)
                XCTAssertEqual(discards.wrappedValue.filter { $0 == singletonID }.count, 1)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA09ProgrammaticMoveDetachMergeRetainsExactPageContentAndLabel() async {
        gtk_init()
        let firstID = UUID()
        let secondID = UUID()
        let detachedID = UUID()
        var buildCount = 0
        let root = GTKBox()
        let first = WindowTab(id: 1) { buildCount += 1; return root }
        let second = WindowTab(id: 2) { GTKBox() }
        let third = WindowTab(id: 3) { GTKBox() }
        let group = WindowTabGroup(WindowTabTopology<Int>(groups: [
            .init(id: firstID, tabIDs: [1, 2], selectedTabID: 1),
            .init(id: secondID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: firstID)) { first; second; third }
        let page = first.pageHost
        let label = first.tabLabel

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            _ = group.moveTab(1, from: firstID, to: secondID, at: 0)
            XCTAssertTrue(page === first.pageHost)
            XCTAssertTrue(label === first.tabLabel)
            XCTAssertTrue(group._gtkNotebook(for: secondID)!.index(of: page) >= 0)
            _ = group.detachTab(3, from: secondID, into: detachedID)
            _ = group.mergeGroup(detachedID, into: firstID)
            XCTAssertTrue(group._gtkNotebook(for: secondID)!.index(of: page) >= 0)
            XCTAssertFalse(group._gtkNotebook(for: firstID)!.index(of: page) >= 0,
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
        let sourceID = UUID()
        let otherID = UUID()
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: sourceID, tabIDs: [1, 2], selectedTabID: 1),
            .init(id: otherID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: sourceID)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let events = State<[WindowTabGroupEvent]>(wrappedValue: [])
        let closeRequests = State<[Int]>(wrappedValue: [])
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onCloseRequest { id, _ in
            closeRequests.wrappedValue.append(id)
            return .deny
        }.onMaterializationEvent { events.wrappedValue.append($0) }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let page = tabs[0].pageHost
            let label = tabs[0].tabLabel
            let source = group._gtkNotebook(for: sourceID)!
            guard let reservedID = group._gtkRequestTearoutForTesting(AnyHashable(1)),
                  let provisional = group._gtkProvisionalNotebook(for: AnyHashable(1)) else {
                XCTFail("A valid multi-tab semantic request must reserve a provisional native destination")
                application.quit()
                return
            }
            XCTAssertFalse(group.topologyState.wrappedValue.groups.contains(where: { $0.id == reservedID }))
            XCTAssertFalse(events.wrappedValue.contains(.materializationChanged(groupID: reservedID, state: .materializedNative(connection: .connected))))
            source.detachTab(page)
            XCTAssertGreaterThanOrEqual(provisional.insertPage(page, label: label, at: 0), 0)
            XCTAssertTrue(group.topologyState.wrappedValue.groups.contains(where: { $0.id == reservedID }) == false)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(group.topologyState.wrappedValue.group(containing: 1)?.id, reservedID)
                XCTAssertEqual(group.topologyState.wrappedValue.groups.first(where: { $0.id == reservedID })?.tabIDs, [1])
                XCTAssertTrue(group._gtkNotebook(for: reservedID) === provisional)
                XCTAssertEqual(provisional.index(of: page), 0)
                XCTAssertTrue(tabs[0].tabLabel === label)
                XCTAssertEqual(events.wrappedValue.filter { $0 == .materializationChanged(groupID: reservedID, state: .materializedNative(connection: .connected)) }.count, 1)

                let promotedWindow = group._gtkWindow(for: reservedID)!
                let topologyBeforeClose = group.topologyState.wrappedValue
                emitGTKWindowCloseRequest(promotedWindow)
                XCTAssertEqual(closeRequests.wrappedValue, [1], "The promoted native window must route close through Ultra's veto")
                XCTAssertEqual(group.topologyState.wrappedValue, topologyBeforeClose)
                XCTAssertTrue(group._gtkWindow(for: reservedID) === promotedWindow)
                XCTAssertEqual(group._gtkMaterializedWindowCount, 3)

                provisional.detachTab(page)
                XCTAssertGreaterThanOrEqual(source.insertPage(page, label: label, at: 0), 0)
                _ = application.runtime.scheduleNativeIdle {
                    XCTAssertEqual(group.topologyState.wrappedValue.groups.first(where: { $0.id == sourceID })?.tabIDs, [1, 2])
                    XCTAssertNotEqual(group.topologyState.wrappedValue.group(containing: 1)?.id, reservedID)
                    XCTAssertTrue(group._gtkNotebook(for: sourceID) === source)
                    XCTAssertGreaterThanOrEqual(source.index(of: page), 0)
                    XCTAssertTrue(tabs[0].pageHost === page)
                    XCTAssertTrue(tabs[0].tabLabel === label)
                    XCTAssertNil(group._gtkNotebook(for: reservedID))
                    XCTAssertNil(group._gtkWindow(for: reservedID))
                    XCTAssertEqual(group._gtkMaterializedWindowCount, 2)
                    XCTAssertEqual(events.wrappedValue.filter { $0 == .groupDiscarded(groupID: reservedID, sessionIdentifier: nil) }.count, 1)
                    XCTAssertEqual(events.wrappedValue.filter { $0 == .materializationChanged(groupID: reservedID, state: .materializedNative(connection: .connected)) }.count, 1)
                    application.quit()
                }

            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA11NoExactArrivalAbortsWithoutPublicEventOrCommittedGroup() async {
        gtk_init()
        let sourceID = UUID()
        let otherID = UUID()
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: sourceID, tabIDs: [1, 2], selectedTabID: 1),
            .init(id: otherID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: sourceID)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let events = State<[WindowTabGroupEvent]>(wrappedValue: [])
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }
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
                XCTAssertFalse(group.topologyState.wrappedValue.groups.contains(where: { $0.id == reserved }))
                XCTAssertFalse(events.wrappedValue.contains(.materializationChanged(groupID: reserved, state: .materializedNative(connection: .connected))))
                XCTAssertTrue(group.topologyState.wrappedValue.tabIDs.contains(1))
                XCTAssertEqual(group._gtkNotebook(for: sourceID)!.index(of: tabs[0].pageHost), 0)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA12ArrivedPageRollsBackBeforeStaleProvisionalDestroy() async {
        gtk_init()
        let sourceID = UUID()
        let destinationID = UUID()
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: sourceID, tabIDs: [1, 2], selectedTabID: 1),
            .init(id: destinationID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: sourceID)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let reserved = group._gtkRequestTearoutForTesting(AnyHashable(1))!
            let provisional = group._gtkProvisionalNotebook(for: AnyHashable(1))!
            let page = tabs[0].pageHost
            let label = tabs[0].tabLabel
            group._gtkNotebook(for: sourceID)!.detachTab(page)
            XCTAssertGreaterThanOrEqual(provisional.insertPage(page, label: label, at: 0), 0)
            group.topologyState.wrappedValue = topology.moving(1, to: destinationID, at: 1)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(1)))
                XCTAssertNil(group._gtkWindow(for: reserved))
                XCTAssertFalse(group.topologyState.wrappedValue.groups.contains(where: { $0.id == reserved }))
                XCTAssertEqual(group.topologyState.wrappedValue.group(containing: 1)?.id, destinationID)
                XCTAssertEqual(group._gtkNotebook(for: destinationID)!.index(of: page), 1)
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
        let group = WindowTabGroup(WindowTabTopology<Int>.singleGroup([1, 2])) { collection }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let sourceID = group.topologyState.wrappedValue.groups[0].id
            let reserved = group._gtkRequestTearoutForTesting(AnyHashable(1))!
            let page = group._gtkNativePage(for: AnyHashable(1))!
            let label = (collection.currentTabs.first(where: { $0.0 == AnyHashable(1) })?.1 as? WindowTab<Int>)!.tabLabel
            let provisional = group._gtkProvisionalNotebook(for: AnyHashable(1))!
            group._gtkNotebook(for: sourceID)!.detachTab(page)
            XCTAssertGreaterThanOrEqual(provisional.insertPage(page, label: label, at: 0), 0)
            source.wrappedValue = [Item(id: 2, title: "Two")]
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(source.wrappedValue.map(\.id), [2])
                XCTAssertFalse(group.topologyState.wrappedValue.tabIDs.contains(1))
                XCTAssertNil(group._gtkNativePage(for: AnyHashable(1)))
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(1)))
                XCTAssertNil(group._gtkWindow(for: reserved))
                XCTAssertFalse(group.topologyState.wrappedValue.groups.contains(where: { $0.id == reserved }))
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA14DuplicateStaleTokenMergeAndTerminalTeardownAreFenced() async {
        gtk_init()
        let sourceID = UUID()
        let destinationID = UUID()
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: sourceID, tabIDs: [1, 2], selectedTabID: 1),
            .init(id: destinationID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: sourceID)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let events = State<[WindowTabGroupEvent]>(wrappedValue: [])
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }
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
            _ = group.mergeGroup(sourceID, into: destinationID)
            group._gtkReplayTearoutSettlementForTesting(staleToken)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertFalse(group.topologyState.wrappedValue.groups.contains(where: { $0.id == reserved }))
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(1)))
                XCTAssertEqual(group._gtkNotebook(for: destinationID)!.index(of: page), 1)

                _ = group._gtkRequestTearoutForTesting(AnyHashable(2))
                let pending = group._gtkProvisionalNotebook(for: AnyHashable(2))!
                group._gtkNotebook(for: destinationID)!.detachTab(tabs[1].pageHost)
                _ = pending.insertPage(tabs[1].pageHost, label: tabs[1].tabLabel, at: 0)
                let eventCountBeforeTerminalTeardown = events.wrappedValue.count
                group._teardownGTKRuntime()
                XCTAssertEqual(group._gtkMaterializedWindowCount, 0)
                XCTAssertNil(group._gtkProvisionalNotebook(for: AnyHashable(2)))
                _ = application.runtime.scheduleNativeIdle {
                    XCTAssertEqual(events.wrappedValue.count, eventCountBeforeTerminalTeardown, "Terminal teardown admits no delayed public callback")
                    XCTAssertFalse(group.topologyState.wrappedValue.groups.contains(where: { $0.id == reserved }))
                    application.quit()
                }
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA15SingletonRootTearoutIsNilWithoutAllocationAndDetachIsNoOp() async {
        gtk_init()
        let groupID = UUID()
        let group = WindowTabGroup(WindowTabTopology<Int>.singleGroup([1], groupID: groupID)) {
            WindowTab(id: 1) { GTKBox() }
        }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let before = group._gtkMaterializedWindowCount
            let allocationsBefore = group._gtkPresentationAllocationCount
            XCTAssertNil(group._gtkRequestTearoutForTesting(AnyHashable(1)))
            let newID = UUID()
            _ = group.detachTab(1, from: groupID, into: newID)
            XCTAssertEqual(group.topologyState.wrappedValue.groups.map(\.id), [groupID])
            XCTAssertEqual(group._gtkMaterializedWindowCount, before)
            XCTAssertEqual(group._gtkPresentationAllocationCount, allocationsBefore, "A singleton root request must be rejected before presentation allocation")
            XCTAssertNil(group._gtkWindow(for: newID))
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testA17GroupCloseVetoLaterTabHandledAndExplicitCloseAreAtomic() async {
        gtk_init()
        let groupID = UUID()
        let otherID = UUID()
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: groupID, tabIDs: [1, 2], selectedTabID: 1),
            .init(id: otherID, tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: groupID)
        let tabs = [1, 2, 3].map { WindowTab(id: $0) { GTKBox() } }
        let decisions = State<[Int: WindowTabCloseDecision]>(wrappedValue: [1: .allow, 2: .deny])
        let requests = State<[Int]>(wrappedValue: [])
        let mutateEarlierClosePermission = State<Bool>(wrappedValue: false)
        let group = WindowTabGroup(topology) { tabs[0]; tabs[1]; tabs[2] }
        _ = group.onCloseRequest { id, _ in
            requests.wrappedValue.append(id)
            if id == 2 && mutateEarlierClosePermission.wrappedValue { _ = tabs[0].canClose(false) }
            return decisions.wrappedValue[id] ?? .allow
        }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let window = group._gtkWindow(for: groupID)!
            emitGTKWindowCloseRequest(window)
            XCTAssertEqual(requests.wrappedValue, [1, 2], "The later-tab veto is evaluated after the earlier allow")
            XCTAssertEqual(group.topologyState.wrappedValue, topology)
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)

            decisions.wrappedValue = [1: .handled, 2: .allow]
            emitGTKWindowCloseRequest(window)
            XCTAssertEqual(requests.wrappedValue, [1, 2, 1, 2])
            XCTAssertEqual(group.topologyState.wrappedValue, topology)

            decisions.wrappedValue = [1: .allow, 2: .allow]
            mutateEarlierClosePermission.wrappedValue = true
            emitGTKWindowCloseRequest(window)
            XCTAssertEqual(requests.wrappedValue, [1, 2, 1, 2, 1, 2])
            XCTAssertEqual(group.topologyState.wrappedValue, topology, "A callback that revokes an earlier tab's close permission vetoes the whole group")
            XCTAssertEqual(group._gtkMaterializedWindowCount, 2)

            mutateEarlierClosePermission.wrappedValue = false
            _ = tabs[0].canClose(true)
            decisions.wrappedValue = [1: .handled, 2: .allow]
            _ = group.requestCloseTab(1)
            XCTAssertEqual(requests.wrappedValue.last, 1)
            XCTAssertEqual(group.topologyState.wrappedValue, topology, "An explicit handled close must not mutate topology")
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
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: UUID(), tabIDs: [1, 2], selectedTabID: 1),
            .init(id: UUID(), tabIDs: [3], selectedTabID: 3)
        ], activeGroupID: nil)
        let closingID = topology.groups[0].id
        let remainingID = topology.groups[1].id
        let events = State<[WindowTabGroupEvent]>(wrappedValue: [])
        let group = WindowTabGroup(topology) { collection }
        _ = group.onCloseRequest { _, _ in .allow }
            .onMaterializationEvent { events.wrappedValue.append($0) }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            emitGTKWindowCloseRequest(group._gtkWindow(for: closingID)!)
            _ = application.runtime.scheduleNativeIdle {
                XCTAssertEqual(source.wrappedValue.map(\.id), [3])
                XCTAssertEqual(source.wrappedValue.first?.domainValue, "domain-preserved")
                XCTAssertEqual(group.topologyState.wrappedValue.groups.map(\.id), [remainingID])
                XCTAssertEqual(group._gtkMaterializedWindowCount, 1)
                XCTAssertNil(group._gtkWindow(for: closingID))
                XCTAssertNotNil(group._gtkWindow(for: remainingID))
                XCTAssertEqual(events.wrappedValue.filter { $0 == .groupDiscarded(groupID: closingID, sessionIdentifier: nil) }.count, 1)
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testP04SelectedCrossWindowTransferSettlesBeforeIncidentalSourceSelection() async {
        gtk_init()
        let sourceID = UUID()
        let destinationID = UUID()
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, title: "One"), Item(id: 2, title: "Two"), Item(id: 3, title: "Three"),
            Item(id: 4, title: "Four"), Item(id: 5, title: "Five")
        ])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: sourceID, tabIDs: [2, 1, 3], selectedTabID: 2),
            .init(id: destinationID, tabIDs: [4, 5], selectedTabID: 4)
        ], activeGroupID: sourceID)
        let group = WindowTabGroup(topology) { collection }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let sourceNotebook = group._gtkNotebook(for: sourceID)!
            let destinationNotebook = group._gtkNotebook(for: destinationID)!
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
                let settled = group.topologyState.wrappedValue
                XCTAssertEqual(settled.groups.first(where: { $0.id == sourceID })?.tabIDs, [1, 3], "the moved page must not be restored by incidental source selection")
                XCTAssertEqual(settled.groups.first(where: { $0.id == destinationID })?.tabIDs, [4, 5, 2])
                XCTAssertEqual(settled.groups.first(where: { $0.id == destinationID })?.selectedTabID, 2)
                XCTAssertEqual(settled.activeGroupID, destinationID, "the later destination selection must remain active after the earlier source-neighbor signal")
                XCTAssertEqual(destinationNotebook.page(at: Int32(destinationNotebook.currentPageIndex)), Optional(movedPage.withNativeWidget { $0 }), "the destination notebook must natively select the moved page")
                XCTAssertEqual(group._gtkPageTabIDs(for: sourceID), [AnyHashable(1), AnyHashable(3)])
                XCTAssertEqual(group._gtkPageTabIDs(for: destinationID), [AnyHashable(4), AnyHashable(5), AnyHashable(2)])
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
        let sourceID = UUID()
        let destinationID = UUID()
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, title: "One"), Item(id: 2, title: "Two"), Item(id: 3, title: "Three"),
            Item(id: 4, title: "Four"), Item(id: 5, title: "Five")
        ])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let topology = WindowTabTopology<Int>(groups: [
            .init(id: sourceID, tabIDs: [2, 1, 3], selectedTabID: 2),
            .init(id: destinationID, tabIDs: [4, 5], selectedTabID: 4)
        ], activeGroupID: sourceID)
        let group = WindowTabGroup(topology) { collection }

        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let sourceNotebook = group._gtkNotebook(for: sourceID)!
            let destinationNotebook = group._gtkNotebook(for: destinationID)!
            let movedPage = group._gtkNativePage(for: AnyHashable(2))!
            let movedTab = group._gtkRegisteredTab(for: AnyHashable(2)) as! _GTKWindowTab

            sourceNotebook.detachTab(movedPage)
            XCTAssertGreaterThanOrEqual(destinationNotebook.insertPage(movedPage, label: movedTab.tabLabel, at: 2), 0)
            destinationNotebook.currentPageIndex = 2
            sourceNotebook.currentPageIndex = 1

            _ = application.runtime.scheduleNativeIdle {
                let settled = group.topologyState.wrappedValue
                XCTAssertEqual(settled.activeGroupID, sourceID, "the last real GTK selection in the batch must remain active")
                XCTAssertEqual(settled.groups.first(where: { $0.id == sourceID })?.selectedTabID, 3)
                XCTAssertEqual(settled.groups.first(where: { $0.id == destinationID })?.selectedTabID, 2)
                XCTAssertEqual(sourceNotebook.page(at: Int32(sourceNotebook.currentPageIndex)), Optional(group._gtkNativePage(for: AnyHashable(3))!.withNativeWidget { $0 }))
                XCTAssertEqual(destinationNotebook.page(at: Int32(destinationNotebook.currentPageIndex)), Optional(movedPage.withNativeWidget { $0 }))
                XCTAssertEqual(group._gtkPageTabIDs(for: sourceID), [AnyHashable(1), AnyHashable(3)])
                XCTAssertEqual(group._gtkPageTabIDs(for: destinationID), [AnyHashable(4), AnyHashable(5), AnyHashable(2)])
                application.quit()
            }
        }
        XCTAssertEqual(status, 0)
    }

    func testA20NativeSignalObservationSettlesOnlyAfterSignalStackReturns() async {
        gtk_init()
        let group = WindowTabGroup(WindowTabTopology<Int>.singleGroup([1, 2])) {
            WindowTab(id: 1) { GTKBox() }
            WindowTab(id: 2) { GTKBox() }
        }
        let status = runGTKWindowTabGroupApp { application in
            group._bindGTKRuntime(to: application)
            group.activate()
            let groupID = group.topologyState.wrappedValue.groups[0].id
            let notebook = group._gtkNotebook(for: groupID)!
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
        return WindowTabGroup(WindowTabTopology<Int>.empty) {}
    }
}

#endif
