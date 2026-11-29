#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

private func runGTKWindowTabLayoutApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.window-tab-layout.tests",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

@MainActor
final class GTKWindowTabLayoutTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \.id }
        let id: Int
        let title: String
    }

    private struct StableId: Hashable {
        let value: String

        func hash(into hasher: inout Hasher) {
            hasher.combine(0)
        }
    }

    private struct StableItem: Identable {
        static var idKey: KeyPath<StableItem, StableId> { \.accountId }
        let accountId: StableId
        let title: String
    }

    private final class Runtime: WindowTabGroupRuntime {
        var registered: [AnyHashable: AnyWindowTab] = [:]
        var changes: [(old: [AnyHashable], new: [AnyHashable], moves: [WindowTabMove])] = []
        var attachedCollection: AnyWindowTabCollection?

        func register(tab: AnyWindowTab) {
            registered[tab.anyId] = tab
        }

        func attach(collection: AnyWindowTabCollection) {
            attachedCollection = collection
            collection.currentTabs.forEach { register(tab: $0.1) }
        }

        func collectionDidChange(
            _ collection: AnyWindowTabCollection,
            oldIds: [AnyHashable],
            newIds: [AnyHashable],
            moves: [WindowTabMove]
        ) {
            changes.append((oldIds, newIds, moves))
        }
    }

    func testA01LayoutNormalizationAndGroupAwareOperations() async {
        let firstGroup = UUID()
        let secondGroup = UUID()
        let layout = WindowTabLayout(
            windows: [
                .init(id: firstGroup, tabIds: [1, 2, 3], selectedTabId: 2),
                .init(id: secondGroup, tabIds: [4], selectedTabId: 4)
            ],
            activeWindowId: firstGroup
        )

        XCTAssertEqual(layout.selecting(3).activeWindowId, firstGroup)
        XCTAssertEqual(layout.selecting(3).windows[0].selectedTabId, 3)
        XCTAssertEqual(layout.moving(1, to: firstGroup, at: 2).windows[0].tabIds, [2, 3, 1])
        XCTAssertEqual(layout.moving(4, to: firstGroup, at: 1).windows[0].tabIds, [1, 4, 2, 3])
        XCTAssertEqual(layout.detaching(2, newWindowId: UUID()).windows.count, 3)
        XCTAssertEqual(layout.merging(window: secondGroup, into: firstGroup).windows[0].tabIds, [1, 2, 3, 4])
        XCTAssertEqual(WindowTabLayout<Int>.empty.windows, [])
        let normalized = WindowTabLayout<Int>.singleWindow([5, 6], selectedTabId: 6)
        XCTAssertEqual(normalized.windows.map(\.tabIds), [[5, 6]])
        XCTAssertEqual(normalized.windows[0].selectedTabId, 6)
        XCTAssertEqual(normalized.activeWindowId, normalized.windows[0].id)
    }

    func testGTKWindowTabMaterializesContentExactlyOnceUnderStableHost() async {
        let status = runGTKWindowTabLayoutApp { application in
            var factoryCount = 0
            let root = GTKBox()
            let tab = WindowTab(id: 7) {
                factoryCount += 1
                return root
            }
            let host = tab.pageHost
            let label = tab.tabLabel
            let nativeWindow = application.makeWindow()
            nativeWindow.setChild(host)
            tab._attachGTKRuntime(application.runtime)

            XCTAssertFalse(tab.isMaterialized)
            tab.materialize()
            tab.materialize()

            XCTAssertEqual(factoryCount, 1)
            XCTAssertTrue(tab.isMaterialized)
            XCTAssertTrue(tab.pageHost === host)
            XCTAssertTrue(tab.tabLabel === label)
            XCTAssertEqual(host.children.count, 1)
            XCTAssertTrue(host.children[0] === root)

            tab._teardownGTKWindowTab()
            nativeWindow.setChild(nil)
            nativeWindow.destroy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testGTKWindowTabValueAndStateMetadataStayLive() async {
        let status = runGTKWindowTabLayoutApp { application in
            let tab = WindowTab(id: 8)
            _ = tab.title("Scalar").canClose(false)
            XCTAssertEqual(tab.titleValue, "Scalar")
            XCTAssertFalse(tab.closeAllowed)

            let title = State<String?>(wrappedValue: "Initial")
            let closeAllowed = State<Bool>(wrappedValue: true)
            _ = tab.title(title).canClose(closeAllowed)

            let nativeWindow = application.makeWindow()
            nativeWindow.setChild(tab.pageHost)
            tab._attachGTKRuntime(application.runtime)
            XCTAssertEqual(tab.tabLabel.text, "Initial")

            title.wrappedValue = "Updated"
            closeAllowed.wrappedValue = false
            XCTAssertEqual(tab.titleValue, "Updated")
            XCTAssertEqual(tab.tabLabel.text, "Updated")
            XCTAssertFalse(tab.closeAllowed)

            tab._teardownGTKWindowTab()
            title.wrappedValue = "After teardown"
            XCTAssertEqual(tab.titleValue, "Updated", "Released tab listeners must not mutate metadata")
            nativeWindow.setChild(nil)
            nativeWindow.destroy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testPublicForEachKeepsStableGTKTabsAndUpdatesSameIdMetadata() async {
        let source = State<[Item]>(wrappedValue: [
            Item(id: 21, title: "Twenty one"),
            Item(id: 22, title: "Twenty two")
        ])
        let forEach = ForEach(source, update: { item, tab in
            tab.title(item.title)
        }) { item in
            WindowTab(id: item.id) { GTKBox() }
                .title(item.title)
        }
        let collection = try! XCTUnwrap(forEach._windowTabBuilderCollection)
        let runtime = Runtime()
        collection.install(into: runtime)
        let before = Dictionary(uniqueKeysWithValues: collection.currentTabs)

        source.wrappedValue = [
            Item(id: 22, title: "Twenty two updated"),
            Item(id: 21, title: "Twenty one")
        ]

        let after = Dictionary(uniqueKeysWithValues: collection.currentTabs)
        XCTAssertTrue(before[AnyHashable(21)] === after[AnyHashable(21)])
        XCTAssertTrue(before[AnyHashable(22)] === after[AnyHashable(22)])
        XCTAssertEqual(collection.currentTabs.map(\.0), [AnyHashable(22), AnyHashable(21)])
        XCTAssertEqual((after[AnyHashable(22)] as? WindowTab<Int>)?.titleValue, "Twenty two updated")
        XCTAssertEqual(runtime.changes.last?.new, [AnyHashable(22), AnyHashable(21)])
        (collection as? WindowTabForEach<Item>)?._teardownGTKWindowTabCollection()
    }

    func testGTKWindowTabForEachConfiguresOnceUpdatesReplacementsAndReportsMoves() async {
        gtk_init()
        let source = State<[Item]>(wrappedValue: [Item(id: 1, title: "One"), Item(id: 2, title: "Two")])
        var configureCount = 0
        var updateCount = 0
        let collection = WindowTabForEach(
            source,
            configure: { item, tab in
                configureCount += 1
                return tab.title("Configured \(item.id)")
            },
            update: { item, tab in
                updateCount += 1
                _ = tab.title(item.title)
            }
        )
        let runtime = Runtime()
        collection.install(into: runtime)
        let firstTabs = collection.currentTabs

        source.wrappedValue = [Item(id: 1, title: "Replacement"), Item(id: 2, title: "Two")]
        let replacedTabs = collection.currentTabs
        XCTAssertTrue(firstTabs[0].1 === replacedTabs[0].1)
        XCTAssertEqual((replacedTabs[0].1 as? WindowTab<Int>)?.titleValue, "Replacement")

        source.wrappedValue = [Item(id: 2, title: "Two"), Item(id: 1, title: "Replacement"), Item(id: 3, title: "Three")]
        XCTAssertEqual(configureCount, 3)
        XCTAssertEqual(updateCount, 7)
        XCTAssertEqual(runtime.changes.count, 2)
        XCTAssertEqual(runtime.changes[1].moves.map(\.id), [AnyHashable(2), AnyHashable(1)])
        XCTAssertEqual(runtime.changes[1].moves.map(\.fromIndex), [1, 0])
        XCTAssertEqual(runtime.changes[1].moves.map(\.toIndex), [0, 1])
        XCTAssertEqual(collection.currentTabs.map(\.0), [AnyHashable(2), AnyHashable(1), AnyHashable(3)])

        source.wrappedValue = [Item(id: 3, title: "Three")]
        XCTAssertEqual(runtime.changes.count, 3)
        XCTAssertEqual(runtime.changes[2].old, [AnyHashable(2), AnyHashable(1), AnyHashable(3)])
        XCTAssertEqual(runtime.changes[2].new, [AnyHashable(3)])

        collection._teardownGTKWindowTabCollection()
        source.wrappedValue = [Item(id: 3, title: "Three")]
        XCTAssertEqual(runtime.changes.count, 3, "Terminal collection listeners must not call the runtime")
    }

    func testA03AuthoritativeSourceWritesSuppressFeedback() async {
        gtk_init()
        let source = State<[Item]>(wrappedValue: [Item(id: 1, title: "One"), Item(id: 2, title: "Two")])
        let collection = WindowTabForEach(source, configure: { _, tab in tab })
        let runtime = Runtime()
        collection.install(into: runtime)

        collection.reorderSource(to: [AnyHashable(2), AnyHashable(1)])
        XCTAssertEqual(source.wrappedValue.map(\.id), [2, 1])
        XCTAssertTrue(runtime.changes.isEmpty)

        collection.removeSourceItem(with: AnyHashable(2))
        XCTAssertEqual(source.wrappedValue.map(\.id), [1])
        XCTAssertTrue(runtime.changes.isEmpty)
        collection._teardownGTKWindowTabCollection()
    }

    func testGTKWindowTabForEachRejectsDuplicateSourceIdentity() async {
        let duplicates = [Item(id: 1, title: "First"), Item(id: 1, title: "Duplicate")]
        XCTAssertFalse(_gtkWindowTabSourceHasUniqueIds(duplicates))
        XCTAssertTrue(_gtkWindowTabSourceHasUniqueIds([Item(id: 1, title: "Unique")]))
    }

    func testGTKWindowTabOwnershipPreflightIsRootWideAndAtomic() async throws {
        gtk_init()
        let sourceA = State<[Item]>(wrappedValue: [Item(id: 1, title: "A")])
        let collectionA = WindowTabForEach(sourceA, configure: { _, tab in tab })
        let sourceB = State<[Item]>(wrappedValue: [Item(id: 2, title: "B")])
        let collectionB = WindowTabForEach(sourceB, configure: { _, tab in tab })
        let tabA = try XCTUnwrap(collectionA.currentTabs.first?.1)
        let tabB = try XCTUnwrap(collectionB.currentTabs.first?.1)
        let idA = AnyHashable(1)
        let idB = AnyHashable(2)
        let ownerA = _GTKWindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collectionA))
        let ownerB = _GTKWindowTabOwnershipRegistry.Owner.collection(ObjectIdentifier(collectionB))
        var owners = _GTKWindowTabOwnershipRegistry()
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
            State<[Item]>(wrappedValue: [Item(id: 1, title: "Collision")]),
            configure: { _, tab in tab }
        )
        XCTAssertThrowsError(try owners.validateCollectionSnapshot(
            initialCollision.currentTabs,
            from: initialCollision,
            registeredTabs: registeredTabs
        )) { error in
            XCTAssertEqual(error as? _GTKWindowTabOwnershipRegistry.ValidationError, .alreadyOwned)
        }
        XCTAssertThrowsError(try owners.validateCollectionSnapshot(
            [(idA, tabA), (idA, tabA)],
            from: collectionA,
            registeredTabs: registeredTabs
        )) { error in
            XCTAssertEqual(error as? _GTKWindowTabOwnershipRegistry.ValidationError, .duplicateIdInSnapshot)
        }
        XCTAssertEqual(owners.owner(for: idA), ownerA)
        XCTAssertEqual(owners.owner(for: idB), ownerB)
        XCTAssertIdentical(registeredTabs[idA], tabA)
        XCTAssertIdentical(registeredTabs[idB], tabB)
        XCTAssertEqual(sourceA.wrappedValue.map(\.id), [1])

        let replacementTabB = WindowTab<Int>(id: 2)
        XCTAssertThrowsError(try owners.validateCollectionSnapshot(
            [(idB, replacementTabB)],
            from: collectionB,
            registeredTabs: registeredTabs
        )) { error in
            XCTAssertEqual(error as? _GTKWindowTabOwnershipRegistry.ValidationError, .retainedTabIdentityChanged)
        }

        sourceB.wrappedValue = [Item(id: 2, title: "B updated"), Item(id: 1, title: "Incremental collision")]
        XCTAssertThrowsError(try owners.validateCollectionSnapshot(
            collectionB.currentTabs,
            from: collectionB,
            registeredTabs: registeredTabs
        )) { error in
            XCTAssertEqual(error as? _GTKWindowTabOwnershipRegistry.ValidationError, .alreadyOwned)
        }
        XCTAssertEqual(owners.owner(for: idA), ownerA)
        XCTAssertEqual(owners.owner(for: idB), ownerB)
        XCTAssertIdentical(registeredTabs[idA], tabA)
        XCTAssertIdentical(registeredTabs[idB], tabB)

        let directId = AnyHashable(7)
        var directOwners = _GTKWindowTabOwnershipRegistry()
        let directTab = WindowTab<Int>(id: 7)
        try directOwners.validateDirectRegistration(directId)
        directOwners.claim(directId, for: .direct)
        let directCollision = WindowTabForEach(
            State<[Item]>(wrappedValue: [Item(id: 7, title: "Static collision")]),
            configure: { _, tab in tab }
        )
        XCTAssertThrowsError(try directOwners.validateCollectionSnapshot(
            directCollision.currentTabs,
            from: directCollision,
            registeredTabs: [directId: directTab]
        )) { error in
            XCTAssertEqual(error as? _GTKWindowTabOwnershipRegistry.ValidationError, .alreadyOwned)
        }

        var firstRoot = _GTKWindowTabOwnershipRegistry()
        var secondRoot = _GTKWindowTabOwnershipRegistry()
        try firstRoot.validateDirectRegistration(directId)
        try secondRoot.validateDirectRegistration(directId)
        firstRoot.claim(directId, for: .direct)
        secondRoot.claim(directId, for: .direct)
        XCTAssertEqual(firstRoot.owner(for: directId), .direct)
        XCTAssertEqual(secondRoot.owner(for: directId), .direct)

        XCTAssertFalse(owners.remove(idA, ownedBy: ownerB))
        XCTAssertEqual(owners.owner(for: idA), ownerA)
        XCTAssertTrue(owners.remove(idA, ownedBy: ownerA))
        owners.removeAll()
        XCTAssertNil(owners.owner(for: idA))
        XCTAssertNil(owners.owner(for: idB))

        collectionA._teardownGTKWindowTabCollection()
        collectionB._teardownGTKWindowTabCollection()
        initialCollision._teardownGTKWindowTabCollection()
        directCollision._teardownGTKWindowTabCollection()
    }

    func testGTKWindowTabGroupCollectionRemovalStaysWithItsOwner() async {
        gtk_init()
        let sourceA = State<[Item]>(wrappedValue: [Item(id: 1, title: "A")])
        let collectionA = WindowTabForEach(sourceA, configure: { item, tab in tab.title(item.title) })
        let sourceB = State<[Item]>(wrappedValue: [Item(id: 2, title: "B")])
        let collectionB = WindowTabForEach(sourceB, configure: { item, tab in tab.title(item.title) })
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1, 2])) {
            collectionA
            collectionB
        }
        let tabA = group._gtkRegisteredTab(for: AnyHashable(1))

        sourceB.wrappedValue = []
        XCTAssertEqual(sourceA.wrappedValue.map(\.id), [1])
        XCTAssertTrue(group._gtkRegisteredTab(for: AnyHashable(1)) === tabA)
        XCTAssertNil(group._gtkRegisteredTab(for: AnyHashable(2)))
        XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [1])

        group.collectionDidChange(
            collectionB,
            oldIds: [AnyHashable(1), AnyHashable(2)],
            newIds: [],
            moves: []
        )
        XCTAssertTrue(group._gtkRegisteredTab(for: AnyHashable(1)) === tabA)
        XCTAssertNil(group._gtkRegisteredTab(for: AnyHashable(2)))
        XCTAssertEqual(sourceA.wrappedValue.map(\.id), [1])

        let otherRoot = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1])) {
            WindowTab(id: 1) { GTKBox() }
        }
        XCTAssertNotNil(otherRoot._gtkRegisteredTab(for: AnyHashable(1)))
        XCTAssertFalse(otherRoot._gtkRegisteredTab(for: AnyHashable(1)) === tabA)
        group._teardownGTKRuntime()
        otherRoot._teardownGTKRuntime()
    }

    func testA03StableSourceIdentityConfigureUpdateAndHashCollision() async {
        let firstId = StableId(value: "account-a")
        let secondId = StableId(value: "account-b")
        XCTAssertNotEqual(firstId, secondId)
        var firstHasher = Hasher()
        firstHasher.combine(firstId)
        var secondHasher = Hasher()
        secondHasher.combine(secondId)
        XCTAssertEqual(firstHasher.finalize(), secondHasher.finalize())

        let source = State<[StableItem]>(wrappedValue: [
            StableItem(accountId: firstId, title: "First"),
            StableItem(accountId: secondId, title: "Second")
        ])
        var configuredIds: [StableId] = []
        var updateCounts: [StableId: Int] = [:]
        let collection = WindowTabForEach(
            source,
            configure: { item, tab in
                configuredIds.append(item.accountId)
                return tab.title("Configured \(item.title)")
            },
            update: { item, tab in
                updateCounts[item.accountId, default: 0] += 1
                _ = tab.title(item.title)
            }
        )
        let runtime = Runtime()
        collection.install(into: runtime)
        let originalTabs = collection.currentTabs

        source.wrappedValue = [
            StableItem(accountId: firstId, title: "First updated"),
            StableItem(accountId: secondId, title: "Second")
        ]
        let replacementTabs = collection.currentTabs
        let firstTab = replacementTabs[0].1 as? WindowTab<StableId>

        XCTAssertEqual(replacementTabs.map(\.0), [AnyHashable(firstId), AnyHashable(secondId)])
        XCTAssertEqual(Set(replacementTabs.map(\.0)).count, 2)
        XCTAssertEqual(firstTab?.id, firstId)
        XCTAssertEqual(firstTab?.anyId, AnyHashable(firstId))
        XCTAssertTrue(originalTabs[0].1 === replacementTabs[0].1)
        XCTAssertEqual(firstTab?.titleValue, "First updated")
        XCTAssertEqual(configuredIds, [firstId, secondId])
        XCTAssertEqual(updateCounts[firstId], 2)
        XCTAssertEqual(updateCounts[secondId], 2)
        XCTAssertTrue(runtime.registered[AnyHashable(firstId)] === firstTab)
        XCTAssertEqual(runtime.registered.count, 2)

        let duplicateIds = [
            StableItem(accountId: firstId, title: "Duplicate one"),
            StableItem(accountId: firstId, title: "Duplicate two")
        ]
        XCTAssertFalse(_gtkWindowTabSourceHasUniqueIds(duplicateIds))
        collection._teardownGTKWindowTabCollection()
    }
}

#endif
