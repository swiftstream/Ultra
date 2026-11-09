#if os(iOS) || os(tvOS)
import XCTest
import UIKit
@testable import Ultra

@available(iOS 15.0, tvOS 15.0, *)
@MainActor
final class AppleP10CompatibilityTests: XCTestCase {
    struct Insets: Codable, Equatable {
        let top: Double
        let left: Double
        let right: Double
        let bottom: Double
    }
    struct Rect: Codable, Equatable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }
    struct Size: Codable, Equatable {
        let width: Double
        let height: Double
    }
    struct Observation: Codable, Equatable {
        let id: String
        let bounds: Rect
        let contentRect: Rect
        let titleRect: Rect
        let imageRect: Rect
        let intrinsicContentSize: Size
        let sizeThatFitsRoomy: Size
        let sizeThatFitsConstraining: Size
        let hasTitle: Bool
        let hasImage: Bool
        let horizontalAlignment: Int
        let verticalAlignment: Int
        let effectiveLayoutDirection: Int
        let configurationIsNil: Bool
        let requestedContentInsets: Insets
        let requestedTitleInsets: Insets
        let requestedImageInsets: Insets
    }
    struct Case {
        let id: String
        let title: Bool
        let image: Bool
        let content: UIEdgeInsets
        let titleInsets: UIEdgeInsets
        let imageInsets: UIEdgeInsets
        let horizontal: UIControl.ContentHorizontalAlignment
        let vertical: UIControl.ContentVerticalAlignment
        let rtl: Bool
        let configured: Bool
        let replacement: (UIEdgeInsets, UIEdgeInsets)?
    }

    private func rect(_ value: CGRect) -> Rect {
        Rect(x: Double(value.origin.x), y: Double(value.origin.y), width: Double(value.width), height: Double(value.height))
    }
    private func size(_ value: CGSize) -> Size { Size(width: Double(value.width), height: Double(value.height)) }
    private func insets(_ value: UIEdgeInsets) -> Insets {
        Insets(top: Double(value.top), left: Double(value.left), right: Double(value.right), bottom: Double(value.bottom))
    }
    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 24, height: 18)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 18))
        }
    }
    private func cases() -> [Case] {
        let zero = UIEdgeInsets.zero
        let asymmetric = UIEdgeInsets(top: 7, left: 13, bottom: 19, right: 23)
        let negative = UIEdgeInsets(top: -5, left: -9, bottom: -11, right: -3)
        return [
            Case(id: "title_only_zero", title: true, image: false, content: zero, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "image_only_zero", title: false, image: true, content: zero, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "title_image_default", title: true, image: true, content: zero, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "content_family_only", title: true, image: true, content: asymmetric, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "title_family_only", title: true, image: true, content: zero, titleInsets: asymmetric, imageInsets: zero, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "image_family_only", title: true, image: true, content: zero, titleInsets: zero, imageInsets: asymmetric, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "all_families_combined", title: true, image: true, content: asymmetric, titleInsets: UIEdgeInsets(top: 2, left: 5, bottom: 11, right: 17), imageInsets: UIEdgeInsets(top: 3, left: 7, bottom: 13, right: 21), horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "all_zero", title: true, image: true, content: zero, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "negative_outset_content", title: true, image: true, content: negative, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "repeated_content_replacement", title: true, image: true, content: asymmetric, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: (UIEdgeInsets(top: 1, left: 4, bottom: 8, right: 16), zero)),
            Case(id: "nondefault_horizontal", title: true, image: true, content: asymmetric, titleInsets: zero, imageInsets: zero, horizontal: .left, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "nondefault_vertical", title: true, image: true, content: asymmetric, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .top, rtl: false, configured: false, replacement: nil),
            Case(id: "rtl_title_image", title: true, image: true, content: asymmetric, titleInsets: zero, imageInsets: zero, horizontal: .center, vertical: .center, rtl: true, configured: false, replacement: nil),
            Case(id: "configuration_nil", title: true, image: true, content: asymmetric, titleInsets: UIEdgeInsets(top: 2, left: 5, bottom: 11, right: 17), imageInsets: UIEdgeInsets(top: 3, left: 7, bottom: 13, right: 21), horizontal: .center, vertical: .center, rtl: false, configured: false, replacement: nil),
            Case(id: "configuration_non_nil", title: true, image: true, content: asymmetric, titleInsets: UIEdgeInsets(top: 2, left: 5, bottom: 11, right: 17), imageInsets: UIEdgeInsets(top: 3, left: 7, bottom: 13, right: 21), horizontal: .center, vertical: .center, rtl: false, configured: true, replacement: nil)
        ]
    }

    private var nativeActionWindow: UIWindow?

    private func hostForNativeActions(_ button: UButton) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let controller = UIViewController()
        window.rootViewController = controller
        button.frame = CGRect(x: 0, y: 0, width: 240, height: 96)
        controller.view.addSubview(button)
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        nativeActionWindow = window
    }

    private let preimageFixture = #"""
    [{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":96,"width":240,"x":0,"y":0},"effectiveLayoutDirection":0,"hasImage":false,"hasTitle":true,"horizontalAlignment":0,"id":"title_only_zero","imageRect":{"height":0,"width":0,"x":63,"y":48},"intrinsicContentSize":{"height":34,"width":114},"requestedContentInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":34,"width":114},"sizeThatFitsRoomy":{"height":34,"width":114},"titleRect":{"height":22,"width":114,"x":63,"y":37},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":96,"width":240,"x":0,"y":0},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":false,"horizontalAlignment":0,"id":"image_only_zero","imageRect":{"height":18,"width":24,"x":108,"y":39},"intrinsicContentSize":{"height":22,"width":24},"requestedContentInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":22,"width":24},"sizeThatFitsRoomy":{"height":22,"width":24},"titleRect":{"height":0,"width":0,"x":0,"y":0},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":96,"width":240,"x":0,"y":0},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"title_image_default","imageRect":{"height":18,"width":24,"x":51,"y":39},"intrinsicContentSize":{"height":22,"width":138},"requestedContentInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":22,"width":138},"sizeThatFitsRoomy":{"height":22,"width":138},"titleRect":{"height":22,"width":114,"x":75,"y":37},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":70,"width":204,"x":13,"y":7},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"content_family_only","imageRect":{"height":18,"width":24,"x":46,"y":33},"intrinsicContentSize":{"height":48,"width":174},"requestedContentInsets":{"bottom":19,"left":13,"right":23,"top":7},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":48,"width":174},"sizeThatFitsRoomy":{"height":48,"width":174},"titleRect":{"height":22,"width":114,"x":70,"y":31},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":96,"width":240,"x":0,"y":0},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"title_family_only","imageRect":{"height":18,"width":24,"x":51,"y":39},"intrinsicContentSize":{"height":22,"width":138},"requestedContentInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":19,"left":13,"right":23,"top":7},"sizeThatFitsConstraining":{"height":22,"width":138},"sizeThatFitsRoomy":{"height":22,"width":138},"titleRect":{"height":22,"width":114,"x":70,"y":31},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":96,"width":240,"x":0,"y":0},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"image_family_only","imageRect":{"height":18,"width":24,"x":46,"y":33},"intrinsicContentSize":{"height":22,"width":138},"requestedContentInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedImageInsets":{"bottom":19,"left":13,"right":23,"top":7},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":22,"width":138},"sizeThatFitsRoomy":{"height":22,"width":138},"titleRect":{"height":22,"width":114,"x":75,"y":37},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":70,"width":204,"x":13,"y":7},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"all_families_combined","imageRect":{"height":18,"width":24,"x":39,"y":28},"intrinsicContentSize":{"height":48,"width":174},"requestedContentInsets":{"bottom":19,"left":13,"right":23,"top":7},"requestedImageInsets":{"bottom":13,"left":7,"right":21,"top":3},"requestedTitleInsets":{"bottom":11,"left":5,"right":17,"top":2},"sizeThatFitsConstraining":{"height":48,"width":174},"sizeThatFitsRoomy":{"height":48,"width":174},"titleRect":{"height":22,"width":114,"x":64,"y":26.5},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":96,"width":240,"x":0,"y":0},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"all_zero","imageRect":{"height":18,"width":24,"x":51,"y":39},"intrinsicContentSize":{"height":22,"width":138},"requestedContentInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":22,"width":138},"sizeThatFitsRoomy":{"height":22,"width":138},"titleRect":{"height":22,"width":114,"x":75,"y":37},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":112,"width":252,"x":-9,"y":-5},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"negative_outset_content","imageRect":{"height":18,"width":24,"x":48,"y":42},"intrinsicContentSize":{"height":6,"width":126},"requestedContentInsets":{"bottom":-11,"left":-9,"right":-3,"top":-5},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":6,"width":126},"sizeThatFitsRoomy":{"height":6,"width":126},"titleRect":{"height":22,"width":114,"x":72,"y":40},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":87,"width":220,"x":4,"y":1},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"repeated_content_replacement","imageRect":{"height":18,"width":24,"x":45,"y":35.5},"intrinsicContentSize":{"height":31,"width":158},"requestedContentInsets":{"bottom":8,"left":4,"right":16,"top":1},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":31,"width":158},"sizeThatFitsRoomy":{"height":31,"width":158},"titleRect":{"height":22,"width":114,"x":69,"y":33.5},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":70,"width":204,"x":13,"y":7},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":1,"id":"nondefault_horizontal","imageRect":{"height":18,"width":24,"x":13,"y":33},"intrinsicContentSize":{"height":48,"width":174},"requestedContentInsets":{"bottom":19,"left":13,"right":23,"top":7},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":48,"width":174},"sizeThatFitsRoomy":{"height":48,"width":174},"titleRect":{"height":22,"width":114,"x":37,"y":31},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":70,"width":204,"x":13,"y":7},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"nondefault_vertical","imageRect":{"height":18,"width":24,"x":46,"y":7},"intrinsicContentSize":{"height":48,"width":174},"requestedContentInsets":{"bottom":19,"left":13,"right":23,"top":7},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":48,"width":174},"sizeThatFitsRoomy":{"height":48,"width":174},"titleRect":{"height":22,"width":114,"x":70,"y":7},"verticalAlignment":1},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":70,"width":204,"x":13,"y":7},"effectiveLayoutDirection":1,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"rtl_title_image","imageRect":{"height":18,"width":24,"x":160,"y":33},"intrinsicContentSize":{"height":48,"width":174},"requestedContentInsets":{"bottom":19,"left":13,"right":23,"top":7},"requestedImageInsets":{"bottom":0,"left":0,"right":0,"top":0},"requestedTitleInsets":{"bottom":0,"left":0,"right":0,"top":0},"sizeThatFitsConstraining":{"height":48,"width":174},"sizeThatFitsRoomy":{"height":48,"width":174},"titleRect":{"height":22,"width":114,"x":46,"y":31},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":true,"contentRect":{"height":70,"width":204,"x":13,"y":7},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"configuration_nil","imageRect":{"height":18,"width":24,"x":39,"y":28},"intrinsicContentSize":{"height":48,"width":174},"requestedContentInsets":{"bottom":19,"left":13,"right":23,"top":7},"requestedImageInsets":{"bottom":13,"left":7,"right":21,"top":3},"requestedTitleInsets":{"bottom":11,"left":5,"right":17,"top":2},"sizeThatFitsConstraining":{"height":48,"width":174},"sizeThatFitsRoomy":{"height":48,"width":174},"titleRect":{"height":22,"width":114,"x":64,"y":26.5},"verticalAlignment":0},{"bounds":{"height":96,"width":240,"x":0,"y":0},"configurationIsNil":false,"contentRect":{"height":0,"width":0,"x":0,"y":0},"effectiveLayoutDirection":0,"hasImage":true,"hasTitle":true,"horizontalAlignment":0,"id":"configuration_non_nil","imageRect":{"height":0,"width":0,"x":0,"y":0},"intrinsicContentSize":{"height":34.5,"width":156},"requestedContentInsets":{"bottom":19,"left":13,"right":23,"top":7},"requestedImageInsets":{"bottom":13,"left":7,"right":21,"top":3},"requestedTitleInsets":{"bottom":11,"left":5,"right":17,"top":2},"sizeThatFitsConstraining":{"height":154.5,"width":70},"sizeThatFitsRoomy":{"height":34.5,"width":156},"titleRect":{"height":0,"width":0,"x":0,"y":0},"verticalAlignment":0}]
    """#

    func testGeometryMatchesImmutablePreimageObservations() throws {
        let bounds = CGRect(x: 0, y: 0, width: 240, height: 96)
        let roomy = CGSize(width: 350, height: 160)
        let constraining = CGSize(width: 70, height: 32)
        var observations: [Observation] = []
        for item in cases() {
            let button = UButton(frame: bounds)
            if item.title { button.setTitle("P10 Geometry", for: .normal) }
            if item.image { button.setImage(image(), for: .normal) }
            button.contentHorizontalAlignment = item.horizontal
            button.contentVerticalAlignment = item.vertical
            button.semanticContentAttribute = item.rtl ? .forceRightToLeft : .forceLeftToRight
            button.contentInsets(item.content)
            button.titleInsets(item.titleInsets)
            button.imageInsets(item.imageInsets)
            if let replacement = item.replacement {
                button.contentInsets(replacement.0)
                button.titleInsets(replacement.1)
            }
            if item.configured {
                var configuration = UIButton.Configuration.filled()
                configuration.title = "P10 Geometry"
                configuration.image = item.image ? image() : nil
                button.configuration = configuration
            }
            let contentRect = button.contentRect(forBounds: button.bounds)
            observations.append(Observation(
                id: item.id,
                bounds: rect(button.bounds),
                contentRect: rect(contentRect),
                titleRect: rect(button.titleRect(forContentRect: contentRect)),
                imageRect: rect(button.imageRect(forContentRect: contentRect)),
                intrinsicContentSize: size(button.intrinsicContentSize),
                sizeThatFitsRoomy: size(button.sizeThatFits(roomy)),
                sizeThatFitsConstraining: size(button.sizeThatFits(constraining)),
                hasTitle: button.title(for: .normal) != nil || button.configuration?.title != nil,
                hasImage: button.image(for: .normal) != nil || button.configuration?.image != nil,
                horizontalAlignment: button.contentHorizontalAlignment.rawValue,
                verticalAlignment: button.contentVerticalAlignment.rawValue,
                effectiveLayoutDirection: button.effectiveUserInterfaceLayoutDirection.rawValue,
                configurationIsNil: button.configuration == nil,
                requestedContentInsets: insets(item.replacement?.0 ?? item.content),
                requestedTitleInsets: insets(item.titleInsets),
                requestedImageInsets: insets(item.imageInsets)
            ))
        }
        let expected = try JSONDecoder().decode([Observation].self, from: Data(preimageFixture.utf8))
        XCTAssertEqual(expected.count, 15)
        XCTAssertEqual(observations.count, expected.count)
        for (actual, frozen) in zip(observations, expected) {
            XCTAssertEqual(actual, frozen, "Preimage geometry mismatch for \(frozen.id)")
        }
    }

    func testAllInsetOverloadsReturnTheSameInstance() {
        let button = UButton(frame: .zero)
        XCTAssertTrue(button.contentInsets(UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)) === button)
        XCTAssertTrue(button.contentInsets(top: 1, left: 2, right: 3, bottom: 4) === button)
        XCTAssertTrue(button.titleInsets(UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)) === button)
        XCTAssertTrue(button.titleInsets(top: 1, left: 2, right: 3, bottom: 4) === button)
        XCTAssertTrue(button.imageInsets(UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)) === button)
        XCTAssertTrue(button.imageInsets(top: 1, left: 2, right: 3, bottom: 4) === button)
    }

    func testFormPrimaryActionSlotsRemainIndependentFromTouchGesture() {
        let button = UButton("Continue")
        var events: [String] = []
        var receivedButton: UButton?
        var tapCount = 0
        _ = button
            .onAction { events.append("no-argument") }
            .onAction { value in events.append("self-argument"); receivedButton = value }
        _ = button.onTapGesture(.touchUpInside) { tapCount += 1 }
        hostForNativeActions(button)
        let primaryActionNames = button.actions(forTarget: button, forControlEvent: .primaryActionTriggered) ?? []
        XCTAssertTrue(primaryActionNames.contains { $0.contains("handlePrimaryAction") })

        button.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(events, ["no-argument", "self-argument"])
        XCTAssertTrue(receivedButton === button)
        XCTAssertEqual(tapCount, 0)

        events.removeAll()
        _ = button.onAction { events.append("no-argument-replaced") }
        button.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(events, ["no-argument-replaced", "self-argument"])
        XCTAssertEqual(tapCount, 0)

        events.removeAll()
        _ = button.onAction { value in events.append("self-argument-replaced"); receivedButton = value }
        button.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(events, ["no-argument-replaced", "self-argument-replaced"])
        XCTAssertTrue(receivedButton === button)
        XCTAssertEqual(tapCount, 0)

        XCTAssertEqual(events, ["no-argument-replaced", "self-argument-replaced"])
        events.removeAll()
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(tapCount, 1)
        XCTAssertEqual(events, ["no-argument-replaced", "self-argument-replaced"])
    }

    func testHUDUsesAndControlsTheExpectedNativeIndicatorStyle() {
        let hud = UHUD()
        let indicator = hud.activityIndicator
        XCTAssertEqual(indicator.style, .large)
        print("P10_HUD_SELECTED_STYLE=large;raw:\(indicator.style.rawValue)")
        XCTAssertTrue(hud.show(false) === hud)
        XCTAssertFalse(hud.isHidden)
        XCTAssertTrue(indicator.isAnimating)
        XCTAssertTrue(hud.hide(false) === hud)
        XCTAssertTrue(hud.isHidden)
        indicator.stopAnimating()
        XCTAssertFalse(indicator.isAnimating)
    }

    func testProductionSourcesRejectDeprecatedInsetsAndWarningSuppression() throws {
        let testURL = URL(fileURLWithPath: #filePath)
        let repositoryRoot = testURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let productionPaths = [
            "Sources/Kit/Views/Not-MacOS/Button.swift",
            "Sources/Kit/Views/Universal/HUD.swift"
        ]
        let productionSources = try productionPaths.map {
            try String(contentsOf: repositoryRoot.appendingPathComponent($0), encoding: .utf8)
        }.joined(separator: "\n")
        for spelling in ["contentEdgeInsets", "titleEdgeInsets", "imageEdgeInsets", ".whiteLarge"] {
            XCTAssertFalse(productionSources.contains(spelling), "Deprecated production spelling remains: \(spelling)")
        }
        for suppression in ["#pragma clang diagnostic ignored", "-Wno-", "suppress-warnings", "swiftlint:disable"] {
            XCTAssertFalse(productionSources.localizedCaseInsensitiveContains(suppression), "Warning suppression found: \(suppression)")
        }
    }
}
#endif
