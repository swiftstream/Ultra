#if os(macOS) || os(iOS)
import Foundation
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class AccessibilityDeclarativeTests: XCTestCase {
    private func label(_ view: BaseView) -> String? {
        #if os(macOS)
        view.accessibilityLabel()
        #else
        view.accessibilityLabel
        #endif
    }

    /// Reads the portable Ultra accessibility value exactly as
    /// `accessibilityValue(_:)` writes it. On macOS `NSTextField`-derived
    /// receivers carry that value as `accessibilityValueDescription`, because
    /// AppKit reserves their raw `accessibilityValue` for the control's own
    /// intrinsic text. Other AppKit receivers carry it as the raw accessibility
    /// value, and UIKit exposes only the one dimension.
    private func portableValue(_ view: BaseView) -> String? {
        #if os(macOS)
        if let textField = view as? NSTextField {
            return textField.accessibilityValueDescription()
        }
        return view.accessibilityValue() as? String
        #else
        return view.accessibilityValue
        #endif
    }

    /// Reads the native raw accessibility value exactly as the toolkit itself
    /// reports it, never the portable substitute selected for a text receiver.
    private func rawNativeValue(_ view: BaseView) -> String? {
        #if os(macOS)
        view.accessibilityValue() as? String
        #else
        view.accessibilityValue
        #endif
    }

    #if os(macOS)
    /// Reads the AppKit value-description dimension directly so a test can prove
    /// a receiver did not have portable metadata routed into it.
    private func nativeValueDescription(_ view: BaseView) -> String? {
        view.accessibilityValueDescription()
    }
    #endif

    private func hint(_ view: BaseView) -> String? {
        #if os(macOS)
        view.accessibilityHelp()
        #else
        view.accessibilityHint
        #endif
    }

    private func participates(_ view: BaseView) -> Bool {
        #if os(macOS)
        view.isAccessibilityElement()
        #else
        view.isAccessibilityElement
        #endif
    }

    private func setNativeLabel(_ value: String?, on view: BaseView) {
        #if os(macOS)
        view.setAccessibilityLabel(value)
        #else
        view.accessibilityLabel = value
        #endif
    }

    private func setNativeValue(_ value: String?, on view: BaseView) {
        #if os(macOS)
        view.setAccessibilityValue(value)
        #else
        view.accessibilityValue = value
        #endif
    }

    private func setNativeHint(_ value: String?, on view: BaseView) {
        #if os(macOS)
        view.setAccessibilityHelp(value)
        #else
        view.accessibilityHint = value
        #endif
    }

    private func descendant<T: BaseView>(of root: BaseView, matching type: T.Type) -> T? {
        if let match = root as? T { return match }
        #if os(macOS)
        let children = root.subviews
        #else
        let children = root.subviews
        #endif
        for child in children {
            if let match = descendant(of: child, matching: type) { return match }
        }
        return nil
    }

    func testT01ScalarSettersPreserveIdentityAndAreListenerFree() {
        let view = UView()
        let owner = view as _StateBindingOwner
        let baseline = owner.stateBindingHolder.statesValues.heldListeners.count

        XCTAssertTrue(view.accessibilityLabel("label") === view)
        XCTAssertEqual(label(view), "label")
        XCTAssertTrue(view.accessibilityValue("value") === view)
        XCTAssertEqual(portableValue(view), "value")
        XCTAssertEqual(rawNativeValue(view), "value")
        XCTAssertTrue(view.accessibilityHint("hint") === view)
        XCTAssertEqual(hint(view), "hint")

        XCTAssertTrue(view.accessibilityElement(true) === view)
        XCTAssertTrue(participates(view))
        XCTAssertTrue(view.accessibilityElement(false) === view)
        XCTAssertFalse(participates(view))
        XCTAssertTrue(view.accessibilityHidden(true) === view)
        XCTAssertFalse(participates(view))
        XCTAssertTrue(view.accessibilityHidden(false) === view)
        XCTAssertTrue(participates(view))
        XCTAssertTrue(view.accessibilityElement() === view)
        XCTAssertTrue(participates(view))
        XCTAssertTrue(view.accessibilityHidden() === view)
        XCTAssertFalse(participates(view))

        view.accessibilityLabel("same").accessibilityLabel("same")
        view.accessibilityValue("same").accessibilityValue("same")
        view.accessibilityHint("same").accessibilityHint("same")
        view.accessibilityElement(false).accessibilityElement(false)
        view.accessibilityHidden(true).accessibilityHidden(true)
        XCTAssertEqual(label(view), "same")
        XCTAssertEqual(portableValue(view), "same")
        XCTAssertEqual(rawNativeValue(view), "same")
        XCTAssertEqual(hint(view), "same")
        XCTAssertFalse(participates(view))

        view.accessibilityLabel("later")
            .accessibilityValue("later")
            .accessibilityHint("later")
            .accessibilityElement(true)
        XCTAssertEqual(label(view), "later")
        XCTAssertEqual(portableValue(view), "later")
        XCTAssertEqual(rawNativeValue(view), "later")
        XCTAssertEqual(hint(view), "later")
        XCTAssertTrue(participates(view))
        #if os(macOS)
        XCTAssertNil(nativeValueDescription(view))
        #endif
        XCTAssertEqual(owner.stateBindingHolder.statesValues.heldListeners.count, baseline)
    }

    func testT02NilClearsScalarStringMetadataWithoutBindingListeners() {
        let view = UView()
        let owner = view as _StateBindingOwner
        let baseline = owner.stateBindingHolder.statesValues.heldListeners.count

        view.accessibilityLabel("label").accessibilityLabel(nil)
        view.accessibilityValue("value").accessibilityValue(nil)
        view.accessibilityHint("hint").accessibilityHint(nil)

        XCTAssertNil(label(view))
        XCTAssertNil(portableValue(view))
        XCTAssertNil(rawNativeValue(view))
        XCTAssertNil(hint(view))
        XCTAssertEqual(owner.stateBindingHolder.statesValues.heldListeners.count, baseline)
    }

    func testT03StringStateOverloadsApplyImmediatelyAndUpdateOneWay() {
        let view = UView()
        let owner = view as _StateBindingOwner
        let labelState = State<String>(wrappedValue: "label-0")
        let valueState = State<String>(wrappedValue: "value-0")
        let hintState = State<String>(wrappedValue: "hint-0")

        XCTAssertTrue(view.accessibilityLabel(labelState) === view)
        XCTAssertTrue(view.accessibilityValue(valueState) === view)
        XCTAssertTrue(view.accessibilityHint(hintState) === view)
        XCTAssertEqual(label(view), "label-0")
        XCTAssertEqual(portableValue(view), "value-0")
        XCTAssertEqual(rawNativeValue(view), "value-0")
        XCTAssertEqual(hint(view), "hint-0")
        XCTAssertEqual(owner.stateBindingHolder.statesValues.heldListeners.count, 3)

        labelState.wrappedValue = "label-1"
        valueState.wrappedValue = "value-1"
        hintState.wrappedValue = "hint-1"
        XCTAssertEqual(label(view), "label-1")
        XCTAssertEqual(portableValue(view), "value-1")
        XCTAssertEqual(rawNativeValue(view), "value-1")
        XCTAssertEqual(hint(view), "hint-1")

        setNativeLabel("native-only", on: view)
        setNativeValue("native-value-only", on: view)
        setNativeHint("native-hint-only", on: view)
        XCTAssertEqual(label(view), "native-only")
        XCTAssertEqual(rawNativeValue(view), "native-value-only")
        XCTAssertEqual(hint(view), "native-hint-only")
        XCTAssertEqual(labelState.wrappedValue, "label-1")
        XCTAssertEqual(valueState.wrappedValue, "value-1")
        XCTAssertEqual(hintState.wrappedValue, "hint-1")

        valueState.wrappedValue = "value-2"
        XCTAssertEqual(portableValue(view), "value-2")
        XCTAssertEqual(rawNativeValue(view), "value-2")
    }

    func testT04BoolStateOverloadsApplyImmediateAndInverseParticipation() {
        let view = UView()
        let descendant = UView()
        descendant.accessibilityElement(true)
        view.addSubview(descendant)
        let owner = view as _StateBindingOwner
        let element = State<Bool>(wrappedValue: true)
        let hidden = State<Bool>(wrappedValue: true)

        XCTAssertTrue(view.accessibilityElement(element) === view)
        XCTAssertTrue(participates(view))
        XCTAssertTrue(view.accessibilityHidden(hidden) === view)
        XCTAssertFalse(participates(view))
        XCTAssertTrue(participates(descendant))
        XCTAssertEqual(owner.stateBindingHolder.statesValues.heldListeners.count, 2)

        element.wrappedValue = false
        XCTAssertFalse(participates(view))
        XCTAssertTrue(participates(descendant))
        element.wrappedValue = true
        XCTAssertTrue(participates(view))
        XCTAssertTrue(participates(descendant))
        hidden.wrappedValue = false
        XCTAssertTrue(participates(view))
        XCTAssertTrue(participates(descendant))
        hidden.wrappedValue = true
        XCTAssertFalse(participates(view))
        XCTAssertTrue(participates(descendant))
    }

    func testT05StringAndBoolBindingsReleaseWithReceiverAndPreserveUnrelatedHolder() {
        let stringSource = State<String>(wrappedValue: "before")
        let boolSource = State<Bool>(wrappedValue: false)
        let unrelatedSource = State<Int>(wrappedValue: 0)
        let unrelatedHolder = TempStatesHolder()
        var unrelatedCalls = 0
        unrelatedSource.listen { _ in unrelatedCalls += 1 }.hold(in: unrelatedHolder)

        weak var weakView: UView?
        weak var weakAccessibilityTokenA: StateListener?
        weak var weakAccessibilityTokenB: StateListener?

        autoreleasepool {
            var view: UView? = UView()
            weakView = view
            guard let liveView = view else { XCTFail("Expected a live view"); return }
            liveView.accessibilityLabel(stringSource)
            liveView.accessibilityHidden(boolSource)
            let owner = liveView as _StateBindingOwner
            let held = Array(owner.stateBindingHolder.statesValues.heldListeners.values)
            XCTAssertEqual(held.count, 2)
            XCTAssertEqual(Set(held.map(\.id)).count, 2)
            weakAccessibilityTokenA = held[0]
            weakAccessibilityTokenB = held[1]
            XCTAssertEqual(label(liveView), "before")
            stringSource.wrappedValue = "while-alive"
            boolSource.wrappedValue = true
            XCTAssertEqual(label(liveView), "while-alive")
            XCTAssertFalse(participates(liveView))
            view = nil
        }

        XCTAssertNil(weakView)
        XCTAssertNil(weakAccessibilityTokenA)
        XCTAssertNil(weakAccessibilityTokenB)
        stringSource.wrappedValue = "after-teardown"
        boolSource.wrappedValue = false
        unrelatedSource.wrappedValue = 1
        XCTAssertEqual(unrelatedCalls, 1)
        XCTAssertEqual(unrelatedHolder.statesValues.heldListeners.count, 1)
    }

    func testT06RepeatedStringRegistrationsAreAdditiveAndIndependentlyActive() {
        let sourceA = State<String>(wrappedValue: "A0")
        let sourceB = State<String>(wrappedValue: "B0")
        let unrelated = State<Int>(wrappedValue: 0)
        let unrelatedHolder = TempStatesHolder()
        var unrelatedCalls = 0
        unrelated.listen { _ in unrelatedCalls += 1 }.hold(in: unrelatedHolder)

        weak var weakView: UView?
        weak var weakTokenA: StateListener?
        weak var weakTokenB: StateListener?
        autoreleasepool {
            var view: UView? = UView()
            weakView = view
            guard let liveView = view else { XCTFail("Expected a live view"); return }
            let owner = liveView as _StateBindingOwner
            let baseline = owner.stateBindingHolder.statesValues.heldListeners.count
            let baselineTokenIDs = Set(owner.stateBindingHolder.statesValues.heldListeners.values.map(\.id))
            liveView.accessibilityLabel(sourceA)
            liveView.accessibilityLabel(sourceB)
            XCTAssertEqual(label(liveView), "B0")
            let tokens = owner.stateBindingHolder.statesValues.heldListeners.values
                .filter { !baselineTokenIDs.contains($0.id) }
            XCTAssertEqual(tokens.count, 2)
            let tokenA = tokens[0]
            let tokenB = tokens[1]
            XCTAssertNotEqual(tokenA.id, tokenB.id)
            XCTAssertEqual(owner.stateBindingHolder.statesValues.heldListeners.count, baseline + 2)
            weakTokenA = tokenA
            weakTokenB = tokenB

            sourceA.wrappedValue = "A1"
            XCTAssertEqual(label(liveView), "A1")
            sourceB.wrappedValue = "B1"
            XCTAssertEqual(label(liveView), "B1")
            sourceA.wrappedValue = "A2"
            XCTAssertEqual(label(liveView), "A2")
            XCTAssertTrue(owner.stateBindingHolder.statesValues.heldListeners.values.contains { $0.id == tokenA.id })
            XCTAssertTrue(owner.stateBindingHolder.statesValues.heldListeners.values.contains { $0.id == tokenB.id })
            view = nil
        }
        XCTAssertNil(weakView)
        XCTAssertNil(weakTokenA)
        XCTAssertNil(weakTokenB)
        sourceA.wrappedValue = "A-after"
        sourceB.wrappedValue = "B-after"
        unrelated.wrappedValue = 1
        XCTAssertEqual(unrelatedCalls, 1)
        XCTAssertEqual(unrelatedHolder.statesValues.heldListeners.count, 1)
    }

    func testT07RepeatedBoolRegistrationsAreAdditiveAndPreserveInversion() {
        let sourceA = State<Bool>(wrappedValue: false)
        let sourceB = State<Bool>(wrappedValue: true)
        let unrelated = State<Int>(wrappedValue: 0)
        let unrelatedHolder = TempStatesHolder()
        var unrelatedCalls = 0
        unrelated.listen { _ in unrelatedCalls += 1 }.hold(in: unrelatedHolder)
        weak var weakView: UView?
        weak var weakTokenA: StateListener?
        weak var weakTokenB: StateListener?

        autoreleasepool {
            var view: UView? = UView()
            weakView = view
            guard let liveView = view else { XCTFail("Expected a live view"); return }
            let owner = liveView as _StateBindingOwner
            let baseline = owner.stateBindingHolder.statesValues.heldListeners.count
            let baselineTokenIDs = Set(owner.stateBindingHolder.statesValues.heldListeners.values.map(\.id))
            liveView.accessibilityHidden(sourceA)
            liveView.accessibilityHidden(sourceB)
            XCTAssertFalse(participates(liveView))
            let tokens = owner.stateBindingHolder.statesValues.heldListeners.values
                .filter { !baselineTokenIDs.contains($0.id) }
            XCTAssertEqual(tokens.count, 2)
            let tokenA = tokens[0]
            let tokenB = tokens[1]
            XCTAssertNotEqual(tokenA.id, tokenB.id)
            XCTAssertEqual(owner.stateBindingHolder.statesValues.heldListeners.count, baseline + 2)
            weakTokenA = tokenA
            weakTokenB = tokenB

            sourceA.wrappedValue = true
            XCTAssertFalse(participates(liveView))
            sourceB.wrappedValue = false
            XCTAssertTrue(participates(liveView))
            sourceA.wrappedValue = false
            XCTAssertTrue(participates(liveView))
            sourceA.wrappedValue = true
            XCTAssertFalse(participates(liveView))
            XCTAssertTrue(owner.stateBindingHolder.statesValues.heldListeners.values.contains { $0.id == tokenA.id })
            XCTAssertTrue(owner.stateBindingHolder.statesValues.heldListeners.values.contains { $0.id == tokenB.id })
            view = nil
        }

        XCTAssertNil(weakView)
        XCTAssertNil(weakTokenA)
        XCTAssertNil(weakTokenB)
        sourceA.wrappedValue = false
        sourceB.wrappedValue = false
        unrelated.wrappedValue = 1
        XCTAssertEqual(unrelatedCalls, 1)
        XCTAssertEqual(unrelatedHolder.statesValues.heldListeners.count, 1)
    }

    func testT08UTextUsesGenericAccessibilityOwner() {
        let text = UText("text")
        let state = State<String>(wrappedValue: "label-0")
        let identity = text

        #if os(macOS)
        XCTAssertEqual(rawNativeValue(text), "text")
        XCTAssertNil(nativeValueDescription(text))
        #endif

        XCTAssertTrue(text.accessibilityLabel("text-label") === identity)
        XCTAssertTrue(text.accessibilityValue(state) === identity)
        XCTAssertTrue(text.declarativeView === identity)

        XCTAssertEqual(label(text), "text-label")
        XCTAssertEqual(portableValue(text), "label-0")

        #if os(macOS)
        XCTAssertEqual(rawNativeValue(text), "text")
        XCTAssertEqual(nativeValueDescription(text), "label-0")
        #else
        XCTAssertEqual(rawNativeValue(text), "label-0")
        #endif

        state.wrappedValue = "label-1"
        XCTAssertEqual(portableValue(text), "label-1")

        #if os(macOS)
        XCTAssertEqual(rawNativeValue(text), "text")
        XCTAssertEqual(nativeValueDescription(text), "label-1")
        #else
        XCTAssertEqual(rawNativeValue(text), "label-1")
        #endif

        XCTAssertTrue(text.declarativeView === identity)
        XCTAssertTrue(text === identity)
    }

    func testT09UImageUsesGenericAccessibilityOwner() {
        #if os(macOS)
        let image = UImage(nil as NSImage?)
        #else
        let image = UImage(nil as UIImage?)
        #endif
        XCTAssertTrue(image.accessibilityLabel("image") === image)
        XCTAssertTrue(image.accessibilityElement(true) === image)
        XCTAssertTrue(image.declarativeView === image)
        XCTAssertEqual(label(image), "image")
        XCTAssertTrue(participates(image))
    }

    func testT10UButtonMetadataPreservesNativeRoleTraitsAndControlState() {
        let button = UButton("button")
        #if os(macOS)
        let role = button.accessibilityRole()
        let state = button.state
        let enabled = button.isEnabled
        button.accessibilityLabel("button-label")
            .accessibilityValue("button-value")
            .accessibilityHint("button-hint")
            .accessibilityHidden(true)
        XCTAssertEqual(button.accessibilityRole(), role)
        XCTAssertEqual(button.state, state)
        XCTAssertEqual(button.isEnabled, enabled)
        XCTAssertEqual(button.accessibilityLabel(), "button-label")
        XCTAssertEqual(button.accessibilityHelp(), "button-hint")
        XCTAssertEqual(rawNativeValue(button), "button-value")
        XCTAssertEqual(portableValue(button), "button-value")
        XCTAssertNil(nativeValueDescription(button))
        #else
        let traits = button.accessibilityTraits
        let selected = button.isSelected
        let enabled = button.isEnabled
        button.accessibilityLabel("button-label")
            .accessibilityValue("button-value")
            .accessibilityHint("button-hint")
            .accessibilityHidden(true)
        XCTAssertEqual(button.accessibilityTraits, traits)
        XCTAssertEqual(button.isSelected, selected)
        XCTAssertEqual(button.isEnabled, enabled)
        XCTAssertEqual(button.accessibilityLabel, "button-label")
        XCTAssertEqual(button.accessibilityHint, "button-hint")
        XCTAssertEqual(rawNativeValue(button), "button-value")
        #endif
        XCTAssertFalse(participates(button))
    }

    func testT11UTextFieldUsesGenericOwnerAndPreservesControlSemantics() {
        let field = UTextField(frame: .zero)
        #if os(macOS)
        let editable = field.isEditable
        let enabled = field.isEnabled
        let role = field.accessibilityRole()
        #else
        let enabled = field.isEnabled
        let secure = field.isSecureTextEntry
        #endif

        field.accessibilityLabel("field").accessibilityElement(true)
        XCTAssertEqual(label(field), "field")
        XCTAssertTrue(participates(field))
        XCTAssertEqual(field.isEnabled, enabled)
        #if os(macOS)
        XCTAssertEqual(field.isEditable, editable)
        #else
        XCTAssertEqual(field.isSecureTextEntry, secure)
        #endif

        #if os(macOS)
        field.stringValue = "native-initial"
        XCTAssertEqual(rawNativeValue(field), "native-initial")

        XCTAssertTrue(field.accessibilityValue("portable-0") === field)
        XCTAssertEqual(portableValue(field), "portable-0")
        XCTAssertEqual(nativeValueDescription(field), "portable-0")
        XCTAssertEqual(rawNativeValue(field), "native-initial")

        let valueState = State<String>(wrappedValue: "portable-state-0")
        XCTAssertTrue(field.accessibilityValue(valueState) === field)
        XCTAssertEqual(portableValue(field), "portable-state-0")
        XCTAssertEqual(rawNativeValue(field), "native-initial")

        valueState.wrappedValue = "portable-state-1"
        XCTAssertEqual(portableValue(field), "portable-state-1")
        XCTAssertEqual(nativeValueDescription(field), "portable-state-1")
        XCTAssertEqual(rawNativeValue(field), "native-initial")

        field.stringValue = "native-changed"
        XCTAssertEqual(rawNativeValue(field), "native-changed")
        XCTAssertEqual(portableValue(field), "portable-state-1")

        field.accessibilityValue(nil)
        XCTAssertNil(portableValue(field))
        XCTAssertNil(nativeValueDescription(field))
        XCTAssertEqual(rawNativeValue(field), "native-changed")

        XCTAssertEqual(field.accessibilityRole(), role)
        XCTAssertEqual(field.isEditable, editable)
        XCTAssertEqual(field.isEnabled, enabled)
        XCTAssertEqual(field.stringValue, "native-changed")
        #endif
    }

    #if os(iOS)
    func testT12UITableViewRowRetainsDeclaredViewIdentityAndMetadata() {
        let declaredRow = UText("row")
        declaredRow.accessibilityLabel("row-label").accessibilityElement(true)
        let list = UList { declaredRow }
        let cell = list.tableView(list.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        let hostedRow = descendant(of: cell.contentView, matching: UText.self)
        XCTAssertTrue(hostedRow === declaredRow)
        XCTAssertEqual(label(declaredRow), "row-label")
        XCTAssertTrue(participates(declaredRow))
    }
    #endif

    #if os(macOS)
    func testT13NSTableViewRowRetainsDeclaredViewIdentityAndMetadata() {
        _ = App.shared
        let declaredRow = UText("row")
        declaredRow.accessibilityLabel("row-label").accessibilityElement(true)
        let list = UList { declaredRow }
        let cell = list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true)
        let hostedRow = cell.flatMap { descendant(of: $0, matching: UText.self) }
        XCTAssertTrue(hostedRow === declaredRow)
        XCTAssertEqual(label(declaredRow), "row-label")
        XCTAssertTrue(participates(declaredRow))
        XCTAssertEqual(declaredRow.accessibilityLabel(), "row-label")
    }
    #endif

    func testT14PublicOverloadShapeWorksAcrossFrameworkViewTypes() {
        let labelState = State<String>(wrappedValue: "label")
        let valueState = State<String>(wrappedValue: "value")
        let hintState = State<String>(wrappedValue: "hint")
        let elementState = State<Bool>(wrappedValue: true)
        let hiddenState = State<Bool>(wrappedValue: false)

        let view = UView()
        view.accessibilityLabel("label").accessibilityLabel(labelState)
            .accessibilityValue("value").accessibilityValue(valueState)
            .accessibilityHint("hint").accessibilityHint(hintState)
            .accessibilityElement().accessibilityElement(elementState)
            .accessibilityHidden().accessibilityHidden(hiddenState)

        let text = UText("text")
        text.accessibilityLabel(labelState).accessibilityValue("value")
        #if os(macOS)
        let image = UImage(nil as NSImage?)
        let button = UButton("button")
        #else
        let image = UImage(nil as UIImage?)
        let button = UButton("button")
        #endif
        let field = UTextField(frame: .zero)
        #if os(macOS)
        field.stringValue = "field-native"
        #else
        field.text = "field-native"
        #endif
        image.accessibilityLabel("image").accessibilityElement(true)
        button.accessibilityHint(hintState).accessibilityHidden(false)
        field.accessibilityValue(valueState).accessibilityElement(elementState)

        XCTAssertEqual(label(view), "label")
        XCTAssertEqual(rawNativeValue(view), "value")
        XCTAssertEqual(portableValue(view), "value")
        XCTAssertEqual(label(text), "label")
        XCTAssertEqual(portableValue(text), "value")
        XCTAssertEqual(label(image), "image")
        XCTAssertEqual(hint(button), "hint")
        XCTAssertEqual(portableValue(field), "value")
        XCTAssertTrue(participates(image))
        XCTAssertTrue(participates(field))

        #if os(macOS)
        XCTAssertEqual(rawNativeValue(text), "text")
        XCTAssertEqual(rawNativeValue(field), "field-native")
        #else
        XCTAssertEqual(rawNativeValue(text), "value")
        XCTAssertEqual(rawNativeValue(field), "value")
        #endif
    }

    #if os(macOS)
    func testT15NSTextFieldPortableValueDescriptionPreservesRawAXValue() {
        let text = UText("text")
        XCTAssertTrue(text.accessibilityValue("text-portable") === text)
        XCTAssertEqual(portableValue(text), "text-portable")
        XCTAssertEqual(nativeValueDescription(text), "text-portable")
        XCTAssertEqual(rawNativeValue(text), "text")

        text.accessibilityValue(nil)
        XCTAssertNil(portableValue(text))
        XCTAssertNil(nativeValueDescription(text))
        XCTAssertEqual(rawNativeValue(text), "text")

        let textState = State<String>(wrappedValue: "text-state-0")
        XCTAssertTrue(text.accessibilityValue(textState) === text)
        XCTAssertEqual(portableValue(text), "text-state-0")
        XCTAssertEqual(rawNativeValue(text), "text")

        text.stringValue = "text-native-changed"
        XCTAssertEqual(rawNativeValue(text), "text-native-changed")
        XCTAssertEqual(portableValue(text), "text-state-0")

        textState.wrappedValue = "text-state-1"
        XCTAssertEqual(portableValue(text), "text-state-1")
        XCTAssertEqual(nativeValueDescription(text), "text-state-1")
        XCTAssertEqual(rawNativeValue(text), "text-native-changed")

        let field = UTextField(frame: .zero)
        let fieldRole = field.accessibilityRole()
        let fieldEditable = field.isEditable
        let fieldEnabled = field.isEnabled
        field.stringValue = "field-native"
        XCTAssertEqual(rawNativeValue(field), "field-native")

        XCTAssertTrue(field.accessibilityValue("field-portable") === field)
        XCTAssertEqual(portableValue(field), "field-portable")
        XCTAssertEqual(nativeValueDescription(field), "field-portable")
        XCTAssertEqual(rawNativeValue(field), "field-native")

        let fieldState = State<String>(wrappedValue: "field-state-0")
        XCTAssertTrue(field.accessibilityValue(fieldState) === field)
        XCTAssertEqual(portableValue(field), "field-state-0")
        XCTAssertEqual(rawNativeValue(field), "field-native")

        fieldState.wrappedValue = "field-state-1"
        XCTAssertEqual(portableValue(field), "field-state-1")
        XCTAssertEqual(rawNativeValue(field), "field-native")

        field.stringValue = "field-native-changed"
        XCTAssertEqual(rawNativeValue(field), "field-native-changed")
        XCTAssertEqual(portableValue(field), "field-state-1")

        field.accessibilityValue(nil)
        XCTAssertNil(portableValue(field))
        XCTAssertNil(nativeValueDescription(field))
        XCTAssertEqual(rawNativeValue(field), "field-native-changed")
        XCTAssertEqual(field.accessibilityRole(), fieldRole)
        XCTAssertEqual(field.isEditable, fieldEditable)
        XCTAssertEqual(field.isEnabled, fieldEnabled)
        XCTAssertEqual(field.stringValue, "field-native-changed")
    }

    func testT16NonNSTextFieldAppKitValueRemainsRawAXValue() {
        let view = UView()
        XCTAssertTrue(view.accessibilityValue("view-value") === view)
        XCTAssertEqual(rawNativeValue(view), "view-value")
        XCTAssertEqual(portableValue(view), "view-value")
        XCTAssertNil(nativeValueDescription(view))

        let viewState = State<String>(wrappedValue: "view-state-0")
        XCTAssertTrue(view.accessibilityValue(viewState) === view)
        XCTAssertEqual(rawNativeValue(view), "view-state-0")
        XCTAssertNil(nativeValueDescription(view))
        viewState.wrappedValue = "view-state-1"
        XCTAssertEqual(rawNativeValue(view), "view-state-1")
        XCTAssertNil(nativeValueDescription(view))
        view.accessibilityValue(nil)
        XCTAssertNil(rawNativeValue(view))
        XCTAssertNil(portableValue(view))

        let button = UButton("button")
        let buttonRole = button.accessibilityRole()
        let buttonControlState = button.state
        let buttonEnabled = button.isEnabled
        XCTAssertTrue(button.accessibilityValue("button-value") === button)
        XCTAssertEqual(rawNativeValue(button), "button-value")
        XCTAssertNil(nativeValueDescription(button))
        XCTAssertEqual(button.accessibilityRole(), buttonRole)
        XCTAssertEqual(button.state, buttonControlState)
        XCTAssertEqual(button.isEnabled, buttonEnabled)

        let image = UImage(nil as NSImage?)
        image.accessibilityValue("image-value")
        XCTAssertEqual(rawNativeValue(image), "image-value")
        XCTAssertNil(nativeValueDescription(image))
    }
    #endif
}
#endif
