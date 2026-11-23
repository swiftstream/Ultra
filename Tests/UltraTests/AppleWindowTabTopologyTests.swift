#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

@MainActor
final class AppleWindowTabTopologyTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \Item.id }
        let id: Int
        let label: String
    }

    func testTopologyMoveDetachMergeAndSingletonDetach() {
        let firstGroupID = UUID()
        let secondGroupID = UUID()
        let detachedGroupID = UUID()
        let topology = WindowTabTopology(
            groups: [
                .init(id: firstGroupID, tabIDs: [1, 2], selectedTabID: 1),
                .init(id: secondGroupID, tabIDs: [3], selectedTabID: 3)
            ],
            activeGroupID: firstGroupID
        )

        let moved = topology.moving(2, to: secondGroupID, at: 0)
        XCTAssertEqual(moved.groups.first(where: { $0.id == secondGroupID })?.tabIDs, [2, 3])
        let detached = moved.detaching(2, newGroupID: detachedGroupID)
        XCTAssertEqual(detached.groups.first(where: { $0.id == detachedGroupID })?.tabIDs, [2])
        let merged = detached.merging(group: detachedGroupID, into: firstGroupID)
        XCTAssertEqual(merged.groups.first(where: { $0.id == firstGroupID })?.tabIDs, [1, 2])

        let single = WindowTabTopology<Int>.singleGroup([9], groupID: firstGroupID)
        let singleDetach = single.detaching(9, newGroupID: detachedGroupID)
        XCTAssertEqual(singleDetach, single)
        XCTAssertEqual(single.detaching(9, newGroupID: firstGroupID), single)
        XCTAssertEqual(topology.detaching(1, newGroupID: secondGroupID), topology)
    }

    func testGroupOperationsRequireMatchingSourceIdentityAndStayFluent() {
        let firstGroupID = UUID()
        let secondGroupID = UUID()
        let newGroupID = UUID()
        let state = State<WindowTabTopology<Int>>(wrappedValue: .init(
            groups: [
                .init(id: firstGroupID, tabIDs: [1, 2], selectedTabID: 1),
                .init(id: secondGroupID, tabIDs: [3], selectedTabID: 3)
            ],
            activeGroupID: firstGroupID
        ))
        let group = WindowTabGroup(state) {
            WindowTab(id: 1)
            WindowTab(id: 2)
            WindowTab(id: 3)
        }

        XCTAssertIdentical(group.selectTab(2, in: firstGroupID), group)
        XCTAssertEqual(state.wrappedValue.groups[0].selectedTabID, 2)
        _ = group.selectTab(3, in: firstGroupID)
        XCTAssertEqual(state.wrappedValue.groups[0].selectedTabID, 2)

        XCTAssertIdentical(group.moveTab(2, from: firstGroupID, to: secondGroupID, at: 1), group)
        XCTAssertEqual(state.wrappedValue.groups.first(where: { $0.id == secondGroupID })?.tabIDs, [3, 2])
        _ = group.moveTab(1, from: secondGroupID, to: firstGroupID, at: 0)
        XCTAssertEqual(state.wrappedValue.groups.first(where: { $0.id == secondGroupID })?.tabIDs, [3, 2])

        XCTAssertIdentical(group.detachTab(3, from: secondGroupID, into: newGroupID), group)
        XCTAssertEqual(state.wrappedValue.groups.first(where: { $0.id == newGroupID })?.tabIDs, [3])
        XCTAssertIdentical(group.mergeGroup(newGroupID, into: firstGroupID), group)
        XCTAssertEqual(state.wrappedValue.groups.first(where: { $0.id == firstGroupID })?.tabIDs, [1, 3])
    }

    func testWindowTabForEachRetainsStableInstancesAndPortableTitle() {
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, label: "One"),
            Item(id: 2, label: "Two")
        ])
        let collection = WindowTabForEach(source) { item, tab in
            tab.title(item.label).canClose(true)
        }
        let before = Dictionary(uniqueKeysWithValues: collection.currentTabs)
        source.wrappedValue = Array(source.wrappedValue.reversed())
        let after = Dictionary(uniqueKeysWithValues: collection.currentTabs)

        XCTAssertIdentical(before[AnyHashable(1)], after[AnyHashable(1)])
        XCTAssertIdentical(before[AnyHashable(2)], after[AnyHashable(2)])
        XCTAssertEqual(collection.currentTabs.map(\.0), [AnyHashable(2), AnyHashable(1)])

        let lazyTab = WindowTab(id: 4).content { ViewController() }.title("Portable title")
        XCTAssertFalse(lazyTab.isMaterialized)
        #if os(macOS)
        lazyTab.materialize()
        XCTAssertTrue(lazyTab.isMaterialized)
        XCTAssertEqual(lazyTab.window.tab.title, "Portable title")
        #else
        let firstController = lazyTab.materialize()
        let secondController = lazyTab.materialize()
        XCTAssertTrue(lazyTab.isMaterialized)
        XCTAssertIdentical(firstController, secondController)
        XCTAssertEqual(lazyTab.titleValue, "Portable title")
        #endif
    }
}
#endif
