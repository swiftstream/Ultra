#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

private func runDynamicChildGTKApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.p04.dynamic.child",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

private final class GTKDynamicChildActionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }
}

@MainActor
private func emitDynamicChildClicked(_ button: GTKButton) {
    button.withNativeButton { nativeButton in
        let signalID = "clicked".withCString { name in
            g_signal_lookup(name, gtk_button_get_type())
        }
        precondition(signalID != 0)
        var instance = GValue()
        g_value_init_from_instance(&instance, UnsafeMutableRawPointer(nativeButton))
        g_signal_emitv(&instance, signalID, 0, nil)
        g_value_unset(&instance)
    }
}

@MainActor
private func nativeDynamicChildIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

final class GTKViewDynamicChildLifecycleTests: XCTestCase {
    func testDirectAppendAttachesStateBackedTextRuntime() {
        let state = State(wrappedValue: "initial")
        let status = runDynamicChildGTKApp { application in
            let root = UView()
            let label = UText(state)
            let identity = nativeDynamicChildIdentity(label)
            let nativeWindow = application.makeWindow()
            let window = Window { root }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            XCTAssertEqual(label.text, "initial")

            root.append(label)

            XCTAssertEqual(root.children.count, 1)
            XCTAssertTrue(root.children[0] === label)
            XCTAssertEqual(nativeDynamicChildIdentity(label), identity)

            state.wrappedValue = "appended-live"
            XCTAssertEqual(label.text, "appended-live")
            XCTAssertEqual(nativeDynamicChildIdentity(label), identity)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testDirectRemoveSuppressesNativeTextAndReappendMaterializesLatestDesired() {
        let state = State(wrappedValue: "initial")
        let status = runDynamicChildGTKApp { application in
            let label = UText(state)
            let root = UView { label }
            let identity = nativeDynamicChildIdentity(label)
            let nativeWindow = application.makeWindow()
            let window = Window { root }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            XCTAssertEqual(label.text, "initial")

            root.remove(label)
            XCTAssertTrue(root.children.isEmpty)

            state.wrappedValue = "detached-desired"
            XCTAssertEqual(state.wrappedValue, "detached-desired")
            XCTAssertEqual(label.text, "initial")

            root.append(label)
            XCTAssertEqual(label.text, "detached-desired")

            state.wrappedValue = "live-after-reappend"
            XCTAssertEqual(label.text, "live-after-reappend")
            XCTAssertEqual(nativeDynamicChildIdentity(label), identity)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testNestedRemoveDisconnectsButtonSignalAndReappendRestoresExactlyOnce() {
        let titleState = State(wrappedValue: "first-title")
        let actionCount = GTKDynamicChildActionCounter()
        let status = runDynamicChildGTKApp { application in
            let button = UButton(titleState)
            _ = button.onAction { actionCount.increment() }
            let nested = UView { button }
            let root = UView { nested }
            let rootIdentity = nativeDynamicChildIdentity(root)
            let nestedIdentity = nativeDynamicChildIdentity(nested)
            let buttonIdentity = nativeDynamicChildIdentity(button)
            let nativeWindow = application.makeWindow()
            let window = Window { root }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            emitDynamicChildClicked(button)
            XCTAssertEqual(actionCount.value, 1)

            root.remove(nested)
            XCTAssertTrue(root.children.isEmpty)

            titleState.wrappedValue = "detached-title"
            XCTAssertEqual(titleState.wrappedValue, "detached-title")
            XCTAssertEqual(button.label, "first-title")

            emitDynamicChildClicked(button)
            XCTAssertEqual(actionCount.value, 1)

            root.append(nested)
            XCTAssertEqual(button.label, "detached-title")

            emitDynamicChildClicked(button)
            XCTAssertEqual(actionCount.value, 2)

            XCTAssertEqual(nativeDynamicChildIdentity(root), rootIdentity)
            XCTAssertEqual(nativeDynamicChildIdentity(nested), nestedIdentity)
            XCTAssertEqual(nativeDynamicChildIdentity(button), buttonIdentity)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testDynamicBodyAppendAfterAttachMaterializesStateAndPreservesIdentity() {
        let state = State(wrappedValue: "body-initial")
        let status = runDynamicChildGTKApp { application in
            let root = UView()
            let label = UText(state)
            let identity = nativeDynamicChildIdentity(label)
            let nativeWindow = application.makeWindow()
            let window = Window { root }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            XCTAssertTrue(root.children.isEmpty)

            root.body { label }

            XCTAssertEqual(root.children.count, 1)
            XCTAssertTrue(root.children[0] === label)
            XCTAssertEqual(nativeDynamicChildIdentity(label), identity)

            state.wrappedValue = "body-live"
            XCTAssertEqual(label.text, "body-live")

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }
}

#endif
