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

    func testBootstrapIsDeterministicAndConsumedOnce() {
        let activeID = UUID()
        let group = WindowTabGroup(
            WindowTabTopology<Int>.singleGroup([1, 2], groupID: activeID)
        ) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }

        XCTAssertEqual(group.bootstrapGroupID(isInitialConnection: true, isRestoration: false), activeID)
        XCTAssertNil(group.bootstrapGroupID(isInitialConnection: true, isRestoration: false))
        XCTAssertNil(group.bootstrapGroupID(isInitialConnection: false, isRestoration: false))

        let restorationOnly = WindowTabGroup(WindowTabTopology<Int>.singleGroup([3])) {
            WindowTab(id: 3)
        }
        XCTAssertNil(restorationOnly.bootstrapGroupID(isInitialConnection: true, isRestoration: true))
    }

    func testRestorationIdentityRejectsMalformedAndConflictingActivities() {
        let groupID = UUID()
        let group = WindowTabGroup(WindowTabTopology<Int>.singleGroup([1], groupID: groupID)) {
            WindowTab(id: 1)
        }
        let restoration = activity(groupID)
        let scene = activity(groupID)
        let conflicting = activity(UUID())

        guard case .identified(let resolved) = group.resolveIncomingIdentity(
            restorationActivity: restoration,
            sceneActivity: nil,
            optionsActivities: []
        ) else {
            return XCTFail("Expected the session restoration activity to resolve Group.id")
        }
        XCTAssertEqual(resolved, groupID)

        guard case .identified(let resolvedFromBoth) = group.resolveIncomingIdentity(
            restorationActivity: restoration,
            sceneActivity: scene,
            optionsActivities: []
        ) else {
            return XCTFail("Matching restoration and scene activities should resolve the same Group.id")
        }
        XCTAssertEqual(resolvedFromBoth, groupID)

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
    }

    func testSessionMappingDisconnectReconnectAndDiscardAreIdempotent() {
        let firstID = UUID()
        let secondID = UUID()
        let source = State<[Item]>(wrappedValue: [Item(id: 1), Item(id: 2), Item(id: 3)])
        let collection = WindowTabForEach(source) { _, tab in
            tab.content { ViewController() }
        }
        let group = WindowTabGroup(WindowTabTopology<Int>(
            groups: [
                .init(id: firstID, tabIDs: [1, 2], selectedTabID: 1),
                .init(id: secondID, tabIDs: [3], selectedTabID: 3)
            ],
            activeGroupID: firstID
        )) {
            collection
        }
        var events: [WindowTabGroupEvent] = []
        group.onMaterializationEvent { events.append($0) }
        let retainedTab = collection.currentTabs.first { $0.0 == AnyHashable(3) }?.1 as? WindowTab<Int>
        let retainedController = retainedTab?.materialize()

        XCTAssertNil(group.bindSessionIdentifier("session-second", to: secondID))
        group.markSessionConnected("session-second", to: secondID)
        XCTAssertEqual(
            group.materializationState(for: secondID),
            .materialized(sessionIdentifier: "session-second", connection: .connected)
        )
        XCTAssertNil(group.bindSessionIdentifier("session-second", to: secondID))
        XCTAssertEqual(
            group.bindSessionIdentifier("duplicate-session", to: secondID),
            .restorationMappingFailed("Logical group already maps to another native session")
        )

        group.disconnect(sessionIdentifier: "session-second")
        XCTAssertEqual(
            group.materializationState(for: secondID),
            .materialized(sessionIdentifier: "session-second", connection: .disconnected)
        )
        XCTAssertNil(group.bindSessionIdentifier("session-second", to: secondID))
        group.markSessionConnected("session-second", to: secondID)
        XCTAssertEqual(
            group.materializationState(for: secondID),
            .materialized(sessionIdentifier: "session-second", connection: .connected)
        )
        XCTAssertIdentical(retainedController, retainedTab?.materialize())

        group.discard(sessionIdentifier: "session-second")
        XCTAssertEqual(group.topologyState.wrappedValue.groups.map(\.id), [firstID])
        XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
        XCTAssertNil(group.materializationState(for: secondID))
        XCTAssertEqual(events.filter {
            if case .groupDiscarded(groupID: secondID, sessionIdentifier: "session-second") = $0 { return true }
            return false
        }.count, 1)

        group.discard(sessionIdentifier: "session-second")
        XCTAssertEqual(source.wrappedValue.map(\.id), [1, 2])
        XCTAssertEqual(group.topologyState.wrappedValue.groups.map(\.id), [firstID])

        let lateGroupID = UUID()
        let lateGroup = WindowTabGroup(WindowTabTopology<Int>.singleGroup([8], groupID: lateGroupID)) {
            WindowTab(id: 8)
        }
        XCTAssertNil(lateGroup.bindSessionIdentifier("late-session", to: lateGroupID))
        lateGroup.topologyState.wrappedValue = .empty
        XCTAssertEqual(
            lateGroup.bindSessionIdentifier("late-session", to: lateGroupID),
            .groupNoLongerExists(lateGroupID)
        )
        XCTAssertTrue(lateGroup.topologyState.wrappedValue.groups.isEmpty)
    }

    func testActivationRetryIsPendingFirstBoundedAndFailuresDoNotMutateTopology() async {
        let firstID = UUID()
        let secondID = UUID()
        let topology = WindowTabTopology<Int>(
            groups: [
                .init(id: firstID, tabIDs: [1], selectedTabID: 1),
                .init(id: secondID, tabIDs: [2], selectedTabID: 2)
            ],
            activeGroupID: firstID
        )
        let group = WindowTabGroup(topology) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }
        group.multipleScenesSupportedOverride = true
        var failureHandlers: [((Error) -> Void)] = []
        var requestStates: [WindowTabMaterializationState?] = []
        group.activationRequestOverride = { activity, errorHandler in
            let rawGroupID = activity.userInfo?["Ultra.WindowTabGroup.groupID"] as? String
            let requestedGroupID = rawGroupID.flatMap(UUID.init(uuidString:))
            requestStates.append(requestedGroupID.flatMap(group.materializationState(for:)))
            failureHandlers.append(errorHandler)
        }
        group.activate()

        XCTAssertEqual(group.retryMaterialization(for: secondID), .requested)
        XCTAssertEqual(requestStates, [.pending])
        XCTAssertEqual(group.retryMaterialization(for: secondID), .alreadyPending)
        XCTAssertEqual(failureHandlers.count, 1)

        let failed = expectation(description: "activation failure recorded")
        group.onMaterializationEvent { event in
            if case .materializationChanged(groupID: secondID, state: .failed) = event {
                failed.fulfill()
            }
        }
        failureHandlers[0](NSError(domain: "scene activation", code: 1))
        await fulfillment(of: [failed], timeout: 2)

        guard case .failed(reason: .activationFailed(let failure)) = group.materializationState(for: secondID) else {
            return XCTFail("Expected the native activation failure to be recorded")
        }
        XCTAssertTrue(failure.contains("scene activation"))
        XCTAssertEqual(group.topologyState.wrappedValue, topology)
        XCTAssertEqual(group.retryMaterialization(for: secondID), .requested)
        XCTAssertEqual(failureHandlers.count, 2)
        group.topologyState.wrappedValue = .empty
        XCTAssertEqual(group.retryMaterialization(for: secondID), .groupNotFound)

        let unsupported = WindowTabGroup(WindowTabTopology<Int>.singleGroup([7])) {
            WindowTab(id: 7)
        }
        unsupported.multipleScenesSupportedOverride = false
        unsupported.activate()
        XCTAssertEqual(
            unsupported.retryMaterialization(for: unsupported.topologyState.wrappedValue.groups[0].id),
            .unsupported(reason: .multipleScenesUnavailable)
        )
    }

    func testStaleActivationFailureCannotAffectRecreatedGroupWithSameID() async {
        let firstGroupID = UUID()
        let reusedGroupID = UUID()
        let topology = WindowTabTopology<Int>(
            groups: [
                .init(id: firstGroupID, tabIDs: [1], selectedTabID: 1),
                .init(id: reusedGroupID, tabIDs: [2], selectedTabID: 2)
            ],
            activeGroupID: firstGroupID
        )
        let group = WindowTabGroup(topology) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }
        group.multipleScenesSupportedOverride = true
        var failureHandlers: [(Error) -> Void] = []
        group.activationRequestOverride = { _, errorHandler in
            failureHandlers.append(errorHandler)
        }
        group.activate()

        XCTAssertEqual(group.retryMaterialization(for: reusedGroupID), .requested)
        XCTAssertEqual(failureHandlers.count, 1)

        group.topologyState.wrappedValue = .singleGroup([1], groupID: firstGroupID)
        XCTAssertNil(group.materializationState(for: reusedGroupID))
        group.topologyState.wrappedValue = topology
        XCTAssertEqual(group.materializationState(for: reusedGroupID), .unrequested)

        XCTAssertEqual(group.retryMaterialization(for: reusedGroupID), .requested)
        XCTAssertEqual(failureHandlers.count, 2)

        let staleFailure = expectation(description: "stale activation failure is ignored")
        staleFailure.isInverted = true
        group.onMaterializationEvent { event in
            if case let .materializationChanged(groupID, .failed) = event,
               groupID == reusedGroupID {
                staleFailure.fulfill()
            }
        }
        failureHandlers[0](NSError(domain: "stale activation", code: 1))
        await fulfillment(of: [staleFailure], timeout: 0.05)
        XCTAssertEqual(group.materializationState(for: reusedGroupID), .pending)

        let currentFailure = expectation(description: "current activation failure is recorded")
        group.onMaterializationEvent { event in
            if case let .materializationChanged(groupID, .failed) = event,
               groupID == reusedGroupID {
                currentFailure.fulfill()
            }
        }
        failureHandlers[1](NSError(domain: "current activation", code: 2))
        await fulfillment(of: [currentFailure], timeout: 2)
        guard case .failed(reason: .activationFailed(let failure)) = group.materializationState(for: reusedGroupID) else {
            return XCTFail("Expected the current request's activation failure to be recorded")
        }
        XCTAssertTrue(failure.contains("current activation"))
    }

    func testSingleWindowFallbackMarksGroupsDetachedAfterLaunchUnsupported() {
        let firstGroupID = UUID()
        let detachedGroupID = UUID()
        let group = WindowTabGroup(
            WindowTabTopology<Int>.singleGroup([1], groupID: firstGroupID)
        ) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }
        group.multipleScenesSupportedOverride = false
        group.activate()
        XCTAssertNotNil(group.makeSingleWindow())

        _ = group.detachTab(2, into: detachedGroupID)

        XCTAssertEqual(
            group.materializationState(for: detachedGroupID),
            .unsupported(reason: .multipleScenesUnavailable)
        )
    }

    private func activity(_ groupID: UUID) -> NSUserActivity {
        let activity = NSUserActivity(activityType: "com.swiftstream.Ultra.WindowTabGroup")
        activity.userInfo = ["Ultra.WindowTabGroup.groupID": groupID.uuidString]
        return activity
    }
}
#endif
