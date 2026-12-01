#if os(Linux) && ULTRA_QT_TESTS

import XCTest
import UltraQtRuntime
@testable import Ultra

@MainActor
final class QtWindowTabCompileTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \.id }

        let id: Int
        let title: String
    }

    func testWindowTabLayoutPortableOperationsAndNormalization() async {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = WindowTabLayout(
            windows: [
                .init(id: firstWindowId, tabIds: [1, 2, 3], selectedTabId: 2),
                .init(id: secondWindowId, tabIds: [4], selectedTabId: 4),
            ],
            activeWindowId: firstWindowId
        )

        XCTAssertTrue(WindowTabLayout<Int>.empty.windows.isEmpty)
        let emptyLogicalWindow = WindowTabLayout<Int>.singleWindow([])
        XCTAssertEqual(emptyLogicalWindow.windows.count, 1)
        XCTAssertNil(emptyLogicalWindow.windows[0].selectedTabId)

        let normalized = WindowTabLayout<Int>.empty.normalizingRegisteredTabs([5, 6])
        XCTAssertEqual(normalized.windows.map(\.tabIds), [[5, 6]])
        XCTAssertEqual(normalized.windows[0].selectedTabId, 5)

        XCTAssertEqual(layout.selecting(3).windows[0].selectedTabId, 3)
        XCTAssertEqual(layout.selecting(3).activeWindowId, firstWindowId)
        XCTAssertEqual(layout.moving(1, to: firstWindowId, at: 2).windows[0].tabIds, [2, 3, 1])
        XCTAssertEqual(layout.moving(4, to: firstWindowId, at: 1).windows[0].tabIds, [1, 4, 2, 3])
        XCTAssertEqual(layout.detaching(2, newWindowId: UUID()).windows.count, 3)
        XCTAssertEqual(layout.removing(2).windows[0].tabIds, [1, 3])
        XCTAssertEqual(layout.merging(window: secondWindowId, into: firstWindowId).windows[0].tabIds, [1, 2, 3, 4])
    }

    func testBodyBuilderUsesEmptyStructuralItemForQt() async {
        guard case .none = EmptyBodyBuilderItem().bodyBuilderItem else {
            return XCTFail("Qt's empty BodyBuilder item must remain structural and view-free")
        }
        guard case .none = BodyBuilder.buildBlock().bodyBuilderItem else {
            return XCTFail("An empty Qt BodyBuilder block must produce no native content")
        }
    }

    func testWindowContentFactoryStaysLazyThroughMetadata() async {
        var factoryEvaluations = 0
        let window = Window {
            factoryEvaluations += 1
            return EmptyBodyBuilderItem()
        }

        XCTAssertTrue(window._hasRetainedBodyFactoryForTesting)
        _ = window.title("Lazy window").size(320, 240)
        XCTAssertEqual(factoryEvaluations, 0)
        XCTAssertTrue(window._hasRetainedBodyFactoryForTesting)
    }

    func testWindowTabMetadataBindingsAndStructuralMaterialization() async {
        var factoryEvaluations = 0
        let tab = WindowTab(id: 7) {
            factoryEvaluations += 1
            return EmptyBodyBuilderItem()
        }

        _ = tab.title("Initial").canClose(false)
        XCTAssertEqual(tab.titleValue, "Initial")
        XCTAssertFalse(tab.closeAllowed)

        let title = State<String?>(wrappedValue: "Bound title")
        let canClose = State<Bool>(wrappedValue: true)
        _ = tab.title(title).canClose(canClose)
        XCTAssertEqual(tab.titleValue, "Bound title")
        XCTAssertTrue(tab.closeAllowed)

        title.wrappedValue = "Updated title"
        canClose.wrappedValue = false
        XCTAssertEqual(tab.titleValue, "Updated title")
        XCTAssertFalse(tab.closeAllowed)
        XCTAssertEqual(factoryEvaluations, 0)
        XCTAssertFalse(tab.isMaterialized)

        tab.materialize()
        tab.materialize()
        XCTAssertEqual(factoryEvaluations, 1)
        XCTAssertTrue(tab.isMaterialized, "This means structural retention, not a native Qt page")
    }

    func testWindowTabBuilderConditionalAndForEachKeepStableTabIdentity() async throws {
        let source = State<[Item]>(wrappedValue: [
            Item(id: 20, title: "Twenty"),
            Item(id: 21, title: "Twenty one"),
        ])
        var updateCount = 0
        let forEach = ForEach(source, update: { item, tab in
            updateCount += 1
            _ = tab.title(item.title)
        }) { item in
            WindowTab(id: item.id) {
                EmptyBodyBuilderItem()
            }
            .title(item.title)
        }
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([10])) {
            WindowTab(id: 10)
            if true {
                WindowTab(id: 11)
            }
            forEach
        }

        XCTAssertEqual(group._qtRegisteredTabIdsForTesting, [10, 11, 20, 21].map(AnyHashable.init))
        let collection = try XCTUnwrap(forEach._windowTabBuilderCollection)
        let initialTabs = Dictionary(uniqueKeysWithValues: collection.currentTabs)

        source.wrappedValue = [
            Item(id: 21, title: "Twenty one updated"),
            Item(id: 20, title: "Twenty updated"),
        ]

        let updatedTabs = Dictionary(uniqueKeysWithValues: collection.currentTabs)
        XCTAssertTrue(initialTabs[AnyHashable(20)] === updatedTabs[AnyHashable(20)])
        XCTAssertTrue(initialTabs[AnyHashable(21)] === updatedTabs[AnyHashable(21)])
        XCTAssertEqual(collection.currentTabs.map(\.0), [21, 20].map(AnyHashable.init))
        XCTAssertEqual((updatedTabs[AnyHashable(20)] as? WindowTab<Int>)?.titleValue, "Twenty updated")
        XCTAssertEqual(updateCount, 4)

        collection.reorderSource(to: [20, 21].map(AnyHashable.init))
        XCTAssertEqual(collection.currentTabs.map(\.0), [20, 21].map(AnyHashable.init))
        collection.removeSourceItem(with: AnyHashable(20))
        XCTAssertEqual(collection.currentTabs.map(\.0), [AnyHashable(21)])
        XCTAssertEqual(source.wrappedValue.map(\.id), [21])
        XCTAssertFalse(_qtWindowTabSourceHasUniqueIds([
            Item(id: 1, title: "Duplicate one"),
            Item(id: 1, title: "Duplicate two"),
        ]))
    }

    func testWindowTabGroupRetainsAppStateAndNormalizesPlacementOnly() async {
        let layoutState = State(wrappedValue: WindowTabLayout<Int>.singleWindow([1]))
        let group = WindowTabGroup(layoutState) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }

        XCTAssertTrue(group.layoutState === layoutState)
        XCTAssertEqual(layoutState.wrappedValue.tabIds, [1, 2])
        layoutState.wrappedValue = .empty
        XCTAssertEqual(layoutState.wrappedValue.tabIds, [1, 2])
        XCTAssertEqual(group._qtRegisteredTabIdsForTesting, [1, 2].map(AnyHashable.init))
    }

    func testWindowTabGroupActivatesQtRuntimeWithoutMaterializingEmptyWindowContent() async {
        var emptyWindowEvaluations = 0
        let group = WindowTabGroup(WindowTabLayout<Int>.empty) {
            WindowTab(id: 8)
            WindowTab(id: 9)
        } emptyWindow: { _ in
            emptyWindowEvaluations += 1
            return EmptyBodyBuilderItem()
        }

        XCTAssertTrue(group._qtHasEmptyWindowContentForTesting)
        XCTAssertEqual(emptyWindowEvaluations, 0)
        XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [8, 9])
        XCTAssertEqual(UltraQtRuntimeFoundation.appCreate(), UltraQtRuntimeStatus.ok)
        group.activate()
        XCTAssertEqual(emptyWindowEvaluations, 0)
        XCTAssertEqual(group._qtMaterializedWindowCount, 1)
        XCTAssertEqual(group._qtTestingSnapshot()?.windows.count, 1)

        guard case .windowTabGroup(let representedGroup) = group.appBuilderContent else {
            _ = group._qtTeardownRuntime()
            _ = UltraQtRuntimeFoundation.appDestroy()
            return XCTFail("WindowTabGroup must keep its portable AppBuilder root case")
        }
        XCTAssertTrue(representedGroup === group)
        XCTAssertTrue(group.appBuilderContent._windows().isEmpty)
        XCTAssertEqual(group._qtTeardownRuntime(), UltraQtRuntimeStatus.ok)
        XCTAssertEqual(UltraQtRuntimeFoundation.appDestroy(), UltraQtRuntimeStatus.ok)
    }

    func testAppBuilderForEachUsesDynamicRootsAndEmptyBranch() async throws {
        let source = State<[Item]>(wrappedValue: [])
        var emptyRootBuilds = 0
        let forEach = ForEach(
            source,
            content: { item in Window().title(item.title) },
            empty: {
                emptyRootBuilds += 1
                return Window().title("Empty")
            }
        )
        let root = AppBuilder.buildExpression(forEach).appBuilderContent
        XCTAssertTrue(root._windows().isEmpty, "A dynamic root must not flatten into Window roots")
        guard case .dynamicRoots = root._qtRoot() else {
            return XCTFail("Qt must preserve an AppBuilder ForEach as a deferred dynamic root")
        }

        guard case .dynamicForEach(let erasedCollection) = root,
              let runtime = erasedCollection as? any _AppBuilderForEachRuntime else {
            return XCTFail("AppBuilder ForEach must remain represented as a dynamic root")
        }

        var snapshots: [_AppBuilderForEachSnapshot] = []
        runtime.start { snapshots.append($0) }
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertTrue(snapshots[0].entries.isEmpty)
        XCTAssertNotNil(snapshots[0].emptyRoot)
        XCTAssertEqual(emptyRootBuilds, 1)

        source.wrappedValue = [
            Item(id: 1, title: "One"),
            Item(id: 2, title: "Two"),
        ]
        XCTAssertEqual(snapshots.last?.entries.map(\.id), [AnyHashable(1), AnyHashable(2)])
        XCTAssertNil(snapshots.last?.emptyRoot)
        let initialWindows = Dictionary(uniqueKeysWithValues: try XCTUnwrap(snapshots.last).entries.map {
            ($0.id, try XCTUnwrap(firstWindow(in: $0.root)))
        })

        source.wrappedValue = [
            Item(id: 2, title: "Two updated"),
            Item(id: 1, title: "One"),
        ]
        let reorderedEntries = try XCTUnwrap(snapshots.last).entries
        XCTAssertEqual(reorderedEntries.map(\.id), [AnyHashable(2), AnyHashable(1)])
        XCTAssertTrue(firstWindow(in: reorderedEntries[0].root) === initialWindows[AnyHashable(2)])
        XCTAssertTrue(firstWindow(in: reorderedEntries[1].root) === initialWindows[AnyHashable(1)])

        source.wrappedValue = []
        XCTAssertTrue(try XCTUnwrap(snapshots.last).entries.isEmpty)
        XCTAssertNotNil(snapshots.last?.emptyRoot)
        XCTAssertEqual(emptyRootBuilds, 2)
        runtime.stop()
    }

    func testQtStaticGroupRootsAndMixedRootClassification() async {
        let first = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1])) {
            WindowTab(id: 1)
        }
        let second = WindowTabGroup(WindowTabLayout<Int>.singleWindow([2])) {
            WindowTab(id: 2)
        }
        let groups = AppBuilderItem.items([first.appBuilderContent, second.appBuilderContent])
        guard case .windowTabGroups(let roots) = groups._qtRoot() else {
            return XCTFail("Qt must classify static WindowTabGroup roots directly")
        }
        XCTAssertEqual(roots.count, 2)
        XCTAssertTrue(roots[0] === first)
        XCTAssertTrue(roots[1] === second)

        let mixed = AppBuilderItem.items([
            .windows([Window()]),
            first.appBuilderContent,
        ])
        guard case .invalid(let message) = mixed._qtRoot() else {
            return XCTFail("Qt must reject mixed static Window and WindowTabGroup roots")
        }
        XCTAssertTrue(message.contains("cannot mix Window roots"))
    }

    private func firstWindow(in item: AppBuilderItem) -> Window? {
        switch item {
        case .windows(let windows):
            return windows.first
        case .items(let items):
            return items.lazy.compactMap(firstWindow(in:)).first
        case .none, .windowTabGroup, .dynamicForEach:
            return nil
        }
    }
}

#endif
