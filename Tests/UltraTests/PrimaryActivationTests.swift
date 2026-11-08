#if ULTRA_PRIMARY_ACTIVATION_NEGATIVE_COMPILE_PROBE
import Ultra

@MainActor
func verifyUButtonDoesNotExposePrimaryActivation() {
    UButton("probe").onPrimaryActivation {}
}
#elseif os(macOS) || os(iOS)
import Foundation
import XCTest
@testable import Ultra

@MainActor
private func primaryActivationRecognizers(in view: UView) -> [UGestureRecognizer] {
    #if os(macOS)
    return view.gestureRecognizers
    #else
    return view.gestureRecognizers ?? []
    #endif
}

@MainActor
private func primaryActivationEnabled(_ recognizer: _GestureTrackable?) -> Bool? {
    #if os(iOS)
    return (recognizer as? TapGestureRecognizer)?.isEnabled
    #else
    return (recognizer as? ClickGestureRecognizer)?.isEnabled
    #endif
}

final class PrimaryActivationTests: XCTestCase {

    @MainActor
    func testInstallsOneConfiguredNativeRecognizer() {
        let view = UView()
        let initialRecognizers = primaryActivationRecognizers(in: view).count

        view.onPrimaryActivation {}

        let added = Array(primaryActivationRecognizers(in: view).dropFirst(initialRecognizers))
        XCTAssertEqual(added.count, 1)

        #if os(iOS)
        let recognizer = added.first as? TapGestureRecognizer
        XCTAssertNotNil(recognizer)
        XCTAssertEqual(recognizer?.numberOfTapsRequired, 1)
        XCTAssertEqual(recognizer?.numberOfTouchesRequired, 1)
        XCTAssertEqual(recognizer?.isEnabled, true)
        #else
        let recognizer = added.first as? ClickGestureRecognizer
        XCTAssertNotNil(recognizer)
        XCTAssertEqual(recognizer?.numberOfClicksRequired, 1)
        XCTAssertEqual(recognizer?.numberOfTouchesRequired, 1)
        XCTAssertEqual(recognizer?.buttonMask, 0x1)
        XCTAssertEqual(recognizer?.isEnabled, true)
        #endif
    }

    @MainActor
    func testOnlyEndedTrackerStateRunsPortableHandler() {
        let view = UView()
        var calls = 0
        view.onPrimaryActivation { calls += 1 }
        let recognizer = primaryActivationRecognizers(in: view).first as? _GestureTrackable

        XCTAssertNotNil(recognizer)
        recognizer?._tracker.change?(.possible)
        XCTAssertEqual(calls, 0)
        recognizer?._tracker.change?(.began)
        XCTAssertEqual(calls, 0)
        recognizer?._tracker.change?(.ended)
        XCTAssertEqual(calls, 1)
        recognizer?._tracker.change?(.cancelled)
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testSelfCallbackOverloadPreservesFluentIdentityAndType() {
        let view = UView()
        let result: UView = view.onPrimaryActivation { (candidate: UView) in
            _ = candidate
        }
        let recognizer = primaryActivationRecognizers(in: view).first as? _GestureTrackable

        XCTAssertTrue(result === view)
        XCTAssertNotNil(recognizer?._tracker.change)
        // The disposable UI host verifies the callback receives this exact view
        // after a genuine native input; this unit test does not invoke the tracker.
    }

    @MainActor
    func testScalarDisabledRecognizerHasNoStateListener() {
        let view = UView()
        view.onPrimaryActivation(enabled: false) {}
        let recognizer = primaryActivationRecognizers(in: view).first as? _GestureTrackable

        XCTAssertEqual(primaryActivationEnabled(recognizer), false)
        XCTAssertEqual(recognizer?._tracker.statesValues.heldListeners.count, 0)
    }

    @MainActor
    func testStateEnablementIsImmediateLiveAndTrackerOwned() {
        let enabled = State<Bool>(wrappedValue: false)
        let view = UView()
        view.onPrimaryActivation(enabled: enabled) {}
        let recognizer = primaryActivationRecognizers(in: view).first as? _GestureTrackable

        XCTAssertEqual(primaryActivationEnabled(recognizer), false)
        XCTAssertEqual(recognizer?._tracker.statesValues.heldListeners.count, 1)

        enabled.wrappedValue = true
        XCTAssertEqual(primaryActivationEnabled(recognizer), true)
        enabled.wrappedValue = false
        XCTAssertEqual(primaryActivationEnabled(recognizer), false)
    }

    @MainActor
    func testViewRecognizerAndStateListenerTeardownPreservesUnrelatedListener() {
        let enabled = State<Bool>(wrappedValue: false)
        let unrelatedHolder = TempStatesHolder()
        var unrelatedCalls = 0
        enabled.listen { _ in unrelatedCalls += 1 }.hold(in: unrelatedHolder)

        weak var weakView: UView?
        weak var weakRecognizer: _GestureTrackable?
        weak var weakToken: StateListener?

        autoreleasepool {
            var view: UView? = UView()
            weakView = view
            view?.onPrimaryActivation(enabled: enabled) {}

            guard let liveView = view,
                  let recognizer = primaryActivationRecognizers(in: liveView).first as? _GestureTrackable,
                  let token = recognizer._tracker.statesValues.heldListeners.values.first
            else {
                XCTFail("Expected view, native recognizer, and tracker-owned listener")
                return
            }

            weakRecognizer = recognizer
            weakToken = token
            XCTAssertEqual(recognizer._tracker.statesValues.heldListeners.count, 1)
            view = nil
        }

        XCTAssertNil(weakView)
        XCTAssertNil(weakRecognizer)
        XCTAssertNil(weakToken)

        enabled.wrappedValue = true
        XCTAssertEqual(unrelatedCalls, 1)
        XCTAssertEqual(unrelatedHolder.statesValues.heldListeners.count, 1)
    }

    @MainActor
    func testRegistrationsAreAdditive() {
        let view = UView()
        view.onPrimaryActivation {}
        view.onPrimaryActivation {}

        #if os(iOS)
        let recognizers = primaryActivationRecognizers(in: view).compactMap { $0 as? TapGestureRecognizer }
        #else
        let recognizers = primaryActivationRecognizers(in: view).compactMap { $0 as? ClickGestureRecognizer }
        #endif
        XCTAssertEqual(recognizers.count, 2)
        XCTAssertFalse(recognizers[0] === recognizers[1])
        XCTAssertNotNil(recognizers[0]._tracker.change)
        XCTAssertNotNil(recognizers[1]._tracker.change)

        #if os(iOS)
        let unrelated = TapGestureRecognizer(taps: 1, touches: 1)
        #else
        let unrelated = ClickGestureRecognizer(clicks: 1, touches: 1, buttonMask: 0x1)
        #endif
        XCTAssertTrue(recognizers[0]._delegator.gestureRecognizer(
            recognizers[0],
            shouldRecognizeSimultaneouslyWith: recognizers[1]
        ))
        XCTAssertTrue(recognizers[1]._delegator.gestureRecognizer(
            recognizers[1],
            shouldRecognizeSimultaneouslyWith: recognizers[0]
        ))
        XCTAssertFalse(recognizers[0]._delegator.gestureRecognizer(
            recognizers[0],
            shouldRecognizeSimultaneouslyWith: unrelated
        ))
        // A separate visible XCUITest click verifies both installed handlers
        // independently without directly invoking tracker state.
    }

    #if os(macOS)
    @MainActor
    func testExistingClickRecognizerDoesNotRetainItsOwnerGraph() {
        weak var weakView: UView?
        weak var weakRecognizer: ClickGestureRecognizer?

        autoreleasepool {
            var view: UView? = UView()
            weakView = view
            view?.onClickGesture { _, _, recognizer in
                _ = recognizer.numberOfClicksRequired
            }
            weakRecognizer = view.flatMap { primaryActivationRecognizers(in: $0).first as? ClickGestureRecognizer }
            view = nil
        }

        XCTAssertNil(weakView)
        XCTAssertNil(weakRecognizer)
    }
    #endif

    @MainActor
    func testExistingNativeGestureEscapeAPIsRemainCallable() {
        let view = UView()
        #if os(iOS)
        let tapResult = view.onTapGesture {}
        XCTAssertTrue(tapResult === view)
        #else
        let clickResult = view.onClickGesture {}
        let doubleClickResult = view.onDoubleClickGesture {}
        XCTAssertTrue(clickResult === view)
        XCTAssertTrue(doubleClickResult === view)
        #endif
    }

    @MainActor
    func testPortableActivationIsDeclaredOnlyForGenericUView() {
        let view = UView()
        XCTAssertTrue(view.onPrimaryActivation {} === view)

        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = repositoryRoot
            .appendingPathComponent("Sources/Kit/Extensions/DeclarativeProtocol+PrimaryActivation.swift")
        let source = try? String(contentsOf: sourceURL, encoding: .utf8)
        XCTAssertNotNil(source)
        XCTAssertTrue(source?.contains("extension DeclarativeProtocol where V: UView") == true)
        XCTAssertFalse(source?.contains("where V: BaseView") == true)
        XCTAssertFalse(source?.contains("where V: UIView") == true)
        XCTAssertFalse(source?.contains("where V: NSView") == true)
        XCTAssertFalse(source?.contains("where V: UIControl") == true)
        XCTAssertFalse(source?.contains("where V: NSControl") == true)

        // Compile this file alone with
        // `-DULTRA_PRIMARY_ACTIVATION_NEGATIVE_COMPILE_PROBE` and normal module
        // search paths. That mode has only `import Ultra` and the unavailable
        // member expression above, so rejection must be the member lookup.
    }
}
#endif
