#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

private func runStackLifecycleGTKApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.p05.stack.dynamic.child",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

@MainActor
private func stackNativeIdentity(_ view: GTKView) -> OpaquePointer {
    view.withNativeWidget { $0 }
}

@MainActor
private func stackNativeParent(_ view: GTKView) -> OpaquePointer? {
    view.withNativeWidget { pointer in
        gtk_widget_get_parent(UnsafeMutablePointer<GtkWidget>(pointer))
    }
    .map { OpaquePointer($0) }
}

@MainActor
private final class GTKStackLifecycleCountingView: GTKView, _GTKRuntimeAttachable {
    private(set) var attachInvocationCount = 0
    private(set) var detachInvocationCount = 0
    private(set) var attachedRuntimeIdentity: GTKMainActorRuntime?

    func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        attachInvocationCount += 1
        if let attachedRuntimeIdentity {
            precondition(attachedRuntimeIdentity === runtime, "Counting view attached to a different runtime")
            return
        }
        attachedRuntimeIdentity = runtime
    }

    func _detachGTKRuntime() {
        detachInvocationCount += 1
        attachedRuntimeIdentity = nil
    }
}

final class GTKStackDynamicChildLifecycleTests: XCTestCase {
    func testDirectAppendWhileAttachedAttachesOnceAndPublishesState() {
        let state = State(wrappedValue: "initial")
        let status = runStackLifecycleGTKApp { application in
            let stack = UStackView()
            let child = GTKStackLifecycleCountingView()
            let label = UText(state)
            let stackIdentity = stackNativeIdentity(stack)
            let childIdentity = stackNativeIdentity(child)
            let labelIdentity = stackNativeIdentity(label)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            stack.append(child)

            XCTAssertEqual(stack.children.count, 1)
            XCTAssertTrue(stack.children.first === child)
            XCTAssertEqual(stackNativeParent(child), stackIdentity)
            XCTAssertEqual(stackNativeIdentity(child), childIdentity)
            XCTAssertEqual(child.attachInvocationCount, 1)
            XCTAssertEqual(child.detachInvocationCount, 0)
            XCTAssertTrue(child.attachedRuntimeIdentity === application.runtime)

            stack.append(label)

            XCTAssertEqual(stack.children.count, 2)
            XCTAssertTrue(stack.children.last === label)
            XCTAssertEqual(stackNativeParent(label), stackIdentity)
            XCTAssertEqual(label.text, "initial")

            state.wrappedValue = "direct-live"

            XCTAssertEqual(label.text, "direct-live")
            XCTAssertEqual(stackNativeIdentity(label), labelIdentity)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testDirectRemoveDetachesOnceAndSuppressesDetachedState() {
        let state = State(wrappedValue: "attached-text")
        let status = runStackLifecycleGTKApp { application in
            let stack = UStackView()
            let child = GTKStackLifecycleCountingView()
            let label = UText(state)
            let stackIdentity = stackNativeIdentity(stack)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            stack.append(child)
            stack.append(label)
            stack.remove(child)

            XCTAssertEqual(stack.children.count, 1)
            XCTAssertTrue(stack.children.first === label)
            XCTAssertTrue(stackNativeParent(child) != stackIdentity)
            XCTAssertEqual(child.detachInvocationCount, 1)
            XCTAssertNil(child.attachedRuntimeIdentity)

            stack.remove(child)

            XCTAssertEqual(child.detachInvocationCount, 1)

            stack.remove(label)
            state.wrappedValue = "detached-desired"

            XCTAssertEqual(state.wrappedValue, "detached-desired")
            XCTAssertEqual(label.text, "attached-text")

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testReappendAttachesAgainAndMaterializesLatestDesiredState() {
        let state = State(wrappedValue: "initial")
        let status = runStackLifecycleGTKApp { application in
            let stack = UStackView()
            let child = GTKStackLifecycleCountingView()
            let label = UText(state)
            let childIdentity = stackNativeIdentity(child)
            let labelIdentity = stackNativeIdentity(label)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            stack.append(child)
            XCTAssertEqual(child.attachInvocationCount, 1)

            stack.remove(child)
            XCTAssertEqual(child.detachInvocationCount, 1)

            stack.append(child)
            XCTAssertEqual(child.attachInvocationCount, 2)
            XCTAssertEqual(child.detachInvocationCount, 1)
            XCTAssertEqual(stackNativeIdentity(child), childIdentity)
            XCTAssertTrue(child.attachedRuntimeIdentity === application.runtime)

            stack.append(label)
            XCTAssertEqual(label.text, "initial")

            stack.remove(label)
            state.wrappedValue = "detached-desired"

            XCTAssertEqual(label.text, "initial")

            stack.append(label)

            XCTAssertEqual(label.text, "detached-desired")

            state.wrappedValue = "live-after-reappend"

            XCTAssertEqual(label.text, "live-after-reappend")
            XCTAssertEqual(stackNativeIdentity(label), labelIdentity)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testConstructorBodyAttachesOnlyAfterRuntimeInstallation() {
        let status = runStackLifecycleGTKApp { application in
            let child = GTKStackLifecycleCountingView()
            let stack = UStackView { child }
            let stackIdentity = stackNativeIdentity(stack)

            XCTAssertEqual(stack.children.count, 1)
            XCTAssertTrue(stack.children.first === child)
            XCTAssertEqual(stackNativeParent(child), stackIdentity)
            XCTAssertEqual(child.attachInvocationCount, 0)
            XCTAssertNil(child.attachedRuntimeIdentity)

            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            XCTAssertEqual(child.attachInvocationCount, 1)
            XCTAssertTrue(child.attachedRuntimeIdentity === application.runtime)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testSubviewsWhileAttachedAttachesExactlyOnce() {
        let status = runStackLifecycleGTKApp { application in
            let stack = UStackView()
            let child = GTKStackLifecycleCountingView()
            let stackIdentity = stackNativeIdentity(stack)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            stack.subviews { child }

            XCTAssertEqual(stack.children.count, 1)
            XCTAssertTrue(stack.children.first === child)
            XCTAssertEqual(stackNativeParent(child), stackIdentity)
            XCTAssertEqual(child.attachInvocationCount, 1)
            XCTAssertEqual(child.detachInvocationCount, 0)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testDuplicateAndSameNativeAliasAppendDoNotAttachAgain() {
        let status = runStackLifecycleGTKApp { application in
            let stack = UStackView()
            let child = GTKStackLifecycleCountingView()
            let stackIdentity = stackNativeIdentity(stack)
            let childIdentity = stackNativeIdentity(child)
            let nativeWindow = application.makeWindow()
            let window = Window { stack }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            stack.append(child)
            XCTAssertEqual(child.attachInvocationCount, 1)

            guard let alias = GTKView(retainingBorrowedNativeWidget: childIdentity) else {
                return XCTFail("Expected a borrowed wrapper over the counting child")
            }

            stack.append(child)
            stack.append(alias)

            XCTAssertEqual(stack.children.count, 1)
            XCTAssertTrue(stack.children.first === child)
            XCTAssertEqual(stackNativeParent(child), stackIdentity)
            XCTAssertEqual(stackNativeIdentity(child), childIdentity)
            XCTAssertEqual(child.attachInvocationCount, 1)
            XCTAssertEqual(child.detachInvocationCount, 0)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testNonOwnerAliasAndRepeatedRemoveDoNotDetachAgain() {
        let status = runStackLifecycleGTKApp { application in
            let stackA = UStackView()
            let stackB = UStackView()
            let root = UStackView {
                stackA
                stackB
            }
            let child = GTKStackLifecycleCountingView()
            let childIdentity = stackNativeIdentity(child)
            let stackAIdentity = stackNativeIdentity(stackA)
            let nativeWindow = application.makeWindow()
            let window = Window { root }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            stackA.append(child)
            XCTAssertEqual(child.attachInvocationCount, 1)

            stackB.remove(child)

            XCTAssertEqual(child.detachInvocationCount, 0)
            XCTAssertTrue(stackB.children.isEmpty)
            XCTAssertEqual(stackA.children.count, 1)

            guard let alias = GTKView(retainingBorrowedNativeWidget: childIdentity) else {
                return XCTFail("Expected a borrowed wrapper over the counting child")
            }

            stackA.remove(alias)

            XCTAssertEqual(child.detachInvocationCount, 0)
            XCTAssertEqual(stackA.children.count, 1)
            XCTAssertEqual(stackNativeParent(child), stackAIdentity)

            stackA.remove(child)

            XCTAssertEqual(child.detachInvocationCount, 1)
            XCTAssertTrue(stackA.children.isEmpty)
            XCTAssertTrue(stackNativeParent(child) != stackAIdentity)

            stackA.remove(child)

            XCTAssertEqual(child.detachInvocationCount, 1)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }

    func testUViewChildrenRefreshSpecializedParentHierarchyOnAppendPaths() {
        let status = runStackLifecycleGTKApp { application in
            let stack = UStackView()
            let constructorStack = UStackView {
                UView().topToSuperview(4)
            }
            guard let constructorChild = constructorStack.children.first as? UView else {
                return XCTFail("Expected the constructor child to be retained")
            }

            XCTAssertEqual(constructorChild._layoutLastMaterializationDiagnostic, .specializedParent)
            XCTAssertEqual(constructorChild._layoutConstraintStore.intents.first?.lifecycle, .pendingContext)

            let root = UStackView {
                stack
                constructorStack
            }
            let nativeWindow = application.makeWindow()
            let window = Window { root }
            window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)

            XCTAssertEqual(constructorChild._layoutLastMaterializationDiagnostic, .specializedParent)

            let directChild = UView().topToSuperview(2)

            XCTAssertNil(directChild._layoutLastMaterializationDiagnostic)

            stack.append(directChild)

            XCTAssertEqual(directChild._layoutLastMaterializationDiagnostic, .specializedParent)
            XCTAssertEqual(directChild._layoutConstraintStore.intents.first?.lifecycle, .pendingContext)
            XCTAssertEqual(stack.children.count, 1)

            let bodyChild = UView().topToSuperview(3)

            stack.subviews { bodyChild }

            XCTAssertEqual(bodyChild._layoutLastMaterializationDiagnostic, .specializedParent)
            XCTAssertEqual(bodyChild._layoutConstraintStore.intents.first?.lifecycle, .pendingContext)
            XCTAssertEqual(stack.children.count, 2)

            let counter = GTKStackLifecycleCountingView()

            stack.append(counter)
            stack.append(directChild)
            guard let alias = GTKView(retainingBorrowedNativeWidget: stackNativeIdentity(counter)) else {
                return XCTFail("Expected a borrowed wrapper over the counting child")
            }
            stack.append(alias)

            XCTAssertEqual(stack.children.count, 3)
            XCTAssertEqual(counter.attachInvocationCount, 1)
            XCTAssertEqual(counter.detachInvocationCount, 0)

            stack.remove(directChild)

            XCTAssertTrue(stack.children.count == 2)
            XCTAssertTrue(stackNativeParent(directChild) == nil)

            stack.append(directChild)

            XCTAssertEqual(directChild._layoutLastMaterializationDiagnostic, .specializedParent)
            XCTAssertEqual(stack.children.count, 3)

            window._teardownGTKHierarchy()
            application.quit()
        }
        XCTAssertEqual(status, 0)
    }
}

#endif
