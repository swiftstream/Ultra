#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

@MainActor
final class AppleWindowTabLayoutTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \Item.id }
        let id: Int
        let label: String
    }

    func testLayoutMoveDetachMergeAndSingletonDetach() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let detachedWindowId = UUID()
        let layout = WindowTabLayout(
            windows: [
                .init(id: firstWindowId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: secondWindowId, tabIds: [3], selectedTabId: 3)
            ],
            activeWindowId: firstWindowId
        )

        let moved = layout.moving(2, to: secondWindowId, at: 0)
        XCTAssertEqual(moved.windows.first(where: { $0.id == secondWindowId })?.tabIds, [2, 3])
        let detached = moved.detaching(2, newWindowId: detachedWindowId)
        XCTAssertEqual(detached.windows.first(where: { $0.id == detachedWindowId })?.tabIds, [2])
        let merged = detached.merging(window: detachedWindowId, into: firstWindowId)
        XCTAssertEqual(merged.windows.first(where: { $0.id == firstWindowId })?.tabIds, [1, 2])

        let single = WindowTabLayout<Int>.singleWindow([9], windowId: firstWindowId)
        let singleDetach = single.detaching(9, newWindowId: detachedWindowId)
        XCTAssertEqual(singleDetach, single)
        XCTAssertEqual(single.detaching(9, newWindowId: firstWindowId), single)
        XCTAssertEqual(layout.detaching(1, newWindowId: secondWindowId), layout)
    }

    func testWindowOperationsRequireMatchingSourceIdentityAndStayFluent() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let newWindowId = UUID()
        let state = State<WindowTabLayout<Int>>(wrappedValue: .init(
            windows: [
                .init(id: firstWindowId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: secondWindowId, tabIds: [3], selectedTabId: 3)
            ],
            activeWindowId: firstWindowId
        ))
        let group = WindowTabGroup(state) {
            WindowTab(id: 1)
            WindowTab(id: 2)
            WindowTab(id: 3)
        }

        XCTAssertIdentical(group.selectTab(2, in: firstWindowId), group)
        XCTAssertEqual(state.wrappedValue.windows[0].selectedTabId, 2)
        _ = group.selectTab(3, in: firstWindowId)
        XCTAssertEqual(state.wrappedValue.windows[0].selectedTabId, 2)

        XCTAssertIdentical(group.moveTab(2, from: firstWindowId, to: secondWindowId, at: 1), group)
        XCTAssertEqual(state.wrappedValue.windows.first(where: { $0.id == secondWindowId })?.tabIds, [3, 2])
        _ = group.moveTab(1, from: secondWindowId, to: firstWindowId, at: 0)
        XCTAssertEqual(state.wrappedValue.windows.first(where: { $0.id == secondWindowId })?.tabIds, [3, 2])

        XCTAssertIdentical(group.detachTab(3, from: secondWindowId, into: newWindowId), group)
        XCTAssertEqual(state.wrappedValue.windows.first(where: { $0.id == newWindowId })?.tabIds, [3])
        XCTAssertIdentical(group.mergeWindow(newWindowId, into: firstWindowId), group)
        XCTAssertEqual(state.wrappedValue.windows.first(where: { $0.id == firstWindowId })?.tabIds, [1, 3])
    }

    func testEmptyWindowIsDistinctFromEmptyLayoutAndCanReceiveFirstTab() {
        let windowId = UUID()
        let emptyLayout = WindowTabLayout<Int>.empty
        let emptyWindowLayout = WindowTabLayout<Int>.singleWindow([], windowId: windowId)

        XCTAssertTrue(emptyLayout.windows.isEmpty)
        XCTAssertEqual(emptyWindowLayout.windows.map(\.id), [windowId])
        XCTAssertEqual(emptyWindowLayout.windows[0].tabIds, [])
        XCTAssertNil(emptyWindowLayout.windows[0].selectedTabId)
        XCTAssertEqual(emptyWindowLayout.activeWindowId, windowId)

        let firstTab = emptyWindowLayout.inserting(7, in: windowId)
        XCTAssertEqual(firstTab.windows[0].tabIds, [7])
        XCTAssertEqual(firstTab.windows[0].selectedTabId, 7)
        XCTAssertEqual(firstTab.activeWindowId, windowId)

        let afterLastTabRemoval = firstTab.removing(7)
        XCTAssertEqual(afterLastTabRemoval.windows.map(\.id), [windowId])
        XCTAssertEqual(afterLastTabRemoval.windows[0].tabIds, [])
        XCTAssertNil(afterLastTabRemoval.windows[0].selectedTabId)
        XCTAssertEqual(afterLastTabRemoval.activeWindowId, windowId)

        let afterWindowClose = afterLastTabRemoval.removingWindow(windowId)
        XCTAssertEqual(afterWindowClose, .empty)
    }

    func testRegisteredTabNormalizationUsesActiveThenFirstAndSelectsOnlyEmptyWindow() {
        let firstWindowId = UUID()
        let activeWindowId = UUID()
        let initial = WindowTabLayout<Int>(
            windows: [
                .init(id: firstWindowId, tabIds: [1], selectedTabId: 1),
                .init(id: activeWindowId, tabIds: [], selectedTabId: nil)
            ],
            activeWindowId: activeWindowId
        )

        let normalized = initial.normalizingRegisteredTabs([1, 2, 3])
        XCTAssertEqual(normalized.windows.map(\.id), [firstWindowId, activeWindowId])
        XCTAssertEqual(normalized.windows[1].tabIds, [2, 3])
        XCTAssertEqual(normalized.windows[1].selectedTabId, 2)
        XCTAssertEqual(normalized.activeWindowId, activeWindowId)

        let withLaterAddition = normalized.normalizingRegisteredTabs([1, 2, 3, 4])
        XCTAssertEqual(withLaterAddition.windows[1].tabIds, [2, 3, 4])
        XCTAssertEqual(withLaterAddition.windows[1].selectedTabId, 2)

        let inactive = WindowTabLayout<Int>(
            windows: [
                .init(id: firstWindowId, tabIds: [1], selectedTabId: 1),
                .init(id: activeWindowId, tabIds: [], selectedTabId: nil)
            ]
        ).normalizingRegisteredTabs([1, 5])
        XCTAssertEqual(inactive.windows[0].tabIds, [1, 5])
        XCTAssertEqual(inactive.windows[0].selectedTabId, 1)
    }

    func testWindowTabCollectionOwnershipPreflightIsRootWideAndAtomic() throws {
        let sourceA = State<[Item]>(wrappedValue: [Item(id: 1, label: "A")])
        let collectionA = WindowTabForEach(sourceA) { item, tab in
            tab.title(item.label)
        }
        let sourceB = State<[Item]>(wrappedValue: [Item(id: 2, label: "B")])
        let collectionB = WindowTabForEach(sourceB) { item, tab in
            tab.title(item.label)
        }
        let tabA = try XCTUnwrap(collectionA.currentTabs.first?.1)
        let tabB = try XCTUnwrap(collectionB.currentTabs.first?.1)
        let idA = AnyHashable(1)
        let idB = AnyHashable(2)
        let ownerA = _WindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collectionA))
        let ownerB = _WindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collectionB))
        var owners = _WindowTabOwnershipRegistry()
        var registeredTabs: [AnyHashable: AnyWindowTab] = [:]

        try owners.validateCollectionSnapshot(collectionA.currentTabs, from: collectionA, registeredTabs: registeredTabs)
        owners.claim(idA, for: ownerA)
        registeredTabs[idA] = tabA
        XCTAssertNoThrow(try owners.validateCollectionSnapshot(
            collectionA.currentTabs,
            from: collectionA,
            registeredTabs: registeredTabs
        ))

        try owners.validateCollectionSnapshot(collectionB.currentTabs, from: collectionB, registeredTabs: registeredTabs)
        owners.claim(idB, for: ownerB)
        registeredTabs[idB] = tabB

        let initialCollision = WindowTabForEach(
            State<[Item]>(wrappedValue: [Item(id: 1, label: "Collision")])
        ) { item, tab in
            tab.title(item.label)
        }
        XCTAssertThrowsError(try owners.validateCollectionSnapshot(
            initialCollision.currentTabs,
            from: initialCollision,
            registeredTabs: registeredTabs
        ))
        XCTAssertEqual(owners.owner(for: idA), ownerA)
        XCTAssertIdentical(registeredTabs[idA], tabA)
        XCTAssertEqual(sourceA.wrappedValue.map(\.id), [1])

        let replacementTabB = WindowTab<Int>(id: 2)
        XCTAssertThrowsError(try owners.validateCollectionSnapshot(
            [(idB, replacementTabB)],
            from: collectionB,
            registeredTabs: registeredTabs
        )) { error in
            XCTAssertEqual(
                error as? _WindowTabOwnershipRegistry.ValidationError,
                .retainedTabIdentityChanged
            )
        }

        sourceB.wrappedValue = [Item(id: 2, label: "B updated"), Item(id: 1, label: "Incremental collision")]
        XCTAssertThrowsError(try owners.validateCollectionSnapshot(
            collectionB.currentTabs,
            from: collectionB,
            registeredTabs: registeredTabs
        ))
        XCTAssertEqual(owners.owner(for: idA), ownerA)
        XCTAssertEqual(owners.owner(for: idB), ownerB)
        XCTAssertIdentical(registeredTabs[idA], tabA)
        XCTAssertIdentical(registeredTabs[idB], tabB)

        var directOwners = _WindowTabOwnershipRegistry()
        let directId = AnyHashable(7)
        let directTab = WindowTab<Int>(id: 7)
        try directOwners.validateDirectRegistration(directId)
        directOwners.claim(directId, for: .direct)
        let directCollision = WindowTabForEach(
            State<[Item]>(wrappedValue: [Item(id: 7, label: "Static collision")])
        ) { item, tab in
            tab.title(item.label)
        }
        XCTAssertThrowsError(try directOwners.validateCollectionSnapshot(
            directCollision.currentTabs,
            from: directCollision,
            registeredTabs: [directId: directTab]
        ))

        var firstRootOwners = _WindowTabOwnershipRegistry()
        var secondRootOwners = _WindowTabOwnershipRegistry()
        try firstRootOwners.validateDirectRegistration(directId)
        try secondRootOwners.validateDirectRegistration(directId)
        firstRootOwners.claim(directId, for: .direct)
        secondRootOwners.claim(directId, for: .direct)
        XCTAssertEqual(firstRootOwners.owner(for: directId), .direct)
        XCTAssertEqual(secondRootOwners.owner(for: directId), .direct)
    }

    func testWindowTabGroupAttachesAndRemovesOnlyItsCollectionTabs() {
        let sourceA = State<[Item]>(wrappedValue: [Item(id: 10, label: "A")])
        let collectionA = WindowTabForEach(sourceA) { item, tab in
            tab.title(item.label)
        }
        let sourceB = State<[Item]>(wrappedValue: [Item(id: 20, label: "B")])
        let collectionB = WindowTabForEach(sourceB) { item, tab in
            tab.title(item.label)
        }
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([10, 20])) {
            collectionA
            collectionB
        }

        sourceA.wrappedValue = [Item(id: 10, label: "A updated"), Item(id: 30, label: "A new")]
        XCTAssertEqual(Set(group.layoutState.wrappedValue.tabIds), Set([10, 20, 30]))
        sourceA.wrappedValue = []
        XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [20])
        XCTAssertEqual(collectionB.currentTabs.map(\.0), [AnyHashable(20)])

        let firstRoot = WindowTabGroup(WindowTabLayout<Int>.singleWindow([99])) {
            WindowTab(id: 99)
        }
        let secondRoot = WindowTabGroup(WindowTabLayout<Int>.singleWindow([99])) {
            WindowTab(id: 99)
        }
        XCTAssertEqual(firstRoot.layoutState.wrappedValue.tabIds, [99])
        XCTAssertEqual(secondRoot.layoutState.wrappedValue.tabIds, [99])
    }

    func testWindowTabLayoutCodableRoundTripsConditionally() throws {
        let windowId = UUID()
        let layout = WindowTabLayout<Int>(
            windows: [
                .init(id: windowId, tabIds: [3, 5], selectedTabId: 5),
                .init(id: UUID(), tabIds: [], selectedTabId: nil)
            ],
            activeWindowId: windowId
        )

        let layouts = [
            WindowTabLayout<Int>.empty,
            WindowTabLayout<Int>.singleWindow([], windowId: UUID()),
            layout
        ]
        for value in layouts {
            let data = try JSONEncoder().encode(value)
            XCTAssertEqual(try JSONDecoder().decode(WindowTabLayout<Int>.self, from: data), value)
        }

        let encoded = try JSONEncoder().encode(layout)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(["windows", "activeWindowId"]))
        let windows = try XCTUnwrap(object["windows"] as? [[String: Any]])
        let firstWindow = try XCTUnwrap(windows.first)
        XCTAssertEqual(Set(firstWindow.keys), Set(["id", "tabIds", "selectedTabId"]))
    }

    func testWindowTabLayoutCodableRejectsInvalidPersistedValues() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        func window(_ id: UUID, _ tabIds: [Int], _ selectedTabId: Any) -> [String: Any] {
            ["id": id.uuidString, "tabIds": tabIds, "selectedTabId": selectedTabId]
        }

        assertDataCorrupted(
            WindowTabLayout<Int>.Window.self,
            jsonObject: window(firstWindowId, [1, 1], 1)
        )
        assertDataCorrupted(
            WindowTabLayout<Int>.Window.self,
            jsonObject: window(firstWindowId, [], 1)
        )
        assertDataCorrupted(
            WindowTabLayout<Int>.Window.self,
            jsonObject: window(firstWindowId, [1], NSNull())
        )
        assertDataCorrupted(
            WindowTabLayout<Int>.Window.self,
            jsonObject: window(firstWindowId, [1], 2)
        )

        assertDataCorrupted(
            WindowTabLayout<Int>.self,
            jsonObject: [
                "windows": [window(firstWindowId, [], NSNull()), window(firstWindowId, [], NSNull())],
                "activeWindowId": firstWindowId.uuidString
            ]
        )
        assertDataCorrupted(
            WindowTabLayout<Int>.self,
            jsonObject: [
                "windows": [window(firstWindowId, [1], 1), window(secondWindowId, [1], 1)],
                "activeWindowId": firstWindowId.uuidString
            ]
        )
        assertDataCorrupted(
            WindowTabLayout<Int>.self,
            jsonObject: [
                "windows": [window(firstWindowId, [], NSNull())],
                "activeWindowId": secondWindowId.uuidString
            ]
        )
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

        let lazyTab = WindowTab(id: 4).content { UView() }.title("Portable title")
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

    func testPublicForEachBuildsStableTabsAndUpdatesSameIdMetadata() {
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, label: "One"),
            Item(id: 2, label: "Two")
        ])
        let forEach = ForEach(source, update: { item, tab in
            tab.title(item.label)
        }) { item in
            WindowTab(id: item.id) {
                UView()
            }
            .title(item.label)
        }
        let collection = try! XCTUnwrap(forEach._windowTabBuilderCollection as? WindowTabForEach<Item>)
        let group = WindowTabGroup(WindowTabLayout<Int>.empty) { forEach }
        let before = Dictionary(uniqueKeysWithValues: collection.currentTabs)

        source.wrappedValue = [
            Item(id: 2, label: "Two updated"),
            Item(id: 1, label: "One")
        ]

        let after = Dictionary(uniqueKeysWithValues: collection.currentTabs)
        XCTAssertIdentical(before[AnyHashable(1)], after[AnyHashable(1)])
        XCTAssertIdentical(before[AnyHashable(2)], after[AnyHashable(2)])
        XCTAssertEqual(collection.currentTabs.map(\.0), [AnyHashable(2), AnyHashable(1)])
        XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [2, 1])
        #if os(macOS)
        XCTAssertEqual((after[AnyHashable(2)] as? WindowTab<Int>)?.window.tab.title, "Two updated")
        #else
        XCTAssertEqual((after[AnyHashable(2)] as? WindowTab<Int>)?.titleValue, "Two updated")
        #endif
        XCTAssertFalse((after[AnyHashable(2)] as? WindowTab<Int>)?.isMaterialized ?? true)
    }

    private func assertDataCorrupted<T: Decodable>(
        _ type: T.Type,
        jsonObject: Any,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let data = try! JSONSerialization.data(withJSONObject: jsonObject)
        XCTAssertThrowsError(try JSONDecoder().decode(type, from: data), file: file, line: line) { error in
            guard let decodingError = error as? DecodingError,
                  case .dataCorrupted = decodingError else {
                return XCTFail("Expected DecodingError.dataCorrupted, received \(error)", file: file, line: line)
            }
        }
    }
}
#endif
