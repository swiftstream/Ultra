#if os(macOS) || os(iOS)
import Foundation
import XCTest
import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
private final class AppleReadinessTypographyLandingHost {
    #if os(iOS)
    let window: UIWindow
    let controller: UIViewController

    init(root: UView, size: CGSize) {
        window = UIWindow(frame: CGRect(origin: .zero, size: size))
        controller = UIViewController()
        controller.view = root
        window.rootViewController = controller
        window.makeKeyAndVisible()
    }

    func settle() {
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
    }

    @available(iOS 17.0, *)
    func mutateContentSizeCategoryToAccessibilityXXXL() {
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        settle()
    }

    func teardown() {
        window.isHidden = true
        window.rootViewController = nil
    }
    #else
    let window: NSWindow

    init(root: UView, size: CGSize) {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = root
    }

    func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func teardown() {
        window.contentView = nil
    }
    #endif
}

@MainActor
final class AppleReadinessTypographyLandingPublicTests: XCTestCase {
    private let tolerance: CGFloat = 0.5

    // MARK: - Helpers

    private func consumerFixtureURL(file: StaticString = #filePath) -> URL {
        if let root = ProcessInfo.processInfo.environment["ULTRA_CANDIDATE_ROOT"] {
            return URL(fileURLWithPath: root)
                .appendingPathComponent("Tests/UltraTests/AppleReadinessTypographyLandingFixture.swift")
        }
        return URL(fileURLWithPath: String(describing: file))
            .deletingLastPathComponent()
            .appendingPathComponent("AppleReadinessTypographyLandingFixture.swift")
    }

    private func format(_ value: CGFloat) -> String {
        String(format: "%.3f", Double(value))
    }

    private func observe(_ key: String, _ value: String) {
        print("CA_OBS \(key)=\(value)")
    }

    #if os(macOS)
    private typealias BaselineProbe = NSLayoutGuide
    #else
    private typealias BaselineProbe = UILayoutGuide
    #endif

    private func makeProbes(
        in content: UView,
        title: UText,
        eyebrow: UText
    ) -> (title: BaselineProbe, eyebrow: BaselineProbe) {
        let titleProbe = BaselineProbe()
        let eyebrowProbe = BaselineProbe()
        content.addLayoutGuide(titleProbe)
        content.addLayoutGuide(eyebrowProbe)
        titleProbe.topAnchor.constraint(equalTo: title.firstBaselineAnchor).isActive = true
        eyebrowProbe.topAnchor.constraint(equalTo: eyebrow.firstBaselineAnchor).isActive = true
        return (titleProbe, eyebrowProbe)
    }

    private func probeY(_ probe: BaselineProbe) -> CGFloat {
        #if os(macOS)
        return probe.frame.origin.y
        #else
        return probe.layoutFrame.origin.y
        #endif
    }

    private func ultraBaselineConstraint(_ fixture: AppleReadinessTypographyLandingFixture) -> NSLayoutConstraint? {
        fixture.content.constraints.first {
            ($0.firstItem as? UText) === fixture.eyebrow
                && ($0.secondItem as? UText) === fixture.title
                && $0.firstAttribute == .firstBaseline
                && $0.secondAttribute == .firstBaseline
                && $0.relation == .equal
                && $0.multiplier == 1
                && $0.constant == 0
        }
    }

    private func assertExactBaselineConstraint(
        _ constraint: NSLayoutConstraint?,
        fixture: AppleReadinessTypographyLandingFixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let constraint = try XCTUnwrap(constraint, "Missing Ultra-generated firstBaseline constraint", file: file, line: line)
        XCTAssertTrue(constraint.isActive, "Baseline constraint is not active", file: file, line: line)
        XCTAssertTrue((constraint.firstItem as? UText) === fixture.eyebrow, file: file, line: line)
        XCTAssertTrue((constraint.secondItem as? UText) === fixture.title, file: file, line: line)
        XCTAssertEqual(constraint.firstAttribute, .firstBaseline, file: file, line: line)
        XCTAssertEqual(constraint.secondAttribute, .firstBaseline, file: file, line: line)
        XCTAssertEqual(constraint.relation, .equal, file: file, line: line)
        XCTAssertEqual(constraint.multiplier, 1, file: file, line: line)
        XCTAssertEqual(constraint.constant, 0, file: file, line: line)
    }

    private func fontSize(_ text: UText) -> CGFloat {
        #if os(macOS)
        return text.font?.pointSize ?? .nan
        #else
        return text.font.pointSize
        #endif
    }

    private func fontName(_ text: UText) -> String {
        #if os(macOS)
        return text.font?.fontName ?? "nil"
        #else
        return text.font.fontName
        #endif
    }

    private func isBold(_ text: UText) -> Bool {
        #if os(macOS)
        guard let font = text.font else { return false }
        return font.fontDescriptor.symbolicTraits.contains(.bold)
        #else
        return text.font.fontDescriptor.symbolicTraits.contains(.traitBold)
        #endif
    }

    private func viewAlpha(_ view: UView) -> CGFloat {
        #if os(macOS)
        return view.alphaValue
        #else
        return view.alpha
        #endif
    }

    private func textAlpha(_ text: UText) -> CGFloat {
        #if os(macOS)
        return text.alphaValue
        #else
        return text.alpha
        #endif
    }

    #if os(macOS)
    private func rgba(_ color: NSColor) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        let converted = color.usingColorSpace(.sRGB) ?? color
        return (converted.redComponent, converted.greenComponent, converted.blueComponent, converted.alphaComponent)
    }

    private func assertColor(
        _ color: NSColor,
        equals hex: Int,
        label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let (r, g, b, _) = rgba(color)
        let expected = (
            CGFloat((hex >> 16) & 0xFF) / 255,
            CGFloat((hex >> 8) & 0xFF) / 255,
            CGFloat(hex & 0xFF) / 255
        )
        XCTAssertEqual(r, expected.0, accuracy: 1.0 / 255.0, "\(label) red", file: file, line: line)
        XCTAssertEqual(g, expected.1, accuracy: 1.0 / 255.0, "\(label) green", file: file, line: line)
        XCTAssertEqual(b, expected.2, accuracy: 1.0 / 255.0, "\(label) blue", file: file, line: line)
    }

    private func textForegroundColor(_ text: UText) -> NSColor? {
        text.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }

    private func backgroundViewColor(_ view: UView) -> NSColor? {
        view.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
    }
    #else
    private func assertColor(
        _ color: UIColor,
        equals hex: Int,
        label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a), "\(label) is not RGB", file: file, line: line)
        XCTAssertEqual(r, CGFloat((hex >> 16) & 0xFF) / 255, accuracy: 1.0 / 255.0, "\(label) red", file: file, line: line)
        XCTAssertEqual(g, CGFloat((hex >> 8) & 0xFF) / 255, accuracy: 1.0 / 255.0, "\(label) green", file: file, line: line)
        XCTAssertEqual(b, CGFloat(hex & 0xFF) / 255, accuracy: 1.0 / 255.0, "\(label) blue", file: file, line: line)
    }

    private func textForegroundColor(_ text: UText) -> UIColor? {
        text.textColor
    }

    private func backgroundViewColor(_ view: UView) -> UIColor? {
        view.backgroundColor
    }
    #endif

    private func mountAndSettle(
        _ fixture: AppleReadinessTypographyLandingFixture
    ) -> AppleReadinessTypographyLandingHost {
        #if os(iOS)
        let host = AppleReadinessTypographyLandingHost(
            root: fixture.root,
            size: CGSize(width: 500, height: 1000)
        )
        #else
        let host = AppleReadinessTypographyLandingHost(
            root: fixture.root,
            size: CGSize(width: 700, height: 500)
        )
        #endif
        host.settle()
        return host
    }

    // MARK: - TL01

    func testTL01ConsumerSourcePurityAndIdentity() throws {
        let url = consumerFixtureURL()
        let source = try String(contentsOf: url, encoding: .utf8)

        let required = [
            "import Ultra",
            "UView",
            "UText",
            ".body",
            ".font(.largeTitle)",
            ".font(.headline)",
            ".font(.body)",
            ".macOS(",
            ".iOS(",
            ".firstBaseline(",
            ".background(",
            ".alpha(",
        ]
        for token in required {
            XCTAssertTrue(source.contains(token), "Consumer source is missing required token: \(token)")
        }

        let forbidden = [
            "import UIKit",
            "import AppKit",
            "@testable import Ultra",
            "#if",
            "#else",
            "#available",
            "NSLayoutConstraint",
            "NSLayoutAnchor",
            "firstBaselineAnchor",
            "addSubview(",
            "insertSubview(",
            "UIFont",
            "NSFont",
            "UIColor",
            "NSColor",
            "UIView",
            "NSView",
            "UIWindow",
            "NSWindow",
            "traitOverrides",
            "preferredContentSizeCategory",
        ]
        for token in forbidden {
            XCTAssertFalse(source.contains(token), "Consumer source contains forbidden token: \(token)")
        }

        observe("CONSUMER_SOURCE_BYTES", "\(source.utf8.count)")
        observe("CONSUMER_PURITY", "PASS")
    }

    // MARK: - TL02

    func testTL02LayeredFullScreenCompositionAndStyling() throws {
        let fixture = AppleReadinessTypographyLandingFixture()
        let host = mountAndSettle(fixture)
        defer { host.teardown() }

        #if os(iOS)
        XCTAssertTrue(fixture.root === host.controller.view)
        #else
        XCTAssertTrue(fixture.root === host.window.contentView)
        #endif
        XCTAssertGreaterThan(fixture.root.bounds.width, 0)
        XCTAssertGreaterThan(fixture.root.bounds.height, 0)

        let rootSubviews = fixture.root.subviews
        XCTAssertGreaterThanOrEqual(rootSubviews.count, 2)
        XCTAssertTrue(rootSubviews.first === fixture.backdrop, "Backdrop must be the first direct child")
        let backdropIndex = try XCTUnwrap(rootSubviews.firstIndex { $0 === fixture.backdrop })
        let contentIndex = try XCTUnwrap(rootSubviews.firstIndex { $0 === fixture.content })
        XCTAssertGreaterThan(contentIndex, backdropIndex, "Content must be layered above the backdrop")

        XCTAssertEqual(fixture.backdrop.frame.minX, fixture.root.bounds.minX, accuracy: tolerance)
        XCTAssertEqual(fixture.backdrop.frame.minY, fixture.root.bounds.minY, accuracy: tolerance)
        XCTAssertEqual(fixture.backdrop.frame.width, fixture.root.bounds.width, accuracy: tolerance)
        XCTAssertEqual(fixture.backdrop.frame.height, fixture.root.bounds.height, accuracy: tolerance)

        XCTAssertEqual(viewAlpha(fixture.backdrop), 0.24, accuracy: 0.0001)
        XCTAssertEqual(textAlpha(fixture.eyebrow), 0.86, accuracy: 0.0001)
        XCTAssertEqual(textAlpha(fixture.body), 0.92, accuracy: 0.0001)

        assertColor(try XCTUnwrap(backgroundViewColor(fixture.root)), equals: 0x0B1020, label: "root background")
        assertColor(try XCTUnwrap(backgroundViewColor(fixture.backdrop)), equals: 0x315B8A, label: "backdrop background")
        assertColor(try XCTUnwrap(textForegroundColor(fixture.title)), equals: 0xF7FAFC, label: "title color")
        assertColor(try XCTUnwrap(textForegroundColor(fixture.eyebrow)), equals: 0x8DB7FF, label: "eyebrow color")
        assertColor(try XCTUnwrap(textForegroundColor(fixture.body)), equals: 0xD9E4F0, label: "body color")

        observe("ROOT_FRAME", "\(format(fixture.root.bounds.width))x\(format(fixture.root.bounds.height))")
        observe("BACKDROP_FRAME", "\(format(fixture.backdrop.frame.width))x\(format(fixture.backdrop.frame.height))")
        observe("BACKDROP_ALPHA", format(viewAlpha(fixture.backdrop)))
        observe("EYEBROW_ALPHA", format(textAlpha(fixture.eyebrow)))
        observe("BODY_ALPHA", format(textAlpha(fixture.body)))
        observe("LAYERED_COMPOSITION", "PASS")
    }

    // MARK: - TL03

    func testTL03AdaptiveValuesFeedActualGeometry() throws {
        let fixture = AppleReadinessTypographyLandingFixture()
        let host = mountAndSettle(fixture)
        defer { host.teardown() }

        #if os(macOS)
        let expectedHorizontal: CGFloat = 48
        let expectedVertical: CGFloat = 44
        let expectedBodyGap: CGFloat = 24
        #else
        let expectedHorizontal: CGFloat = 28
        let expectedVertical: CGFloat = 32
        let expectedBodyGap: CGFloat = 20
        #endif

        XCTAssertEqual(fixture.horizontalInset, expectedHorizontal)
        XCTAssertEqual(fixture.verticalInset, expectedVertical)
        XCTAssertEqual(fixture.bodyGap, expectedBodyGap)

        let rootConstraints = fixture.root.constraints
        func relation(
            _ firstItem: AnyObject,
            _ firstAttribute: NSLayoutConstraint.Attribute,
            _ secondItem: AnyObject,
            _ secondAttribute: NSLayoutConstraint.Attribute
        ) -> NSLayoutConstraint? {
            rootConstraints.first {
                ($0.firstItem as AnyObject?) === firstItem
                    && $0.firstAttribute == firstAttribute
                    && ($0.secondItem as AnyObject?) === secondItem
                    && $0.secondAttribute == secondAttribute
            }
        }

        let leading = try XCTUnwrap(relation(fixture.content, .leading, fixture.root, .leading))
        let trailing = try XCTUnwrap(relation(fixture.content, .trailing, fixture.root, .trailing))
        let top = try XCTUnwrap(relation(fixture.content, .top, fixture.root, .top))
        let bottom = try XCTUnwrap(relation(fixture.content, .bottom, fixture.root, .bottom))
        XCTAssertEqual(leading.constant, expectedHorizontal, accuracy: 0.0001)
        XCTAssertEqual(trailing.constant, -expectedHorizontal, accuracy: 0.0001)
        XCTAssertEqual(top.constant, expectedVertical, accuracy: 0.0001)
        XCTAssertEqual(bottom.constant, -expectedVertical, accuracy: 0.0001)

        let bodyToTitle = try XCTUnwrap(fixture.content.constraints.first {
            ($0.firstItem as? UText) === fixture.body
                && $0.firstAttribute == .top
                && ($0.secondItem as? UText) === fixture.title
                && $0.secondAttribute == .bottom
        })
        XCTAssertEqual(bodyToTitle.constant, expectedBodyGap, accuracy: 0.0001)

        XCTAssertEqual(fixture.content.frame.minX, expectedHorizontal, accuracy: tolerance)
        XCTAssertEqual(fixture.content.frame.minY, expectedVertical, accuracy: tolerance)
        XCTAssertEqual(
            fixture.content.frame.width,
            fixture.root.bounds.width - 2 * expectedHorizontal,
            accuracy: tolerance
        )
        XCTAssertEqual(
            fixture.content.frame.height,
            fixture.root.bounds.height - 2 * expectedVertical,
            accuracy: tolerance
        )

        observe("HORIZONTAL_INSET_RESOLVED", format(fixture.horizontalInset))
        observe("VERTICAL_INSET_RESOLVED", format(fixture.verticalInset))
        observe("BODY_GAP_RESOLVED", format(fixture.bodyGap))
        observe("CONTENT_LEADING_CONSTANT", format(leading.constant))
        observe("CONTENT_TRAILING_CONSTANT", format(trailing.constant))
        observe("CONTENT_TOP_CONSTANT", format(top.constant))
        observe("CONTENT_BOTTOM_CONSTANT", format(bottom.constant))
        observe("BODY_TO_TITLE_CONSTANT", format(bodyToTitle.constant))
        observe("CONTENT_FRAME", "\(format(fixture.content.frame.width))x\(format(fixture.content.frame.height))")
        observe("ADAPTIVE_GEOMETRY", "PASS")
    }

    // MARK: - TL04

    func testTL04ExactFirstBaselineAndMixedTypographyMaterialization() throws {
        let fixture = AppleReadinessTypographyLandingFixture()
        let host = mountAndSettle(fixture)
        defer { host.teardown() }

        let probes = makeProbes(in: fixture.content, title: fixture.title, eyebrow: fixture.eyebrow)
        host.settle()

        let constraint = ultraBaselineConstraint(fixture)
        try assertExactBaselineConstraint(constraint, fixture: fixture)

        XCTAssertGreaterThan(fixture.title.frame.width, 0)
        XCTAssertGreaterThan(fixture.title.frame.height, 0)
        XCTAssertGreaterThan(fixture.eyebrow.frame.width, 0)
        XCTAssertGreaterThan(fixture.eyebrow.frame.height, 0)
        XCTAssertGreaterThan(fixture.title.intrinsicContentSize.width, 0)
        XCTAssertGreaterThan(fixture.title.intrinsicContentSize.height, 0)
        XCTAssertGreaterThan(fixture.eyebrow.intrinsicContentSize.width, 0)
        XCTAssertGreaterThan(fixture.eyebrow.intrinsicContentSize.height, 0)
        XCTAssertFalse(fixture.content.hasAmbiguousLayout, "Content layout is ambiguous for the baseline pair")

        let titleBaselineY = probeY(probes.title)
        let eyebrowBaselineY = probeY(probes.eyebrow)
        let delta = abs(titleBaselineY - eyebrowBaselineY)
        XCTAssertTrue(titleBaselineY.isFinite && eyebrowBaselineY.isFinite)
        XCTAssertLessThanOrEqual(delta, tolerance, "Rendered first-baseline delta exceeds 0.5 points")

        XCTAssertGreaterThan(fontSize(fixture.title), fontSize(fixture.body))
        XCTAssertNotEqual(fontSize(fixture.title), fontSize(fixture.eyebrow))
        XCTAssertTrue(
            fontName(fixture.eyebrow) != fontName(fixture.body) || isBold(fixture.eyebrow) != isBold(fixture.body),
            "Headline and body must not resolve to an identical native typography identity"
        )

        observe("BASELINE_FIRST_ITEM", "eyebrow")
        observe("BASELINE_FIRST_ATTRIBUTE", "firstBaseline")
        observe("BASELINE_SECOND_ITEM", "title")
        observe("BASELINE_SECOND_ATTRIBUTE", "firstBaseline")
        observe("BASELINE_RELATION", "equal")
        observe("BASELINE_MULTIPLIER", "1")
        observe("BASELINE_CONSTANT", "0")
        observe("BASELINE_ACTIVE", constraint?.isActive == true ? "true" : "false")
        observe("BASELINE_CONSTRAINT_IDENTITY", String(describing: ObjectIdentifier(try XCTUnwrap(constraint))))
        observe("BASELINE_COORDINATE_TOLERANCE_POINTS", format(tolerance))
        observe("TITLE_FIRST_BASELINE_Y", format(titleBaselineY))
        observe("EYEBROW_FIRST_BASELINE_Y", format(eyebrowBaselineY))
        observe("BASELINE_COORDINATE_DELTA_POINTS", format(delta))
        observe("TITLE_FRAME", "\(format(fixture.title.frame.width))x\(format(fixture.title.frame.height))")
        observe("EYEBROW_FRAME", "\(format(fixture.eyebrow.frame.width))x\(format(fixture.eyebrow.frame.height))")
        observe("BODY_FRAME", "\(format(fixture.body.frame.width))x\(format(fixture.body.frame.height))")
        observe("TITLE_FONT_NAME_OR_DESCRIPTOR", fontName(fixture.title))
        observe("TITLE_FONT_POINT_SIZE", format(fontSize(fixture.title)))
        observe("TITLE_FONT_WEIGHT_OR_TRAIT", isBold(fixture.title) ? "bold" : "regular")
        observe("EYEBROW_FONT_NAME_OR_DESCRIPTOR", fontName(fixture.eyebrow))
        observe("EYEBROW_FONT_POINT_SIZE", format(fontSize(fixture.eyebrow)))
        observe("EYEBROW_FONT_WEIGHT_OR_TRAIT", isBold(fixture.eyebrow) ? "bold" : "regular")
        observe("BODY_FONT_NAME_OR_DESCRIPTOR", fontName(fixture.body))
        observe("BODY_FONT_POINT_SIZE", format(fontSize(fixture.body)))
        observe("BODY_FONT_WEIGHT_OR_TRAIT", isBold(fixture.body) ? "bold" : "regular")
    }

    // MARK: - TL05 (iOS only)

    #if os(iOS)
    func testTL05DynamicTypeGrowthWithFreshBaselineWitness() throws {
        guard #available(iOS 17.0, *) else {
            XCTFail("UITraitOverrides is required for the material content-size-category mutation")
            return
        }

        let fixture = AppleReadinessTypographyLandingFixture()
        let host = mountAndSettle(fixture)
        defer { host.teardown() }

        let probes = makeProbes(in: fixture.content, title: fixture.title, eyebrow: fixture.eyebrow)
        host.settle()

        let preConstraint = ultraBaselineConstraint(fixture)
        try assertExactBaselineConstraint(preConstraint, fixture: fixture)

        let preCategory = fixture.body.traitCollection.preferredContentSizeCategory
        let preBodySize = fontSize(fixture.body)
        let preBodyIntrinsicHeight = fixture.body.intrinsicContentSize.height
        let preTitleSize = fontSize(fixture.title)
        let preEyebrowSize = fontSize(fixture.eyebrow)
        let preTitleBaselineY = probeY(probes.title)
        let preEyebrowBaselineY = probeY(probes.eyebrow)
        let preDelta = abs(preTitleBaselineY - preEyebrowBaselineY)

        XCTAssertNotEqual(preCategory, .accessibilityExtraExtraExtraLarge)
        XCTAssertTrue(fixture.body.adjustsFontForContentSizeCategory, "Body UText must be in native scalable mode")
        XCTAssertTrue(preTitleBaselineY.isFinite && preEyebrowBaselineY.isFinite)
        XCTAssertLessThanOrEqual(preDelta, tolerance, "Pre-Dynamic-Type baseline delta exceeds 0.5 points")

        observe("CONTENT_SIZE_CATEGORY_BEFORE", preCategory.rawValue)
        observe("IOS_BASELINE_PRE_TITLE_Y", format(preTitleBaselineY))
        observe("IOS_BASELINE_PRE_EYEBROW_Y", format(preEyebrowBaselineY))
        observe("IOS_BASELINE_PRE_DELTA", format(preDelta))
        observe("IOS_BASELINE_PRE_TOLERANCE_POINTS", format(tolerance))

        host.mutateContentSizeCategoryToAccessibilityXXXL()
        host.settle()

        let postCategory = fixture.body.traitCollection.preferredContentSizeCategory
        XCTAssertEqual(postCategory, .accessibilityExtraExtraExtraLarge)

        let postBodySize = fontSize(fixture.body)
        let postBodyIntrinsicHeight = fixture.body.intrinsicContentSize.height
        let postTitleSize = fontSize(fixture.title)
        let postEyebrowSize = fontSize(fixture.eyebrow)
        let postTitleBaselineY = probeY(probes.title)
        let postEyebrowBaselineY = probeY(probes.eyebrow)
        let postDelta = abs(postTitleBaselineY - postEyebrowBaselineY)

        XCTAssertGreaterThan(postBodySize, preBodySize)
        XCTAssertGreaterThan(postBodyIntrinsicHeight, preBodyIntrinsicHeight)
        XCTAssertGreaterThan(postTitleSize, preTitleSize)
        XCTAssertGreaterThan(postEyebrowSize, preEyebrowSize)
        XCTAssertGreaterThan(fixture.title.frame.width, 0)
        XCTAssertGreaterThan(fixture.title.frame.height, 0)
        XCTAssertGreaterThan(fixture.eyebrow.frame.width, 0)
        XCTAssertGreaterThan(fixture.eyebrow.frame.height, 0)
        XCTAssertGreaterThan(fixture.body.frame.width, 0)
        XCTAssertGreaterThan(fixture.body.frame.height, 0)
        XCTAssertTrue(postTitleBaselineY.isFinite && postEyebrowBaselineY.isFinite)
        XCTAssertLessThanOrEqual(postDelta, tolerance, "Post-Dynamic-Type baseline delta exceeds 0.5 points")
        XCTAssertFalse(preTitleBaselineY == postTitleBaselineY && preEyebrowBaselineY == postEyebrowBaselineY)

        let postConstraint = ultraBaselineConstraint(fixture)
        try assertExactBaselineConstraint(postConstraint, fixture: fixture)
        XCTAssertTrue(postConstraint === preConstraint, "The same Ultra-generated baseline constraint must survive Dynamic Type")

        observe("CONTENT_SIZE_CATEGORY_AFTER", postCategory.rawValue)
        observe("BODY_FONT_POINT_SIZE_BEFORE", format(preBodySize))
        observe("BODY_FONT_POINT_SIZE_AFTER", format(postBodySize))
        observe("BODY_INTRINSIC_HEIGHT_BEFORE", format(preBodyIntrinsicHeight))
        observe("BODY_INTRINSIC_HEIGHT_AFTER", format(postBodyIntrinsicHeight))
        observe("TITLE_FONT_POINT_SIZE_BEFORE", format(preTitleSize))
        observe("TITLE_FONT_POINT_SIZE_AFTER", format(postTitleSize))
        observe("EYEBROW_FONT_POINT_SIZE_BEFORE", format(preEyebrowSize))
        observe("EYEBROW_FONT_POINT_SIZE_AFTER", format(postEyebrowSize))
        observe("TITLE_FIRST_BASELINE_Y", format(preTitleBaselineY))
        observe("EYEBROW_FIRST_BASELINE_Y", format(preEyebrowBaselineY))
        observe("BASELINE_COORDINATE_DELTA_POINTS", format(preDelta))
        observe("BASELINE_COORDINATE_TOLERANCE_POINTS", format(tolerance))
        observe("IOS_BASELINE_POST_TITLE_Y", format(postTitleBaselineY))
        observe("IOS_BASELINE_POST_EYEBROW_Y", format(postEyebrowBaselineY))
        observe("IOS_BASELINE_POST_DELTA", format(postDelta))
        observe("IOS_BASELINE_POST_TOLERANCE_POINTS", format(tolerance))
        observe("BASELINE_ACTIVE_AFTER_DYNAMIC_TYPE", postConstraint?.isActive == true ? "true" : "false")
        observe("IOS_DYNAMIC_TYPE_MATERIAL_MUTATION", "PASS")
        observe("IOS_DYNAMIC_TYPE_FONT_AND_INTRINSIC_GROWTH", "PASS")
    }
    #endif

    // MARK: - TL06 (macOS only)

    #if os(macOS)
    func testTL06MacOSNativeSemanticSizing() throws {
        let fixture = AppleReadinessTypographyLandingFixture()
        let host = mountAndSettle(fixture)
        defer { host.teardown() }

        let titleSize = fontSize(fixture.title)
        let eyebrowSize = fontSize(fixture.eyebrow)
        let bodySize = fontSize(fixture.body)

        XCTAssertGreaterThan(titleSize, bodySize)
        XCTAssertNotEqual(titleSize, eyebrowSize)
        XCTAssertTrue(
            fontName(fixture.eyebrow) != fontName(fixture.body) || isBold(fixture.eyebrow) != isBold(fixture.body),
            "Headline and body must not resolve to an identical native typography identity"
        )
        XCTAssertGreaterThan(fixture.title.intrinsicContentSize.height, 0)
        XCTAssertGreaterThan(fixture.eyebrow.intrinsicContentSize.height, 0)
        XCTAssertGreaterThan(fixture.body.intrinsicContentSize.height, 0)
        XCTAssertGreaterThan(fixture.body.frame.width, 0)
        XCTAssertGreaterThan(fixture.body.frame.height, 0)

        let firstLayout = (
            title: fixture.title.frame,
            eyebrow: fixture.eyebrow.frame,
            body: fixture.body.frame
        )
        host.settle()
        XCTAssertEqual(fixture.title.frame, firstLayout.title)
        XCTAssertEqual(fixture.eyebrow.frame, firstLayout.eyebrow)
        XCTAssertEqual(fixture.body.frame, firstLayout.body)

        let constraint = ultraBaselineConstraint(fixture)
        try assertExactBaselineConstraint(constraint, fixture: fixture)

        XCTAssertEqual(fixture.content.frame.width, fixture.root.bounds.width - 2 * fixture.horizontalInset, accuracy: tolerance)
        XCTAssertEqual(fixture.content.frame.height, fixture.root.bounds.height - 2 * fixture.verticalInset, accuracy: tolerance)

        observe("MACOS_NATIVE_SEMANTIC_SIZING", "PASS")
        observe("MACOS_DYNAMIC_TYPE_PARITY_CLAIM", "NO")
        observe("TITLE_FONT_POINT_SIZE", format(titleSize))
        observe("EYEBROW_FONT_POINT_SIZE", format(eyebrowSize))
        observe("BODY_FONT_POINT_SIZE", format(bodySize))
        observe("MIXED_NATIVE_TYPOGRAPHY_DISTINCTION", "PASS")
    }
    #endif
}
#endif
