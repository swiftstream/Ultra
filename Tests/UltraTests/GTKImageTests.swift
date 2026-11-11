#if ULTRA_GTK_TESTS

import Dispatch
import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

private let gtkImageLaneRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

private func gtkImageProductionSource() throws -> String {
    try String(
        contentsOf: gtkImageLaneRoot.appendingPathComponent(
            "Sources/Kit/Views/Linux/LinuxImageView.swift"
        ),
        encoding: .utf8
    )
}

private func gtkImageCodeOnlySource(_ source: String) -> String {
    let characters = Array(source)
    var output = ""
    output.reserveCapacity(characters.count)
    var index = 0
    var blockDepth = 0
    var inString = false
    var escaped = false

    func pairIs(_ first: Character, _ second: Character) -> Bool {
        index + 1 < characters.count && characters[index] == first && characters[index + 1] == second
    }

    while index < characters.count {
        let character = characters[index]
        if blockDepth > 0 {
            if pairIs("/", "*") { blockDepth += 1; index += 2; continue }
            if pairIs("*", "/") { blockDepth -= 1; index += 2; continue }
            if character == "\n" { output.append(character) }
            index += 1
            continue
        }
        if inString {
            if escaped { escaped = false; index += 1; continue }
            if character == "\\" { escaped = true; index += 1; continue }
            if character == "\"" { inString = false }
            index += 1
            continue
        }
        if pairIs("/", "/") {
            while index < characters.count && characters[index] != "\n" { index += 1 }
            continue
        }
        if pairIs("/", "*") { blockDepth = 1; index += 2; continue }
        if character == "\"" {
            inString = true
            output.append("\"\"")
            index += 1
            continue
        }
        output.append(character)
        index += 1
    }
    return output
}

private func gtkImagePublicDeclarationLines(in source: String) throws -> [String] {
    let code = gtkImageCodeOnlySource(source)
    let accessModifier = try NSRegularExpression(pattern: #"\b(?:public|open)\b"#)
    let declarationKeyword = try NSRegularExpression(
        pattern: #"\b(?:class|struct|enum|protocol|typealias|let|var|func|subscript|init|operator|extension)\b"#
    )

    return code.components(separatedBy: "\n")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { line in
            let range = NSRange(line.startIndex..., in: line)
            return accessModifier.firstMatch(in: line, range: range) != nil
                && declarationKeyword.firstMatch(in: line, range: range) != nil
        }
}

private final class GTKImageFixtureFiles {
    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UltraGTKImageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
    }

    func write(_ base64: String, as name: String) throws -> String {
        guard let data = Data(base64Encoded: base64) else {
            throw NSError(
                domain: "GTKImageTests.Fixture",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Fixture base64 could not be decoded"]
            )
        }
        let file = directory.appendingPathComponent(name)
        try data.write(to: file, options: .atomic)
        return file.path
    }

    var missingFilePath: String {
        directory.appendingPathComponent("missing.png").path
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

private let gtkImageFixtureABase64 =
    "iVBORw0KGgoAAAANSUhEUgAAACgAAAAUCAYAAAD/Rn+7AAAALUlEQVR42mN4pmHzfzBjhlEHjjpw1IGjDhx14KgDRx046sBRB446cNSBw9mBAEspJIoWh3y+AAAAAElFTkSuQmCC"

private let gtkImageFixtureBBase64 =
    "iVBORw0KGgoAAAANSUhEUgAAABQAAAAoCAYAAAD+MdrbAAAAKklEQVR42u3MMREAAAQAQEkE0//UIATjD79+ZPV8CqFQKBQKhUKhUCi8WeyPYwpNXRw1AAAAAElFTkSuQmCC"

private func runGTKImageApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.image.tests",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

@MainActor
private func gtkImageNativeWidgetPointer(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

@MainActor
private func gtkImageNativePaintablePointer(_ image: UImage) -> OpaquePointer? {
    image.withNativePicture { nativePicture in
        gtk_picture_get_paintable(nativePicture)
    }
}

@MainActor
private func gtkImageNaturalMeasurement(_ image: UImage) -> (width: Int32, height: Int32) {
    let widget = UnsafeMutablePointer<GtkWidget>(gtkImageNativeWidgetPointer(image))
    var minimumWidth: Int32 = 0
    var naturalWidth: Int32 = 0
    var minimumHeight: Int32 = 0
    var naturalHeight: Int32 = 0
    gtk_widget_measure(
        widget,
        GTK_ORIENTATION_HORIZONTAL,
        -1,
        &minimumWidth,
        &naturalWidth,
        nil,
        nil
    )
    gtk_widget_measure(
        widget,
        GTK_ORIENTATION_VERTICAL,
        -1,
        &minimumHeight,
        &naturalHeight,
        nil,
        nil
    )
    return (width: naturalWidth, height: naturalHeight)
}

private final class GTKImageBackgroundStateMutation: @unchecked Sendable {
    private let state: State<GTKTexture?>
    private let runtime: GTKMainActorRuntime
    private let completion = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var processEntryThreadObservation: Bool?

    init(state: State<GTKTexture?>, runtime: GTKMainActorRuntime) {
        self.state = state
        self.runtime = runtime
    }

    func start(value: GTKTexture?) {
        Thread.detachNewThread { [self] in
            lock.lock()
            processEntryThreadObservation = runtime.isProcessEntryThread
            lock.unlock()

            state.wrappedValue = value
            completion.signal()
        }
    }

    func waitForCompletion() -> Bool {
        completion.wait(timeout: .now() + 5) == .success
    }

    var usedNonProcessEntryThread: Bool {
        lock.lock()
        defer { lock.unlock() }
        return processEntryThreadObservation == false
    }
}

@MainActor
private func enqueueGTKImageBackgroundStateMutation(
    _ state: State<GTKTexture?>,
    value: GTKTexture?,
    runtime: GTKMainActorRuntime,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let mutation = GTKImageBackgroundStateMutation(state: state, runtime: runtime)
    mutation.start(value: value)
    XCTAssertTrue(
        mutation.waitForCompletion(),
        "Background State mutation did not complete while MainActor was occupied",
        file: file,
        line: line
    )
    XCTAssertTrue(
        mutation.usedNonProcessEntryThread,
        "Expected image State publication from a non-process-entry thread",
        file: file,
        line: line
    )
}

@MainActor
private func afterNextGTKImagePublicationCompletion(
    _ image: UImage,
    runtime: GTKMainActorRuntime,
    _ body: @escaping @MainActor @Sendable () -> Void
) {
    image._observeNextGTKImagePublicationCompletionForTesting {
        runtime.submit(body)
    }
}

final class GTKImageTests: XCTestCase {
    func testDefaultTextureIdentityAndScalarReplacementStayOnOneGtkPicture() throws {
        let fixtures = try GTKImageFixtureFiles()
        let pathA = try fixtures.write(gtkImageFixtureABase64, as: "texture-a.png")
        let pathB = try fixtures.write(gtkImageFixtureBBase64, as: "texture-b.png")

        try MainActor.assumeIsolated {
            gtk_init()
            let first = try GTKTexture(contentsOfFile: pathA)
            let second = try GTKTexture(contentsOfFile: pathB)
            let image = UImage()
            let widgetIdentity = gtkImageNativeWidgetPointer(image)

            XCTAssertNil(image.image)
            XCTAssertTrue(image.declarativeView === image)
            XCTAssertEqual(image.tag, 0)
            XCTAssertTrue(image.canShrink)
            if case .fill = image.contentFit {
            } else {
                XCTFail("The default mode must map to GTK fill")
            }

            let picture: GTKPicture = image
            XCTAssertTrue(picture === image)
            let initialized = UImage(first)
            let initializedWidgetIdentity = gtkImageNativeWidgetPointer(initialized)
            XCTAssertTrue(initialized.image === first)
            XCTAssertEqual(
                gtkImageNativePaintablePointer(initialized),
                first.withNativeTexture { $0 }
            )
            XCTAssertEqual(
                gtkImageNativeWidgetPointer(initialized),
                initializedWidgetIdentity
            )

            image.image = first
            XCTAssertTrue(image.image === first)
            XCTAssertEqual(
                gtkImageNativePaintablePointer(image),
                first.withNativeTexture { $0 },
                "GtkPicture must hold the exact GdkTexture supplied by the caller"
            )

            XCTAssertTrue(image.image(second) === image)
            XCTAssertTrue(image.image === second)
            XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
            XCTAssertEqual(
                gtkImageNativePaintablePointer(image),
                second.withNativeTexture { $0 }
            )

            XCTAssertTrue(image.image(nil) === image)
            XCTAssertNil(image.image)
            XCTAssertNil(gtkImageNativePaintablePointer(image))
            XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
        }
    }

    func testLocalFileLoadSuccessAndFailurePreservePayloadAndWidgetIdentity() throws {
        let fixtures = try GTKImageFixtureFiles()
        let pathA = try fixtures.write(gtkImageFixtureABase64, as: "texture-a.png")
        let pathB = try fixtures.write(gtkImageFixtureBBase64, as: "texture-b.png")

        try MainActor.assumeIsolated {
            gtk_init()
            let image = try UImage(contentsOfFile: pathA)
            let initialTexture = try XCTUnwrap(image.image)
            let widgetIdentity = gtkImageNativeWidgetPointer(image)

            XCTAssertEqual(initialTexture.width, 40)
            XCTAssertEqual(initialTexture.height, 20)
            XCTAssertEqual(
                gtkImageNativePaintablePointer(image),
                initialTexture.withNativeTexture { $0 }
            )

            do {
                _ = try image.load(contentsOfFile: fixtures.missingFilePath)
                XCTFail("A missing local image file must throw")
            } catch {}
            XCTAssertTrue(image.image === initialTexture)
            XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
            XCTAssertEqual(
                gtkImageNativePaintablePointer(image),
                initialTexture.withNativeTexture { $0 }
            )

            let returned = try image.load(contentsOfFile: pathB)
            let replacement = try XCTUnwrap(image.image)
            XCTAssertTrue(returned === image)
            XCTAssertFalse(replacement === initialTexture)
            XCTAssertEqual(replacement.width, 20)
            XCTAssertEqual(replacement.height, 40)
            XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
            XCTAssertEqual(
                gtkImageNativePaintablePointer(image),
                replacement.withNativeTexture { $0 }
            )
            do {
                _ = try UImage(contentsOfFile: fixtures.missingFilePath)
                XCTFail("A missing local image file must not construct UImage")
            } catch {}
        }
    }

    func testNaturalMeasurementTracksTextureAndScalarRequestsRemainDistinct() throws {
        let fixtures = try GTKImageFixtureFiles()
        let pathA = try fixtures.write(gtkImageFixtureABase64, as: "texture-a.png")
        let pathB = try fixtures.write(gtkImageFixtureBBase64, as: "texture-b.png")

        try MainActor.assumeIsolated {
            gtk_init()
            let first = try GTKTexture(contentsOfFile: pathA)
            let second = try GTKTexture(contentsOfFile: pathB)
            let image = UImage(first)
            let widgetIdentity = gtkImageNativeWidgetPointer(image)

            XCTAssertEqual(first.width, 40)
            XCTAssertEqual(first.height, 20)
            XCTAssertEqual(gtkImageNaturalMeasurement(image).width, 40)
            XCTAssertEqual(gtkImageNaturalMeasurement(image).height, 20)

            image.image(second)
            XCTAssertTrue(image.image === second)
            XCTAssertEqual(second.width, 20)
            XCTAssertEqual(second.height, 40)
            XCTAssertEqual(gtkImageNaturalMeasurement(image).width, 20)
            XCTAssertEqual(gtkImageNaturalMeasurement(image).height, 40)

            let requestedWidth: CGFloat = 76
            let requestedHeight: CGFloat = 53
            image.width(requestedWidth ! Float(1000))
            image.height(requestedHeight ! Float(1000))
            let intents = image._layoutConstraintStore.intents
            XCTAssertEqual(intents.count, 2)
            XCTAssertTrue(intents.allSatisfy { $0.lifecycle == .pendingContext })
            XCTAssertTrue(image._layoutNativeHandles.isEmpty)

            let parent = UView()
            parent.append(image)
            guard let widthIntent = intents.first(where: { $0.sourceAttribute == .width }),
                  let heightIntent = intents.first(where: { $0.sourceAttribute == .height }),
                  let widthHandle = image._layoutNativeHandles[widthIntent.replacementKey],
                  let heightHandle = image._layoutNativeHandles[heightIntent.replacementKey] else {
                return XCTFail("Expected scalar dimensions to materialize under a UView")
            }
            XCTAssertEqual(widthIntent.lifecycle, .materialized)
            XCTAssertEqual(heightIntent.lifecycle, .materialized)
            XCTAssertEqual(widthHandle.nativeConstant, Double(requestedWidth))
            XCTAssertEqual(heightHandle.nativeConstant, Double(requestedHeight))
            XCTAssertEqual(widthHandle.nativeStrength, 1001001000)
            XCTAssertEqual(heightHandle.nativeStrength, 1001001000)
            XCTAssertEqual(widthHandle.nativeTargetAttribute, Int32(GTK_CONSTRAINT_ATTRIBUTE_WIDTH.rawValue))
            XCTAssertEqual(heightHandle.nativeTargetAttribute, Int32(GTK_CONSTRAINT_ATTRIBUTE_HEIGHT.rawValue))
            XCTAssertNotEqual(gtkImageNaturalMeasurement(image).width, Int32(requestedWidth))
            XCTAssertNotEqual(gtkImageNaturalMeasurement(image).height, Int32(requestedHeight))

            image.image(first)
            XCTAssertTrue(image.image === first)
            XCTAssertEqual(gtkImageNaturalMeasurement(image).width, 40)
            XCTAssertEqual(gtkImageNaturalMeasurement(image).height, 20)
            XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
            XCTAssertTrue(widthHandle.isActive)
            XCTAssertTrue(heightHandle.isActive)
            XCTAssertEqual(parent.constraintCount, 2)
        }
    }

    func testModeTagAndBodyBuilderPreserveExactImageIdentity() throws {
        let fixtures = try GTKImageFixtureFiles()
        let pathA = try fixtures.write(gtkImageFixtureABase64, as: "texture-a.png")

        try MainActor.assumeIsolated {
            gtk_init()
            let texture = try GTKTexture(contentsOfFile: pathA)
            let image = UImage(texture)
            let widgetIdentity = gtkImageNativeWidgetPointer(image)
            let parent = UView {
                image
            }

            XCTAssertEqual(parent.children.count, 1)
            XCTAssertTrue(parent.children[0] === image)
            XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
            XCTAssertEqual(
                gtkImageNativePaintablePointer(image),
                texture.withNativeTexture { $0 }
            )

            XCTAssertTrue(image.mode(.scaleAspectFit) === image)
            if case .contain = image.contentFit {
            } else {
                XCTFail("scaleAspectFit must map to GTK contain")
            }
            XCTAssertTrue(image.mode(.scaleToFill) === image)
            if case .fill = image.contentFit {
            } else {
                XCTFail("scaleToFill must map to GTK fill")
            }
            XCTAssertTrue(image.mode(.scaleToFill) === image)

            XCTAssertTrue(image.tag(23) === image)
            XCTAssertEqual(image.tag, 23)
            image.tag = 24
            XCTAssertEqual(image.tag, 24)
            XCTAssertTrue(parent.children[0] === image)
            XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
            XCTAssertTrue(image.image === texture)
            XCTAssertEqual(
                gtkImageNativePaintablePointer(image),
                texture.withNativeTexture { $0 }
            )
        }
    }

    func testStateImageAttachmentDetachAndLatestValueReconcile() throws {
        let fixtures = try GTKImageFixtureFiles()
        let pathA = try fixtures.write(gtkImageFixtureABase64, as: "texture-a.png")
        let pathB = try fixtures.write(gtkImageFixtureBBase64, as: "texture-b.png")
        let pathLatest = try fixtures.write(gtkImageFixtureABase64, as: "texture-latest.png")

        MainActor.assumeIsolated { gtk_init() }
        let initial = try GTKTexture(contentsOfFile: pathA)
        let intermediate = try GTKTexture(contentsOfFile: pathB)
        let latest = try GTKTexture(contentsOfFile: pathLatest)
        let state = State<GTKTexture?>(wrappedValue: initial)

        let status = runGTKImageApp { application in
            let image = UImage(state)
            let widgetIdentity = gtkImageNativeWidgetPointer(image)
            XCTAssertTrue(image.image === initial)

            image._attachGTKRuntime(application.runtime)
            afterNextGTKImagePublicationCompletion(image, runtime: application.runtime) {
                XCTAssertTrue(image.image === intermediate)
                XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)

                afterNextGTKImagePublicationCompletion(image, runtime: application.runtime) {
                    XCTAssertTrue(image.image === latest)
                    XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
                    image._detachGTKRuntime()
                    application.quit()
                }

                enqueueGTKImageBackgroundStateMutation(
                    state,
                    value: initial,
                    runtime: application.runtime
                )
                image._detachGTKRuntime()
                state.wrappedValue = latest
                XCTAssertTrue(image.image === intermediate)

                image._attachGTKRuntime(application.runtime)
                XCTAssertTrue(image.image === latest)
                XCTAssertEqual(gtkImageNativeWidgetPointer(image), widgetIdentity)
            }

            enqueueGTKImageBackgroundStateMutation(
                state,
                value: intermediate,
                runtime: application.runtime
            )
        }

        XCTAssertEqual(status, 0)
    }

    func testStateImageNilAndDeinitInvalidateBindingOwnership() throws {
        let fixtures = try GTKImageFixtureFiles()
        let pathA = try fixtures.write(gtkImageFixtureABase64, as: "texture-a.png")
        MainActor.assumeIsolated { gtk_init() }
        let texture = try GTKTexture(contentsOfFile: pathA)
        let state = State<GTKTexture?>(wrappedValue: texture)

        let status = runGTKImageApp { application in
            let image = UImage(state)
            image._attachGTKRuntime(application.runtime)
            XCTAssertTrue(image.image === texture)
            state.wrappedValue = nil
            XCTAssertNil(image.image)
            image._detachGTKRuntime()

            let detachedState = State<GTKTexture?>(wrappedValue: texture)
            weak var weakImage: UImage?
            do {
                let temporaryImage = UImage(detachedState)
                weakImage = temporaryImage
                XCTAssertTrue(temporaryImage.image === texture)
            }
            XCTAssertNil(weakImage)

            detachedState.wrappedValue = nil
            XCTAssertNil(weakImage)
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testPublicSurfaceCensusAndStateBindingOwnership() throws {
        let production = try gtkImageProductionSource()
        let code = gtkImageCodeOnlySource(production)
        let declarations = try gtkImagePublicDeclarationLines(in: production)
        let expectedDeclarations: Set<String> = [
            "open class UImage: GTKPicture, DeclarativeProtocol {",
            "public typealias V = UImage",
            "public var declarativeView: UImage { self }",
            "public enum ContentMode: Sendable {",
            "public override init() {",
            "public init(_ image: GTKTexture?) {",
            "public init(_ image: State<GTKTexture?>) {",
            "public convenience init(contentsOfFile path: String) throws {",
            "public var image: GTKTexture? {",
            "public func image(_ image: GTKTexture?) -> Self {",
            "public func load(contentsOfFile path: String) throws -> Self {",
            "public func mode(_ mode: ContentMode) -> Self {",
            "public var tag: Int {",
            "public func tag(_ value: Int) -> Self {",
        ]

        XCTAssertEqual(declarations.count, expectedDeclarations.count)
        XCTAssertEqual(Set(declarations), expectedDeclarations)
        XCTAssertTrue(code.contains("case scaleToFill"))
        XCTAssertTrue(code.contains("case scaleAspectFit"))
        XCTAssertFalse(code.contains("scaleAspectFill"))
        for forbidden in [
            "public func load(url:",
            "public init(url:",
            "public init(named:",
            "public var data:",
            "public func tint(",
            "clipsToBounds",
            "URL",
            "downloadImage",
        ] {
            XCTAssertFalse(code.contains(forbidden), "Unexpected product surface: \(forbidden)")
        }
        XCTAssertTrue(code.contains("LinuxGTKFluentPropertyBinding<GTKImagePublicationToken>"))
        XCTAssertTrue(code.contains(".hold(in: stateBindingHolder)"))
        XCTAssertTrue(code.contains("imageBindings.forEach { $0.attach(to: runtime) }"))
        XCTAssertTrue(code.contains("imageBindings.forEach { $0.detach() }"))
        XCTAssertTrue(code.contains("imageBindings.forEach { $0.invalidate() }"))
        XCTAssertTrue(code.contains("_layoutSoloMaterializationRequiresParentContext: Bool { true }"))
        XCTAssertTrue(code.contains("_GTKLayoutHostRegistry.shared.register(self)"))
        XCTAssertTrue(code.contains("var _gtkLayoutView: GTKView { self }"))
        XCTAssertFalse(code.contains("public extension UImage"))
        XCTAssertFalse(code.contains("GTKPicture("))
    }
}

#endif
