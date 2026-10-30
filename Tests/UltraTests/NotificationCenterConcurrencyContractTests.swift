#if os(macOS) || os(iOS) || os(tvOS)
import Foundation
import XCTest
@testable import Ultra

final class NotificationCenterConcurrencyContractTests: XCTestCase {
    @MainActor
    func testAddedViewWithTagCallbackCompletesBeforePostReturns() {
        let center = NotificationCenter()
        let tag = 171701
        var callbackCompleted = false

        center.addObserver(for: AddedViewWithTag(tag)) {
            callbackCompleted = true
        }

        center.post(raw: AddedViewWithTag(tag))

        XCTAssertTrue(callbackCompleted)
    }

    @MainActor
    func testAddedViewWithTagPostInvokesMultipleListeners() {
        let center = NotificationCenter()
        let tag = 171702
        var firstListenerCalls = 0
        var secondListenerCalls = 0

        center.addObserver(for: AddedViewWithTag(tag)) {
            firstListenerCalls += 1
        }
        center.addObserver(for: AddedViewWithTag(tag)) {
            secondListenerCalls += 1
        }

        center.post(raw: AddedViewWithTag(tag))

        XCTAssertEqual(firstListenerCalls, 1)
        XCTAssertEqual(secondListenerCalls, 1)
    }

    @MainActor
    func testReentrantRegistrationJoinsOnlyLaterSnapshot() {
        let center = NotificationCenter()
        let tag = 171703
        var firstListenerCalls = 0
        var lateListenerCalls = 0
        var registeredLateListener = false

        center.addObserver(for: AddedViewWithTag(tag)) {
            firstListenerCalls += 1
            guard !registeredLateListener else { return }
            registeredLateListener = true
            center.addObserver(for: AddedViewWithTag(tag)) {
                lateListenerCalls += 1
            }
        }

        center.post(raw: AddedViewWithTag(tag))
        XCTAssertEqual(firstListenerCalls, 1)
        XCTAssertEqual(lateListenerCalls, 0)

        center.post(raw: AddedViewWithTag(tag))
        XCTAssertEqual(firstListenerCalls, 2)
        XCTAssertEqual(lateListenerCalls, 1)
    }

    @MainActor
    func testAddedViewWithTagPostEmitsLegacyRawNotification() {
        let center = NotificationCenter()
        let tag = 171704
        let receivedNotification = DispatchSemaphore(value: 0)
        let name = AddedViewWithTag(tag).notificationType.name
        let observer = center.addObserver(forName: name, object: nil, queue: nil) { _ in
            receivedNotification.signal()
        }

        center.post(raw: AddedViewWithTag(tag))
        let didReceiveNotification = receivedNotification.wait(timeout: .now() + 1) == .success
        center.removeObserver(observer)

        XCTAssertTrue(didReceiveNotification)
    }

    @MainActor
    func testAddedViewWithTagListenersAreScopedByTag() {
        let center = NotificationCenter()
        let firstTag = 171705
        let secondTag = 171706
        var firstTagCalls = 0
        var secondTagCalls = 0

        center.addObserver(for: AddedViewWithTag(firstTag)) {
            firstTagCalls += 1
        }
        center.addObserver(for: AddedViewWithTag(secondTag)) {
            secondTagCalls += 1
        }

        center.post(raw: AddedViewWithTag(firstTag))

        XCTAssertEqual(firstTagCalls, 1)
        XCTAssertEqual(secondTagCalls, 0)
    }
}
#endif
