#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

@MainActor
private final class GTKInlineBindingProbe: @unchecked Sendable {
    weak var mappedState: State<String>?
    weak var textView: UText?
    var text: UText?
}

private func runGTKInlineBindingApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.inline-derived-binding",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

@MainActor
private func attachGTKInlineMappedText(
    source: State<Int>,
    probe: GTKInlineBindingProbe,
    runtime: GTKMainActorRuntime
) {
    let mappedState = source.map { "value=\($0)" }
    probe.mappedState = mappedState
    let label = UText(mappedState)
    probe.textView = label
    probe.text = label
    label._attachGTKRuntime(runtime)
}

@MainActor
final class GTKInlineDerivedStateBindingLifetimeTests: XCTestCase {
    func testInlineMappedUTextStateSurvivesScopeAndReleasesWithWidgetTeardown() async {
        let source = State(wrappedValue: 0)
        let probe = GTKInlineBindingProbe()

        let status = runGTKInlineBindingApp { application in
            attachGTKInlineMappedText(
                source: source,
                probe: probe,
                runtime: application.runtime
            )

            XCTAssertNotNil(probe.mappedState)
            XCTAssertNotNil(probe.textView)

            guard let label = probe.text else {
                XCTFail("Expected inline-bound GTK label")
                application.quit()
                return
            }

            XCTAssertEqual(label.text, "value=0")

            XCTAssertTrue(application.runtime.isProcessEntryThread)
            source.wrappedValue = 1
            XCTAssertEqual(label.text, "value=1")
            label._detachGTKRuntime()
            probe.text = nil
            application.quit()
        }

        XCTAssertEqual(status, 0)
        XCTAssertNil(probe.textView)
        XCTAssertNil(probe.mappedState)
    }
}

#endif
