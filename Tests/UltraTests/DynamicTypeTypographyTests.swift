#if os(macOS) || os(iOS) || os(tvOS)
import Foundation
import XCTest

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@testable import Ultra

#if os(macOS) || os(iOS)
@MainActor
private func expectedFont(for style: UFontTextStyle, in text: UText) -> UFont {
    #if os(iOS)
    let nativeStyle: UIFont.TextStyle
    switch style {
    case .largeTitle: nativeStyle = .largeTitle
    case .title1: nativeStyle = .title1
    case .title2: nativeStyle = .title2
    case .title3: nativeStyle = .title3
    case .headline: nativeStyle = .headline
    case .subheadline: nativeStyle = .subheadline
    case .body: nativeStyle = .body
    case .callout: nativeStyle = .callout
    case .footnote: nativeStyle = .footnote
    case .caption1: nativeStyle = .caption1
    case .caption2: nativeStyle = .caption2
    }
    return UIFont.preferredFont(forTextStyle: nativeStyle, compatibleWith: text.traitCollection)
    #else
    if #available(macOS 11.0, *) {
        let nativeStyle: NSFont.TextStyle
        switch style {
        case .largeTitle: nativeStyle = .largeTitle
        case .title1: nativeStyle = .title1
        case .title2: nativeStyle = .title2
        case .title3: nativeStyle = .title3
        case .headline: nativeStyle = .headline
        case .subheadline: nativeStyle = .subheadline
        case .body: nativeStyle = .body
        case .callout: nativeStyle = .callout
        case .footnote: nativeStyle = .footnote
        case .caption1: nativeStyle = .caption1
        case .caption2: nativeStyle = .caption2
        }
        return NSFont.preferredFont(forTextStyle: nativeStyle, options: [:])
    }
    switch style {
    case .largeTitle, .title1, .title2, .title3, .headline:
        return .boldSystemFont(ofSize: NSFont.systemFontSize)
    case .subheadline:
        return .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
    case .body, .callout:
        return .systemFont(ofSize: NSFont.systemFontSize)
    case .footnote, .caption1, .caption2:
        return .systemFont(ofSize: NSFont.smallSystemFontSize)
    }
    #endif
}

@MainActor
private func assertFont(
    _ actual: UFont?,
    equals expected: UFont,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertEqual(actual?.fontName, expected.fontName, file: file, line: line)
    XCTAssertEqual(actual?.pointSize ?? .nan, expected.pointSize, accuracy: 0.001, file: file, line: line)
}
#endif

@MainActor
final class DynamicTypeTypographyTests: XCTestCase {
    #if os(macOS) || os(iOS)
    func testT01ScalarSemanticSetterReturnsSameUText() {
        let text = UText("Body")
        let result = text.font(.body)
        XCTAssertTrue(result === text)
    }

    func testT02StateSetterAppliesInitialWrappedValueImmediately() {
        let state = State<UFontTextStyle>(wrappedValue: .headline)
        let text = UText("Headline")
        let result = text.font(state)

        XCTAssertTrue(result === text)
        assertFont(text.font, equals: expectedFont(for: .headline, in: text))
    }

    func testT03StateSetterPropagatesFutureAssignmentsOneWay() {
        let state = State<UFontTextStyle>(wrappedValue: .body)
        let text = UText("Body")
        text.font(state)

        state.wrappedValue = .headline
        XCTAssertEqual(state.wrappedValue, .headline)
        assertFont(text.font, equals: expectedFont(for: .headline, in: text))

        text.font(v: UFont.systemFont(ofSize: 23))
        XCTAssertEqual(state.wrappedValue, .headline)
    }

    func testT04RepeatedStateRegistrationsAreAdditiveAndHolderOwnedWithoutRetainingUText() {
        let state = State<UFontTextStyle>(wrappedValue: .body)
        weak var weakText: UText?
        weak var weakTokenA: StateListener?
        weak var weakTokenB: StateListener?

        autoreleasepool {
            var text: UText? = UText("Body")
            weakText = text
            text?.font(state)
            text?.font(state)

            guard let liveText = text else {
                XCTFail("Expected a live UText")
                return
            }
            XCTAssertEqual(liveText._properties.stateBindingHolder.statesValues.heldListeners.count, 2)

            let tokens = Array(liveText._properties.stateBindingHolder.statesValues.heldListeners.values)
            XCTAssertEqual(tokens.count, 2)
            if tokens.count == 2 {
                weakTokenA = tokens[0]
                weakTokenB = tokens[1]
            }

            state.wrappedValue = .headline
            assertFont(liveText.font, equals: expectedFont(for: .headline, in: liveText))
            text = nil
        }

        XCTAssertNil(weakText)
        XCTAssertNil(weakTokenA)
        XCTAssertNil(weakTokenB)
        state.wrappedValue = .body
    }

    func testT05AllElevenStylesResolveThroughNativePlatformRoles() {
        let styles: [UFontTextStyle] = [
            .largeTitle, .title1, .title2, .title3, .headline, .subheadline,
            .body, .callout, .footnote, .caption1, .caption2,
        ]

        for style in styles {
            let text = UText("Style")
            text.font(style)
            assertFont(text.font, equals: expectedFont(for: style, in: text))
        }
    }

    func testT18ExplicitAttributedFontRunRemainsCallerOwned() {
        let explicitFont = UFont.systemFont(ofSize: 22)
        let attributed = NSAttributedString(string: "Explicit", attributes: [.font: explicitFont])
        let text = UText("Explicit")

        #if os(iOS)
        text.attributedText = attributed
        text.font(.body)
        let resultingFont = text.attributedText?.attribute(.font, at: 0, effectiveRange: nil) as? UFont
        #else
        text.attributedStringValue = attributed
        text.font(.body)
        let resultingFont = text.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? UFont
        #endif

        assertFont(resultingFont, equals: explicitFont)
    }
    #endif

    #if os(iOS)
    func testT06ScalarStyleUsesPreferredFontAndEnablesNativeScaling() {
        let text = UText("Body")
        let expected = UIFont.preferredFont(forTextStyle: .body, compatibleWith: text.traitCollection)

        XCTAssertTrue(text.font(.body) === text)
        assertFont(text.font, equals: expected)
        XCTAssertTrue(text.adjustsFontForContentSizeCategory)
    }

    func testT07LegacyFixedFontPreservesCallerOwnedAdjustsFlag() {
        let text = UText("Fixed")
        let exactFont = UIFont(name: "Courier", size: 19)!
        text.adjustsFontForContentSizeCategory = true

        text.font(v: exactFont)

        XCTAssertTrue(text.adjustsFontForContentSizeCategory)
        assertFont(text.font, equals: exactFont)
    }

    func testT08SemanticToFixedFontExitsUltraScalableMode() {
        let text = UText("Fixed")
        let exactFont = UIFont(name: "Courier", size: 20)!

        text.font(.body)
        XCTAssertTrue(text.adjustsFontForContentSizeCategory)
        text.font(v: exactFont)

        XCTAssertFalse(text.adjustsFontForContentSizeCategory)
        assertFont(text.font, equals: exactFont)

        text.adjustsFontForContentSizeCategory = true
        text.font(v: UIFont(name: "Courier", size: 21)!)
        XCTAssertTrue(text.adjustsFontForContentSizeCategory)
    }

    func testT09FontIdentifierRoutePreservesAndExitsTheNativeFlagCorrectly() {
        let text = UText("Fixed")
        let exactFont = UIFont(name: "Courier", size: 19)!
        text.adjustsFontForContentSizeCategory = true

        text.font(FontIdentifier("Courier"), 19)

        XCTAssertTrue(text.adjustsFontForContentSizeCategory)
        assertFont(text.font, equals: exactFont)

        text.font(.body)
        text.font(FontIdentifier("Courier"), 20)
        XCTAssertFalse(text.adjustsFontForContentSizeCategory)
        assertFont(text.font, equals: UIFont(name: "Courier", size: 20)!)
    }

    func testT10StateFixedFontPreservesLegacyFlagAndExitsSemanticMode() {
        let text = UText("Fixed")
        let initial = UIFont(name: "Courier", size: 18)!
        let updated = UIFont(name: "Courier", size: 19)!
        let fixedState = State<UFont>(wrappedValue: initial)
        text.adjustsFontForContentSizeCategory = true

        text.font(fixedState)
        XCTAssertTrue(text.adjustsFontForContentSizeCategory)
        assertFont(text.font, equals: initial)

        fixedState.wrappedValue = updated
        XCTAssertTrue(text.adjustsFontForContentSizeCategory)
        assertFont(text.font, equals: updated)

        text.font(.body)
        let postSemanticFixedState = State<UFont>(wrappedValue: initial)
        text.font(postSemanticFixedState)
        XCTAssertFalse(text.adjustsFontForContentSizeCategory)
        assertFont(text.font, equals: initial)
    }

    func testT11StateStyleUpdateRemainsInNativeScalableMode() {
        let state = State<UFontTextStyle>(wrappedValue: .body)
        let text = UText("State")
        text.font(state)

        state.wrappedValue = .headline

        XCTAssertTrue(text.adjustsFontForContentSizeCategory)
        assertFont(text.font, equals: expectedFont(for: .headline, in: text))
    }

    func testT12AndC04MountedLabelGrowsForAccessibilityContentSizeCategory() throws {
        guard #available(iOS 17.0, *) else {
            throw XCTSkip("UITraitOverrides is required for the live content-size mutation.")
        }

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 640))
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let text = UText("Dynamic Type should increase this native multiline label at accessibility sizes.")
            .font(.body)
            .multiline()
        host.view.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            text.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            text.topAnchor.constraint(equalTo: host.view.topAnchor),
        ])

        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        host.view.layoutIfNeeded()

        let initialFontSize = text.font.pointSize
        let initialIntrinsicHeight = text.intrinsicContentSize.height
        text.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        text.setNeedsLayout()
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        let updatedFontSize = text.font.pointSize
        let updatedIntrinsicHeight = text.intrinsicContentSize.height
        print(
            "C04 category=\(text.traitCollection.preferredContentSizeCategory.rawValue) " +
            "font=\(initialFontSize)->\(updatedFontSize) " +
            "intrinsicHeight=\(initialIntrinsicHeight)->\(updatedIntrinsicHeight)"
        )

        XCTAssertEqual(
            text.traitCollection.preferredContentSizeCategory,
            .accessibilityExtraExtraExtraLarge
        )
        XCTAssertGreaterThan(updatedFontSize, initialFontSize)
        XCTAssertGreaterThan(updatedIntrinsicHeight, initialIntrinsicHeight)
        XCTAssertFalse(text.clipsToBounds)
    }

    func testT13iOSDoesNotForceTextClipping() {
        XCTAssertFalse(UText("Body").clipsToBounds)
    }
    #endif

    #if os(macOS)
    func testT11StateStyleUpdateInvalidatesNativeTextLayout() {
        let state = State<UFontTextStyle>(wrappedValue: .body)
        let text = UText("State")
        text.font(state)
        text.needsLayout = false

        state.wrappedValue = .headline

        XCTAssertTrue(text.needsLayout)
        assertFont(text.font, equals: expectedFont(for: .headline, in: text))
    }

    func testT14PreferredFontAndIntrinsicSizeRemainNativeAndValid() throws {
        guard #available(macOS 11.0, *) else {
            throw XCTSkip("The native preferred-font assertion requires macOS 11 or later.")
        }
        let text = UText("Body")

        XCTAssertTrue(text.font(.body) === text)
        assertFont(
            text.font,
            equals: NSFont.preferredFont(forTextStyle: .body, options: [:])
        )
        XCTAssertGreaterThan(text.intrinsicContentSize.height, 0)
    }

    func testT15StateStyleInitialUpdateAndHolderOwnership() {
        let state = State<UFontTextStyle>(wrappedValue: .body)
        let text = UText("State")

        text.font(state)
        XCTAssertEqual(text._properties.stateBindingHolder.statesValues.heldListeners.count, 1)
        assertFont(text.font, equals: expectedFont(for: .body, in: text))

        text.needsLayout = false
        state.wrappedValue = .headline
        XCTAssertTrue(text.needsLayout)
        assertFont(text.font, equals: expectedFont(for: .headline, in: text))
    }

    func testT16FixedFontRemainsExactAppKitFont() {
        let exactFont = NSFont(name: "Menlo", size: 21)!
        let text = UText("Fixed")

        text.font(v: exactFont)

        assertFont(text.font, equals: exactFont)
        XCTAssertGreaterThanOrEqual(text.intrinsicContentSize.height, 0)
    }
    #endif

    #if os(tvOS)
    func testT13tvOSKeepsExistingTextClippingBehavior() {
        XCTAssertTrue(UText("Body").clipsToBounds)
    }
    #endif
}
#endif
