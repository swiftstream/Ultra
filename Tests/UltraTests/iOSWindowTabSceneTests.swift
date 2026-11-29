#if os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

@available(iOS 13.0, tvOS 13.0, *)
@MainActor
final class iOSWindowTabSceneTests: XCTestCase {
    private struct Item: Identable {
        static var idKey: KeyPath<Item, Int> { \Item.id }
        let id: Int
    }

    func testEmptyWindowBodyReturnsToSameSingleWindowHostAfterTabChanges() throws {
        let windowId = UUID()
        let source = State<[Item]>(wrappedValue: [])
        let forEach = ForEach(source) { item in
            WindowTab(id: item.id) { UView() }
        }
        let group = WindowTabGroup(
            WindowTabLayout<Int>.singleWindow([], windowId: windowId)
        ) {
            forEach
        } emptyWindow: { _ in
            UView()
        }

        let window = try XCTUnwrap(group.makeSingleWindow())
        let host = try XCTUnwrap(window.rootViewController as? WindowTabHost)
        host.loadViewIfNeeded()
        let emptyController = try XCTUnwrap(host._displayedControllerForTesting)
        XCTAssertTrue(emptyController is ViewController)
        XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [windowId])
        XCTAssertEqual(group.layoutState.wrappedValue.windows[0].tabIds, [])

        source.wrappedValue = [Item(id: 1)]
        let tab = try XCTUnwrap(forEach._windowTabBuilderCollection?.currentTabs.first?.1 as? WindowTab<Int>)
        XCTAssertTrue(host._displayedControllerForTesting === tab.materialize())
        XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [windowId])

        source.wrappedValue = []
        XCTAssertTrue(host._displayedControllerForTesting === emptyController)
        XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [windowId])
        XCTAssertEqual(group.layoutState.wrappedValue.windows[0].tabIds, [])
    }

    func testDirectLayoutWritePreservesRegisteredSourceTabs() {
        let windowId = UUID()
        let source = State<[Item]>(wrappedValue: [Item(id: 1), Item(id: 2)])
        let collection = WindowTabForEach(source) { _, tab in
            tab.content { UView() }
        }
        let group = WindowTabGroup(
            WindowTabLayout<Int>.singleWindow([1, 2], windowId: windowId)
        ) {
            collection
        }
        let originalTabs = Dictionary(uniqueKeysWithValues: collection.currentTabs)

        group.layoutState.wrappedValue = .singleWindow([2], windowId: windowId)

        XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
        XCTAssertEqual(collection.currentTabs.map(\.0), [AnyHashable(1), AnyHashable(2)])
        XCTAssertIdentical(originalTabs[AnyHashable(1)], collection.currentTabs[0].1)
        XCTAssertIdentical(originalTabs[AnyHashable(2)], collection.currentTabs[1].1)
        XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [windowId])
        XCTAssertEqual(group.layoutState.wrappedValue.tabIds, [2, 1])
    }

    func testBootstrapIsDeterministicAndConsumedOnce() {
        let activeId = UUID()
        let group = WindowTabGroup(
            WindowTabLayout<Int>.singleWindow([1, 2], windowId: activeId)
        ) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }

        XCTAssertEqual(group.bootstrapWindowId(isInitialConnection: true, isRestoration: false), activeId)
        XCTAssertNil(group.bootstrapWindowId(isInitialConnection: true, isRestoration: false))
        XCTAssertNil(group.bootstrapWindowId(isInitialConnection: false, isRestoration: false))

        let restorationOnly = WindowTabGroup(WindowTabLayout<Int>.singleWindow([3])) {
            WindowTab(id: 3)
        }
        XCTAssertNil(restorationOnly.bootstrapWindowId(isInitialConnection: true, isRestoration: true))
    }

    func testRestorationIdentityRejectsMalformedAndConflictingActivities() {
        let windowId = UUID()
        let group = WindowTabGroup(WindowTabLayout<Int>.singleWindow([1], windowId: windowId)) {
            WindowTab(id: 1)
        }
        let restoration = activity(windowId, key: "Ultra.WindowTabGroup.groupID")
        let scene = activity(windowId)
        let conflicting = activity(UUID())

        guard case .identified(let resolved) = group.resolveIncomingIdentity(
            restorationActivity: restoration,
            sceneActivity: nil,
            optionsActivities: []
        ) else {
            return XCTFail("Expected the session restoration activity to resolve Window.id")
        }
        XCTAssertEqual(resolved, windowId)
        XCTAssertTrue(group.layoutState.wrappedValue.windows.contains { $0.id == resolved })

        guard case .identified(let resolvedFromBoth) = group.resolveIncomingIdentity(
            restorationActivity: restoration,
            sceneActivity: scene,
            optionsActivities: []
        ) else {
            return XCTFail("Matching restoration and scene activities should resolve the same Window.id")
        }
        XCTAssertEqual(resolvedFromBoth, windowId)

        let malformed = NSUserActivity(activityType: "com.swiftstream.Ultra.WindowTabGroup")
        guard case .malformed = group.resolveIncomingIdentity(
            restorationActivity: malformed,
            sceneActivity: nil,
            optionsActivities: []
        ) else {
            return XCTFail("Expected malformed restoration data to be rejected")
        }

        guard case .malformed = group.resolveIncomingIdentity(
            restorationActivity: restoration,
            sceneActivity: conflicting,
            optionsActivities: []
        ) else {
            return XCTFail("Expected conflicting restoration identities to be rejected")
        }

        let matchingKeys = activity(windowId)
        matchingKeys.userInfo = [
            "Ultra.WindowTabGroup.groupID": windowId.uuidString,
            "Ultra.WindowTabGroup.windowId": windowId.uuidString
        ]
        guard case .identified(let matchingWindowId) = group.resolveIncomingIdentity(
            restorationActivity: matchingKeys,
            sceneActivity: nil,
            optionsActivities: []
        ) else {
            return XCTFail("Matching legacy and current keys in one activity should be accepted")
        }
        XCTAssertEqual(matchingWindowId, windowId)

        let conflictingKeys = activity(windowId)
        conflictingKeys.userInfo = [
            "Ultra.WindowTabGroup.groupID": windowId.uuidString,
            "Ultra.WindowTabGroup.windowId": UUID().uuidString
        ]
        guard case .malformed = group.resolveIncomingIdentity(
            restorationActivity: conflictingKeys,
            sceneActivity: nil,
            optionsActivities: []
        ) else {
            return XCTFail("Conflicting recognized keys in one activity should be rejected")
        }

        let malformedLegacy = activity(windowId, key: "Ultra.WindowTabGroup.groupID")
        malformedLegacy.userInfo = ["Ultra.WindowTabGroup.groupID": "not-a-uuid"]
        guard case .malformed = group.resolveIncomingIdentity(
            restorationActivity: malformedLegacy,
            sceneActivity: nil,
            optionsActivities: []
        ) else {
            return XCTFail("Malformed legacy identity should be rejected")
        }

        XCTAssertNil(group.bindSessionIdentifier("legacy-session", to: windowId))
        group.markSessionConnected("legacy-session", to: windowId)
        let newlyWritten = try! XCTUnwrap(group.restorationActivity(for: "legacy-session"))
        XCTAssertEqual(
            newlyWritten.userInfo?["Ultra.WindowTabGroup.groupID"] as? String,
            windowId.uuidString
        )
        XCTAssertNil(newlyWritten.userInfo?["Ultra.WindowTabGroup.windowId"])
    }

    func testSessionMappingDisconnectReconnectAndDiscardAreIdempotent() {
        let firstId = UUID()
        let secondId = UUID()
        let source = State<[Item]>(wrappedValue: [Item(id: 1), Item(id: 2), Item(id: 3)])
        let collection = WindowTabForEach(source) { _, tab in
            tab.content { UView() }
        }
        let group = WindowTabGroup(WindowTabLayout<Int>(
            windows: [
                .init(id: firstId, tabIds: [1, 2], selectedTabId: 1),
                .init(id: secondId, tabIds: [3], selectedTabId: 3)
            ],
            activeWindowId: firstId
        )) {
            collection
        }
        var events: [WindowTabGroupEvent] = []
        group.onMaterializationEvent { events.append($0) }
        let retainedTab = collection.currentTabs.first { $0.0 == AnyHashable(3) }?.1 as? WindowTab<Int>
        let retainedController = retainedTab?.materialize()

        XCTAssertNil(group.bindSessionIdentifier("session-second", to: secondId))
        group.markSessionConnected("session-second", to: secondId)
        XCTAssertEqual(
            group.materializationState(for: secondId),
            .materialized(sessionIdentifier: "session-second", connection: .connected)
        )
        XCTAssertNil(group.bindSessionIdentifier("session-second", to: secondId))
        XCTAssertEqual(
            group.bindSessionIdentifier("duplicate-session", to: secondId),
            .restorationMappingFailed("Logical window already maps to another native session")
        )

        group.disconnect(sessionIdentifier: "session-second")
        XCTAssertEqual(
            group.materializationState(for: secondId),
            .materialized(sessionIdentifier: "session-second", connection: .disconnected)
        )
        XCTAssertNil(group.bindSessionIdentifier("session-second", to: secondId))
        group.markSessionConnected("session-second", to: secondId)
        XCTAssertEqual(
            group.materializationState(for: secondId),
            .materialized(sessionIdentifier: "session-second", connection: .connected)
        )
        XCTAssertIdentical(retainedController, retainedTab?.materialize())

        group.discard(sessionIdentifier: "session-second")
        XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [firstId])
        XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
        XCTAssertNil(group.materializationState(for: secondId))
        XCTAssertEqual(events.filter {
            if case .windowDiscarded(windowId: secondId, sessionIdentifier: "session-second") = $0 { return true }
            return false
        }.count, 1)

        group.discard(sessionIdentifier: "session-second")
        XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
        XCTAssertEqual(group.layoutState.wrappedValue.windows.map(\.id), [firstId])

        let lateWindowId = UUID()
        let lateGroup = WindowTabGroup(WindowTabLayout<Int>.singleWindow([8], windowId: lateWindowId)) {
            WindowTab(id: 8)
        }
        XCTAssertNil(lateGroup.bindSessionIdentifier("late-session", to: lateWindowId))
        lateGroup.layoutState.wrappedValue = .empty
        XCTAssertEqual(
            lateGroup.bindSessionIdentifier("late-session", to: lateWindowId),
            .windowNoLongerExists(lateWindowId)
        )
        XCTAssertTrue(lateGroup.layoutState.wrappedValue.windows.isEmpty)
    }

    func testActivationRetryIsPendingFirstBoundedAndFailuresDoNotMutateLayout() async {
        let firstId = UUID()
        let secondId = UUID()
        let layout = WindowTabLayout<Int>(
            windows: [
                .init(id: firstId, tabIds: [1], selectedTabId: 1),
                .init(id: secondId, tabIds: [2], selectedTabId: 2)
            ],
            activeWindowId: firstId
        )
        let group = WindowTabGroup(layout) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }
        group.multipleScenesSupportedOverride = true
        var failureHandlers: [((Error) -> Void)] = []
        var requestStates: [WindowTabMaterializationState?] = []
        group.activationRequestOverride = { activity, errorHandler in
            let rawWindowId = activity.userInfo?["Ultra.WindowTabGroup.groupID"] as? String
            let requestedWindowId = rawWindowId.flatMap(UUID.init(uuidString:))
            requestStates.append(requestedWindowId.flatMap(group.materializationState(for:)))
            failureHandlers.append(errorHandler)
        }
        group.activate()

        XCTAssertEqual(group.retryMaterialization(for: secondId), .requested)
        XCTAssertEqual(requestStates, [.pending])
        XCTAssertEqual(group.retryMaterialization(for: secondId), .alreadyPending)
        XCTAssertEqual(failureHandlers.count, 1)

        let failed = expectation(description: "activation failure recorded")
        group.onMaterializationEvent { event in
            if case .materializationChanged(windowId: secondId, state: .failed) = event {
                failed.fulfill()
            }
        }
        failureHandlers[0](NSError(domain: "scene activation", code: 1))
        await fulfillment(of: [failed], timeout: 2)

        guard case .failed(reason: .activationFailed(let failure)) = group.materializationState(for: secondId) else {
            return XCTFail("Expected the native activation failure to be recorded")
        }
        XCTAssertTrue(failure.contains("scene activation"))
        XCTAssertEqual(group.layoutState.wrappedValue, layout)
        XCTAssertEqual(group.retryMaterialization(for: secondId), .requested)
        XCTAssertEqual(failureHandlers.count, 2)
        group.layoutState.wrappedValue = .empty
        XCTAssertEqual(group.retryMaterialization(for: secondId), .windowNotFound)

        let unsupported = WindowTabGroup(WindowTabLayout<Int>.singleWindow([7])) {
            WindowTab(id: 7)
        }
        unsupported.multipleScenesSupportedOverride = false
        unsupported.activate()
        XCTAssertEqual(
            unsupported.retryMaterialization(for: unsupported.layoutState.wrappedValue.windows[0].id),
            .unsupported(reason: .multipleScenesUnavailable)
        )
    }

    func testStaleActivationFailureCannotAffectRecreatedGroupWithSameId() async {
        let firstWindowId = UUID()
        let reusedWindowId = UUID()
        let layout = WindowTabLayout<Int>(
            windows: [
                .init(id: firstWindowId, tabIds: [1], selectedTabId: 1),
                .init(id: reusedWindowId, tabIds: [2], selectedTabId: 2)
            ],
            activeWindowId: firstWindowId
        )
        let group = WindowTabGroup(layout) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }
        group.multipleScenesSupportedOverride = true
        var failureHandlers: [(Error) -> Void] = []
        group.activationRequestOverride = { _, errorHandler in
            failureHandlers.append(errorHandler)
        }
        group.activate()

        XCTAssertEqual(group.retryMaterialization(for: reusedWindowId), .requested)
        XCTAssertEqual(failureHandlers.count, 1)

        group.layoutState.wrappedValue = .singleWindow([1], windowId: firstWindowId)
        XCTAssertNil(group.materializationState(for: reusedWindowId))
        group.layoutState.wrappedValue = layout
        XCTAssertEqual(group.materializationState(for: reusedWindowId), .unrequested)

        XCTAssertEqual(group.retryMaterialization(for: reusedWindowId), .requested)
        XCTAssertEqual(failureHandlers.count, 2)

        let staleFailure = expectation(description: "stale activation failure is ignored")
        staleFailure.isInverted = true
        group.onMaterializationEvent { event in
            if case let .materializationChanged(windowId, .failed) = event,
               windowId == reusedWindowId {
                staleFailure.fulfill()
            }
        }
        failureHandlers[0](NSError(domain: "stale activation", code: 1))
        await fulfillment(of: [staleFailure], timeout: 0.05)
        XCTAssertEqual(group.materializationState(for: reusedWindowId), .pending)

        let currentFailure = expectation(description: "current activation failure is recorded")
        group.onMaterializationEvent { event in
            if case let .materializationChanged(windowId, .failed) = event,
               windowId == reusedWindowId {
                currentFailure.fulfill()
            }
        }
        failureHandlers[1](NSError(domain: "current activation", code: 2))
        await fulfillment(of: [currentFailure], timeout: 2)
        guard case .failed(reason: .activationFailed(let failure)) = group.materializationState(for: reusedWindowId) else {
            return XCTFail("Expected the current request's activation failure to be recorded")
        }
        XCTAssertTrue(failure.contains("current activation"))
    }

    func testSingleWindowFallbackMarksGroupsDetachedAfterLaunchUnsupported() {
        let firstWindowId = UUID()
        let detachedWindowId = UUID()
        let group = WindowTabGroup(
            WindowTabLayout<Int>.singleWindow([1], windowId: firstWindowId)
        ) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }
        group.multipleScenesSupportedOverride = false
        group.activate()
        XCTAssertNotNil(group.makeSingleWindow())

        _ = group.detachTab(2, into: detachedWindowId)

        XCTAssertEqual(
            group.materializationState(for: detachedWindowId),
            .unsupported(reason: .multipleScenesUnavailable)
        )
    }

    private func activity(
        _ windowId: UUID,
        key: String = "Ultra.WindowTabGroup.windowId"
    ) -> NSUserActivity {
        let activity = NSUserActivity(activityType: "com.swiftstream.Ultra.WindowTabGroup")
        activity.userInfo = [key: windowId.uuidString]
        return activity
    }
}
#endif
