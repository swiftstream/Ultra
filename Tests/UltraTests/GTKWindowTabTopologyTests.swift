#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

private func runGTKWindowTabTopologyApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.window-tab-topology.tests",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

@MainActor
final class GTKWindowTabTopologyTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \.id }
        let id: Int
        let title: String
    }

    private struct StableID: Hashable {
        let value: String

        func hash(into hasher: inout Hasher) {
            hasher.combine(0)
        }
    }

    private struct StableItem: Identable {
        static var idKey: KeyPath<StableItem, StableID> { \.accountId }
        let accountId: StableID
        let title: String
    }

    private final class Runtime: WindowTabGroupRuntime {
        var registered: [AnyHashable: AnyWindowTab] = [:]
        var changes: [(old: [AnyHashable], new: [AnyHashable], moves: [WindowTabMove])] = []
        var attachedCollection: AnyWindowTabCollection?

        func register(tab: AnyWindowTab) {
            registered[tab.anyID] = tab
        }

        func attach(collection: AnyWindowTabCollection) {
            attachedCollection = collection
            collection.currentTabs.forEach { register(tab: $0.1) }
        }

        func collectionDidChange(
            _ collection: AnyWindowTabCollection,
            oldIDs: [AnyHashable],
            newIDs: [AnyHashable],
            moves: [WindowTabMove]
        ) {
            changes.append((oldIDs, newIDs, moves))
        }
    }

    func testA01TopologyNormalizationAndGroupAwareOperations() async {
        let firstGroup = UUID()
        let secondGroup = UUID()
        let topology = WindowTabTopology(
            groups: [
                .init(id: firstGroup, tabIDs: [1, 2, 3], selectedTabID: 2),
                .init(id: secondGroup, tabIDs: [4], selectedTabID: 4)
            ],
            activeGroupID: firstGroup
        )

        XCTAssertEqual(topology.selecting(3).activeGroupID, firstGroup)
        XCTAssertEqual(topology.selecting(3).groups[0].selectedTabID, 3)
        XCTAssertEqual(topology.moving(1, to: firstGroup, at: 2).groups[0].tabIDs, [2, 3, 1])
        XCTAssertEqual(topology.moving(4, to: firstGroup, at: 1).groups[0].tabIDs, [1, 4, 2, 3])
        XCTAssertEqual(topology.detaching(2, newGroupID: UUID()).groups.count, 3)
        XCTAssertEqual(topology.merging(group: secondGroup, into: firstGroup).groups[0].tabIDs, [1, 2, 3, 4])
        XCTAssertEqual(WindowTabTopology<Int>.empty.groups, [])
        let normalized = WindowTabTopology<Int>.singleGroup([5, 6], selectedTabID: 6)
        XCTAssertEqual(normalized.groups.map(\.tabIDs), [[5, 6]])
        XCTAssertEqual(normalized.groups[0].selectedTabID, 6)
        XCTAssertEqual(normalized.activeGroupID, normalized.groups[0].id)
    }

    func testGTKWindowTabMaterializesContentExactlyOnceUnderStableHost() async {
        let status = runGTKWindowTabTopologyApp { application in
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
        let status = runGTKWindowTabTopologyApp { application in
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
        XCTAssertFalse(_gtkWindowTabSourceHasUniqueIDs(duplicates))
        XCTAssertTrue(_gtkWindowTabSourceHasUniqueIDs([Item(id: 1, title: "Unique")]))
    }

    func testA03StableSourceIdentityConfigureUpdateAndHashCollision() async {
        let firstID = StableID(value: "account-a")
        let secondID = StableID(value: "account-b")
        XCTAssertNotEqual(firstID, secondID)
        var firstHasher = Hasher()
        firstHasher.combine(firstID)
        var secondHasher = Hasher()
        secondHasher.combine(secondID)
        XCTAssertEqual(firstHasher.finalize(), secondHasher.finalize())

        let source = State<[StableItem]>(wrappedValue: [
            StableItem(accountId: firstID, title: "First"),
            StableItem(accountId: secondID, title: "Second")
        ])
        var configuredIDs: [StableID] = []
        var updateCounts: [StableID: Int] = [:]
        let collection = WindowTabForEach(
            source,
            configure: { item, tab in
                configuredIDs.append(item.accountId)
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
            StableItem(accountId: firstID, title: "First updated"),
            StableItem(accountId: secondID, title: "Second")
        ]
        let replacementTabs = collection.currentTabs
        let firstTab = replacementTabs[0].1 as? WindowTab<StableID>

        XCTAssertEqual(replacementTabs.map(\.0), [AnyHashable(firstID), AnyHashable(secondID)])
        XCTAssertEqual(Set(replacementTabs.map(\.0)).count, 2)
        XCTAssertEqual(firstTab?.id, firstID)
        XCTAssertEqual(firstTab?.anyID, AnyHashable(firstID))
        XCTAssertTrue(originalTabs[0].1 === replacementTabs[0].1)
        XCTAssertEqual(firstTab?.titleValue, "First updated")
        XCTAssertEqual(configuredIDs, [firstID, secondID])
        XCTAssertEqual(updateCounts[firstID], 2)
        XCTAssertEqual(updateCounts[secondID], 2)
        XCTAssertTrue(runtime.registered[AnyHashable(firstID)] === firstTab)
        XCTAssertEqual(runtime.registered.count, 2)

        let duplicateIDs = [
            StableItem(accountId: firstID, title: "Duplicate one"),
            StableItem(accountId: firstID, title: "Duplicate two")
        ]
        XCTAssertFalse(_gtkWindowTabSourceHasUniqueIDs(duplicateIDs))
        collection._teardownGTKWindowTabCollection()
    }
}

#endif
