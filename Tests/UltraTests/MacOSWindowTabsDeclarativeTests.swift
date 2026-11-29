#if os(macOS) || os(iOS) || os(tvOS)
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import Ultra

@MainActor
final class MacOSWindowTabsDeclarativeTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \Item.id }
        let id: Int
        let title: String

        init(id: Int, title: String = "") {
            self.id = id
            self.title = title
        }
    }

    private final class ForwardingDelegate: NSObject, NSWindowDelegate {
        var resizeCount = 0

        func windowDidResize(_ notification: Notification) {
            resizeCount += 1
        }
    }

    private final class Runtime: WindowTabGroupRuntime {
        var attachedCollection: AnyWindowTabCollection?
        var registered: [AnyHashable: AnyWindowTab] = [:]
        var moves: [WindowTabMove] = []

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
            newIds: [AnyHashable]
        ) {}

        func collectionDidChange(
            _ collection: AnyWindowTabCollection,
            oldIds: [AnyHashable],
            newIds: [AnyHashable],
            moves: [WindowTabMove]
        ) {
            self.moves = moves
        }
    }

    func testLayoutMoveDetachAndMergePreserveLogicalOrder() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = WindowTabLayout(
            windows: [
                .init(id: firstWindowId, tabIds: [1, 2, 3], selectedTabId: 1),
                .init(id: secondWindowId, tabIds: [4], selectedTabId: 4)
            ],
            activeWindowId: firstWindowId
        )

        XCTAssertEqual(layout.moving(1, to: firstWindowId, at: 2).windows[0].tabIds, [2, 3, 1])
        XCTAssertEqual(layout.moving(4, to: firstWindowId, at: 1).windows[0].tabIds, [1, 4, 2, 3])
        XCTAssertEqual(
            layout.moving(4, to: secondWindowId, at: 0).windows[1].tabIds,
            [4]
        )

        let detachedId = UUID()
        let detached = layout.detaching(2, newWindowId: detachedId)
        XCTAssertEqual(detached.windows.map(\.id), [firstWindowId, detachedId, secondWindowId])
        XCTAssertEqual(detached.windows[1].tabIds, [2])

        let merged = layout.merging(window: secondWindowId, into: firstWindowId)
        XCTAssertEqual(merged.windows.map(\.id), [firstWindowId])
        XCTAssertEqual(merged.windows[0].tabIds, [1, 2, 3, 4])
    }

    func testRemovingLastTabRetainsTheLogicalWindowUntilWindowClose() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let layout = WindowTabLayout(
            windows: [
                .init(id: firstWindowId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: secondWindowId, tabIds: [3], selectedTabId: 3)
            ],
            activeWindowId: firstWindowId
        )

        let withOneTabRemaining = layout.removing(1)
        XCTAssertEqual(withOneTabRemaining.activeWindowId, firstWindowId)
        XCTAssertEqual(withOneTabRemaining.windows.map(\.id), [firstWindowId, secondWindowId])

        let afterLastTabCloses = withOneTabRemaining.removing(2)
        XCTAssertEqual(afterLastTabCloses.activeWindowId, firstWindowId)
        XCTAssertEqual(afterLastTabCloses.windows.map(\.id), [firstWindowId, secondWindowId])
        XCTAssertEqual(afterLastTabCloses.windows[0].tabIds, [])
        XCTAssertNil(afterLastTabCloses.windows[0].selectedTabId)

        let afterWindowClose = afterLastTabCloses.removingWindow(firstWindowId)
        XCTAssertEqual(afterWindowClose.activeWindowId, secondWindowId)
        XCTAssertEqual(afterWindowClose.windows.map(\.id), [secondWindowId])
    }

    func testWindowTabMaterializesOnceAndStateBindingsRemainLive() {
        var materializationCount = 0
        let tab = WindowTab(id: 7, nativeContent: {
            materializationCount += 1
            return NSViewController()
        })
        let title = State<String>(wrappedValue: "Initial")
        let tooltip = State<String?>(wrappedValue: "Tip")
        let closeAllowed = State<Bool>(wrappedValue: true)

        _ = tab
            .tabTitle(title)
            .tabToolTip(tooltip)
            .canClose(closeAllowed)

        XCTAssertFalse(tab.isMaterialized)
        XCTAssertFalse(tab.window.isReleasedWhenClosed)
        XCTAssertEqual(tab.window.tab.title, "Initial")
        XCTAssertEqual(tab.window.tab.toolTip, "Tip")
        XCTAssertTrue(tab.closeAllowed)

        title.wrappedValue = "Updated"
        tooltip.wrappedValue = "Updated tip"
        closeAllowed.wrappedValue = false
        XCTAssertEqual(tab.window.tab.title, "Updated")
        XCTAssertEqual(tab.window.tab.toolTip, "Updated tip")
        XCTAssertFalse(tab.closeAllowed)

        tab.materialize()
        tab.materialize()
        XCTAssertEqual(materializationCount, 1)
        XCTAssertTrue(tab.isMaterialized)
    }

    func testPortableWindowTabTitlePreservesWindowAndTabTitles() {
        let tab = WindowTab(id: 42)
        _ = tab.title("Initial")

        XCTAssertEqual(tab.window.title, "Initial")
        XCTAssertEqual(tab.window.tab.title, "Initial")

        let title = State<String>(wrappedValue: "Bound")
        _ = tab.title(title)

        XCTAssertEqual(tab.window.title, "Bound")
        XCTAssertEqual(tab.window.tab.title, "Bound")

        title.wrappedValue = "Updated"

        XCTAssertEqual(tab.window.title, "Updated")
        XCTAssertEqual(tab.window.tab.title, "Updated")
    }

    func testWindowTabForEachReportsIdentityPreservingMoves() {
        let source = State<[Item]>(wrappedValue: [Item(id: 1), Item(id: 2), Item(id: 3)])
        var configurationCount = 0
        let collection = WindowTabForEach(source) { item, tab in
            configurationCount += 1
            return tab.tabTitle("Item \(item.id)")
        }
        let runtime = Runtime()
        collection.install(into: runtime)
        _ = collection.currentTabs

        source.wrappedValue = [Item(id: 3), Item(id: 1), Item(id: 2)]

        XCTAssertEqual(configurationCount, 3)
        XCTAssertEqual(runtime.moves.map(\.id), [AnyHashable(3), AnyHashable(1), AnyHashable(2)])
        XCTAssertEqual(runtime.moves.map(\.fromIndex), [2, 0, 1])
        XCTAssertEqual(runtime.moves.map(\.toIndex), [0, 1, 2])
        XCTAssertEqual(collection.currentTabs.map(\.0), [AnyHashable(3), AnyHashable(1), AnyHashable(2)])
    }

    func testWindowTabForEachUpdateRefreshesReplacementWithoutReconfiguring() {
        let source = State<[Item]>(wrappedValue: [
            Item(id: 1, title: "One"),
            Item(id: 2, title: "Two")
        ])
        var configurationCount = 0
        var updateCount = 0
        let collection = WindowTabForEach(
            source,
            configure: { item, tab in
                configurationCount += 1
                return tab.tabTitle("Configured \(item.id)")
            },
            update: { item, tab in
                updateCount += 1
                _ = tab.tabToolTip(item.title)
            }
        )
        let runtime = Runtime()
        collection.install(into: runtime)

        XCTAssertEqual(configurationCount, 2)
        XCTAssertEqual(updateCount, 2)
        let originalTab = runtime.registered[AnyHashable(1)]

        source.wrappedValue = [
            Item(id: 1, title: "One revised"),
            Item(id: 2, title: "Two revised")
        ]

        XCTAssertEqual(configurationCount, 2)
        XCTAssertEqual(updateCount, 4)
        XCTAssertIdentical(runtime.registered[AnyHashable(1)], originalTab)
        XCTAssertEqual((runtime.registered[AnyHashable(1)] as? WindowTab<Int>)?.window.tab.toolTip, "One revised")
    }

    func testWindowTabGroupCreatesEmptyLayoutInSourceRegistrationOrder() {
        let source = State<[Item]>(wrappedValue: [Item(id: 2), Item(id: 1), Item(id: 3)])
        let collection = WindowTabForEach(source) { item, tab in
            tab.tabTitle("Item \(item.id)")
        }
        let group = WindowTabGroup(WindowTabLayout<Int>.empty) {
            collection
        }

        group.activate()

        XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [2, 1, 3])
    }

    func testEmptyLogicalWindowKeepsPresentationAcrossFirstAndLastTabChanges() {
        let windowId = UUID()
        let source = State<[Item]>(wrappedValue: [])
        var materializationCount = 0
        func makeTrackedView() -> UView {
            materializationCount += 1
            return UView()
        }
        let collection = WindowTabForEach(source) { item, tab in
            tab.title(item.title).content { makeTrackedView() }
        }
        let layout = State<WindowTabLayout<Int>>(
            wrappedValue: .singleWindow([], windowId: windowId)
        )
        var emptyWindowRoots: [UView] = []
        let group = WindowTabGroup(layout) {
            collection
        } emptyWindow: { _ in
            let root = UView()
            emptyWindowRoots.append(root)
            return root
        }
        group.activate()

        guard let emptyPresentation = group.activeWindow else {
            return XCTFail("An empty logical window must have a native presentation")
        }
        let emptyFrame = emptyPresentation.frame
        XCTAssertNil(emptyPresentation.tabGroup)
        XCTAssertEqual(emptyWindowRoots.count, 1)
        XCTAssertTrue(emptyPresentation.contentViewController is ViewController)
        XCTAssertTrue(emptyPresentation.contentViewController?.view.subviews.contains {
            $0 === emptyWindowRoots[0]
        } == true)
        XCTAssertEqual(group.logicalWindowId(for: emptyPresentation), windowId)
        XCTAssertEqual(
            group.materializationState(for: windowId),
            WindowTabMaterializationState.materializedNative(connection: .connected)
        )

        source.wrappedValue = [Item(id: 1, title: "First")]
        guard let tabPresentation = group.activeWindow else {
            return XCTFail("The first dynamic tab must replace the placeholder presentation")
        }
        XCTAssertEqual(group.logicalWindowId(for: tabPresentation), windowId)
        XCTAssertEqual(tabPresentation.frame, emptyFrame)
        XCTAssertTrue((collection.currentTabs.first?.1 as? WindowTab<Int>)?.isMaterialized == true)
        XCTAssertEqual(materializationCount, 1)

        source.wrappedValue = []
        guard let finalEmptyPresentation = group.activeWindow else {
            return XCTFail("Removing the final tab must keep the logical window presented")
        }
        XCTAssertNil(finalEmptyPresentation.tabGroup)
        XCTAssertEqual(emptyWindowRoots.count, 2)
        XCTAssertTrue(finalEmptyPresentation.contentViewController?.view.subviews.contains {
            $0 === emptyWindowRoots[1]
        } == true)
        XCTAssertEqual(group.logicalWindowId(for: finalEmptyPresentation), windowId)
        XCTAssertEqual(layout.wrappedValue.windows.map(\.id), [windowId])
        XCTAssertEqual(layout.wrappedValue.windows[0].tabIds, [])
        XCTAssertNil(layout.wrappedValue.windows[0].selectedTabId)
        XCTAssertEqual(materializationCount, 1)

        finalEmptyPresentation.performClose(nil)
        XCTAssertTrue(layout.wrappedValue.windows.isEmpty)
        XCTAssertNil(layout.wrappedValue.activeWindowId)
    }

    func testWindowTabGroupRetainsWindowStateBindings() {
        let tabId = UUID()
        let layout = State<WindowTabLayout<UUID>>(
            wrappedValue: .singleWindow([tabId], selectedTabId: tabId)
        )
        let acceptsMouseMovedEvents = State<Bool>(wrappedValue: true)
        let group = WindowTabGroup(layout) {
            WindowTab(id: tabId)
        }
        group.configureEachWindow { window in
            window.acceptsMouseMovedEvents(acceptsMouseMovedEvents)
        }

        group.activate()
        let window = group.activeWindow
        XCTAssertTrue(window?.acceptsMouseMovedEvents == true)
        acceptsMouseMovedEvents.wrappedValue = false
        XCTAssertTrue(window?.acceptsMouseMovedEvents == false)
    }

    func testPortableCloseRequestRunsBeforeNativeCloseAndCanHandleIt() {
        let firstId = UUID()
        let secondId = UUID()
        let windowId = UUID()
        let layout = State<WindowTabLayout<UUID>>(
            wrappedValue: .singleWindow([firstId, secondId], windowId: windowId)
        )
        let firstTab = WindowTab(id: firstId)
        let secondTab = WindowTab(id: secondId)
        let group = WindowTabGroup(layout) {
            firstTab
            secondTab
        }
        var closeRequests: [(UUID, UUID)] = []
        group.onCloseRequest { tabId, logicalWindowId in
            closeRequests.append((tabId, logicalWindowId))
            return .handled
        }

        group.requestCloseTab(firstId, in: windowId)

        XCTAssertEqual(closeRequests.count, 1)
        XCTAssertEqual(closeRequests.first?.0, firstId)
        XCTAssertEqual(closeRequests.first?.1, windowId)
        XCTAssertEqual(layout.wrappedValue.tabIds, [firstId, secondId])
    }

    func testProgrammaticLastTabClosePreservesMacOSClosePolicyWithoutRepeatingPortablePolicy() {
        for legacyDecision in [WindowTabCloseDecision.deny, .handled] {
            let tabId = UUID()
            let windowId = UUID()
            let layout = State<WindowTabLayout<UUID>>(
                wrappedValue: .singleWindow([tabId], windowId: windowId)
            )
            let tab = WindowTab(id: tabId)
            let group = WindowTabGroup(layout) { tab }
            var portableCalls = 0
            var legacyCalls = 0
            group.onCloseRequest { _, _ in
                portableCalls += 1
                return .allow
            }
            group.onLastTabClose { _, _, _ in
                legacyCalls += 1
                return legacyDecision
            }

            group.activate()
            group.requestCloseTab(tabId, in: windowId)
            let shouldClose = tab.window.delegate?.windowShouldClose?(tab.window)

            XCTAssertEqual(portableCalls, 1)
            XCTAssertEqual(legacyCalls, 1)
            XCTAssertEqual(shouldClose, false)
            XCTAssertEqual(layout.wrappedValue, .singleWindow([tabId], windowId: windowId))
            XCTAssertTrue(group.activeNativeWindows.contains { $0 === tab.window })
        }
    }

    func testProgrammaticAllowedLastTabCloseRunsBothPoliciesOnceAndCloses() {
        let tabId = UUID()
        let windowId = UUID()
        let layout = State<WindowTabLayout<UUID>>(
            wrappedValue: .singleWindow([tabId], windowId: windowId)
        )
        let tab = WindowTab(id: tabId)
        let group = WindowTabGroup(layout) { tab }
        var portableCalls = 0
        var legacyCalls = 0
        group.onCloseRequest { _, _ in
            portableCalls += 1
            return .allow
        }
        group.onLastTabClose { _, _, _ in
            legacyCalls += 1
            return .allow
        }

        group.activate()
        group.requestCloseTab(tabId, in: windowId)
        let shouldClose = tab.window.delegate?.windowShouldClose?(tab.window)
        if shouldClose == true {
            tab.window.close()
        }

        XCTAssertEqual(portableCalls, 1)
        XCTAssertEqual(legacyCalls, 1)
        XCTAssertEqual(shouldClose, true)
        XCTAssertTrue(layout.wrappedValue.windows.isEmpty)
    }

    func testMacMaterializationStateAndRetryUseCommonNativeProjection() {
        let firstId = UUID()
        let secondId = UUID()
        let initialWindowId = UUID()
        let detachedWindowId = UUID()
        let layout = State<WindowTabLayout<UUID>>(wrappedValue: .singleWindow(
            [firstId, secondId],
            windowId: initialWindowId
        ))
        let group = WindowTabGroup(layout) {
            WindowTab(id: firstId)
            WindowTab(id: secondId)
        }
        var events: [WindowTabGroupEvent] = []
        group.onMaterializationEvent { events.append($0) }

        XCTAssertEqual(group.materializationState(for: initialWindowId), .unrequested)
        XCTAssertEqual(group.retryMaterialization(for: UUID()), .windowNotFound)
        XCTAssertEqual(group.retryMaterialization(for: initialWindowId), .requested)
        XCTAssertEqual(
            group.materializationState(for: initialWindowId),
            .materializedNative(connection: .connected)
        )
        XCTAssertEqual(group.retryMaterialization(for: initialWindowId), .alreadyMaterialized)

        layout.wrappedValue = layout.wrappedValue.detaching(secondId, newWindowId: detachedWindowId)
        XCTAssertEqual(
            group.materializationState(for: detachedWindowId),
            .materializedNative(connection: .connected)
        )
        XCTAssertTrue(events.contains(
            .materializationChanged(
                windowId: detachedWindowId,
                state: .materializedNative(connection: .connected)
            )
        ))

        layout.wrappedValue = layout.wrappedValue.merging(
            window: detachedWindowId,
            into: initialWindowId
        )
        XCTAssertNil(group.materializationState(for: detachedWindowId))
        XCTAssertTrue(events.contains(
            .windowDiscarded(windowId: detachedWindowId, sessionIdentifier: nil)
        ))
    }

    func testWindowTabDelegateForwardsNonOwnedAppKitCallbacks() {
        let delegate = ForwardingDelegate()
        let tabId = UUID()
        let tab = WindowTab(id: tabId)
        tab.window.delegate = delegate
        let group = WindowTabGroup(.singleWindow([tabId])) { tab }

        group.activate()
        tab.window.delegate?.windowDidResize?(Notification(
            name: NSWindow.didResizeNotification,
            object: tab.window
        ))

        XCTAssertEqual(delegate.resizeCount, 1)
        XCTAssertTrue(tab.window.delegate !== delegate)
    }

    func testWindowTabGroupExposesNativeGroupAndOverviewState() {
        let firstId = UUID()
        let secondId = UUID()
        let overview = State<Bool>(wrappedValue: false)
        let windowId = UUID()
        let layout = State<WindowTabLayout<UUID>>(
            wrappedValue: .singleWindow([firstId, secondId], windowId: windowId)
        )
        let firstTab = WindowTab(id: firstId)
        let secondTab = WindowTab(id: secondId)
        let group = WindowTabGroup(layout) {
            firstTab
            secondTab
        }

        _ = group.tabOverviewVisible(overview)
        group.activate()

        XCTAssertNotNil(group.activeNativeGroup)
        XCTAssertEqual(group.activeNativeWindows.count, 2)
        overview.wrappedValue = true
        XCTAssertTrue(group.isTabOverviewVisible)

        layout.wrappedValue = .singleWindow(
            [secondId, firstId],
            selectedTabId: secondId,
            windowId: windowId
        )
        XCTAssertIdentical(group.activeNativeWindows.first, secondTab.window)
        XCTAssertIdentical(group.activeNativeWindows.last, firstTab.window)
        XCTAssertTrue(group.activeWindow === group.activeNativeWindows.first)
    }

    func testNativeGroupsPreserveControllerIdentityAcrossDetachReorderAndReattach() {
        let firstWindowId = UUID()
        let secondWindowId = UUID()
        let detachedWindowId = UUID()
        let firstId = UUID()
        let secondId = UUID()
        let thirdId = UUID()
        let layout = State<WindowTabLayout<UUID>>(wrappedValue: .init(
            windows: [
                .init(id: firstWindowId, tabIds: [firstId, secondId], selectedTabId: firstId),
                .init(id: secondWindowId, tabIds: [thirdId], selectedTabId: thirdId)
            ],
            activeWindowId: firstWindowId
        ))
        let firstTab = WindowTab(id: firstId)
        let retainedController = NSViewController()
        let secondTab = WindowTab(id: secondId, nativeContent: { retainedController })
        let thirdTab = WindowTab(id: thirdId)
        let group = WindowTabGroup(layout) {
            firstTab
            secondTab
            thirdTab
        }

        group.activate()
        secondTab.materialize()
        XCTAssertNotNil(firstTab.window.tabGroup)
        XCTAssertNotNil(thirdTab.window.tabGroup)
        XCTAssertNotEqual(group.logicalWindowId(for: firstTab.window), group.logicalWindowId(for: thirdTab.window))
        XCTAssertIdentical(secondTab.window.contentViewController, retainedController)

        _ = group.detachTab(secondId, from: firstWindowId, into: detachedWindowId)
        XCTAssertEqual(group.logicalWindowId(for: secondTab.window), detachedWindowId)
        XCTAssertNotEqual(group.logicalWindowId(for: firstTab.window), group.logicalWindowId(for: secondTab.window))

        _ = group.moveTab(secondId, from: detachedWindowId, to: secondWindowId, at: 1)
        XCTAssertEqual(group.logicalWindowId(for: secondTab.window), secondWindowId)
        _ = group.moveTab(secondId, from: secondWindowId, to: secondWindowId, at: 0)
        XCTAssertEqual(group.nativeGroup(for: thirdTab.window)?.windows.first, secondTab.window)
        XCTAssertIdentical(secondTab.window.contentViewController, retainedController)

        _ = group.mergeWindow(secondWindowId, into: firstWindowId)
        XCTAssertEqual(group.logicalWindowId(for: thirdTab.window), firstWindowId)
        XCTAssertEqual(group.logicalWindowId(for: secondTab.window), firstWindowId)
        XCTAssertEqual(group.nativeGroup(for: firstTab.window)?.windows.map(ObjectIdentifier.init), [
            ObjectIdentifier(firstTab.window),
            ObjectIdentifier(secondTab.window),
            ObjectIdentifier(thirdTab.window)
        ])
        XCTAssertIdentical(secondTab.window.contentViewController, retainedController)
    }

    func testOpenPanelAndAlertExposeConcreteStateInvariants() {
        let openPanel = OpenPanel()
        let directories = State<Bool>(wrappedValue: false)
        let prompt = State<String?>(wrappedValue: "Choose")
        let hiddenFiles = State<Bool>(wrappedValue: false)
        _ = openPanel
            .canChooseDirectories(directories)
            .prompt(prompt)
            .showsHiddenFiles(hiddenFiles)
            .canCreateDirectories(true)
        XCTAssertFalse(openPanel.panel.canChooseDirectories)
        XCTAssertEqual(openPanel.panel.prompt, "Choose")
        directories.wrappedValue = true
        prompt.wrappedValue = nil
        hiddenFiles.wrappedValue = true
        XCTAssertTrue(openPanel.panel.canChooseDirectories)
        XCTAssertNil(openPanel.panel.prompt)
        XCTAssertTrue(openPanel.panel.showsHiddenFiles)
        XCTAssertTrue(openPanel.panel.canCreateDirectories)

        if #available(macOS 11.0, *) {
            let contentTypes = State<[UTType]>(wrappedValue: [.plainText])
            _ = openPanel.allowedContentTypes(contentTypes)
            XCTAssertEqual(openPanel.panel.allowedContentTypes, [.plainText])
        }

        let alert = Alert(messageText: "Initial")
        let message = State<String?>(wrappedValue: "Updated")
        let style = State<NSAlert.Style>(wrappedValue: .warning)
        _ = alert.messageText(message).style(style).showsHelp(true)
        XCTAssertEqual(alert.alert.messageText, "Updated")
        message.wrappedValue = "Live"
        XCTAssertEqual(alert.alert.messageText, "Live")
        XCTAssertEqual(alert.alert.alertStyle, .warning)
        XCTAssertTrue(alert.alert.showsHelp)
    }
}
#endif
#endif
