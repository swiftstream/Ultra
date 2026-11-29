#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class InlineDerivedStateBindingLifetimeTests: XCTestCase {
    func testViewHiddenRetainsInlineMappedStateAndReleasesItOnViewDeinit() {
        let source = State<Int>(wrappedValue: 0)
        weak var weakMapped: State<Bool>?
        weak var weakView: UView?

        autoreleasepool {
            var liveView: UView?

            autoreleasepool {
                let mapped = source.map { $0 > 0 }
                weakMapped = mapped

                let view = UView().hidden(mapped)
                liveView = view
                weakView = view

                XCTAssertFalse(view.isHidden)
            }

            XCTAssertNotNil(weakMapped)
            source.wrappedValue = 1
            XCTAssertEqual(liveView?.isHidden, true)

            liveView = nil
        }

        XCTAssertNil(weakView)
        XCTAssertNil(weakMapped)
    }

    func testUTextInitializerRetainsInlineMappedStateAndUsesTextableBindingRoute() {
        let source = State<Int>(wrappedValue: 0)
        weak var weakMapped: State<String>?
        weak var weakText: UText?
        var text: UText?

        autoreleasepool {
            let mapped = source.map { "value-\($0)" }
            weakMapped = mapped

            let liveText = UText(mapped)
            text = liveText
            weakText = liveText

            XCTAssertEqual(liveText._currentText, "value-0")
        }

        XCTAssertNotNil(weakMapped)
        source.wrappedValue = 1
        XCTAssertEqual(text?._currentText, "value-1")

        text = nil

        XCTAssertNil(weakText)
        XCTAssertNil(weakMapped)
    }
}
#endif
#endif
