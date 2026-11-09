#if os(macOS) || os(iOS)
import Foundation
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

private final class PortableFormWeakStateListenerBox {
    weak var value: StateListener?

    init(_ value: StateListener) {
        self.value = value
    }
}

@MainActor
private func portableFormHeldListeners<Owner: _StateBindingOwner>(
    of owner: Owner
) -> [StateListener] {
    Array(owner.stateBindingHolder.statesValues.heldListeners.values)
}

@MainActor
private func portableFormHeldListenerIDs<Owner: _StateBindingOwner>(
    of owner: Owner
) -> Set<UUID> {
    Set(portableFormHeldListeners(of: owner).map(\.id))
}

@MainActor
private func makePortableForm(
    accepted: State<Bool>,
    password: State<String>,
    selectionState: State<Int>
) -> (button: UButton, toggle: UToggle, secureField: USecureTextField, selection: USelection) {
    let button = UButton("Continue").onAction { }
    let toggle = UToggle(accepted).onChange { _ in }
    let secureField = USecureTextField().text(password)
    let selection = USelection(["Personal", "Team"]).select(selectionState).onChange { _ in }
    return (button, toggle, secureField, selection)
}

@MainActor
private func setNativeSelectionIndex(_ selection: USelection, _ index: Int) {
#if os(macOS)
    selection.selectItem(at: index)
#else
    selection.selectedSegmentIndex = index
#endif
}

@MainActor
private func nativeSelectionIndex(_ selection: USelection) -> Int {
#if os(macOS)
    return selection.indexOfSelectedItem
#else
    return selection.selectedSegmentIndex
#endif
}

#if os(macOS)
@MainActor
private var portableFormNativeClickHosts: [NSWindow] = []

// AppKit dispatches a control's action from `performClick(_:)` only while that control is
// installed in a window; without a host the click is silently dropped.
@MainActor
private func hostPortableFormControlForNativeClick(_ control: NSControl) {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 320, height: 160),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    window.contentView?.addSubview(control)
    window.makeKeyAndOrderFront(nil)
    portableFormNativeClickHosts.append(window)
}
#endif

@MainActor
private func dispatchNativeSelectionAction(_ selection: USelection) {
#if os(macOS)
    guard let action = selection.action else {
        XCTFail("Expected the popup's native target/action")
        return
    }
    XCTAssertTrue(NSApp.sendAction(action, to: selection.target, from: selection))
#else
    selection.sendActions(for: .valueChanged)
#endif
}

@MainActor
final class PortableFormSemanticsTests: XCTestCase {
    func testT01SameSourcePortableFormHelper() {
        let form = makePortableForm(
            accepted: State<Bool>(wrappedValue: false),
            password: State<String>(wrappedValue: "secret"),
            selectionState: State<Int>(wrappedValue: 0)
        )

#if os(macOS)
        let constructedViews: [NSView] = [form.button, form.toggle, form.secureField, form.selection]
#else
        let constructedViews: [UIView] = [form.button, form.toggle, form.secureField, form.selection]
#endif
        XCTAssertTrue(
            constructedViews[0] is UButton,
            "The shared form helper's button is a real UButton object reachable through the native view type"
        )
        XCTAssertTrue(
            constructedViews[1] is UToggle,
            "The shared form helper's toggle is a real UToggle object reachable through the native view type"
        )
        XCTAssertTrue(
            constructedViews[2] is USecureTextField,
            "The shared form helper's secure field is a real USecureTextField object reachable through the native view type"
        )
        XCTAssertTrue(
            constructedViews[3] is USelection,
            "The shared form helper's selection is a real USelection object reachable through the native view type"
        )
    }

    func testT02ButtonUsesItsNativeActionPathAndReplacesSlotsIndependently() {
        let button = UButton("Continue")
        var events: [String] = []
        var receivedButton: UButton?

        _ = button
            .onAction { events.append("no-argument") }
            .onAction { value in
                events.append("self-argument")
                receivedButton = value
            }

#if os(macOS)
        hostPortableFormControlForNativeClick(button)
        button.performClick(nil)
#else
        var tapCount = 0
        _ = button.onTapGesture(.touchUpInside) { tapCount += 1 }
        button.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(tapCount, 0)
#endif

        XCTAssertEqual(events, ["no-argument", "self-argument"])
        XCTAssertTrue(receivedButton === button)

        events.removeAll()
        _ = button.onAction { events.append("no-argument-replaced") }
#if os(macOS)
        button.performClick(nil)
#else
        button.sendActions(for: .primaryActionTriggered)
#endif
        XCTAssertEqual(events, ["no-argument-replaced", "self-argument"])
        XCTAssertTrue(receivedButton === button)

        events.removeAll()
        _ = button.onAction { value in
            events.append("self-argument-replaced")
            receivedButton = value
        }
#if os(macOS)
        button.performClick(nil)
#else
        button.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(tapCount, 0)
        XCTAssertEqual(events, ["no-argument-replaced", "self-argument-replaced"])
        events.removeAll()
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(tapCount, 1)
#endif
        XCTAssertEqual(events, ["no-argument-replaced", "self-argument-replaced"])
        XCTAssertTrue(receivedButton === button)
    }

    func testT03ToggleSynchronizesStateAndRunsCallbacksAfterWriteback() {
        let state = State<Bool>(wrappedValue: false)
        let toggle = UToggle(state)

#if os(macOS)
        XCTAssertEqual(toggle._buttonTypeState.wrappedValue, .switch)
        XCTAssertFalse(toggle.allowsMixedState)
        XCTAssertEqual(toggle.state, .off)
#else
        XCTAssertFalse(toggle.isOn)
#endif

        var replacedCallbackCount = 0
        var callbackValue: Bool?
        var stateAtCallback: Bool?
        var callbackOrder: [String] = []
        _ = toggle.onChange { _ in replacedCallbackCount += 1 }

#if os(macOS)
        _ = toggle
            .onAction { callbackOrder.append("button-no-argument") }
            .onAction { _ in callbackOrder.append("button-self-argument") }
#endif

        _ = toggle.onChange { value in
            callbackOrder.append("toggle-change")
            callbackValue = value
            stateAtCallback = state.wrappedValue
        }

        state.wrappedValue = true
#if os(macOS)
        XCTAssertEqual(toggle.state, .on)
#else
        XCTAssertTrue(toggle.isOn)
#endif
        XCTAssertTrue(callbackOrder.isEmpty)

#if os(macOS)
        hostPortableFormControlForNativeClick(toggle)
        toggle.performClick(nil)
        XCTAssertEqual(callbackOrder, ["button-no-argument", "button-self-argument", "toggle-change"])
#else
        toggle.setOn(false, animated: false)
        toggle.sendActions(for: .valueChanged)
        XCTAssertEqual(callbackOrder, ["toggle-change"])
#endif

        XCTAssertFalse(state.wrappedValue)
        XCTAssertEqual(replacedCallbackCount, 0)
        XCTAssertEqual(callbackValue, false)
        XCTAssertEqual(stateAtCallback, false)
    }

    func testT03ToggleReleasesItsOwnedListenerAndPreservesUnrelatedListeners() {
        let state = State<Bool>(wrappedValue: false)
        let unrelatedState = State<Int>(wrappedValue: 0)
        let unrelatedHolder = TempStatesHolder()
        var unrelatedCallCount = 0
        unrelatedState.listen { _, _ in unrelatedCallCount += 1 }
            .hold(in: unrelatedHolder)

#if os(macOS)
        let baselineOwner = UButton("")
#else
        let baselineOwner = UToggle(frame: .zero)
#endif
        let baselineCount = portableFormHeldListeners(of: baselineOwner).count

        weak var weakToggle: UToggle?
        var weakTokens: [PortableFormWeakStateListenerBox] = []

        autoreleasepool {
            var toggle: UToggle? = UToggle(state)
            weakToggle = toggle

            guard let liveToggle = toggle else {
                XCTFail("Expected a live toggle")
                return
            }

            let tokens = portableFormHeldListeners(of: liveToggle)
            XCTAssertEqual(tokens.count, baselineCount + 1)
            weakTokens = tokens.map(PortableFormWeakStateListenerBox.init)
            toggle = nil
        }

        XCTAssertNil(weakToggle)
        XCTAssertEqual(weakTokens.count, baselineCount + 1)
        for (index, box) in weakTokens.enumerated() {
            XCTAssertNil(box.value, "Owned listener token \(index) should be released with the toggle")
        }

        state.wrappedValue = true
        unrelatedState.wrappedValue = 1
        XCTAssertEqual(unrelatedCallCount, 1)
        XCTAssertEqual(unrelatedHolder.statesValues.heldListeners.count, 1)
    }

    func testT04SecureTextFieldUsesNativeIdentityAndInheritedStateBindings() {
        let secureField = USecureTextField()
        let textState = State<String>(wrappedValue: "secret")
        let enabledState = State<Bool>(wrappedValue: true)

        let secureFieldAsTextField: UTextField = secureField
        XCTAssertTrue(
            secureFieldAsTextField is USecureTextField,
            "The secure field is one real UTextField object whose dynamic type is USecureTextField, not a wrapper"
        )
        _ = secureField.text(textState).enabled(enabledState)

#if os(macOS)
        XCTAssertTrue(secureField.cell is NSSecureTextFieldCell)
        XCTAssertEqual(secureField.stringValue, "secret")
        _ = secureField.echosBullets(true)
        XCTAssertTrue((secureField.cell as? NSSecureTextFieldCell)?.echosBullets == true)
#else
        let secureFieldAsNativeTextField: UITextField = secureField
        XCTAssertTrue(
            secureFieldAsNativeTextField is USecureTextField,
            "The secure field escapes to the real UIKit text control as the same USecureTextField object"
        )
        XCTAssertTrue(secureField.isSecureTextEntry)
        XCTAssertEqual(secureField.text, "secret")

        let ordinaryField = UTextField()
        _ = ordinaryField.secure()
        XCTAssertTrue(ordinaryField.isSecureTextEntry)
#endif

        textState.wrappedValue = "updated"
        enabledState.wrappedValue = false
#if os(macOS)
        XCTAssertEqual(secureField.stringValue, "updated")
#else
        XCTAssertEqual(secureField.text, "updated")
#endif
        XCTAssertFalse(secureField.isEnabled)
    }

    func testT05SelectionConstructorsKeepNativeIdentityAndIndexSelection() {
        let arraySelection = USelection(["Personal", "Team"])
        let variadicSelection = USelection("One", "Two")

#if os(macOS)
        let arraySelectionAsNativePopup: NSPopUpButton = arraySelection
        XCTAssertTrue(
            arraySelectionAsNativePopup is UPopUpButton,
            "macOS USelection is a real AppKit popup control whose dynamic type is the Ultra UPopUpButton"
        )
        XCTAssertEqual(arraySelection.numberOfItems, 2)
        XCTAssertEqual(arraySelection.itemTitle(at: 0), "Personal")
        XCTAssertEqual(arraySelection.itemTitle(at: 1), "Team")
        _ = arraySelection.select(1)
        XCTAssertEqual(nativeSelectionIndex(arraySelection), 1)

        XCTAssertEqual(variadicSelection.numberOfItems, 2)
        XCTAssertEqual(variadicSelection.itemTitle(at: 0), "One")
        XCTAssertEqual(variadicSelection.itemTitle(at: 1), "Two")
#else
        let arraySelectionAsNativeSegmented: UISegmentedControl = arraySelection
        XCTAssertTrue(
            arraySelectionAsNativeSegmented is USegmentedControl,
            "iOS USelection is a real UIKit segmented control whose dynamic type is the Ultra USegmentedControl"
        )
        XCTAssertEqual(arraySelection.numberOfSegments, 2)
        XCTAssertEqual(arraySelection.titleForSegment(at: 0), "Personal")
        XCTAssertEqual(arraySelection.titleForSegment(at: 1), "Team")
        _ = arraySelection.select(1)
        XCTAssertEqual(nativeSelectionIndex(arraySelection), 1)

        XCTAssertEqual(variadicSelection.numberOfSegments, 2)
        XCTAssertEqual(variadicSelection.titleForSegment(at: 0), "One")
        XCTAssertEqual(variadicSelection.titleForSegment(at: 1), "Two")
#endif
    }

    func testT06SelectionUsesAdditiveBindingsAndLatestOnlyUserWriteback() {
        let firstState = State<Int>(wrappedValue: 0)
        let latestState = State<Int>(wrappedValue: 0)
        let selection = USelection(["A", "B"])
        let baselineIDs = portableFormHeldListenerIDs(of: selection)

        _ = selection.select(firstState)
        _ = selection.select(firstState)
        _ = selection.select(latestState)
        XCTAssertEqual(nativeSelectionIndex(selection), 0)

        let addedTokens = portableFormHeldListeners(of: selection).filter {
            !baselineIDs.contains($0.id)
        }
        XCTAssertEqual(addedTokens.count, 3)
        XCTAssertEqual(Set(addedTokens.map(\.id)).count, 3)

#if !os(macOS)
        XCTAssertTrue(selection.selectBinding === latestState)
#endif

        var replacedCallbackCount = 0
        var callbackCount = 0
        var callbackIndex: Int?
        var firstAtCallback: Int?
        var latestAtCallback: Int?
        _ = selection.onChange { _ in replacedCallbackCount += 1 }
        _ = selection.onChange { index in
            callbackCount += 1
            callbackIndex = index
            firstAtCallback = firstState.wrappedValue
            latestAtCallback = latestState.wrappedValue
        }

        firstState.wrappedValue = 1
        latestState.wrappedValue = 1
        XCTAssertEqual(nativeSelectionIndex(selection), 1)
        XCTAssertEqual(callbackCount, 0)

        setNativeSelectionIndex(selection, 0)
        dispatchNativeSelectionAction(selection)

        XCTAssertEqual(replacedCallbackCount, 0)
        XCTAssertEqual(callbackCount, 1)
        XCTAssertEqual(callbackIndex, 0)
        XCTAssertEqual(firstAtCallback, 1)
        XCTAssertEqual(latestAtCallback, 1)
        XCTAssertEqual(firstState.wrappedValue, 1)
        XCTAssertEqual(latestState.wrappedValue, 0)
        XCTAssertEqual(nativeSelectionIndex(selection), 0)
    }

    func testT06SelectionReleasesAllRepeatedBindingTokensAndPreservesUnrelatedListeners() {
        let state = State<Int>(wrappedValue: 0)
        let unrelatedState = State<Int>(wrappedValue: 0)
        let unrelatedHolder = TempStatesHolder()
        var unrelatedCallCount = 0
        unrelatedState.listen { _, _ in unrelatedCallCount += 1 }
            .hold(in: unrelatedHolder)

        weak var weakSelection: USelection?
        var weakTokens: [PortableFormWeakStateListenerBox] = []

        autoreleasepool {
            var selection: USelection? = USelection(["A", "B"])
            weakSelection = selection

            guard let liveSelection = selection else {
                XCTFail("Expected a live selection")
                return
            }

            let baselineIDs = portableFormHeldListenerIDs(of: liveSelection)
            _ = liveSelection.select(state)
            _ = liveSelection.select(state)

            let addedTokens = portableFormHeldListeners(of: liveSelection).filter {
                !baselineIDs.contains($0.id)
            }
            XCTAssertEqual(addedTokens.count, 2)
            XCTAssertEqual(Set(addedTokens.map(\.id)).count, 2)
            weakTokens = addedTokens.map(PortableFormWeakStateListenerBox.init)
            selection = nil
        }

        XCTAssertNil(weakSelection)
        XCTAssertEqual(weakTokens.count, 2)
        for (index, box) in weakTokens.enumerated() {
            XCTAssertNil(box.value, "Selection listener token \(index) should be released with the control")
        }

        state.wrappedValue = 1
        unrelatedState.wrappedValue = 1
        XCTAssertEqual(unrelatedCallCount, 1)
        XCTAssertEqual(unrelatedHolder.statesValues.heldListeners.count, 1)
    }

    func testT07ProtectedNativeEscapeSurfacesRemainAvailable() {
#if os(macOS)
        let secureField = USecureTextField()
        _ = secureField.echosBullets(true)
        XCTAssertTrue((secureField.cell as? NSSecureTextFieldCell)?.echosBullets == true)

        let directMenu = UPopUpButton(Menu())
        let zeroArgumentBuilder = UPopUpButton { MenuItem("First") }
        let menuArgumentBuilder = UPopUpButton { _ in MenuItem("Second") }
        XCTAssertEqual(directMenu.numberOfItems, 0)
        XCTAssertEqual(zeroArgumentBuilder.numberOfItems, 1)
        XCTAssertEqual(menuArgumentBuilder.numberOfItems, 1)

        var actionCount = 0
        let button = UButton("Action").onAction { actionCount += 1 }
        hostPortableFormControlForNativeClick(button)
        button.performClick(nil)
        XCTAssertEqual(actionCount, 1)
#else
        let ordinaryField = UTextField()
        _ = ordinaryField.secure()
        XCTAssertTrue(ordinaryField.isSecureTextEntry)

        let segmented = USegmentedControl("A", "B").changed { _ in }
        XCTAssertEqual(segmented.numberOfSegments, 2)

        let pickerAsNativeView: UIPickerView = UPickerView(frame: .zero)
        XCTAssertTrue(
            pickerAsNativeView is UPickerView,
            "The protected picker escape is a real UIPickerView whose dynamic type is the Ultra UPickerView"
        )

        let toggle = UToggle(State<Bool>(wrappedValue: false))
        _ = toggle.onTint(.red).thumbTint(.blue)
        XCTAssertTrue(toggle.onTintColor?.isEqual(UIColor.red) == true)
        XCTAssertTrue(toggle.thumbTintColor?.isEqual(UIColor.blue) == true)
#endif
    }
}
#endif
