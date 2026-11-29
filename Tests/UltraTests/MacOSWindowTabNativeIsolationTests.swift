#if os(macOS)
import AppKit
import XCTest
@testable import Ultra

@MainActor
final class MacOSWindowTabNativeIsolationTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \.id }
        let id: Int
    }

    func testStandaloneWindowTabbingStateBindingsRemainLive() {
        let window = Window()
        let identifier = State<NSWindow.TabbingIdentifier>(wrappedValue: "standalone-initial")
        let mode = State<NSWindow.TabbingMode>(wrappedValue: .disallowed)

        _ = window.tabbingIdentifier(identifier).tabbingMode(mode)
        XCTAssertEqual(window.window.tabbingIdentifier, "standalone-initial")
        XCTAssertEqual(window.window.tabbingMode, .disallowed)

        identifier.wrappedValue = "standalone-updated"
        mode.wrappedValue = .automatic

        XCTAssertEqual(window.window.tabbingIdentifier, "standalone-updated")
        XCTAssertEqual(window.window.tabbingMode, .automatic)
    }

    func testNativeSplitKeepsPositiveOverlapIdentityAndEmptyWindow() {
        let retainedWindowId = UUID()
        let emptyWindowId = UUID()
        let firstController = NSViewController()
        let secondController = NSViewController()
        let firstTab = WindowTab(id: 1, nativeContent: { firstController })
        let secondTab = WindowTab(id: 2, nativeContent: { secondController })
        let layout = State<WindowTabLayout<Int>>(wrappedValue: .init(
            windows: [
                .init(id: retainedWindowId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: emptyWindowId, tabIds: [], selectedTabId: nil)
            ],
            activeWindowId: retainedWindowId
        ))
        let group = WindowTabGroup(layout) {
            firstTab
            secondTab
        } emptyWindow: { _ in
            UView()
        }
        defer { group._deactivateMacAppBuilderRoot() }

        group.activate()
        secondTab.materialize()
        let firstWindow = firstTab.window
        let secondWindow = secondTab.window
        let retainedFirstController = firstWindow.contentViewController
        let retainedSecondController = secondWindow.contentViewController

        let originalGroup = group.nativeGroup(for: firstWindow)
        XCTAssertNotNil(originalGroup)
        originalGroup?.removeWindow(secondWindow)

        group.synchronizeNativeLayout(preferredWindow: firstWindow)

        let windows = layout.wrappedValue.windows
        XCTAssertEqual(Set(windows.map(\.id)).count, windows.count)
        XCTAssertEqual(windows.filter { $0.id == retainedWindowId }.count, 1)
        XCTAssertEqual(windows.filter { $0.id == emptyWindowId && $0.tabIds.isEmpty }.count, 1)
        XCTAssertEqual(windows.filter { $0.tabIds.isEmpty }.map(\.id), [emptyWindowId])

        let firstLogicalWindow = windows.first { $0.tabIds.contains(1) }
        let secondLogicalWindow = windows.first { $0.tabIds.contains(2) }
        XCTAssertNotNil(firstLogicalWindow)
        XCTAssertNotNil(secondLogicalWindow)
        XCTAssertEqual(firstLogicalWindow?.id == retainedWindowId || secondLogicalWindow?.id == retainedWindowId, true)
        XCTAssertNotEqual(firstLogicalWindow?.id, secondLogicalWindow?.id)
        XCTAssertNotEqual(firstLogicalWindow?.id == emptyWindowId, true)
        XCTAssertNotEqual(secondLogicalWindow?.id == emptyWindowId, true)

        XCTAssertTrue(group.nativeGroup(for: firstWindow)?.windows.contains { $0 === firstWindow } == true)
        XCTAssertTrue(group.nativeGroup(for: secondWindow)?.windows.contains { $0 === secondWindow } == true)
        XCTAssertTrue(firstTab.window === firstWindow)
        XCTAssertTrue(secondTab.window === secondWindow)
        XCTAssertTrue(firstWindow.contentViewController === retainedFirstController)
        XCTAssertTrue(secondWindow.contentViewController === retainedSecondController)
    }

    func testDistinctRootsRepairAdversarialMixedMembershipWithoutChangingState() async throws {
        let firstWindowId = UUID()
        let firstEmptyWindowId = UUID()
        let secondWindowId = UUID()
        let firstSource = State<[Item]>(wrappedValue: [Item(id: 1), Item(id: 2)])
        let secondSource = State<[Item]>(wrappedValue: [Item(id: 1), Item(id: 2)])
        let firstLayout = State<WindowTabLayout<Int>>(wrappedValue: .init(
            windows: [
                .init(id: firstWindowId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: firstEmptyWindowId, tabIds: [], selectedTabId: nil)
            ],
            activeWindowId: firstWindowId
        ))
        let secondLayout = State<WindowTabLayout<Int>>(
            wrappedValue: .singleWindow([1, 2], windowId: secondWindowId)
        )
        let firstCollection = WindowTabForEach(firstSource) { item, tab in
            tab.tabTitle("First \(item.id)")
        }
        let secondCollection = WindowTabForEach(secondSource) { item, tab in
            tab.tabTitle("Second \(item.id)")
        }
        let firstRoot = WindowTabGroup(firstLayout) { firstCollection }
        let secondRoot = WindowTabGroup(secondLayout) { secondCollection }
        let sharedIdentifier = State<NSWindow.TabbingIdentifier>(wrappedValue: "caller-owned")
        let sharedMode = State<NSWindow.TabbingMode>(wrappedValue: .disallowed)
        var configuredFirstWindows: [NSWindow] = []
        defer {
            secondRoot._deactivateMacAppBuilderRoot()
            firstRoot._deactivateMacAppBuilderRoot()
        }

        _ = firstRoot.configureEachWindow {
            configuredFirstWindows.append($0.window)
            return $0.tabbingIdentifier(sharedIdentifier).tabbingMode(sharedMode)
        }
        _ = secondRoot.configureEachWindow {
            $0.tabbingIdentifier(sharedIdentifier).tabbingMode(sharedMode)
        }
        firstRoot.activate()
        secondRoot.activate()
        sharedIdentifier.wrappedValue = "late-caller-owned"
        sharedMode.wrappedValue = .automatic

        let firstWindows = firstRoot.activeNativeWindows
        let secondWindows = secondRoot.activeNativeWindows
        let firstPlaceholder = try XCTUnwrap(configuredFirstWindows.first { candidate in
            !firstWindows.contains { $0 === candidate }
        })
        XCTAssertEqual(firstWindows.count, 2)
        XCTAssertEqual(secondWindows.count, 2)
        XCTAssertEqual(Set(firstWindows.map(\.tabbingIdentifier)).count, 1)
        XCTAssertEqual(Set(secondWindows.map(\.tabbingIdentifier)).count, 1)
        XCTAssertNotEqual(firstWindows[0].tabbingIdentifier, secondWindows[0].tabbingIdentifier)
        XCTAssertTrue((firstWindows + secondWindows).allSatisfy { $0.tabbingMode == .preferred })
        XCTAssertNotEqual(firstWindows[0].tabbingIdentifier, "late-caller-owned")
        XCTAssertEqual(firstPlaceholder.tabbingMode, .automatic)
        XCTAssertEqual(firstRoot.nativeGroup(for: firstWindows[0])?.windows.count, 2)

        _ = firstRoot.moveTab(2, from: firstWindowId, to: firstWindowId, at: 0)
        let reorderedFirstWindows = firstRoot.activeNativeWindows
        XCTAssertEqual(firstLayout.wrappedValue.windows[0].tabIds, [2, 1])
        XCTAssertEqual(reorderedFirstWindows.map { $0.tab.title }, ["First 2", "First 1"])
        XCTAssertEqual(firstRoot.nativeGroup(for: reorderedFirstWindows[0])?.windows.count, 2)

        let firstLayoutBeforeAttack = firstLayout.wrappedValue
        let secondLayoutBeforeAttack = secondLayout.wrappedValue
        let firstSourceBeforeAttack = firstSource.wrappedValue
        let secondSourceBeforeAttack = secondSource.wrappedValue
        let localWindowIds = Set(reorderedFirstWindows.map(ObjectIdentifier.init))
        let firstNativeGroup = try XCTUnwrap(firstRoot.nativeGroup(for: reorderedFirstWindows[0]))
        let secondUnaffectedGroup = secondRoot.nativeGroup(for: secondWindows[1])
        let foreignWindow = secondWindows[0]
        let foreignIdentifierBeforeAttack = foreignWindow.tabbingIdentifier
        let foreignModeBeforeAttack = foreignWindow.tabbingMode
        let foreignFrameBeforeAttack = foreignWindow.frame
        let foreignDelegateBeforeAttack = foreignWindow.delegate
        firstNativeGroup.insertWindow(foreignWindow, at: firstNativeGroup.windows.count)
        XCTAssertTrue(
            firstNativeGroup.windows.contains { $0 === foreignWindow },
            "The adversarial setup must establish actual mixed native membership before repair"
        )
        XCTAssertEqual(firstNativeGroup.windows.count, 3)

        firstRoot.synchronizeNativeLayout()

        XCTAssertEqual(foreignWindow.tabbingIdentifier, foreignIdentifierBeforeAttack)
        XCTAssertEqual(foreignWindow.tabbingMode, foreignModeBeforeAttack)
        XCTAssertEqual(foreignWindow.frame, foreignFrameBeforeAttack)
        XCTAssertTrue(foreignWindow.delegate === foreignDelegateBeforeAttack)
        XCTAssertTrue(
            firstNativeGroup.windows.contains { $0 === foreignWindow },
            "The local repair must leave the foreign-owned window for its own root to restore"
        )
        XCTAssertEqual(firstLayout.wrappedValue, firstLayoutBeforeAttack)
        XCTAssertEqual(secondLayout.wrappedValue, secondLayoutBeforeAttack)
        XCTAssertEqual(firstSource.wrappedValue, firstSourceBeforeAttack)
        XCTAssertEqual(secondSource.wrappedValue, secondSourceBeforeAttack)
        let repairedFirstGroup = firstRoot.nativeGroup(for: reorderedFirstWindows[0])
        XCTAssertTrue(repairedFirstGroup?.windows.allSatisfy {
            localWindowIds.contains(ObjectIdentifier($0))
        } == true)
        XCTAssertFalse(repairedFirstGroup?.windows.contains { $0 === foreignWindow } ?? false)
        XCTAssertTrue(secondRoot.nativeGroup(for: secondWindows[1]) === secondUnaffectedGroup)
        XCTAssertTrue(secondUnaffectedGroup?.windows.contains { $0 === secondWindows[1] } == true)
        XCTAssertFalse(secondUnaffectedGroup?.windows.contains {
            localWindowIds.contains(ObjectIdentifier($0))
        } ?? false)

        var convergedWithoutUserSynchronization = false
        for _ in 0..<100 {
            let repairedSecondGroup = secondRoot.nativeGroup(for: foreignWindow)
            let currentFirstGroup = firstRoot.nativeGroup(for: reorderedFirstWindows[0])
            if repairedSecondGroup?.windows.count == 2,
               repairedSecondGroup?.windows.allSatisfy({ window in
                   secondWindows.contains { $0 === window }
               }) == true,
               currentFirstGroup !== repairedSecondGroup,
               currentFirstGroup?.windows.contains(where: { $0 === foreignWindow }) != true {
                convergedWithoutUserSynchronization = true
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(convergedWithoutUserSynchronization, "The foreign root must restore itself after the local repair request")

        XCTAssertEqual(firstLayout.wrappedValue, firstLayoutBeforeAttack)
        XCTAssertEqual(secondLayout.wrappedValue, secondLayoutBeforeAttack)
        XCTAssertEqual(firstSource.wrappedValue, firstSourceBeforeAttack)
        XCTAssertEqual(secondSource.wrappedValue, secondSourceBeforeAttack)
        let repairedSecondGroup = secondRoot.nativeGroup(for: foreignWindow)
        XCTAssertEqual(repairedSecondGroup?.windows.count, 2)
        XCTAssertTrue(repairedSecondGroup?.windows.allSatisfy { window in
            secondWindows.contains { $0 === window }
        } == true)
        XCTAssertNotEqual(firstRoot.nativeGroup(for: reorderedFirstWindows[0]), repairedSecondGroup)
    }
}
#endif
