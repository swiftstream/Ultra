#if os(macOS) || os(iOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
import Foundation
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

#if os(iOS)
@MainActor
private final class FocusTextFieldOutsideDelegate: NSObject, @preconcurrency TextFieldDelegate {
    let record: (String) -> Void

    init(record: @escaping (String) -> Void) { self.record = record }

    func textFieldDidBeginEditing(_ textField: UTextField) { record("outside-begin") }
    func textFieldDidEndEditing(_ textField: UTextField) { record("outside-end") }
}

@MainActor
private final class CountingUTextField: UTextField {
    // Shared across instrumented fields: UIKit resigns the outgoing responder
    // inside the incoming responder's own becomeFirstResponder() call stack.
    static var nativeBecomeTransitionDepth = 0

    var becomeRequests = 0
    var resignRequests = 0
    var nativeInternalResignRequests = 0
    var explicitFallbackResignRequests = 0

    override func becomeFirstResponder() -> Bool {
        becomeRequests += 1
        Self.nativeBecomeTransitionDepth += 1
        defer { Self.nativeBecomeTransitionDepth -= 1 }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        resignRequests += 1
        if Self.nativeBecomeTransitionDepth > 0 {
            nativeInternalResignRequests += 1
        } else {
            explicitFallbackResignRequests += 1
        }
        return super.resignFirstResponder()
    }

    func resetResignCounters() {
        resignRequests = 0
        nativeInternalResignRequests = 0
        explicitFallbackResignRequests = 0
    }
}

@MainActor
private final class RejectingUTextField: UTextField {
    var becomeRequests = 0
    override var canBecomeFirstResponder: Bool { false }

    override func becomeFirstResponder() -> Bool {
        becomeRequests += 1
        return false
    }
}

@MainActor
final class PortableFocusResponderTests: XCTestCase {
    private var windows: [UIWindow] = []

    private func host(_ views: [UIView]) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 240))
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        for (index, view) in views.enumerated() {
            view.frame = CGRect(x: 12, y: 12 + index * 44, width: 320, height: 32)
            controller.view.addSubview(view)
        }
        windows.append(window)
        return window
    }

    func testIOSFieldFocusAndReleaseUseNativeResponder() {
        let field = UTextField()
        _ = host([field])
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertTrue(field.focus() === field)
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertTrue(field.dropFocus() === field)
        XCTAssertFalse(field.isFirstResponder)
    }

    func testIOSFieldDelegateCallbackOrderAndReturnCompatibility() {
        var events: [String] = []
        let outside = FocusTextFieldOutsideDelegate { events.append($0) }
        let field = UTextField()
            .onFocus { _ in events.append("focus") }
            .delegate(outside)
            .didBeginEditing { _ in events.append("properties-begin") }
            .onUnFocus { _ in events.append("unfocus") }
            .didEndEditing { _ in events.append("properties-end") }
        _ = host([field])

        field.focus()
        XCTAssertEqual(events, ["focus", "outside-begin", "properties-begin"])
        events.removeAll()
        field.dropFocus()
        XCTAssertEqual(events, ["unfocus", "outside-end", "properties-end"])

        var returned = 0
        field.shouldReturn { returned += 1 }
        field.return()
        XCTAssertEqual(returned, 1)
    }

    func testIOSNextResponderSuccessAbsentAndRejected() {
        let current = CountingUTextField().tag(100)
        let next = CountingUTextField().tag(101)
        _ = host([current, next])
        current.focus()
        current.resetResignCounters()
        next.resetResignCounters()
        XCTAssertEqual(CountingUTextField.nativeBecomeTransitionDepth, 0)
        current.focusToNextResponderOrResign()
        XCTAssertTrue(next.isFirstResponder)
        XCTAssertEqual(next.becomeRequests, 1)
        XCTAssertFalse(current.isFirstResponder)
        XCTAssertEqual(current.explicitFallbackResignRequests, 0)
        print("G2B-FOCUS-IOS SUCCESS-LEG nativeInternalResignRequests=\(current.nativeInternalResignRequests) explicitFallbackResignRequests=\(current.explicitFallbackResignRequests) totalResignRequests=\(current.resignRequests)")

        let terminal = CountingUTextField().tag(200)
        _ = host([terminal])
        terminal.focus()
        terminal.resetResignCounters()
        XCTAssertEqual(CountingUTextField.nativeBecomeTransitionDepth, 0)
        terminal.focusToNextResponderOrResign()
        XCTAssertFalse(terminal.isFirstResponder)
        XCTAssertEqual(terminal.resignRequests, 1)
        XCTAssertEqual(terminal.explicitFallbackResignRequests, 1)
        print("G2B-FOCUS-IOS ABSENT-LEG nativeInternalResignRequests=\(terminal.nativeInternalResignRequests) explicitFallbackResignRequests=\(terminal.explicitFallbackResignRequests) totalResignRequests=\(terminal.resignRequests)")

        let refusingCurrent = CountingUTextField().tag(300)
        let rejected = RejectingUTextField().tag(301)
        _ = host([refusingCurrent, rejected])
        refusingCurrent.focus()
        refusingCurrent.resetResignCounters()
        XCTAssertEqual(CountingUTextField.nativeBecomeTransitionDepth, 0)
        refusingCurrent.focusToNextResponderOrResign()
        XCTAssertFalse(refusingCurrent.isFirstResponder)
        XCTAssertFalse(rejected.isFirstResponder)
        XCTAssertEqual(rejected.becomeRequests, 1)
        XCTAssertEqual(refusingCurrent.resignRequests, 1)
        XCTAssertEqual(refusingCurrent.explicitFallbackResignRequests, 1)
        print("G2B-FOCUS-IOS REJECTED-LEG nativeInternalResignRequests=\(refusingCurrent.nativeInternalResignRequests) explicitFallbackResignRequests=\(refusingCurrent.explicitFallbackResignRequests) totalResignRequests=\(refusingCurrent.resignRequests)")
    }

    func testIOSFieldReturnToNextResponderAndSecureInheritance() {
        let field = UTextField().tag(400)
        let next = USecureTextField().tag(401)
        _ = host([field, next])
        field.shouldReturnToNextResponder().focus()
        field.return()
        XCTAssertTrue(next.isFirstResponder)

        let secureCurrent = USecureTextField().tag(450)
        let secureNext = UTextField().tag(451)
        _ = host([secureCurrent, secureNext])
        secureCurrent.shouldReturnToNextResponder().focus()
        secureCurrent.return()
        XCTAssertTrue(secureNext.isFirstResponder)

        let secureTerminal = USecureTextField().tag(460)
        _ = host([secureTerminal])
        secureTerminal.shouldReturnToNextResponder().focus()
        secureTerminal.return()
        XCTAssertFalse(secureTerminal.isFirstResponder)

        let secure = USecureTextField()
        _ = host([secure])
        secure.focus()
        XCTAssertTrue(secure.isFirstResponder)
        secure.dropFocus()
        XCTAssertFalse(secure.isFirstResponder)
    }

    func testIOSTextViewFocusCallbacksAndEndOverloads() {
        var events: [String] = []
        let textView = UTextView()
            .onFocus { _ in events.append("focus") }
            .onDidBeginEditing { events.append("begin-void") }
            .onDidBeginEditing { (_: UTextView) in events.append("begin-view") }
            .onUnFocus { _ in events.append("unfocus") }
            .onDidEndEditing { events.append("end-void") }
            .onDidEndEditing { (_: UTextView) in events.append("end-view") }
        _ = host([textView])

        textView.focus()
        XCTAssertTrue(textView.isFirstResponder)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(events, ["focus", "begin-void", "begin-view"])

        events.removeAll()
        textView.dropFocus()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(events, ["unfocus", "end-void", "end-view"])
        XCTAssertFalse(textView.isFirstResponder)
    }
}
#elseif os(macOS)
@MainActor
private final class DirectionAOutsideDelegateSpy: NSObject, @preconcurrency TextFieldDelegate {
    private(set) var events: [String] = []
    var onEvent: ((String) -> Void)?

    func textFieldDidBeginEditing(_ textField: UTextField) { events.append("outside-begin"); onEvent?("outside-begin") }
    func textFieldDidEndEditing(_ textField: UTextField) { events.append("outside-end"); onEvent?("outside-end") }
}

@MainActor
private final class DirectionAControlEndTrace: NSObject {
    private weak var field: UTextField?
    private(set) var events: [String] = []
    private(set) var sameControlReplacementEnds = 0
    private(set) var markerFreeEnds = 0

    init(_ field: UTextField) {
        self.field = field
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(recordEnd(_:)),
            name: NSControl.textDidEndEditingNotification,
            object: field
        )
    }

    @objc private func recordEnd(_ notification: Notification) {
        // Typed structural classification, independent of the production channel: the
        // replacement marker must be this exact control and the event must name a field editor.
        if let field,
           let replacing = notification.userInfo?["_NSFirstResponderReplacingFieldEditor"] as? NSObject,
           replacing === field,
           notification.userInfo?["NSFieldEditor"] is NSText {
            sameControlReplacementEnds += 1
        } else if notification.userInfo?["_NSFirstResponderReplacingFieldEditor"] == nil {
            markerFreeEnds += 1
        }
        let replacing = notification.userInfo?["_NSFirstResponderReplacingFieldEditor"].map { String(describing: $0) } ?? "<nil>"
        let notificationUserInfo = notification.userInfo.map { String(describing: $0) } ?? "<nil>"
        let editor = field?.currentEditor().map { NSStringFromClass(type(of: $0)) } ?? "<nil>"
        let firstResponder = field?.window?.firstResponder.map { NSStringFromClass(type(of: $0)) } ?? "<nil>"
        events.append("state=\(String(describing: field?.isFirstResponder)) editor=\(editor) first=\(firstResponder) replacing=\(replacing) userInfo=\(notificationUserInfo)")
    }
}

@MainActor
private final class FocusResidualCensus {
    private(set) var residualEntries = 0
    private var isOpen = false

    func open() {
        residualEntries = 0
        isOpen = true
    }

    func close() {
        isOpen = false
    }

    func recordBecomeFirstResponderEntry() {
        guard isOpen else { return }
        residualEntries += 1
    }
}

@MainActor
private final class CensusObservingTextField: UTextField {
    var residualCensus: FocusResidualCensus?

    override func becomeFirstResponder() -> Bool {
        residualCensus?.recordBecomeFirstResponderEntry()
        return super.becomeFirstResponder()
    }
}

@MainActor
private final class CensusObservingSecureTextField: USecureTextField {
    var residualCensus: FocusResidualCensus?

    override func becomeFirstResponder() -> Bool {
        residualCensus?.recordBecomeFirstResponderEntry()
        return super.becomeFirstResponder()
    }
}

@MainActor
private final class FocusRejectingWindow: NSWindow {
    var rejectedResponder: NSResponder?
    var firstResponderRequests: [NSResponder?] = []
    private var makeFirstResponderDepth = 0

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if makeFirstResponderDepth == 0 {
            firstResponderRequests.append(responder)
        }
        makeFirstResponderDepth += 1
        defer { makeFirstResponderDepth -= 1 }
        if let rejectedResponder, responder === rejectedResponder { return false }
        return super.makeFirstResponder(responder)
    }
}

@MainActor
final class PortableFocusResponderTests: XCTestCase {
    private var windows: [NSWindow] = []

    private func host(_ views: [NSView], rejecting rejected: NSResponder? = nil) -> FocusRejectingWindow {
        windows.forEach { $0.close() }
        windows.removeAll()
        let window = FocusRejectingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.rejectedResponder = rejected
        for (index, view) in views.enumerated() {
            view.frame = NSRect(x: 12, y: 12 + index * 44, width: 320, height: 32)
            window.contentView?.addSubview(view)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        windows.append(window)
        addTeardownBlock { @MainActor in
            window.close()
        }
        return window
    }

    private func sendReturn(to window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        )!
        NSApp.sendEvent(event)
        NSApp.updateWindows()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    private func sendCharacter(_ character: String, keyCode: UInt16, to window: NSWindow) {
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: character,
            charactersIgnoringModifiers: character,
            isARepeat: false,
            keyCode: keyCode
        )!
        NSApp.sendEvent(event)
        NSApp.updateWindows()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    private func keyEvent(modifiers: NSEvent.ModifierFlags, keyCode: UInt16) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    private func commandResult(_ field: UTextField) -> Bool {
        guard let delegate = field.delegate else {
            XCTFail("UTextField must install its native text-editing delegate")
            return false
        }
        field.focus()
        guard let editor = field.currentEditor() as? NSTextView else {
            XCTFail("UTextField delegate must expose AppKit command handling")
            return false
        }
        return delegate.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) ?? false
    }

    func testMacFieldFocusAndReleaseUseWindowResponderEngine() {
        let field = UTextField()
        var focusCount = 0
        var unfocusCount = 0
        var releasedEditor: NSText?
        field.onFocus { _ in focusCount += 1 }
            .onUnFocus { _ in
                unfocusCount += 1
                XCTAssertFalse(field.isFirstResponder, "T03: Ultra focus state is already false inside onUnFocus")
                XCTAssertNil(field.currentEditor(), "T03: the native editor is released before onUnFocus")
                XCTAssertFalse(field.window?.firstResponder === field, "T03: the window does not hold the released control inside onUnFocus")
                XCTAssertFalse(field.window?.firstResponder === releasedEditor, "T03: the released field editor is no longer first responder inside onUnFocus")
            }
        let window = host([field])
        XCTAssertTrue(field.focus() === field)
        XCTAssertTrue(window.firstResponder === field.currentEditor())
        XCTAssertTrue(field.isFirstResponder, "O08: focus without editing is a valid acquired state")
        XCTAssertEqual(focusCount, 1, "O08/C3: focus without editing publishes onFocus once")
        releasedEditor = field.currentEditor()
        XCTAssertNotNil(releasedEditor, "T03 non-vacuity: focus without character entry installed a native editor")
        XCTAssertTrue(field.dropFocus() === field)
        XCTAssertFalse(window.firstResponder === field.currentEditor())
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertEqual(unfocusCount, 1, "O08: releasing focus without editing publishes onUnFocus once")
    }

    func testMacNextResponderSuccessAbsentAndRejected() {
        let current = UTextField().tag(100)
        let next = UTextField().tag(101)
        let window = host([current, next])
        current.focus()
        window.firstResponderRequests.removeAll()
        current.focusToNextResponderOrResign()
        XCTAssertTrue(window.firstResponder === next.currentEditor())
        XCTAssertEqual(window.firstResponderRequests.count, 1)
        XCTAssertTrue(window.firstResponderRequests[0] === next)

        let terminal = UTextField().tag(200)
        let absentWindow = host([terminal])
        terminal.focus()
        absentWindow.firstResponderRequests.removeAll()
        terminal.focusToNextResponderOrResign()
        XCTAssertFalse(absentWindow.firstResponder === terminal.currentEditor())
        XCTAssertEqual(absentWindow.firstResponderRequests.count, 1)
        XCTAssertNil(absentWindow.firstResponderRequests[0])

        let refusingCurrent = UTextField().tag(300)
        let rejectedNext = UTextField().tag(301)
        let rejectingWindow = host([refusingCurrent, rejectedNext], rejecting: rejectedNext)
        refusingCurrent.focus()
        rejectingWindow.firstResponderRequests.removeAll()
        refusingCurrent.focusToNextResponderOrResign()
        XCTAssertEqual(rejectingWindow.firstResponderRequests.count, 2)
        XCTAssertTrue(rejectingWindow.firstResponderRequests[0] === rejectedNext)
        XCTAssertNil(rejectingWindow.firstResponderRequests[1])
        XCTAssertFalse(rejectingWindow.firstResponder === refusingCurrent.currentEditor())
    }

    func testMacReturnR01VoidOnly() {
        let field = UTextField()
        _ = host([field])
        var calls = 0
        var plainCalls = 0
        field.shouldReturn { calls += 1 }.onNewLineAction { plainCalls += 1 }
        XCTAssertFalse(commandResult(field))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(plainCalls, 0)
    }

    func testMacReturnR02BoolTrueAndR03BoolFalse() {
        let trueField = UTextField()
        _ = host([trueField])
        var trueCalls = 0
        trueField.shouldReturn { _ in trueCalls += 1; return true }
        XCTAssertFalse(commandResult(trueField))
        XCTAssertEqual(trueCalls, 1)

        let falseField = UTextField()
        let falseWindow = host([falseField])
        var falseCalls = 0
        var actions = 0
        falseField.onAction { _ in actions += 1 }
            .shouldReturn { _ in falseCalls += 1; return false }
            .focus()
        sendReturn(to: falseWindow)
        XCTAssertEqual(falseCalls, 1)
        XCTAssertEqual(actions, 0)
    }

    func testMacReturnR04VoidThenBoolOrderAndR07PlainNewlinePrecedence() {
        let field = UTextField()
        _ = host([field])
        var events: [String] = []
        field.shouldReturn { events.append("void") }
            .shouldReturn { _ in events.append("bool"); return true }
            .onNewLineAction { events.append("plain") }
        XCTAssertFalse(commandResult(field))
        XCTAssertEqual(events, ["void", "bool"])
    }

    func testMacReturnR05NextResponderConsumesOnce() {
        let field = UTextField().tag(500)
        let next = UTextField().tag(501)
        let window = host([field, next])
        var plainCalls = 0
        var actions = 0
        field.onAction { _ in actions += 1 }
            .onNewLineAction { plainCalls += 1 }
            .shouldReturnToNextResponder()
            .focus()
        window.firstResponderRequests.removeAll()
        sendReturn(to: window)
        XCTAssertTrue(window.firstResponder === next.currentEditor())
        XCTAssertEqual(window.firstResponderRequests.count, 1)
        XCTAssertTrue(window.firstResponderRequests[0] === next)
        XCTAssertEqual(plainCalls, 0)
        XCTAssertEqual(actions, 0)
    }

    func testMacReturnR06HostedNativeTargetActionCountMatchesPreimage() {
        let field = UTextField()
        let window = host([field])
        var actions = 0
        field.onAction { _ in actions += 1 }
            .shouldReturn { _ in true }
            .focus()
        sendReturn(to: window)
        XCTAssertEqual(actions, 1, "The pre-mutation AppKit host emitted exactly one native target/action for public true.")
    }

    func testMacReturnR08LegacyNewlineAndR09ModifierHandlers() {
        let field = UTextField()
        _ = host([field])
        var plain = 0
        var command = 0
        var option = 0
        var shift = 0
        field.onNewLineAction { plain += 1 }
            .onCmdEnterAction { command += 1; return true }
            .onOptionEnterAction { option += 1; return true }
            .onShiftEnterAction { shift += 1; return true }
            .focus()

        XCTAssertTrue(commandResult(field))
        XCTAssertEqual(plain, 1)
        XCTAssertFalse(field._handleTextCommand(NSSelectorFromString("noop:"), event: keyEvent(modifiers: .command, keyCode: 36)))
        XCTAssertFalse(field._handleTextCommand(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), event: keyEvent(modifiers: .option, keyCode: 36)))
        XCTAssertTrue(field._handleTextCommand(#selector(NSResponder.insertNewline(_:)), event: keyEvent(modifiers: .shift, keyCode: 36)))
        XCTAssertEqual(command, 1)
        XCTAssertEqual(option, 1)
        XCTAssertEqual(shift, 1)
    }

    func testMacReturnR10LastWriterPolicy() {
        let first = UTextField().tag(600)
        let firstNext = UTextField().tag(601)
        let firstWindow = host([first, firstNext])
        var firstBoolCalls = 0
        first.shouldReturnToNextResponder()
            .shouldReturn { _ in firstBoolCalls += 1; return false }
            .focus()
        XCTAssertTrue(commandResult(first))
        XCTAssertEqual(firstBoolCalls, 1)
        XCTAssertFalse(firstWindow.firstResponder === firstNext.currentEditor())

        let second = UTextField().tag(700)
        let secondNext = UTextField().tag(701)
        let secondWindow = host([second, secondNext])
        var secondBoolCalls = 0
        second.shouldReturn { _ in secondBoolCalls += 1; return false }
            .shouldReturnToNextResponder()
            .focus()
        XCTAssertTrue(commandResult(second))
        XCTAssertEqual(secondBoolCalls, 0)
        XCTAssertTrue(secondWindow.firstResponder === secondNext.currentEditor())
    }

    func testMacSecureFieldInheritsFocusAndReturnSurface() {
        let secure = USecureTextField()
        XCTAssertTrue(secure.focus() === secure)
        XCTAssertTrue(secure.dropFocus() === secure)
        XCTAssertTrue(secure.onFocus { _ in } === secure)
        XCTAssertTrue(secure.onUnFocus { _ in } === secure)
        XCTAssertTrue(secure.shouldReturnToNextResponder() === secure)
        XCTAssertTrue(secure.shouldReturn { _ in true } === secure)
    }

    func testMacOrdinaryFieldRemainsNonSecureWithSecureNativeAncestry() {
        let field = UTextField()
        field.isEditable = true
        field.isSelectable = true
        let nativeTextField: NSTextField = field
        XCTAssertTrue(nativeTextField === field, "O01: UTextField remains assignable to NSTextField")
        XCTAssertTrue(field.isKind(of: NSSecureTextField.self), "Direction A runtime identity is intentionally true")
        XCTAssertTrue(field.isKind(of: NSTextField.self))
        XCTAssertTrue(field.cell is NSTextFieldCell, "O02: ordinary cell remains NSTextFieldCell-compatible")
        XCTAssertFalse(field.cell is NSSecureTextFieldCell, "O03/O15: ordinary cell must not be secure")

        var focusCount = 0
        var unfocusCount = 0
        var editingBeginCount = 0
        var editingChangeCount = 0
        var editingEndCount = 0
        var didBeginCount = 0
        var didEndCount = 0
        var releasedEditor: NSText?
        var lifecycleEvents: [String] = []
        var transitionEvents: [String] = []
        let outside = DirectionAOutsideDelegateSpy()
        outside.onEvent = { transitionEvents.append($0) }
        field.onFocus { _ in focusCount += 1; transitionEvents.append("on-focus") }
            .onUnFocus { _ in
                unfocusCount += 1
                transitionEvents.append("on-unfocus")
                XCTAssertFalse(field.isFirstResponder, "T01: Ultra focus state is already false inside onUnFocus")
                XCTAssertNil(field.currentEditor(), "T01: the native editor is released before onUnFocus")
                XCTAssertFalse(field.window?.firstResponder === field, "T01: the window does not hold the released control inside onUnFocus")
                XCTAssertFalse(field.window?.firstResponder === releasedEditor, "T01: the released field editor is no longer first responder inside onUnFocus")
            }
            .editingDidBegin { _ in editingBeginCount += 1; lifecycleEvents.append("editing-begin"); transitionEvents.append("editing-begin") }
            .editingChanged { _ in editingChangeCount += 1; transitionEvents.append("editing-change") }
            .editingDidEnd { _ in editingEndCount += 1; transitionEvents.append("editing-end") }
            .didBeginEditing { _ in didBeginCount += 1; lifecycleEvents.append("did-begin"); transitionEvents.append("did-begin") }
            .didEndEditing { _ in didEndCount += 1; transitionEvents.append("did-end") }
            .delegate(outside)

        let window = host([field])
        let endTrace = DirectionAControlEndTrace(field)
        addTeardownBlock { NotificationCenter.default.removeObserver(endTrace) }
        XCTAssertTrue(field.focus() === field)
        XCTAssertTrue(field.isFirstResponder, "O08: native focus state is active")
        XCTAssertTrue(window.firstResponder === field.currentEditor())
        guard let editor = field.currentEditor() as? NSTextView else {
            XCTFail("O04: ordinary UTextField must host an NSTextView field editor")
            return
        }
        let editorClass = NSStringFromClass(type(of: editor))
        XCTAssertFalse(editorClass.contains("NSSecureTextView"), "O04/O15: ordinary editor must be non-secure")
        XCTAssertTrue(editor.delegate === field, "ordinary field editor remains owned by the same native control")

        sendCharacter("x", keyCode: 7, to: window)
        XCTAssertEqual(editor.string, "x", "O05: ordinary editor displays unmasked text")
        XCTAssertEqual(field.stringValue, "x", "O06: control stringValue is authoritative during native editing")
        XCTAssertEqual(field.attributedStringValue.string, "x")
        XCTAssertEqual((field.cell as? NSTextFieldCell)?.stringValue, "x")
        print("C03 ordinary after edit transitions=\(transitionEvents) native-end-notifications=\(endTrace.events)")
        XCTAssertEqual(editingBeginCount, 1, "O07: begin callback once")
        XCTAssertEqual(didBeginCount, 1, "O07: property begin callback once")
        XCTAssertEqual(editingChangeCount, 1, "O07: one native character produces one change callback")
        XCTAssertEqual(outside.events, ["outside-begin"], "O07: native outside-delegate begin delivery")
        XCTAssertEqual(lifecycleEvents, ["editing-begin", "did-begin"], "owned begin callback order is preserved")
        XCTAssertEqual(focusCount, 1, "O08: one native focus transition produces one callback")

        releasedEditor = editor
        XCTAssertNotNil(releasedEditor, "T01 non-vacuity: the ordinary session held a native editor before release")
        XCTAssertTrue(field.dropFocus() === field)
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertFalse(window.firstResponder === editor)
        XCTAssertNil(field.currentEditor())
        XCTAssertEqual(unfocusCount, 1, "O08: one native release produces one callback")
        XCTAssertEqual(editingEndCount, 1, "O07: editing-end lifecycle callback once")
        XCTAssertEqual(outside.events, ["outside-begin", "outside-end"], "O07: one begin and one genuine end for one genuine editing session")
        XCTAssertEqual(didEndCount, 1, "O07: the property end callback fires once per genuine session")
        XCTAssertEqual(endTrace.sameControlReplacementEnds, 1, "C1/C2: AppKit's same-control field-editor replacement end was observed and filtered from both semantic end planes")
        XCTAssertEqual(endTrace.markerFreeEnds, 1, "C1: the genuine marker-free release was delivered")
        print("C03 ordinary after release transitions=\(transitionEvents) native-end-notifications=\(endTrace.events)")
    }

    func testMacSecureFieldUsesRealSecureEditorAndSameControlDelegate() {
        let secure = USecureTextField()
        secure.stringValue = ""
        let ultraBase: UTextField = secure
        let nativeTextField: NSTextField = secure
        XCTAssertTrue(ultraBase === secure, "S11: secure field remains a UTextField")
        XCTAssertTrue(nativeTextField === secure, "S12: secure field remains an NSTextField")
        XCTAssertTrue(secure.isKind(of: NSSecureTextField.self), "S12: secure control has real NSSecureTextField ancestry")
        XCTAssertTrue(secure.cell is NSSecureTextFieldCell, "S15: secure cell remains native secure-cell-compatible")

        var focusCount = 0
        var unfocusCount = 0
        var editingBeginCount = 0
        var editingChangeCount = 0
        var editingEndCount = 0
        var releasedEditor: NSText?
        var transitionEvents: [String] = []
        let outside = DirectionAOutsideDelegateSpy()
        outside.onEvent = { transitionEvents.append($0) }
        secure.onFocus { _ in focusCount += 1; transitionEvents.append("on-focus") }
            .onUnFocus { _ in
                unfocusCount += 1
                transitionEvents.append("on-unfocus")
                XCTAssertFalse(secure.isFirstResponder, "T02: Ultra secure focus state is already false inside onUnFocus")
                XCTAssertNil(secure.currentEditor(), "T02: the native secure editor is released before onUnFocus")
                XCTAssertFalse(secure.window?.firstResponder === secure, "T02: the window does not hold the released secure control inside onUnFocus")
                XCTAssertFalse(secure.window?.firstResponder === releasedEditor, "T02: the released secure field editor is no longer first responder inside onUnFocus")
            }
            .editingDidBegin { _ in editingBeginCount += 1; transitionEvents.append("editing-begin") }
            .editingChanged { _ in editingChangeCount += 1; transitionEvents.append("editing-change") }
            .editingDidEnd { _ in editingEndCount += 1; transitionEvents.append("editing-end") }
            .delegate(outside)

        let window = host([secure])
        let endTrace = DirectionAControlEndTrace(secure)
        addTeardownBlock { NotificationCenter.default.removeObserver(endTrace) }
        XCTAssertTrue(secure.focus() === secure, "S01: focus returns the real secure receiver")
        XCTAssertTrue(secure.isFirstResponder)
        guard let editor = secure.currentEditor() as? NSTextView else {
            XCTFail("S01/S14: hosted secure focus must install a native field editor")
            return
        }
        XCTAssertTrue(window.firstResponder === editor)
        let editorClass = NSStringFromClass(type(of: editor))
        XCTAssertTrue(editorClass.contains("NSSecureTextView"), "S14: editor must be AppKit's native secure field editor")
        XCTAssertTrue(editor.delegate === secure, "S13/S16: secure editor delegate is the same USecureTextField object; no proxy")

        sendCharacter("s", keyCode: 1, to: window)
        XCTAssertEqual(secure.stringValue, "s", "S02: native AppKit editing updates the real secure control value")
        XCTAssertEqual((secure.cell as? NSSecureTextFieldCell)?.stringValue, "s")
        XCTAssertTrue(secure.cell is NSSecureTextFieldCell, "S02/S15: secure cell remains active through editing")
        print("C03 secure after edit transitions=\(transitionEvents) native-end-notifications=\(endTrace.events)")
        XCTAssertEqual(focusCount, 1, "S01: focus callback once")
        XCTAssertEqual(editingBeginCount, 1, "S02: begin callback once")
        XCTAssertEqual(editingChangeCount, 1, "S02: one character produces one native change callback")
        XCTAssertEqual(outside.events, ["outside-begin"], "S02/S17: callback plane is delivered through the real control")

        releasedEditor = editor
        XCTAssertNotNil(releasedEditor, "T02 non-vacuity: the secure session held AppKit's native secure editor before release")
        XCTAssertTrue(secure.dropFocus() === secure, "S03: release returns the real secure receiver")
        XCTAssertFalse(secure.isFirstResponder)
        XCTAssertNil(secure.currentEditor(), "S03: native editor is released")
        XCTAssertEqual(unfocusCount, 1, "S03: onUnFocus once")
        XCTAssertEqual(editingEndCount, 1, "S03: end lifecycle callback once")
        XCTAssertEqual(outside.events, ["outside-begin", "outside-end"], "S03/S17: one begin and one genuine end delivered through the real secure control")
        XCTAssertEqual(endTrace.sameControlReplacementEnds, 1, "C1/C2: the secure same-control replacement end was observed and filtered from both semantic end planes")
        XCTAssertEqual(endTrace.markerFreeEnds, 1, "C1: the secure genuine marker-free release was delivered")
        print("C03 secure after release transitions=\(transitionEvents) native-end-notifications=\(endTrace.events)")
    }

    func testMacReentrantDropInsideOnFocusCancelsOrdinaryAcquisition() {
        let census = FocusResidualCensus()
        let field = CensusObservingTextField()
        field.residualCensus = census
        var focusCount = 0
        var unfocusCount = 0
        var editingEndCount = 0
        var didEndCount = 0
        var editorDuringAcquisition: NSText?
        var assertsInitialRelease = true
        var cancelsFirstAcquisition = true
        let outside = DirectionAOutsideDelegateSpy()
        field.onFocus { [weak field] acquired in
            focusCount += 1
            guard cancelsFirstAcquisition else { return }
            cancelsFirstAcquisition = false
            editorDuringAcquisition = acquired.currentEditor()
            census.open()
            field?.dropFocus()
        }
            .onUnFocus { _ in
                unfocusCount += 1
                guard assertsInitialRelease else { return }
                assertsInitialRelease = false
                XCTAssertFalse(field.isFirstResponder, "T04/T06: Ultra focus state is already false inside the initial cancellation onUnFocus")
                XCTAssertNil(field.currentEditor(), "T04/T06: the native editor is released before the initial cancellation onUnFocus")
                XCTAssertFalse(field.window?.firstResponder === field, "T04/T06: the window does not hold the cancelled control inside onUnFocus")
                XCTAssertFalse(field.window?.firstResponder === editorDuringAcquisition, "T04/T06: the editor installed by the cancelled acquisition is no longer first responder inside onUnFocus")
            }
            .editingDidEnd { _ in editingEndCount += 1 }
            .didEndEditing { _ in didEndCount += 1 }
            .delegate(outside)

        let window = host([field])
        XCTAssertTrue(field.focus() === field, "C4: focus returns the field even when the acquisition is cancelled")
        XCTAssertNotNil(editorDuringAcquisition, "C4 non-vacuity: the cancelled acquisition really installed a native field editor")
        XCTAssertFalse(field.isFirstResponder, "C4: the cancelled acquisition ends Ultra unfocused")
        XCTAssertNil(field.currentEditor(), "C4: the cancelled acquisition leaves no native editor")
        XCTAssertFalse(window.firstResponder === field, "C4: the window does not hold the cancelled control")
        XCTAssertFalse(window.firstResponder === editorDuringAcquisition, "C4: the window does not hold the editor this acquisition installed")
        XCTAssertEqual(focusCount, 1, "C4: exactly one onFocus for the cancelled acquisition")
        XCTAssertEqual(unfocusCount, 1, "C4: exactly one onUnFocus for the cancelled acquisition")
        XCTAssertEqual(editingEndCount, 1, "C4: the cancelled acquisition publishes one semantic editing end")
        XCTAssertEqual(didEndCount, 1, "C4: the cancelled acquisition forwards one property end")
        XCTAssertEqual(outside.events, ["outside-end"], "C4: the cancelled acquisition forwards one outside-delegate end")
        XCTAssertEqual(census.residualEntries, 1, "R-A: the ordinary focus() cancellation has exactly one residual native becomeFirstResponder entry")
        census.close()

        XCTAssertTrue(field.focus() === field, "C4: a later legitimate acquisition still succeeds")
        XCTAssertTrue(field.isFirstResponder, "C4: cancellation is not sticky")
        XCTAssertTrue(window.firstResponder === field.currentEditor())
        XCTAssertEqual(focusCount, 2, "C4: the later legitimate acquisition publishes its own onFocus")
        XCTAssertTrue(field.dropFocus() === field)
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertEqual(unfocusCount, 2, "C4: the later legitimate release unfocuses once")
        XCTAssertEqual(editingEndCount, 2, "C4: the later legitimate release publishes its own semantic editing end")
        XCTAssertEqual(didEndCount, 2, "C4: the later legitimate release forwards its own property end")
    }

    func testMacReentrantDropInsideOnFocusCancelsSecureAcquisition() {
        let census = FocusResidualCensus()
        let secure = CensusObservingSecureTextField()
        secure.residualCensus = census
        var focusCount = 0
        var unfocusCount = 0
        var editingEndCount = 0
        var didEndCount = 0
        var editorDuringAcquisition: NSText?
        var assertsInitialRelease = true
        var cancelsFirstAcquisition = true
        let outside = DirectionAOutsideDelegateSpy()
        secure.onFocus { [weak secure] acquired in
            focusCount += 1
            guard cancelsFirstAcquisition else { return }
            cancelsFirstAcquisition = false
            editorDuringAcquisition = acquired.currentEditor()
            census.open()
            secure?.dropFocus()
        }
            .onUnFocus { _ in
                unfocusCount += 1
                guard assertsInitialRelease else { return }
                assertsInitialRelease = false
                XCTAssertFalse(secure.isFirstResponder, "T05: Ultra secure focus state is already false inside the initial cancellation onUnFocus")
                XCTAssertNil(secure.currentEditor(), "T05: the native secure editor is released before the initial cancellation onUnFocus")
                XCTAssertFalse(secure.window?.firstResponder === secure, "T05: the window does not hold the cancelled secure control inside onUnFocus")
                XCTAssertFalse(secure.window?.firstResponder === editorDuringAcquisition, "T05: the secure editor installed by the cancelled acquisition is no longer first responder inside onUnFocus")
            }
            .editingDidEnd { _ in editingEndCount += 1 }
            .didEndEditing { _ in didEndCount += 1 }
            .delegate(outside)

        let window = host([secure])
        XCTAssertTrue(secure.focus() === secure, "C4: the secure receiver is returned even when cancelled")
        XCTAssertNotNil(editorDuringAcquisition, "C4 non-vacuity: the cancelled secure acquisition really installed a native secure editor")
        XCTAssertTrue(editorDuringAcquisition.map { NSStringFromClass(type(of: $0)).contains("NSSecureTextView") } ?? false, "S14/C4: the editor installed by the cancelled acquisition was AppKit's native secure editor")
        XCTAssertFalse(secure.isFirstResponder, "C4: the cancelled secure acquisition ends Ultra unfocused")
        XCTAssertNil(secure.currentEditor(), "C4: the cancelled secure acquisition releases the native secure editor")
        XCTAssertFalse(window.firstResponder === secure, "C4: the window does not hold the cancelled secure control")
        XCTAssertFalse(window.firstResponder === editorDuringAcquisition, "C4: the window does not hold the secure editor this acquisition installed")
        XCTAssertEqual(focusCount, 1, "C4: exactly one secure onFocus for the cancelled acquisition")
        XCTAssertEqual(unfocusCount, 1, "C4: exactly one secure onUnFocus for the cancelled acquisition")
        XCTAssertEqual(editingEndCount, 1, "C4: the cancelled secure acquisition publishes one semantic editing end")
        XCTAssertEqual(didEndCount, 1, "C4: the cancelled secure acquisition forwards one property end")
        XCTAssertEqual(outside.events, ["outside-end"], "C4: the cancelled secure acquisition forwards one outside-delegate end")
        XCTAssertEqual(census.residualEntries, 1, "R-B: the secure focus() cancellation has exactly one residual native becomeFirstResponder entry")
        census.close()

        XCTAssertTrue(secure.focus() === secure)
        XCTAssertTrue(secure.isFirstResponder, "C4: secure cancellation is not sticky")
        guard let editor = secure.currentEditor() as? NSTextView else {
            XCTFail("S14: the later legitimate secure acquisition installs the native secure editor")
            return
        }
        XCTAssertTrue(NSStringFromClass(type(of: editor)).contains("NSSecureTextView"), "S14: native secure editor identity is preserved after cancellation")
        XCTAssertEqual(focusCount, 2, "C4: the later legitimate secure acquisition publishes its own onFocus")
        XCTAssertTrue(secure.dropFocus() === secure)
        XCTAssertFalse(secure.isFirstResponder)
        XCTAssertEqual(unfocusCount, 2, "C4: the later legitimate secure release unfocuses once")
        XCTAssertEqual(editingEndCount, 2, "C4: the later legitimate secure release publishes its own semantic editing end")
        XCTAssertEqual(didEndCount, 2, "C4: the later legitimate secure release forwards its own property end")
    }

    func testMacNativeWindowAcquisitionCancellationKeepsOneResidualEntry() {
        let census = FocusResidualCensus()
        let field = CensusObservingTextField()
        field.residualCensus = census
        var focusCount = 0
        var unfocusCount = 0
        var editingEndCount = 0
        var didEndCount = 0
        var editorDuringAcquisition: NSText?
        var assertsInitialRelease = true
        var cancelsFirstAcquisition = true
        let outside = DirectionAOutsideDelegateSpy()
        field.onFocus { [weak field] acquired in
            focusCount += 1
            guard cancelsFirstAcquisition else { return }
            cancelsFirstAcquisition = false
            editorDuringAcquisition = acquired.currentEditor()
            census.open()
            field?.dropFocus()
        }
            .onUnFocus { _ in
                unfocusCount += 1
                guard assertsInitialRelease else { return }
                assertsInitialRelease = false
                XCTAssertFalse(field.isFirstResponder, "T04/T06: Ultra focus state is already false inside the initial cancellation onUnFocus")
                XCTAssertNil(field.currentEditor(), "T04/T06: the native editor is released before the initial cancellation onUnFocus")
                XCTAssertFalse(field.window?.firstResponder === field, "T04/T06: the window does not hold the cancelled control inside onUnFocus")
                XCTAssertFalse(field.window?.firstResponder === editorDuringAcquisition, "T04/T06: the editor installed by the cancelled acquisition is no longer first responder inside onUnFocus")
            }
            .editingDidEnd { _ in editingEndCount += 1 }
            .didEndEditing { _ in didEndCount += 1 }
            .delegate(outside)

        let window = host([field])
        XCTAssertTrue(window.makeFirstResponder(field), "R-C: the hosted window natively accepts the field without UTextField.focus() as the initiating API")
        XCTAssertNotNil(editorDuringAcquisition, "R-C non-vacuity: the native acquisition really installed a field editor")
        XCTAssertFalse(field.isFirstResponder, "R-C: the cancelled native acquisition ends Ultra unfocused")
        XCTAssertNil(field.currentEditor(), "R-C: the cancelled native acquisition leaves no native editor")
        XCTAssertFalse(window.firstResponder === field, "R-C: the window does not hold the cancelled control")
        XCTAssertFalse(window.firstResponder === editorDuringAcquisition, "R-C: the window does not hold the editor this acquisition installed")
        XCTAssertEqual(focusCount, 1, "R-C: exactly one onFocus for the cancelled native acquisition")
        XCTAssertEqual(unfocusCount, 1, "R-C: exactly one onUnFocus for the cancelled native acquisition")
        XCTAssertEqual(editingEndCount, 1, "R-C: the cancelled native acquisition publishes one semantic editing end")
        XCTAssertEqual(didEndCount, 1, "R-C: the cancelled native acquisition forwards one property end")
        XCTAssertEqual(outside.events, ["outside-end"], "R-C: the cancelled native acquisition forwards one outside-delegate end")
        XCTAssertEqual(census.residualEntries, 1, "R-C: the direct/native window cancellation has exactly one residual native becomeFirstResponder entry")
        census.close()

        XCTAssertTrue(window.makeFirstResponder(field), "R-C: a later legitimate native acquisition still succeeds")
        XCTAssertTrue(field.isFirstResponder, "R-C: cancellation is not sticky for the native acquisition route")
        XCTAssertTrue(window.firstResponder === field.currentEditor())
        XCTAssertEqual(focusCount, 2, "R-C: the later legitimate native acquisition publishes its own onFocus")
        XCTAssertTrue(field.dropFocus() === field)
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertEqual(unfocusCount, 2, "R-C: the later legitimate native release unfocuses once")
        XCTAssertEqual(editingEndCount, 2, "R-C: the later legitimate native release publishes its own semantic editing end")
        XCTAssertEqual(didEndCount, 2, "R-C: the later legitimate native release forwards its own property end")
    }

    func testMacSecureReturnAndNextResponderSemantics() {
        let trueSecure = USecureTextField()
        let trueWindow = host([trueSecure])
        var trueDecisionCount = 0
        var trueActionCount = 0
        var truePlainCount = 0
        trueSecure.onAction { _ in trueActionCount += 1 }
            .onNewLineAction { truePlainCount += 1 }
            .shouldReturn { _ in trueDecisionCount += 1; return true }
            .focus()
        sendReturn(to: trueWindow)
        XCTAssertEqual(trueDecisionCount, 1, "S04: public true decision once")
        XCTAssertEqual(trueActionCount, 1, "S04: native target/action count matches the accepted ordinary field path")
        XCTAssertEqual(truePlainCount, 0, "S04: shouldReturn owns ordinary Return")

        let falseSecure = USecureTextField()
        let falseWindow = host([falseSecure])
        var falseDecisionCount = 0
        var falseActionCount = 0
        var falsePlainCount = 0
        falseSecure.onAction { _ in falseActionCount += 1 }
            .onNewLineAction { falsePlainCount += 1 }
            .shouldReturn { _ in falseDecisionCount += 1; return false }
            .focus()
        sendReturn(to: falseWindow)
        XCTAssertEqual(falseDecisionCount, 1, "S05: public false decision once")
        XCTAssertEqual(falseActionCount, 0, "S05: consumed Return emits no target/action")
        XCTAssertEqual(falsePlainCount, 0, "S05: consumed Return suppresses plain newline handler")

        let secureCurrent = USecureTextField().tag(800)
        let ordinaryNext = UTextField().tag(801)
        let secureToOrdinaryWindow = host([secureCurrent, ordinaryNext])
        var secureUnfocusCount = 0
        secureCurrent.onUnFocus { _ in secureUnfocusCount += 1 }
            .shouldReturnToNextResponder()
            .focus()
        secureToOrdinaryWindow.firstResponderRequests.removeAll()
        sendReturn(to: secureToOrdinaryWindow)
        XCTAssertTrue(secureToOrdinaryWindow.firstResponder === ordinaryNext.currentEditor(), "S06: secure-to-ordinary transition succeeds")
        XCTAssertEqual(secureToOrdinaryWindow.firstResponderRequests.count, 1, "S06: exactly one transition request")
        XCTAssertTrue(secureToOrdinaryWindow.firstResponderRequests[0] === ordinaryNext)
        XCTAssertEqual(secureUnfocusCount, 1, "S06: outgoing secure focus releases once")

        let ordinaryCurrent = UTextField().tag(810)
        let secureNext = USecureTextField().tag(811)
        let ordinaryToSecureWindow = host([ordinaryCurrent, secureNext])
        ordinaryCurrent.shouldReturnToNextResponder().focus()
        ordinaryToSecureWindow.firstResponderRequests.removeAll()
        sendReturn(to: ordinaryToSecureWindow)
        XCTAssertTrue(ordinaryToSecureWindow.firstResponder === secureNext.currentEditor(), "S07: ordinary-to-secure transition activates the native secure editor")
        XCTAssertEqual(ordinaryToSecureWindow.firstResponderRequests.count, 1, "S07: exactly one transition request")
        XCTAssertTrue(ordinaryToSecureWindow.firstResponderRequests[0] === secureNext)
        XCTAssertTrue(secureNext.currentEditor() is NSTextView)
        XCTAssertTrue(secureNext.isKind(of: NSSecureTextField.self))

        let terminal = USecureTextField().tag(820)
        let terminalWindow = host([terminal])
        var terminalUnfocusCount = 0
        terminal.onUnFocus { _ in terminalUnfocusCount += 1 }
            .shouldReturnToNextResponder()
            .focus()
        terminalWindow.firstResponderRequests.removeAll()
        sendReturn(to: terminalWindow)
        XCTAssertFalse(terminal.isFirstResponder)
        XCTAssertNil(terminal.currentEditor())
        XCTAssertEqual(terminalWindow.firstResponderRequests.count, 1, "S08: terminal secure field resigns once")
        XCTAssertNil(terminalWindow.firstResponderRequests[0])
        XCTAssertEqual(terminalUnfocusCount, 1, "S08: terminal secure onUnFocus once")
    }

    func testMacTextViewFocusTargetsInnerTextViewAndPreservesCallbackOrder() {
        let view = UTextView()
        let window = host([view])
        var events: [String] = []
        view.onFocus { _ in events.append("focus") }
            .onDidBeginEditing { events.append("begin") }
            .onUnFocus { _ in events.append("unfocus") }
            .onDidEndEditing { events.append("end") }

        XCTAssertTrue(view.focus() === view)
        XCTAssertTrue(window.firstResponder === view.textView)
        sendCharacter("x", keyCode: 7, to: window)
        XCTAssertTrue(view.isFirstResponder)
        XCTAssertEqual(events, ["focus", "begin"])
        events.removeAll()
        view.dropFocus()
        XCTAssertFalse(view.isFirstResponder)
        XCTAssertEqual(events, ["unfocus", "end"])
        view.dropFocus()
        XCTAssertFalse(window.firstResponder === view.textView)
    }
}
#endif
#endif
#endif
