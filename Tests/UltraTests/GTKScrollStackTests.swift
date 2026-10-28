#if ULTRA_GTK_TESTS

import Foundation
import UltraCGTK
import UltraGTK
import XCTest
@testable import Ultra

// MARK: - Scope and frozen-surface reference

/// Focused product rows for the Linux/GTK scroll-stack pair: plan §15-§20 and §22-§23 of
/// `GTK_SCROLL_STACK_PAIR_PRODUCT_PLAN_02_FROZEN.md` plus §D of `DESIGN_LOCK.md`, and the §27/§30 real
/// logged-in Wayland rows.
///
/// This pass owns the shared harness, **T01-T26**, and the single real-Wayland scenario carrying
/// **W01-W25** at the bottom of the test class.
///
/// Two harness facts drive the shape of every helper below, and both are re-proved inside the rows
/// rather than assumed:
///
/// 1. **Connection cardinality.** `Mirror(reflecting:)` on a `UVScrollStack`/`UHScrollStack` puts the
///    subclass's *own* stored properties in the FIRST mirror level, while `UScrollView`'s
///    `horizontalPositionConnection`/`verticalPositionConnection` live in `superclassMirror`. Every
///    connection reader here walks the whole `superclassMirror` chain, because a first-level-only
///    reader silently reports zero connections and would make T12/T13 unfalsifiable. T12 records that
///    blindness as its own harness falsifier.
/// 2. **Toolkit-owned viewport.** GTK4 wraps a non-scrollable scrolled-window child in its own
///    `GtkViewport`, so native containment is proved by *walking* the ancestor chain (the proven
///    `scrollHolds` idiom) and never by comparing an immediate parent pointer.
///
/// `innerStack` is module-internal on both products, so exact document identity is asserted through
/// `@testable import Ultra`, while native containment is proved independently through the hierarchy
/// walk. `UltraCGTK` is used here only inside the purposes §22 allows for tests — native
/// identity/policy/hierarchy observation, independent native `GtkAdjustment` readback, and forced-positive
/// suppressed-range `gtk_adjustment_configure` — and no new product API is introduced or required by any
/// row.

// MARK: - Observation-only native helpers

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

/// The full native parent chain of a widget, innermost first.
@MainActor
private func stackNativeAncestors(_ view: GTKView) -> [OpaquePointer] {
    var ancestors: [OpaquePointer] = []
    var next = stackNativeParent(view)
    while let current = next {
        ancestors.append(current)
        next = gtk_widget_get_parent(UnsafeMutablePointer<GtkWidget>(current)).map { OpaquePointer($0) }
    }
    return ancestors
}

/// Observation only: whether `document` really sits inside `scroll`'s native hierarchy. The chain is
/// walked rather than compared to a direct parent, because GTK4 may own a `GtkViewport` in between.
@MainActor
private func stackHolds(_ scroll: UScrollView, _ document: GTKView) -> Bool {
    stackNativeAncestors(document).contains(stackNativeIdentity(scroll))
}

/// The widget currently occupying the scrolled window's single document slot.
@MainActor
private func stackDocumentSlot(_ scroll: UScrollView) -> OpaquePointer? {
    scroll.withNativeWidget { pointer in
        gtk_scrolled_window_get_child(pointer)
    }
    .map { OpaquePointer($0) }
}

@MainActor
private func stackNativeChildPointers(of widget: OpaquePointer) -> [OpaquePointer] {
    var children: [OpaquePointer] = []
    var next: OpaquePointer? = gtk_widget_get_first_child(UnsafeMutablePointer<GtkWidget>(widget))
        .map { OpaquePointer($0) }
    while let current = next {
        children.append(current)
        next = gtk_widget_get_next_sibling(UnsafeMutablePointer<GtkWidget>(current)).map { OpaquePointer($0) }
    }
    return children
}

/// The native single-child chain from the document slot down to the document. A count other than `1`
/// on any level above the document is a second document, which §8 forbids.
private struct StackDocumentSpine {
    let levelChildCountsAboveDocument: [Int]
    let reachedDocument: Bool
}

@MainActor
private func stackDocumentSpine(_ scroll: UScrollView, to document: GTKView) -> StackDocumentSpine {
    let documentPointer = stackNativeIdentity(document)
    var counts: [Int] = []
    var reached = false
    var current = stackDocumentSlot(scroll)
    var depth = 0
    while let node = current, depth < 8 {
        depth += 1
        if node == documentPointer {
            reached = true
            break
        }
        let children = stackNativeChildPointers(of: node)
        counts.append(children.count)
        current = children.first
    }
    return StackDocumentSpine(levelChildCountsAboveDocument: counts, reachedDocument: reached)
}

/// True when the document slot is the inner stack itself, or a toolkit wrapper whose only native child
/// is the inner stack. Either shape is GTK4-correct; both are exactly one document. What is rejected is
/// a slot holding more than one child, or a slot that never reaches the inner stack.
@MainActor
private func stackSlotResolvesToTheSingleDocument(_ scroll: UScrollView, _ document: GTKView) -> Bool {
    let documentPointer = stackNativeIdentity(document)
    guard let slot = stackDocumentSlot(scroll) else { return false }
    if slot == documentPointer { return true }
    return stackNativeChildPointers(of: slot) == [documentPointer]
}

/// Both scrollbar policies read back off the native widget through GTK4's own
/// `gtk_scrolled_window_get_policy()`, so a policy the product never materialized stays distinguishable
/// from a claim. GTK defaults a fresh scrolled window to `AUTOMATIC`/`AUTOMATIC`, so a `NEVER` axis can
/// only be the product's doing; the rows still pair that with the structural initializer proof, exactly
/// as the sibling harness does.
@MainActor
private func stackNativePolicy(
    _ scroll: GTKScrolledWindow
) -> (horizontal: GtkPolicyType, vertical: GtkPolicyType) {
    var horizontal = GTK_POLICY_ALWAYS
    var vertical = GTK_POLICY_ALWAYS
    scroll.withNativeWidget { pointer in
        gtk_scrolled_window_get_policy(pointer, &horizontal, &vertical)
    }
    return (horizontal, vertical)
}

// MARK: - Structural (Mirror) readers

/// Every mirror level from the dynamic type up through the whole superclass chain. Nothing below uses a
/// first-level-only read, which cannot see the inherited base product's stored connections.
@MainActor
private func stackMirrorLevels(_ object: AnyObject) -> [Mirror] {
    var levels: [Mirror] = []
    var current: Mirror? = Mirror(reflecting: object)
    while let level = current {
        levels.append(level)
        current = level.superclassMirror
    }
    return levels
}

/// The product's stored signal connections, read structurally across the whole chain. A duplicated live
/// connection is invisible behaviorally (the product's exact-point guard suppresses the second
/// assignment), so stored identity is the only falsifiable observation.
@MainActor
private func stackSignalConnections(_ object: AnyObject) -> [String: GTKSignalConnection] {
    var found: [String: GTKSignalConnection] = [:]
    for level in stackMirrorLevels(object) {
        for child in level.children {
            guard let label = child.label, let connection = child.value as? GTKSignalConnection else {
                continue
            }
            found[label] = connection
        }
    }
    return found
}

private let stackBaseConnectionLabels: Set<String> = [
    "horizontalPositionConnection",
    "verticalPositionConnection",
]

/// Stored-collection cardinality for one label, searched across the whole superclass chain. This is how
/// T11 proves the spacing binding is inner-stack-owned rather than wrapper-owned.
@MainActor
private func stackStoredCollectionCount(in object: AnyObject, labelled label: String) -> Int? {
    for level in stackMirrorLevels(object) {
        for child in level.children where child.label == label {
            return Mirror(reflecting: child.value).children.count
        }
    }
    return nil
}

/// The stored runtime of an attachable object, or `nil` when it holds none.
@MainActor
private func stackStoredAttachedRuntime(of object: AnyObject) -> GTKMainActorRuntime? {
    for level in stackMirrorLevels(object) {
        for child in level.children where child.label == "attachedRuntime" {
            return child.value as? GTKMainActorRuntime
        }
    }
    return nil
}

/// Binding/listener storage held by the *subclass's own* first mirror level — the only place a
/// wrapper-owned shadow spacing listener could appear. Inherited base storage is deliberately excluded,
/// because the contract under test is that the scroll-stack subclass owns no spacing binding of its own.
@MainActor
private func stackOwnLevelListenerStorage(_ object: AnyObject) -> [String] {
    Mirror(reflecting: object).children.compactMap { child in
        guard let label = child.label else { return nil }
        let typeName = String(reflecting: Mirror(reflecting: child.value).subjectType)
        let isListenerStorage =
            typeName.contains("LinuxGTKFluentPropertyBinding")
            || typeName.contains("TempStatesHolder")
            || typeName.contains("State<")
            || label.contains("Binding")
            || label.contains("Holder")
        return isListenerStorage ? "\(label):\(typeName)" : nil
    }
}

@MainActor
private func stackChildIdentities(_ container: GTKBox) -> [ObjectIdentifier] {
    container.children.map { ObjectIdentifier($0) }
}

// MARK: - Machine-readable per-row evidence

/// Every focused row asserts through real XCTest assertions *and* prints greppable evidence.
/// `SS_T <id> key=<check> result=PASS|FAIL` is emitted per assertion, and `finish()` emits the
/// `SS_T <id> result=PASS` row line only when the row recorded at least one assertion and none failed,
/// so a row that silently proved nothing cannot report PASS.
private final class StackReporter: @unchecked Sendable {
    private let lock = NSLock()
    private let row: String
    private var recorded = 0
    private var failures: [String] = []

    init(row: String) {
        self.row = row
    }

    func prove(
        _ key: String,
        _ condition: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        lock.lock()
        recorded += 1
        if !condition { failures.append(key) }
        lock.unlock()
        XCTAssertTrue(condition, "SS_T \(row) key=\(key)", file: file, line: line)
        print("SS_T \(row) key=\(key) result=\(condition ? "PASS" : "FAIL")")
    }

    func equal<T: Equatable>(
        _ key: String,
        _ lhs: T,
        _ rhs: T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let matched = lhs == rhs
        lock.lock()
        recorded += 1
        if !matched { failures.append(key) }
        lock.unlock()
        XCTAssertEqual(lhs, rhs, "SS_T \(row) key=\(key)", file: file, line: line)
        print("SS_T \(row) key=\(key) result=\(matched ? "PASS" : "FAIL")")
    }

    func finish(file: StaticString = #filePath, line: UInt = #line) {
        lock.lock()
        let checks = recorded
        let failed = failures
        lock.unlock()
        XCTAssertTrue(checks > 0, "SS_T \(row) recorded no assertions", file: file, line: line)
        XCTAssertEqual(failed, [], "SS_T \(row) failed keys=\(failed)", file: file, line: line)
        print("SS_T \(row) result=\(checks > 0 && failed.isEmpty ? "PASS" : "FAIL")")
    }
}

// MARK: - Application harness

/// Synchronous in-loop harness, mirroring the proven scroll-view harness: the body runs while
/// `GTKApplication.run()` owns the process entry thread and the runtime is active, so runtime attach,
/// base signal registration, and fluent-binding publication all take the real product path.
private func runScrollStackGTKApp(
    _ body: @escaping @MainActor (GTKApplication) -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.scrollstack.product",
            nonUnique: true
        )
        _ = application.onActivate(body)
        return application.run()
    }
}

// MARK: - Test-owned observable document

/// A child placed inside the product's inner stack that counts every runtime attach/detach invocation
/// the cascade makes on it, so a duplicated or shadow lifecycle shows up as `2` instead of as a silent
/// final state.
@MainActor
private final class StackCountingDocument: GTKView, _GTKRuntimeAttachable {
    private let name: String
    private(set) var attachInvocationCount = 0
    private(set) var detachInvocationCount = 0
    private(set) var attachedRuntimeIdentity: GTKMainActorRuntime?

    init(name: String) {
        self.name = name
        super.init()
    }

    func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {
        attachInvocationCount += 1
        if let attachedRuntimeIdentity {
            precondition(
                attachedRuntimeIdentity === runtime,
                "Counting document '\(name)' attached to a different runtime"
            )
            return
        }
        attachedRuntimeIdentity = runtime
    }

    func _detachGTKRuntime() {
        detachInvocationCount += 1
        attachedRuntimeIdentity = nil
    }
}

// MARK: - Tests

final class GTKScrollStackTests: XCTestCase {
    // T01 — V: one inherited native scrolled-window identity and exactly one inner `UVStack` document,
    // with no wrapper document and no second scrolled window (§6/§8).
    func testVerticalScrollStackIsOneScrolledWindowWithOneInnerStackDocument() {
        let reporter = StackReporter(row: "T01")
        MainActor.assumeIsolated {
            gtk_init()
            let stack = UVScrollStack()
            let identity = stackNativeIdentity(stack)
            let inner = stack.innerStack
            let innerIdentity = stackNativeIdentity(inner)
            let asScrollView: UScrollView = stack
            let asView: GTKView = stack

            reporter.equal("nativeIdentityStableAcrossCasts", stackNativeIdentity(asScrollView), identity)
            reporter.equal("nativeIdentityStableAsPlainView", stackNativeIdentity(asView), identity)
            reporter.prove("documentIsExactlyUVStack", type(of: inner) == UVStack.self)
            reporter.prove("innerStackIsNotTheScrolledWindow", innerIdentity != identity)
            reporter.prove("innerStackIsInsideTheNativeHierarchy", stackHolds(asScrollView, inner))
            reporter.prove("documentSlotResolvesToExactlyOneDocument", stackSlotResolvesToTheSingleDocument(asScrollView, inner))
            let spine = stackDocumentSpine(asScrollView, to: inner)
            reporter.prove("spineReachesTheInnerStack", spine.reachedDocument)
            reporter.prove(
                "spineCarriesExactlyOneChildPerLevel",
                spine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 }
            )
            reporter.equal("innerStackStartsWithNoChildren", inner.children.count, 0)
            reporter.prove("innerStackIdentityIsStableOnSecondRead", stack.innerStack === inner)
        }
        reporter.finish()
    }

    // T02 — H mirror of T01 with the inner `UHStack` (§7/§8).
    func testHorizontalScrollStackIsOneScrolledWindowWithOneInnerStackDocument() {
        let reporter = StackReporter(row: "T02")
        MainActor.assumeIsolated {
            gtk_init()
            let stack = UHScrollStack()
            let identity = stackNativeIdentity(stack)
            let inner = stack.innerStack
            let innerIdentity = stackNativeIdentity(inner)
            let asScrollView: UScrollView = stack
            let asView: GTKView = stack

            reporter.equal("nativeIdentityStableAcrossCasts", stackNativeIdentity(asScrollView), identity)
            reporter.equal("nativeIdentityStableAsPlainView", stackNativeIdentity(asView), identity)
            reporter.prove("documentIsExactlyUHStack", type(of: inner) == UHStack.self)
            reporter.prove("innerStackIsNotTheScrolledWindow", innerIdentity != identity)
            reporter.prove("innerStackIsInsideTheNativeHierarchy", stackHolds(asScrollView, inner))
            reporter.prove("documentSlotResolvesToExactlyOneDocument", stackSlotResolvesToTheSingleDocument(asScrollView, inner))
            let spine = stackDocumentSpine(asScrollView, to: inner)
            reporter.prove("spineReachesTheInnerStack", spine.reachedDocument)
            reporter.prove(
                "spineCarriesExactlyOneChildPerLevel",
                spine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 }
            )
            reporter.equal("innerStackStartsWithNoChildren", inner.children.count, 0)
            reporter.prove("innerStackIdentityIsStableOnSecondRead", stack.innerStack === inner)
        }
        reporter.finish()
    }

    // T03 — both policies read back natively: V never/automatic, H automatic/never (§6/§7). A bare
    // scrolled window and a bare `UScrollView` are the controls that show GTK's own default can never
    // produce the confined axis.
    func testScrollPoliciesReadBackExactlyOnTheNativeWidget() {
        let reporter = StackReporter(row: "T03")
        MainActor.assumeIsolated {
            gtk_init()
            let vertical = UVScrollStack()
            let horizontal = UHScrollStack()
            let controlScroll = UScrollView()
            let bareWindow = GTKScrolledWindow()

            let verticalPolicy = stackNativePolicy(vertical)
            reporter.prove("verticalWrapperConfinesHorizontalAxis", verticalPolicy.horizontal == GTK_POLICY_NEVER)
            reporter.prove("verticalWrapperScrollsVertically", verticalPolicy.vertical == GTK_POLICY_AUTOMATIC)

            let horizontalPolicy = stackNativePolicy(horizontal)
            reporter.prove("horizontalWrapperScrollsHorizontally", horizontalPolicy.horizontal == GTK_POLICY_AUTOMATIC)
            reporter.prove("horizontalWrapperConfinesVerticalAxis", horizontalPolicy.vertical == GTK_POLICY_NEVER)

            let controlPolicy = stackNativePolicy(controlScroll)
            reporter.prove(
                "baseScrollKeepsAutomaticBothAxes",
                controlPolicy.horizontal == GTK_POLICY_AUTOMATIC && controlPolicy.vertical == GTK_POLICY_AUTOMATIC
            )
            let barePolicy = stackNativePolicy(bareWindow)
            reporter.prove(
                "gtkDefaultIsAutomaticBothAxesSoNeverProvesProductAction",
                barePolicy.horizontal == GTK_POLICY_AUTOMATIC && barePolicy.vertical == GTK_POLICY_AUTOMATIC
            )
            reporter.prove(
                "confinedAxesDifferFromTheNativeDefault",
                verticalPolicy.horizontal != barePolicy.horizontal
                    && horizontalPolicy.vertical != barePolicy.vertical
            )
            reporter.prove(
                "theTwoWrappersAreAxesMirrorImages",
                verticalPolicy.horizontal == horizontalPolicy.vertical
                    && verticalPolicy.vertical == horizontalPolicy.horizontal
            )
        }
        reporter.finish()
    }

    // T04 — V `@BodyBuilder` initializer puts the flattened roots into the one inner stack in
    // deterministic source order and does not replace the document (§6/§9).
    func testVerticalBodyBuilderInitializerAppendsMultipleRootsInOrder() {
        let reporter = StackReporter(row: "T04")
        MainActor.assumeIsolated {
            gtk_init()
            let first = UView()
            let second = UView()
            let third = UView()
            let stack = UVScrollStack {
                first
                second
                third
            }
            let inner = stack.innerStack

            reporter.equal("childCountMatchesRootCount", inner.children.count, 3)
            reporter.equal("childOrderIsSourceOrder", stackChildIdentities(inner), [
                ObjectIdentifier(first),
                ObjectIdentifier(second),
                ObjectIdentifier(third),
            ])
            reporter.prove("innerStackSurvivedTheInitializer", stack.innerStack === inner)
            reporter.prove("innerStackIsStillTheDocument", stackHolds(stack, inner))
            reporter.prove(
                "everyRootIsHeldThroughTheWalk",
                [first, second, third].allSatisfy { stackHolds(stack, $0) }
            )
            reporter.prove(
                "everyRootSitsDirectlyInTheInnerBox",
                [first, second, third].allSatisfy {
                    stackNativeParent($0) == stackNativeIdentity(inner)
                }
            )
        }
        reporter.finish()
    }

    // T05 — H mirror of T04 (§7/§9).
    func testHorizontalBodyBuilderInitializerAppendsMultipleRootsInOrder() {
        let reporter = StackReporter(row: "T05")
        MainActor.assumeIsolated {
            gtk_init()
            let first = UView()
            let second = UView()
            let third = UView()
            let fourth = UView()
            let stack = UHScrollStack {
                first
                second
                third
                fourth
            }
            let inner = stack.innerStack

            reporter.equal("childCountMatchesRootCount", inner.children.count, 4)
            reporter.equal("childOrderIsSourceOrder", stackChildIdentities(inner), [
                ObjectIdentifier(first),
                ObjectIdentifier(second),
                ObjectIdentifier(third),
                ObjectIdentifier(fourth),
            ])
            reporter.prove("innerStackSurvivedTheInitializer", stack.innerStack === inner)
            reporter.prove("innerStackIsStillTheDocument", stackHolds(stack, inner))
            reporter.prove(
                "everyRootIsHeldThroughTheWalk",
                [first, second, third, fourth].allSatisfy { stackHolds(stack, $0) }
            )
            reporter.prove(
                "everyRootSitsDirectlyInTheInnerBox",
                [first, second, third, fourth].allSatisfy {
                    stackNativeParent($0) == stackNativeIdentity(inner)
                }
            )
        }
        reporter.finish()
    }

    // T06 — instance `body(...)` appends into the installed inner stack and never replaces it (§6/§9).
    func testBodyAppendsIntoTheInnerStackWithoutReplacingTheDocument() {
        let reporter = StackReporter(row: "T06")
        MainActor.assumeIsolated {
            gtk_init()
            let vertical = UVScrollStack()
            let inner = vertical.innerStack
            let identity = stackNativeIdentity(vertical)
            let a = UView()
            let b = UView()
            let c = UView()

            let firstReturn = vertical.body { a; b }
            reporter.prove("bodyReturnsTheSameWrapper", firstReturn === vertical)
            reporter.equal("firstBodyCallAppendedBothRoots", inner.children.count, 2)
            reporter.prove("documentIdentityUnchanged", vertical.innerStack === inner)
            reporter.equal("nativeIdentityUnchanged", stackNativeIdentity(vertical), identity)

            let secondReturn = vertical.body { c }
            reporter.prove("secondBodyCallReturnsTheSameWrapper", secondReturn === vertical)
            reporter.equal("secondBodyCallAppendedInsteadOfReplacing", inner.children.count, 3)
            reporter.equal("appendOrderIsPreserved", stackChildIdentities(inner), [
                ObjectIdentifier(a),
                ObjectIdentifier(b),
                ObjectIdentifier(c),
            ])
            reporter.prove("documentStillTheOriginalInnerStack", vertical.innerStack === inner)
            reporter.prove("documentStillHeld", stackHolds(vertical, inner))

            // An empty builder adds nothing and must not clear the installed document (§9).
            _ = vertical.body {
                // empty
            }
            reporter.equal("emptyBodyAddsNoChildren", inner.children.count, 3)
            reporter.prove("emptyBodyKeepsDocumentInstalled", vertical.innerStack === inner)
            reporter.prove("emptyBodyKeepsDocumentHeld", stackHolds(vertical, inner))
        }
        reporter.finish()
    }

    // T07 — instance `subviews(...)` has the same append route as `body(...)`, never the base
    // one-document replacement (§6/§9).
    func testSubviewsAppendsIntoTheInnerStackWithoutReplacingTheDocument() {
        let reporter = StackReporter(row: "T07")
        MainActor.assumeIsolated {
            gtk_init()
            let stack = UHScrollStack()
            let inner = stack.innerStack
            let identity = stackNativeIdentity(stack)
            let a = UView()
            let b = UView()
            let c = UView()

            let firstReturn = stack.subviews { a; b }
            reporter.prove("subviewsReturnsTheSameWrapper", firstReturn === stack)
            reporter.equal("firstSubviewsCallAppendedBothRoots", inner.children.count, 2)
            reporter.prove("documentIdentityUnchanged", stack.innerStack === inner)
            reporter.equal("nativeIdentityUnchanged", stackNativeIdentity(stack), identity)

            _ = stack.subviews { c }
            reporter.equal("secondSubviewsCallAppendedInsteadOfReplacing", inner.children.count, 3)
            reporter.equal("appendOrderIsPreserved", stackChildIdentities(inner), [
                ObjectIdentifier(a),
                ObjectIdentifier(b),
                ObjectIdentifier(c),
            ])
            reporter.prove("documentStillTheOriginalInnerStack", stack.innerStack === inner)
            reporter.prove("documentStillHeld", stackHolds(stack, inner))

            _ = stack.subviews {
                // empty
            }
            reporter.equal("emptySubviewsAddsNoChildren", inner.children.count, 3)
            reporter.prove("emptySubviewsKeepsDocumentInstalled", stack.innerStack === inner)
        }
        reporter.finish()
    }

    // T08 — arranged add/remove in both orientations: an arranged child *is* an inner-stack child, and
    // removal detaches it natively (§10).
    func testArrangedAddAndRemoveRouteToTheInnerStackInBothOrientations() {
        let reporter = StackReporter(row: "T08")
        MainActor.assumeIsolated {
            gtk_init()

            let vertical = UVScrollStack()
            let verticalInner = vertical.innerStack
            let top = UView()
            let bottom = UView()
            vertical.addArrangedSubview(top)
            vertical.addArrangedSubview(bottom)
            reporter.equal("verticalAppendOrder", stackChildIdentities(verticalInner), [
                ObjectIdentifier(top),
                ObjectIdentifier(bottom),
            ])
            reporter.equal(
                "verticalNativeParentIsTheInnerStack",
                stackNativeParent(top),
                stackNativeIdentity(verticalInner)
            )
            reporter.prove("verticalChildIsReachableFromTheScroll", stackHolds(vertical, top))

            vertical.removeArrangedSubview(top)
            reporter.equal("verticalRemovalDroppedExactlyOneChild", verticalInner.children.count, 1)
            reporter.prove("verticalRemovalTargetedTheExactView", verticalInner.children.first === bottom)
            reporter.prove("verticalRemovedChildIsNoLongerContained", !stackHolds(vertical, top))
            reporter.equal("verticalRemovedChildIsNativeOrphan", stackNativeParent(top), nil)

            vertical.removeArrangedSubview(top)
            reporter.equal("verticalRepeatedRemovalIsANoOp", verticalInner.children.count, 1)

            let horizontal = UHScrollStack()
            let horizontalInner = horizontal.innerStack
            let leading = UView()
            let trailing = UView()
            horizontal.addArrangedSubview(leading)
            horizontal.addArrangedSubview(trailing)
            reporter.equal("horizontalAppendOrder", stackChildIdentities(horizontalInner), [
                ObjectIdentifier(leading),
                ObjectIdentifier(trailing),
            ])
            reporter.equal(
                "horizontalNativeParentIsTheInnerStack",
                stackNativeParent(trailing),
                stackNativeIdentity(horizontalInner)
            )
            horizontal.removeArrangedSubview(leading)
            reporter.equal("horizontalRemovalDroppedExactlyOneChild", horizontalInner.children.count, 1)
            reporter.prove("horizontalRemovalTargetedTheExactView", horizontalInner.children.first === trailing)
            reporter.prove("horizontalDocumentNeverReplaced", horizontal.innerStack === horizontalInner)
            reporter.prove("verticalDocumentNeverReplaced", vertical.innerStack === verticalInner)
        }
        reporter.finish()
    }

    // T09 — the inherited GTKBox rejection chain survives through the wrapper (§10): self-alias,
    // duplicate wrapper, duplicate native alias, already-parented, ancestor cycle, exact-wrapper remove
    // authority. Every rejection must leave the curated child list and the native parenthood unchanged,
    // and must refuse before any native mutation.
    func testInheritedGTKBoxRejectionSemanticsSurviveThroughTheWrapper() {
        let reporter = StackReporter(row: "T09")
        MainActor.assumeIsolated {
            gtk_init()
            let stack = UVScrollStack()
            let inner = stack.innerStack
            let member = UView()
            let foreign = UView()

            // (a) Self-alias: the inner stack appended into itself is refused before any native call.
            stack.addArrangedSubview(inner)
            reporter.equal("selfAliasRejected", inner.children.count, 0)
            reporter.prove("selfAliasLeftTheDocumentIntact", stack.innerStack === inner)

            // (b) Duplicate wrapper.
            stack.addArrangedSubview(member)
            stack.addArrangedSubview(member)
            reporter.equal("duplicateWrapperRejected", inner.children.count, 1)
            reporter.prove("exactWrapperRetained", inner.children.first === member)

            // (c) Duplicate native alias over the same widget pointer.
            let memberIdentity = stackNativeIdentity(member)
            if let alias = GTKView(retainingBorrowedNativeWidget: memberIdentity) {
                reporter.prove("borrowedNativeAliasConstructible", stackNativeIdentity(alias) == memberIdentity)
                stack.addArrangedSubview(alias)
                reporter.equal("duplicateNativeAliasRejected", inner.children.count, 1)
                reporter.prove("curatedChildIsStillTheExactWrapper", inner.children.first === member)
                reporter.prove("aliasWasNotRetained", !inner.children.contains { $0 === alias })

                // (f) Exact-wrapper remove authority: a native alias may not remove.
                stack.removeArrangedSubview(alias)
                reporter.equal("aliasRemoveIsRejected", inner.children.count, 1)
            } else {
                reporter.prove("borrowedNativeAliasConstructible", false)
            }

            // (d) Already-parented candidate: native parenthood, not wrapper identity, refuses it.
            let host = UVStack()
            host.append(foreign)
            stack.addArrangedSubview(foreign)
            reporter.equal("alreadyParentedRejected", inner.children.count, 1)
            reporter.prove(
                "foreignChildStayedWithItsOwnParent",
                stackNativeParent(foreign) == stackNativeIdentity(host)
            )
            reporter.prove("foreignChildIsNotContainedByTheScroll", !stackHolds(stack, foreign))
            stack.removeArrangedSubview(foreign)
            reporter.equal("nonMemberRemoveIsRejected", inner.children.count, 1)

            // (e) Already-parented route, deliberately kept parented: because the wrapper is native
            // child of `root`, `GTKBox.append`'s parenthood guard refuses the self-append *before* the
            // ancestry walk is consulted. This half proves the parented wrapper cannot be appended into
            // its own document, not the cycle mechanism itself.
            let root = UVStack()
            root.append(stack)
            stack.addArrangedSubview(stack)
            reporter.equal("parentedSelfAppendRejectedByAlreadyParentedGuard", inner.children.count, 1)
            reporter.prove(
                "enclosingAncestorKeepsItsOwnParenthood",
                stackNativeParent(stack) == stackNativeIdentity(root)
            )
            reporter.prove("cycleAttemptDidNotSwapTheDocument", stack.innerStack === inner)
            reporter.prove("documentStillContainedAfterRejections", stackHolds(stack, inner))
            reporter.prove("memberIsStillTheOnlyCuratedChild", inner.children.first === member)

            // (e2) Ancestor-cycle route on the *detached* wrapper: `GTKBox.append`'s parenthood guard
            // cannot see an unparented candidate, so the only thing that can refuse it is the
            // foundation's ancestry walk (`gtkNativeAncestry(above: destination, for: candidate)`
            // answering `.found` because the candidate encloses the destination). A detached scroll
            // stack reaches exactly that state through the product API: the wrapper is unparented while
            // its own inner stack descends from it natively.
            let detached = UVScrollStack()
            let detachedInner = detached.innerStack
            reporter.prove("detachedWrapperStartsUnparented", stackNativeParent(detached) == nil)
            reporter.prove(
                "detachedWrapperReallyEnclosesItsDocument",
                stackNativeAncestors(detachedInner).contains(stackNativeIdentity(detached))
            )
            detached.addArrangedSubview(detached)
            reporter.equal("detachedSelfAppendRejectedByAncestryWalk", detachedInner.children.count, 0)
            reporter.prove("detachedDocumentIdentityIntact", detached.innerStack === detachedInner)
            reporter.prove("detachedDocumentStillHeld", stackHolds(detached, detachedInner))
            reporter.prove(
                "detachedCycleCreatedNoNativeParent",
                stackNativeParent(detached) == nil
            )
            reporter.prove(
                "detachedDocumentKeptItsNativeContainment",
                stackNativeAncestors(detachedInner).contains(stackNativeIdentity(detached))
            )

            // (e3) The same guard at plain `GTKBox` level, with no product wrapper involved, so the
            // rejection is attributable to the shared foundation rather than to scroll-stack surface.
            let outerBox = GTKBox()
            let middleBox = GTKBox()
            outerBox.append(middleBox)
            reporter.equal("plainBoxMiddleHadNoChildrenBeforeTheCycleAttempt", middleBox.children.count, 0)
            reporter.prove(
                "plainBoxContainmentIsNative",
                stackNativeParent(middleBox) == stackNativeIdentity(outerBox)
            )
            middleBox.append(outerBox)
            reporter.equal("plainBoxAncestorCycleRejected", middleBox.children.count, 0)
            reporter.prove("plainBoxCycleLeftTheOuterUnparented", stackNativeParent(outerBox) == nil)
            reporter.prove(
                "plainBoxCycleDidNotReparentTheMiddleBox",
                stackNativeParent(middleBox) == stackNativeIdentity(outerBox)
            )

            // Exact-wrapper remove succeeds, and a repeated remove stays a no-op.
            stack.removeArrangedSubview(member)
            reporter.equal("exactWrapperRemoveSucceeded", inner.children.count, 0)
            reporter.prove("removedChildIsNativeOrphan", stackNativeParent(member) == nil)
            stack.removeArrangedSubview(member)
            reporter.equal("repeatedExactRemoveIsANoOp", inner.children.count, 0)
            reporter.prove("documentSurvivesEveryRemoval", stack.innerStack === inner)
            reporter.prove("documentStillHeldAfterRemovals", stackHolds(stack, inner))
        }
        reporter.finish()
    }

    // T10 — scalar spacing forwards to the inner stack in both orientations and reads back as the real
    // native `GtkBox` spacing, not a cached product value (§12).
    func testScalarSpacingForwardsToTheInnerStackInBothOrientations() {
        let reporter = StackReporter(row: "T10")
        MainActor.assumeIsolated {
            gtk_init()
            let vertical = UVScrollStack()
            let verticalInner = vertical.innerStack
            reporter.equal("verticalInnerStartsUnspaced", verticalInner.spacing, 0)
            reporter.prove("verticalScalarSpacingReturnsWrapper", vertical.spacing(12) === vertical)
            reporter.equal("verticalSpacingReachedTheInnerStack", verticalInner.spacing, 12)
            _ = vertical.spacing(30)
            reporter.equal("laterScalarSpacingOverwritesTheInnerStack", verticalInner.spacing, 30)
            reporter.prove("verticalDocumentUnchangedBySpacing", vertical.innerStack === verticalInner)

            let horizontal = UHScrollStack()
            let horizontalInner = horizontal.innerStack
            reporter.prove("horizontalScalarSpacingReturnsWrapper", horizontal.spacing(7) === horizontal)
            reporter.equal("horizontalSpacingReachedTheInnerStack", horizontalInner.spacing, 7)
            reporter.equal("oneWrapperDoesNotTouchTheOtherInnerStack", verticalInner.spacing, 30)
            reporter.prove("spacingAddedNoChildren", verticalInner.children.isEmpty && horizontalInner.children.isEmpty)
            reporter.prove("horizontalDocumentUnchangedBySpacing", horizontal.innerStack === horizontalInner)
        }
        reporter.finish()
    }

    // T11 — `spacing(State<CGFloat>)` delegates exactly once to the inner stack: the one fluent binding
    // is stored on the inner stack, the wrapper's own mirror level stores no binding/listener, and a
    // live update reaches the inner stack on the real runtime-attached path (§12). Runs in-loop so
    // publication takes the product's own synchronous apply rather than a detached no-op.
    func testStateSpacingIsInnerStackOwnedAndTracksLiveUpdates() {
        let reporter = StackReporter(row: "T11")
        let status = runScrollStackGTKApp { application in
            let stack = UVScrollStack()
            let inner = stack.innerStack
            stack._attachGTKRuntime(application.runtime)

            let spacing = State(wrappedValue: CGFloat(8))
            reporter.prove("stateSpacingReturnsWrapper", stack.spacing(spacing) === stack)
            reporter.equal(
                "innerStackOwnsExactlyOneBindingAfterOneForward",
                stackStoredCollectionCount(in: inner, labelled: "spacingBindings") ?? -1,
                1
            )
            reporter.equal(
                "wrapperOwnMirrorLevelStoresNoBindingListener",
                stackOwnLevelListenerStorage(stack).count,
                0
            )
            reporter.equal("initialStateValueReachedTheInnerStack", inner.spacing, 8)

            // A second forward stacks on the inner stack (inherited additive UStackView semantics) and
            // still adds nothing to the wrapper.
            _ = stack.spacing(spacing)
            reporter.equal(
                "innerStackBindingCountIsAdditiveOnTheStack",
                stackStoredCollectionCount(in: inner, labelled: "spacingBindings") ?? -1,
                2
            )
            reporter.equal(
                "wrapperStillStoresNoBindingListenerAfterTwoForwards",
                stackOwnLevelListenerStorage(stack).count,
                0
            )

            spacing.wrappedValue = 20
            reporter.equal("liveUpdateReachedTheInnerStack", inner.spacing, 20)
            reporter.prove("documentIdentityUnchangedBySpacingState", stack.innerStack === inner)
            spacing.wrappedValue = 4
            reporter.equal("secondLiveUpdateReachedTheInnerStack", inner.spacing, 4)

            // Horizontal mirror of the same route.
            let horizontal = UHScrollStack()
            let horizontalInner = horizontal.innerStack
            horizontal._attachGTKRuntime(application.runtime)
            let horizontalSpacing = State(wrappedValue: CGFloat(6))
            _ = horizontal.spacing(horizontalSpacing)
            reporter.equal(
                "horizontalInnerStackOwnsExactlyOneBinding",
                stackStoredCollectionCount(in: horizontalInner, labelled: "spacingBindings") ?? -1,
                1
            )
            reporter.equal(
                "horizontalWrapperOwnMirrorLevelStoresNoBinding",
                stackOwnLevelListenerStorage(horizontal).count,
                0
            )
            horizontalSpacing.wrappedValue = 16
            reporter.equal("horizontalLiveUpdateReachedTheInnerStack", horizontalInner.spacing, 16)

            stack._detachGTKRuntime()
            horizontal._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T12 — first runtime attach propagates exactly once through the inner stack to its children, and a
    // repeated same-runtime attach adds nothing (§20). Also proves the connection reader really sees the
    // inherited base connections, which a first-level-only reader cannot.
    func testFirstRuntimeAttachPropagatesOnceAndRepeatedAttachAddsNothing() {
        let reporter = StackReporter(row: "T12")
        let status = runScrollStackGTKApp { application in
            let stack = UVScrollStack()
            let inner = stack.innerStack
            let document = StackCountingDocument(name: "cascade")
            stack.addArrangedSubview(document)

            stack._attachGTKRuntime(application.runtime)
            reporter.equal("firstAttachInvokedTheChildOnce", document.attachInvocationCount, 1)
            reporter.equal("firstAttachInvokedNoDetach", document.detachInvocationCount, 0)
            reporter.prove("childRuntimeIsTheApplicationRuntime", document.attachedRuntimeIdentity === application.runtime)
            reporter.prove(
                "innerStackRecordedTheSameRuntime",
                stackStoredAttachedRuntime(of: inner) === application.runtime
            )
            reporter.prove("wrapperRecordedTheSameRuntime", stackStoredAttachedRuntime(of: stack) === application.runtime)

            let connections = stackSignalConnections(stack)
            reporter.equal("baseConnectionsAreVisibleThroughTheSuperclassChain", connections.count, 2)
            reporter.prove("connectionLabelsAreExactlyTheBasePair", Set(connections.keys) == stackBaseConnectionLabels)
            // Harness falsifier: restricted to the subclass' own mirror level the same read is blind,
            // which is exactly why every connection reader in this file walks `superclassMirror`.
            reporter.prove(
                "firstMirrorLevelAloneWouldMissBothConnections",
                Mirror(reflecting: stack).children.allSatisfy { ($0.value as? GTKSignalConnection) == nil }
            )

            stack._attachGTKRuntime(application.runtime)
            stack._attachGTKRuntime(application.runtime)
            reporter.equal("repeatedAttachAddsNoChildInvocation", document.attachInvocationCount, 1)
            reporter.equal("repeatedAttachAddsNoDetachInvocation", document.detachInvocationCount, 0)
            reporter.equal("repeatedAttachAddsNoConnection", stackSignalConnections(stack).count, 2)
            reporter.prove(
                "repeatedAttachKeepsTheSameConnectionObjects",
                stackSignalConnections(stack).allSatisfy { connections[$0.key] === $0.value }
            )
            reporter.prove("repeatedAttachKeepsTheSameDocument", stack.innerStack === inner)
            reporter.prove("repeatedAttachKeepsContainment", stackHolds(stack, inner))
            reporter.prove("repeatedAttachKeepsTheChildContained", stackHolds(stack, document))

            stack._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T13 — detach happens once, repeated detach adds nothing, and reattach produces exactly one fresh
    // attach with both base connections restored (§20).
    func testDetachHappensOnceAndReattachRestoresExactlyOneFreshAttach() {
        let reporter = StackReporter(row: "T13")
        let status = runScrollStackGTKApp { application in
            let stack = UHScrollStack()
            let inner = stack.innerStack
            let document = StackCountingDocument(name: "cycle")
            stack.addArrangedSubview(document)

            stack._attachGTKRuntime(application.runtime)
            reporter.equal("attachedOnceBeforeDetach", document.attachInvocationCount, 1)

            stack._detachGTKRuntime()
            reporter.equal("detachReachedTheChildOnce", document.detachInvocationCount, 1)
            reporter.prove("childDroppedItsRuntime", document.attachedRuntimeIdentity == nil)
            reporter.prove("innerStackDroppedItsRuntime", stackStoredAttachedRuntime(of: inner) == nil)
            reporter.prove("wrapperDroppedItsRuntime", stackStoredAttachedRuntime(of: stack) == nil)
            reporter.equal("baseConnectionsDroppedOnDetach", stackSignalConnections(stack).count, 0)

            stack._detachGTKRuntime()
            stack._detachGTKRuntime()
            reporter.equal("repeatedDetachAddsNoInvocation", document.detachInvocationCount, 1)
            reporter.equal("repeatedDetachKeepsConnectionsDropped", stackSignalConnections(stack).count, 0)
            reporter.prove("repeatedDetachKeepsTheDocument", stack.innerStack === inner)
            reporter.prove("repeatedDetachKeepsContainment", stackHolds(stack, inner))

            stack._attachGTKRuntime(application.runtime)
            reporter.equal("reattachIsExactlyOneFreshAttach", document.attachInvocationCount, 2)
            reporter.equal("reattachAddedNoDetach", document.detachInvocationCount, 1)
            reporter.prove("reattachedChildRuntimeMatches", document.attachedRuntimeIdentity === application.runtime)
            reporter.prove(
                "reattachedInnerStackRuntimeMatches",
                stackStoredAttachedRuntime(of: inner) === application.runtime
            )
            reporter.equal("reattachRestoresBothConnections", stackSignalConnections(stack).count, 2)
            reporter.prove(
                "reattachRestoresExactlyTheBasePair",
                Set(stackSignalConnections(stack).keys) == stackBaseConnectionLabels
            )
            reporter.prove("reattachKeptTheSameInnerStack", stack.innerStack === inner)
            reporter.prove("reattachKeptTheChildContained", stackHolds(stack, document))

            stack._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // MARK: - T14..T26 rows

    // T14 — a child added while the product is runtime-attached is attached exactly once, and removing
    // it detaches it exactly once, with no shadow lifecycle (§20).
    func testChildAddedAndRemovedWhileAttachedAttachesAndDetachesExactlyOnce() {
        let reporter = StackReporter(row: "T14")
        let status = runScrollStackGTKApp { application in
            let stack = UVScrollStack()
            let inner = stack.innerStack
            let beforeAttach = StackCountingDocument(name: "before-attach")
            stack.addArrangedSubview(beforeAttach)
            reporter.equal("detachedAppendAttachesNothing", beforeAttach.attachInvocationCount, 0)
            reporter.prove("detachedAppendRecordsNoRuntime", beforeAttach.attachedRuntimeIdentity == nil)

            stack._attachGTKRuntime(application.runtime)
            reporter.equal("preExistingChildAttachedOnce", beforeAttach.attachInvocationCount, 1)
            reporter.prove(
                "preExistingChildRuntimeMatches",
                beforeAttach.attachedRuntimeIdentity === application.runtime
            )

            let addedWhileAttached = StackCountingDocument(name: "while-attached")
            stack.addArrangedSubview(addedWhileAttached)
            reporter.equal("attachedAppendAttachesExactlyOnce", addedWhileAttached.attachInvocationCount, 1)
            reporter.equal("attachedAppendDetachesNothing", addedWhileAttached.detachInvocationCount, 0)
            reporter.prove(
                "appendedChildGotTheSameRuntime",
                addedWhileAttached.attachedRuntimeIdentity === application.runtime
            )
            reporter.equal("appendedChildIsTheSecondCuratedChild", inner.children.count, 2)
            reporter.equal("appendedChildDidNotTouchBaseConnections", stackSignalConnections(stack).count, 2)

            stack.removeArrangedSubview(addedWhileAttached)
            reporter.equal("attachedRemovalDetachesExactlyOnce", addedWhileAttached.detachInvocationCount, 1)
            reporter.equal("attachedRemovalAddsNoAttach", addedWhileAttached.attachInvocationCount, 1)
            reporter.prove("removedChildDroppedItsRuntime", addedWhileAttached.attachedRuntimeIdentity == nil)
            reporter.equal("removalDroppedExactlyOneCuratedChild", inner.children.count, 1)
            reporter.prove("survivingChildIsThePreExistingOne", inner.children.first === beforeAttach)

            stack.removeArrangedSubview(addedWhileAttached)
            reporter.equal("repeatedRemovalAddsNoDetach", addedWhileAttached.detachInvocationCount, 1)

            stack.addArrangedSubview(addedWhileAttached)
            reporter.equal("reappendAttachesExactlyOnceMore", addedWhileAttached.attachInvocationCount, 2)
            reporter.equal("reappendAddsNoDetach", addedWhileAttached.detachInvocationCount, 1)
            reporter.prove("reappendKeptTheOneDocument", stack.innerStack === inner)
            reporter.prove("reappendedChildIsContainedAgain", stackHolds(stack, addedWhileAttached))

            // Detaching the parent detaches the subtree once, and the later explicit removal adds no
            // second detach because the inner stack is no longer runtime-attached.
            stack._detachGTKRuntime()
            reporter.equal("parentDetachDetachesTheChildOnceMore", addedWhileAttached.detachInvocationCount, 2)
            reporter.equal("parentDetachAddsNoAttach", addedWhileAttached.attachInvocationCount, 2)
            stack.removeArrangedSubview(addedWhileAttached)
            reporter.equal(
                "detachedParentRemovalAddsNoDetach",
                addedWhileAttached.detachInvocationCount,
                2
            )
            reporter.equal("detachedParentRemovalAddsNoAttach", addedWhileAttached.attachInvocationCount, 2)
            reporter.equal("detachedRemovalDroppedTheCuratedChild", inner.children.count, 1)

            application.quit()
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T15 — V: a presented window with tall natural content produces a real positive vertical primary
    // range (§21). No sizing API is applied to the document, so a positive range can only come from GTK
    // allocation. The natural suppressed horizontal range is recorded, never required to be zero (§15).
    func testVerticalScrollStackProducesARealPositiveVerticalRangeWhenPresented() {
        let reporter = StackReporter(row: "T15")
        let status = runPresentedStackScenario(primaryIsVertical: true) { scenario in
            guard let stack = scenario.stack as? UVScrollStack else {
                reporter.prove("presentedProductIsAUVScrollStack", false)
                return
            }
            reporter.prove("presentedProductIsAUVScrollStack", type(of: stack) == UVScrollStack.self)
            reporter.prove("fixtureReallyAllocated", scenario.allocated)
            let inner = stack.innerStack
            reporter.prove("documentIsStillTheOneInnerStack", stack.innerStack === inner)
            reporter.prove("documentIsHeld", stackHolds(stack, inner))
            let spine = stackDocumentSpine(stack, to: inner)
            reporter.prove("spineReachesTheInnerStack", spine.reachedDocument)
            reporter.prove("spineHasExactlyOneChildPerLevel", spine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 })

            let verticalRange = stackRange(stack.verticalAdjustment)
            reporter.prove("verticalPrimaryRangeIsGenuinelyPositive", verticalRange > 0)
            print("SS_T T15 measuredVerticalPrimaryRange=\(verticalRange)")
            // The adjustment the product reads must be the one GTK reports for this scrolled window,
            // otherwise a measured range would be a measurement of the wrong object.
            let publishedPointer = stack.verticalAdjustment.withNativeObject { $0 }
            reporter.equal(
                "publishedVerticalAdjustmentIsTheNativeOne",
                publishedPointer,
                stackNativeAdjustmentPointers(stack).vertical
            )
            let nativeVertical = stackNativeAdjustmentSnapshot(stack.verticalAdjustment)
            reporter.equal(
                "publishedVerticalGettersMatchTheIndependentNativeReadback",
                verticalRange,
                nativeVertical.range
            )

            // A real primary move resolves to native truth through the product getter, and the confined
            // component stays 0 while a genuine vertical scroll exists.
            stack.verticalAdjustment.value = verticalRange * 0.5
            let effectiveY = CGFloat(stack.verticalAdjustment.value)
            reporter.prove("primaryActuallyMoved", effectiveY > 0)
            reporter.equal("productOffsetReportsPrimaryNativeTruth", stack.contentOffset.y, effectiveY)
            reporter.equal("productOffsetKeepsTheConfinedComponentZero", stack.contentOffset.x, 0)

            let naturalSuppressedRange = stackRange(stack.horizontalAdjustment)
            print("SS_T T15 naturalSuppressedHorizontalRange=\(naturalSuppressedRange)")
            reporter.equal(
                "suppressedRangeIsMeasuredNotAssumed",
                naturalSuppressedRange,
                stackNativeAdjustmentSnapshot(stack.horizontalAdjustment).range
            )
            reporter.equal(
                "confinedNativeSuppressedValueSitsAtItsLowerBound",
                stack.horizontalAdjustment.value,
                stack.horizontalAdjustment.lower
            )

            XCTAssertEqual(stackSignalConnections(stack).count, 2)
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T16 — H mirror of T15 with wide natural content (§21).
    func testHorizontalScrollStackProducesARealPositiveHorizontalRangeWhenPresented() {
        let reporter = StackReporter(row: "T16")
        let status = runPresentedStackScenario(primaryIsVertical: false) { scenario in
            guard let stack = scenario.stack as? UHScrollStack else {
                reporter.prove("presentedProductIsAUHScrollStack", false)
                return
            }
            reporter.prove("presentedProductIsAUHScrollStack", type(of: stack) == UHScrollStack.self)
            reporter.prove("fixtureReallyAllocated", scenario.allocated)
            let inner = stack.innerStack
            reporter.prove("documentIsStillTheOneInnerStack", stack.innerStack === inner)
            reporter.prove("documentIsHeld", stackHolds(stack, inner))
            let spine = stackDocumentSpine(stack, to: inner)
            reporter.prove("spineReachesTheInnerStack", spine.reachedDocument)
            reporter.prove("spineHasExactlyOneChildPerLevel", spine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 })

            let horizontalRange = stackRange(stack.horizontalAdjustment)
            reporter.prove("horizontalPrimaryRangeIsGenuinelyPositive", horizontalRange > 0)
            print("SS_T T16 measuredHorizontalPrimaryRange=\(horizontalRange)")
            let publishedPointer = stack.horizontalAdjustment.withNativeObject { $0 }
            reporter.equal(
                "publishedHorizontalAdjustmentIsTheNativeOne",
                publishedPointer,
                stackNativeAdjustmentPointers(stack).horizontal
            )
            reporter.equal(
                "publishedHorizontalGettersMatchTheIndependentNativeReadback",
                horizontalRange,
                stackNativeAdjustmentSnapshot(stack.horizontalAdjustment).range
            )

            stack.horizontalAdjustment.value = horizontalRange * 0.5
            let effectiveX = CGFloat(stack.horizontalAdjustment.value)
            reporter.prove("primaryActuallyMoved", effectiveX > 0)
            reporter.equal("productOffsetReportsPrimaryNativeTruth", stack.contentOffset.x, effectiveX)
            reporter.equal("productOffsetKeepsTheConfinedComponentZero", stack.contentOffset.y, 0)

            let naturalSuppressedRange = stackRange(stack.verticalAdjustment)
            print("SS_T T16 naturalSuppressedVerticalRange=\(naturalSuppressedRange)")
            reporter.equal(
                "suppressedRangeIsMeasuredNotAssumed",
                naturalSuppressedRange,
                stackNativeAdjustmentSnapshot(stack.verticalAdjustment).range
            )
            reporter.equal(
                "confinedNativeSuppressedValueSitsAtItsLowerBound",
                stack.verticalAdjustment.value,
                stack.verticalAdjustment.lower
            )

            XCTAssertEqual(stackSignalConnections(stack).count, 2)
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T17 — V `contentOffset` contract (§17): a requested `x` is discarded rather than remembered, and
    // `y` stays GTK clamp truth. Both axes are given a genuinely positive range first (test-only §22),
    // so the confined axis really can hold a positive native value and the row cannot be satisfied by a
    // zero-range no-op. Detached here is deliberate: while detached nothing resets the native value, so
    // the assertion measures the `contentOffset` override itself rather than the confinement hook.
    func testVerticalContentOffsetDiscardsXAndReportsNativeClampTruthForY() {
        let reporter = StackReporter(row: "T17")
        MainActor.assumeIsolated {
            gtk_init()
            let stack = UVScrollStack()
            reporter.prove("fixtureStartsWithoutARuntime", stackStoredAttachedRuntime(of: stack) == nil)

            stackConfigureAdjustment(stack.horizontalAdjustment, value: 0, lower: 0, upper: 1000, pageSize: 10)
            stackConfigureAdjustment(stack.verticalAdjustment, value: 0, lower: 0, upper: 2000, pageSize: 100)
            reporter.prove("confinedAxisRangeIsGenuinelyPositive", stackRange(stack.horizontalAdjustment) > 0)
            reporter.prove("primaryAxisRangeIsGenuinelyPositive", stackRange(stack.verticalAdjustment) > 0)

            // (a) The getter normalizes: the native confined axis really holds 400, the product says 0.
            stack.horizontalAdjustment.value = 400
            reporter.equal("nativeConfinedAxisReallyHoldsTheComponent", stack.horizontalAdjustment.value, 400)
            reporter.equal("getterDiscardsTheNativeConfinedComponent", stack.contentOffset.x, 0)

            // (b) A requested `x` is discarded, never remembered, while `y` reaches the native axis.
            stack.contentOffset = CGPoint(x: 750, y: 900)
            reporter.equal("requestedXNeverReachedTheNativeAdjustment", stack.horizontalAdjustment.value, 0)
            reporter.equal("requestedXIsNotRememberedOnReRead", stack.contentOffset.x, 0)
            reporter.equal("requestedYReachedTheNativeAdjustment", stack.verticalAdjustment.value, 900)
            reporter.equal("productOffsetReportsTheInPrimaryRangeRequest", stack.contentOffset.y, 900)

            // (c) GTK stays the clamp authority: the out-of-range request resolves to the native bound.
            stack.contentOffset = CGPoint(x: 500, y: 100_000)
            let clampedY = stack.verticalAdjustment.value
            reporter.equal("clampIsTheNativeBoundRatherThanTheRequest", clampedY, 1900)
            reporter.equal("productOffsetReportsClampTruth", stack.contentOffset.y, 1900)
            reporter.prove("outOfRangeRequestWasNotRemembered", stack.contentOffset.y < 100_000)
            reporter.equal("secondReadIsStillTheClampedTruth", stack.contentOffset.y, 1900)
            reporter.equal("confinedComponentStillZeroAfterTheClamp", stack.contentOffset.x, 0)

            // The one inner stack and its containment survive every offset write.
            reporter.prove("documentUntouchedByOffsetWrites", stackHolds(stack, stack.innerStack))
        }
        reporter.finish()
    }

    // T18 — H mirror of T17 (§17): a requested `y` is discarded, `x` stays GTK clamp truth.
    func testHorizontalContentOffsetDiscardsYAndReportsNativeClampTruthForX() {
        let reporter = StackReporter(row: "T18")
        MainActor.assumeIsolated {
            gtk_init()
            let stack = UHScrollStack()
            reporter.prove("fixtureStartsWithoutARuntime", stackStoredAttachedRuntime(of: stack) == nil)

            stackConfigureAdjustment(stack.verticalAdjustment, value: 0, lower: 0, upper: 1000, pageSize: 10)
            stackConfigureAdjustment(stack.horizontalAdjustment, value: 0, lower: 0, upper: 2000, pageSize: 100)
            reporter.prove("confinedAxisRangeIsGenuinelyPositive", stackRange(stack.verticalAdjustment) > 0)
            reporter.prove("primaryAxisRangeIsGenuinelyPositive", stackRange(stack.horizontalAdjustment) > 0)

            stack.verticalAdjustment.value = 400
            reporter.equal("nativeConfinedAxisReallyHoldsTheComponent", stack.verticalAdjustment.value, 400)
            reporter.equal("getterDiscardsTheNativeConfinedComponent", stack.contentOffset.y, 0)

            stack.contentOffset = CGPoint(x: 900, y: 750)
            reporter.equal("requestedYNeverReachedTheNativeAdjustment", stack.verticalAdjustment.value, 0)
            reporter.equal("requestedYIsNotRememberedOnReRead", stack.contentOffset.y, 0)
            reporter.equal("requestedXReachedTheNativeAdjustment", stack.horizontalAdjustment.value, 900)
            reporter.equal("productOffsetReportsTheInPrimaryRangeRequest", stack.contentOffset.x, 900)

            stack.contentOffset = CGPoint(x: 100_000, y: 500)
            let clampedX = stack.horizontalAdjustment.value
            reporter.equal("clampIsTheNativeBoundRatherThanTheRequest", clampedX, 1900)
            reporter.equal("productOffsetReportsClampTruth", stack.contentOffset.x, 1900)
            reporter.prove("outOfRangeRequestWasNotRemembered", stack.contentOffset.x < 100_000)
            reporter.equal("secondReadIsStillTheClampedTruth", stack.contentOffset.x, 1900)
            reporter.equal("confinedComponentStillZeroAfterTheClamp", stack.contentOffset.y, 0)

            reporter.prove("documentUntouchedByOffsetWrites", stackHolds(stack, stack.innerStack))
        }
        reporter.finish()
    }

    // T19 — V forced-positive suppressed-range confinement (§15/§16). The load-bearing §16 falsifier:
    // with a genuinely positive native horizontal range, an attached product must snap the confined axis
    // back to its lower bound synchronously, deny publication for that axis (including for the re-entrant
    // `value-changed` pass its own reset causes), and still publish a primary-axis movement. Deleting the
    // product hook fails this row even though the policy stays `.never`.
    func testVerticalConfinementResetsAForcedPositiveSuppressedAxisWithoutPublishing() {
        let reporter = StackReporter(row: "T19")
        let status = runScrollStackGTKApp { application in
            let stack = UVScrollStack()
            let inner = stack.innerStack
            let recorder = StackPublicationRecorder()
            let state = stackRecordingState(recorder)

            stack._attachGTKRuntime(application.runtime)
            reporter.equal(
                "baseConnectionsExistSoSilenceIsNotFromMissingObservers",
                stackSignalConnections(stack).count,
                2
            )
            _ = stack.scrollPosition(state)

            let horizontal = stack.horizontalAdjustment
            // §15/§21: the NATURAL suppressed range is measured and recorded first. It may be 0 or
            // positive, and policy `.never` is never treated as the proof.
            let naturalRange = stackRange(horizontal)
            let naturalValue = horizontal.value
            print("SS_T T19 naturalSuppressedRange=\(naturalRange) naturalSuppressedValue=\(naturalValue)")
            reporter.equal(
                "publishedSuppressedAdjustmentIsTheNativeOne",
                horizontal.withNativeObject { $0 },
                stackNativeAdjustmentPointers(stack).horizontal
            )
            reporter.equal(
                "naturalSuppressedRangeMatchesTheIndependentNativeReadback",
                naturalRange,
                stackNativeAdjustmentSnapshot(horizontal).range
            )

            // Test-only §22 configuration: lower 0, genuinely positive upper - lower - pageSize.
            stackConfigureAdjustment(horizontal, value: 0, lower: 0, upper: 1000, pageSize: 10)
            reporter.equal("forcedSuppressedLowerIsZero", horizontal.lower, 0)
            reporter.prove("forcedSuppressedRangeIsGenuinelyPositive", stackRange(horizontal) > 0)
            reporter.equal("configuringTheBoundsPublishedNothing", recorder.count, 0)

            let emissions = StackAdjustmentValues()
            let observer = stackObserveAdjustmentValues(
                horizontal,
                runtime: application.runtime,
                recorder: emissions
            )

            // Move the confined axis through the PUBLISHED setter to a positive in-range value, then
            // assert the whole synchronous consequence in one pass.
            horizontal.value = 250
            reporter.equal("confinedNativeValueSnappedBackToLower", horizontal.value, horizontal.lower)
            reporter.equal("confinedNativeValueIsZeroAfterTheReset", horizontal.value, 0)
            reporter.equal("productOffsetSuppressedComponentStaysZero", stack.contentOffset.x, 0)
            reporter.equal("suppressedOnlyMovementPublishedNothing", recorder.count, 0)
            reporter.equal("stateStillHoldsTheUnpublishedSentinel", state.wrappedValue, stackSentinelPoint)
            print("SS_T T19 suppressedValueChangedDeliveries=\(emissions.values)")
            reporter.prove("confinedAxisReallyDeliveredValueChanged", emissions.count >= 1)
            reporter.equal(
                "confinedResetLandedInsideTheEmissionPassBeforeTheObserverTurn",
                emissions.first ?? -1,
                horizontal.lower
            )
            reporter.prove("reentrantResetTerminatedInsteadOfLooping", emissions.count <= 2)
            observer.disconnect()

            reporter.equal("confinementKeptTwoBaseConnections", stackSignalConnections(stack).count, 2)
            reporter.prove("confinementKeptTheDocument", stack.innerStack === inner)
            reporter.prove("confinementKeptContainment", stackHolds(stack, inner))

            // Confinement is selective, not globally dead publication.
            let vertical = stack.verticalAdjustment
            stackConfigureAdjustment(vertical, value: 0, lower: 0, upper: 800, pageSize: 20)
            reporter.prove("forcedPrimaryRangeIsGenuinelyPositive", stackRange(vertical) > 0)
            vertical.value = 400
            reporter.equal("primaryMovementPublishesExactlyOnePoint", recorder.count, 1)
            reporter.equal(
                "publishedPointIsNormalizedToThePrimaryAxis",
                recorder.point(at: 0) ?? stackSentinelPoint,
                CGPoint(x: 0, y: 400)
            )
            reporter.equal("stateMatchesTheProductOffset", state.wrappedValue, stack.contentOffset)
            reporter.equal("nativePrimaryValueWasLeftAlone", vertical.value, 400)

            stack._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T20 — H mirror of T19 (§15/§16): the confined vertical axis is reset and denied publication while
    // the horizontal axis publishes normally.
    func testHorizontalConfinementResetsAForcedPositiveSuppressedAxisWithoutPublishing() {
        let reporter = StackReporter(row: "T20")
        let status = runScrollStackGTKApp { application in
            let stack = UHScrollStack()
            let inner = stack.innerStack
            let recorder = StackPublicationRecorder()
            let state = stackRecordingState(recorder)

            stack._attachGTKRuntime(application.runtime)
            reporter.equal(
                "baseConnectionsExistSoSilenceIsNotFromMissingObservers",
                stackSignalConnections(stack).count,
                2
            )
            _ = stack.scrollPosition(state)

            let vertical = stack.verticalAdjustment
            let naturalRange = stackRange(vertical)
            let naturalValue = vertical.value
            print("SS_T T20 naturalSuppressedRange=\(naturalRange) naturalSuppressedValue=\(naturalValue)")
            reporter.equal(
                "publishedSuppressedAdjustmentIsTheNativeOne",
                vertical.withNativeObject { $0 },
                stackNativeAdjustmentPointers(stack).vertical
            )
            reporter.equal(
                "naturalSuppressedRangeMatchesTheIndependentNativeReadback",
                naturalRange,
                stackNativeAdjustmentSnapshot(vertical).range
            )

            stackConfigureAdjustment(vertical, value: 0, lower: 0, upper: 1000, pageSize: 10)
            reporter.equal("forcedSuppressedLowerIsZero", vertical.lower, 0)
            reporter.prove("forcedSuppressedRangeIsGenuinelyPositive", stackRange(vertical) > 0)
            reporter.equal("configuringTheBoundsPublishedNothing", recorder.count, 0)

            let emissions = StackAdjustmentValues()
            let observer = stackObserveAdjustmentValues(
                vertical,
                runtime: application.runtime,
                recorder: emissions
            )

            vertical.value = 250
            reporter.equal("confinedNativeValueSnappedBackToLower", vertical.value, vertical.lower)
            reporter.equal("confinedNativeValueIsZeroAfterTheReset", vertical.value, 0)
            reporter.equal("productOffsetSuppressedComponentStaysZero", stack.contentOffset.y, 0)
            reporter.equal("suppressedOnlyMovementPublishedNothing", recorder.count, 0)
            reporter.equal("stateStillHoldsTheUnpublishedSentinel", state.wrappedValue, stackSentinelPoint)
            print("SS_T T20 suppressedValueChangedDeliveries=\(emissions.values)")
            reporter.prove("confinedAxisReallyDeliveredValueChanged", emissions.count >= 1)
            reporter.equal(
                "confinedResetLandedInsideTheEmissionPassBeforeTheObserverTurn",
                emissions.first ?? -1,
                vertical.lower
            )
            reporter.prove("reentrantResetTerminatedInsteadOfLooping", emissions.count <= 2)
            observer.disconnect()

            reporter.equal("confinementKeptBaseConnectionCardinality", stackSignalConnections(stack).count, 2)
            reporter.prove("confinementKeptTheDocument", stack.innerStack === inner)
            reporter.prove("confinementKeptContainment", stackHolds(stack, inner))

            let horizontal = stack.horizontalAdjustment
            stackConfigureAdjustment(horizontal, value: 0, lower: 0, upper: 800, pageSize: 20)
            reporter.prove("forcedPrimaryRangeIsGenuinelyPositive", stackRange(horizontal) > 0)
            horizontal.value = 400
            reporter.equal("primaryMovementPublishesExactlyOnePoint", recorder.count, 1)
            reporter.equal(
                "publishedPointIsNormalizedToThePrimaryAxis",
                recorder.point(at: 0) ?? stackSentinelPoint,
                CGPoint(x: 400, y: 0)
            )
            reporter.equal("stateMatchesTheProductOffset", state.wrappedValue, stack.contentOffset)
            reporter.equal("nativePrimaryValueWasLeftAlone", horizontal.value, 400)

            stack._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T21 — §18 publication contract on real presented fixtures: primary-axis native movement publishes
    // a NORMALIZED point, external `State<CGPoint>` mutation drives neither native adjustment, and
    // installing the binding synthesizes no publication.
    func testPrimaryAxisMovementPublishesNormalizedStateWhileStateWritesNeverDriveNative() {
        let reporter = StackReporter(row: "T21")

        let verticalStatus = runPresentedStackScenario(primaryIsVertical: true) { scenario in
            guard let stack = scenario.stack as? UVScrollStack else {
                reporter.prove("presentedProductIsAUVScrollStack", false)
                return
            }
            reporter.prove("presentedProductIsAUVScrollStack", type(of: stack) == UVScrollStack.self)
            reporter.prove("verticalFixtureReallyAllocated", scenario.allocated)
            reporter.prove(
                "presentedProductIsRuntimeAttachedWithBothBaseConnections",
                stackStoredAttachedRuntime(of: stack) != nil
                    && Set(stackSignalConnections(stack).keys) == stackBaseConnectionLabels
            )

            let recorder = StackPublicationRecorder()
            let state = stackRecordingState(recorder)
            _ = stack.scrollPosition(state)
            reporter.equal("installingTheBindingSynthesizedNoPublication", recorder.count, 0)
            reporter.equal("stateStillHoldsItsOwnSentinel", state.wrappedValue, stackSentinelPoint)

            let nativeBeforeX = stack.horizontalAdjustment.value
            let nativeBeforeY = stack.verticalAdjustment.value

            // External State mutation must move nothing native, in either axis.
            state.wrappedValue = CGPoint(x: 1234, y: 5678)
            reporter.equal("externalStateWriteDidNotMoveTheHorizontalAdjustment", stack.horizontalAdjustment.value, nativeBeforeX)
            reporter.equal("externalStateWriteDidNotMoveTheVerticalAdjustment", stack.verticalAdjustment.value, nativeBeforeY)
            reporter.equal("externalStateWriteDidNotMoveTheProductOffset", stack.contentOffset, CGPoint(x: 0, y: CGFloat(nativeBeforeY)))

            // A genuine primary-axis native movement still publishes, exactly once, normalized.
            let publicationsBefore = recorder.count
            let target = stackRange(stack.verticalAdjustment) * 0.5
            stack.verticalAdjustment.value = target
            let effectiveY = stack.verticalAdjustment.value
            reporter.prove("primaryMovementReallyMovedTheNativeAxis", effectiveY > 0)
            reporter.equal(
                "primaryMovementPublishedExactlyOneNormalizedPoint",
                recorder.entries(since: publicationsBefore).count,
                1
            )
            reporter.equal(
                "publishedPointHasAZeroSuppressedComponent",
                recorder.entries(since: publicationsBefore).first ?? stackSentinelPoint,
                CGPoint(x: 0, y: effectiveY)
            )
            reporter.equal("publishedPointEqualsTheProductOffset", state.wrappedValue, stack.contentOffset)
            reporter.equal("stateOverwroteTheExternalValueWithNativeTruth", state.wrappedValue.y, effectiveY)

            // A second real movement is one more publication, never a partial pair.
            let secondBefore = recorder.count
            stack.verticalAdjustment.value = effectiveY * 0.5
            let secondY = stack.verticalAdjustment.value
            reporter.prove("secondMovementMovedTheNativeAxisAgain", secondY > 0 && secondY != effectiveY)
            reporter.equal("secondMovementPublishedExactlyOnePoint", recorder.entries(since: secondBefore).count, 1)
            reporter.equal(
                "secondPublicationIsStillNormalized",
                recorder.entries(since: secondBefore).first ?? stackSentinelPoint,
                stack.contentOffset
            )
        }
        XCTAssertEqual(verticalStatus, 0)

        let horizontalStatus = runPresentedStackScenario(primaryIsVertical: false) { scenario in
            guard let stack = scenario.stack as? UHScrollStack else {
                reporter.prove("presentedProductIsAUHScrollStack", false)
                return
            }
            reporter.prove("presentedProductIsAUHScrollStack", type(of: stack) == UHScrollStack.self)
            reporter.prove("horizontalFixtureReallyAllocated", scenario.allocated)
            reporter.prove(
                "presentedProductIsRuntimeAttachedWithBothBaseConnections",
                stackStoredAttachedRuntime(of: stack) != nil
                    && Set(stackSignalConnections(stack).keys) == stackBaseConnectionLabels
            )

            let recorder = StackPublicationRecorder()
            let state = stackRecordingState(recorder)
            _ = stack.scrollPosition(state)
            reporter.equal("installingTheBindingSynthesizedNoPublication", recorder.count, 0)

            let nativeBeforeX = stack.horizontalAdjustment.value
            let nativeBeforeY = stack.verticalAdjustment.value
            state.wrappedValue = CGPoint(x: 1234, y: 5678)
            reporter.equal("externalStateWriteDidNotMoveTheHorizontalAdjustment", stack.horizontalAdjustment.value, nativeBeforeX)
            reporter.equal("externalStateWriteDidNotMoveTheVerticalAdjustment", stack.verticalAdjustment.value, nativeBeforeY)
            reporter.equal("externalStateWriteDidNotMoveTheProductOffset", stack.contentOffset, CGPoint(x: CGFloat(nativeBeforeX), y: 0))

            let publicationsBefore = recorder.count
            let target = stackRange(stack.horizontalAdjustment) * 0.5
            stack.horizontalAdjustment.value = target
            let effectiveX = stack.horizontalAdjustment.value
            reporter.prove("primaryMovementReallyMovedTheNativeAxis", effectiveX > 0)
            reporter.equal(
                "primaryMovementPublishedExactlyOneNormalizedPoint",
                recorder.entries(since: publicationsBefore).count,
                1
            )
            reporter.equal(
                "publishedPointHasAZeroSuppressedComponent",
                recorder.entries(since: publicationsBefore).first ?? stackSentinelPoint,
                CGPoint(x: effectiveX, y: 0)
            )
            reporter.equal("publishedPointEqualsTheProductOffset", state.wrappedValue, stack.contentOffset)
        }
        XCTAssertEqual(horizontalStatus, 0)
        reporter.finish()
    }

    // T22 — §19 detach/reattach confinement sequence: a dirty suppressed value forced while detached
    // publishes nothing, the product getter still reports the suppressed component as 0, and reattach
    // normalizes the native suppressed value to `lower` before any connection exists, with no synthetic
    // publication and exactly one horizontal plus one vertical base connection afterwards.
    func testDetachedDirtySuppressedValueIsNormalizedByReattachWithoutPublishing() {
        let reporter = StackReporter(row: "T22")
        let status = runScrollStackGTKApp { application in
            let stack = UVScrollStack()
            let inner = stack.innerStack
            let recorder = StackPublicationRecorder()
            let state = stackRecordingState(recorder)

            stack._attachGTKRuntime(application.runtime)
            _ = stack.scrollPosition(state)
            stack._detachGTKRuntime()
            reporter.equal("detachDroppedBothBaseConnections", stackSignalConnections(stack).count, 0)

            // Force a positive suppressed range AND leave the value dirty while nothing is connected, so
            // only the attach-time seam can possibly clean it up.
            stackConfigureAdjustment(stack.horizontalAdjustment, value: 320, lower: 0, upper: 1000, pageSize: 10)
            reporter.prove("forcedSuppressedRangeIsGenuinelyPositive", stackRange(stack.horizontalAdjustment) > 0)
            reporter.equal("dirtySuppressedValueSurvivesWhileDetached", stack.horizontalAdjustment.value, 320)
            reporter.equal("detachedDirtyValuePublishedNothing", recorder.count, 0)
            reporter.equal("stateStillHoldsTheSentinel", state.wrappedValue, stackSentinelPoint)
            reporter.equal("productStillReportsTheSuppressedComponentAsZero", stack.contentOffset.x, 0)
            reporter.prove("detachedProductHasNoRuntimeToPublishWith", stackStoredAttachedRuntime(of: stack) == nil)

            stack._attachGTKRuntime(application.runtime)
            reporter.equal(
                "reattachNormalizedTheSuppressedValueToItsLowerBound",
                stack.horizontalAdjustment.value,
                stack.horizontalAdjustment.lower
            )
            reporter.equal("normalizedLowerBoundIsZero", stack.horizontalAdjustment.value, 0)
            reporter.equal("reattachSynthesizedNoPublication", recorder.count, 0)
            reporter.equal("stateStillHoldsTheSentinelAfterReattach", state.wrappedValue, stackSentinelPoint)
            reporter.equal("reattachLeftExactlyTwoBaseConnections", stackSignalConnections(stack).count, 2)
            reporter.prove(
                "theTwoConnectionsAreExactlyTheBasePair",
                Set(stackSignalConnections(stack).keys) == stackBaseConnectionLabels
            )
            reporter.prove("reattachKeptTheOneDocument", stack.innerStack === inner)
            reporter.prove("reattachKeptContainment", stackHolds(stack, inner))

            // Selectivity: after the dirty cycle the primary axis is a live observation path.
            stackConfigureAdjustment(stack.verticalAdjustment, value: 0, lower: 0, upper: 800, pageSize: 20)
            reporter.prove("forcedPrimaryRangeIsGenuinelyPositive", stackRange(stack.verticalAdjustment) > 0)
            stack.verticalAdjustment.value = 300
            reporter.equal("primaryStillPublishesAfterTheDirtyReattach", recorder.count, 1)
            reporter.equal(
                "publishedPointIsNormalized",
                recorder.point(at: 0) ?? stackSentinelPoint,
                CGPoint(x: 0, y: 300)
            )

            stack._detachGTKRuntime()
            application.quit()
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T23 — base signal connections stay exactly one horizontal + one vertical, and the confinement adds
    // no connection of its own: the scroll-stack subclass's *own* mirror level contributes none, and the
    // two inherited connection objects survive confinement activity unchanged.
    func testConfinementAddsNoSignalConnectionAndKeepsExactlyTheBasePair() {
        let reporter = StackReporter(row: "T23")
        let status = runScrollStackGTKApp { application in
            let vertical = UVScrollStack()
            vertical._attachGTKRuntime(application.runtime)
            let recorder = StackPublicationRecorder()
            let verticalState = stackRecordingState(recorder)
            _ = vertical.scrollPosition(verticalState)

            let before = stackSignalConnections(vertical)
            reporter.equal("verticalStartsWithExactlyTwoConnections", before.count, 2)
            reporter.prove("verticalConnectionsAreTheBasePair", Set(before.keys) == stackBaseConnectionLabels)
            reporter.equal("verticalSubclassOwnMirrorLevelHoldsNoConnection", stackOwnLevelSignalConnections(vertical).count, 0)

            stackConfigureAdjustment(vertical.horizontalAdjustment, value: 0, lower: 0, upper: 1000, pageSize: 10)
            vertical.horizontalAdjustment.value = 600
            reporter.equal("confinementActivityKeepsTwoConnections", stackSignalConnections(vertical).count, 2)
            reporter.equal(
                "confinementKeptTheSameConnectionObjects",
                stackSignalConnections(vertical).allSatisfy { before[$0.key] === $0.value },
                true
            )
            reporter.equal("confinementStillAddsNoOwnLevelConnection", stackOwnLevelSignalConnections(vertical).count, 0)
            reporter.equal("confinementStillPublishedNothing", recorder.count, 0)

            stackConfigureAdjustment(vertical.verticalAdjustment, value: 0, lower: 0, upper: 800, pageSize: 20)
            vertical.verticalAdjustment.value = 500
            reporter.equal("primaryActivityKeepsTwoConnections", stackSignalConnections(vertical).count, 2)
            reporter.equal("primaryActivityAddsNoOwnLevelConnection", stackOwnLevelSignalConnections(vertical).count, 0)
            reporter.equal("primaryActivityPublishedOnce", recorder.count, 1)

            vertical._detachGTKRuntime()
            reporter.equal("detachStillDropsTheSameTwoConnections", stackSignalConnections(vertical).count, 0)

            let horizontal = UHScrollStack()
            horizontal._attachGTKRuntime(application.runtime)
            let horizontalRecorder = StackPublicationRecorder()
            let horizontalState = stackRecordingState(horizontalRecorder)
            _ = horizontal.scrollPosition(horizontalState)
            let horizontalBefore = stackSignalConnections(horizontal)
            reporter.equal("horizontalStartsWithExactlyTwoConnections", horizontalBefore.count, 2)
            reporter.prove("horizontalConnectionsAreTheBasePair", Set(horizontalBefore.keys) == stackBaseConnectionLabels)
            reporter.equal("horizontalSubclassOwnMirrorLevelHoldsNoConnection", stackOwnLevelSignalConnections(horizontal).count, 0)

            stackConfigureAdjustment(horizontal.verticalAdjustment, value: 0, lower: 0, upper: 1000, pageSize: 10)
            horizontal.verticalAdjustment.value = 600
            reporter.equal("horizontalConfinementKeepsTwoConnections", stackSignalConnections(horizontal).count, 2)
            reporter.equal(
                "horizontalConfinementKeptTheSameConnectionObjects",
                stackSignalConnections(horizontal).allSatisfy { horizontalBefore[$0.key] === $0.value },
                true
            )
            reporter.equal("horizontalConfinementPublishedNothing", horizontalRecorder.count, 0)

            stackConfigureAdjustment(horizontal.horizontalAdjustment, value: 0, lower: 0, upper: 800, pageSize: 20)
            horizontal.horizontalAdjustment.value = 500
            reporter.equal("horizontalPrimaryPublishedOnce", horizontalRecorder.count, 1)
            reporter.equal("horizontalStillHasNoOwnLevelConnection", stackOwnLevelSignalConnections(horizontal).count, 0)
            horizontal._detachGTKRuntime()

            application.quit()
        }
        XCTAssertEqual(status, 0)
        reporter.finish()
    }

    // T24 — production/source hygiene and deferred-API absence, following the frozen breadth row in the
    // protected sibling `Tests/UltraTests/GTKScrollViewTests.swift` (read-only technique: strip whole-line
    // comments, ban tokens, then pin the exact declaration inventory).
    func testScrollStackProductionFilesKeepTheFrozenBreadth() throws {
        let reporter = StackReporter(row: "T24")
        let verticalCode = try stackProductionCodeOnly(named: "LinuxVScrollStack.swift")
        let horizontalCode = try stackProductionCodeOnly(named: "LinuxHScrollStack.swift")
        let scrollViewCode = try stackProductionCodeOnly(named: "LinuxScrollView.swift")

        let products: [(String, String)] = [
            ("LinuxVScrollStack.swift", verticalCode),
            ("LinuxHScrollStack.swift", horizontalCode),
        ]
        for (name, code) in products {
            for token in stackForbiddenProductTokens {
                reporter.prove("\(name)IsFreeOf:\(token)", !code.contains(token))
            }
            reporter.prove("\(name)ImportsTheFoundation", code.contains("import UltraGTK"))
            reporter.equal(
                "\(name)PublicSurfaceIsTheLockedSet",
                stackDeclarationLines(in: code, prefixes: ["public ", "open "]),
                name == "LinuxVScrollStack.swift"
                    ? stackFrozenVScrollStackPublicDeclarations
                    : stackFrozenHScrollStackPublicDeclarations
            )
            reporter.equal("\(name)DeclaresNoPackageSurface", stackDeclarationLines(in: code, prefixes: ["package "]).count, 0)
            reporter.prove(
                "\(name)DeclaresTheScalarInitializerWithoutOverride",
                code.contains("public convenience init(_ innerView: BaseView) {")
                    && !code.contains("override convenience init")
                    && !code.contains("convenience override init")
                    && !code.contains("public override init(_ ")
            )
            reporter.prove(
                "\(name)SeamOverrideIsInternal",
                code.contains("internal override func _prepareNativeScrollChange(for axis: _GTKScrollDirection) -> Bool {")
                    && !code.contains("public override func _prepareNativeScrollChange")
                    && !code.contains("package override func _prepareNativeScrollChange")
            )
            reporter.prove("\(name)DeclaresNoStaticSubviewsFactory", !code.contains("static func subviews"))
            reporter.prove("\(name)OverridesContentOffset", code.contains("public override var contentOffset: CGPoint {"))
            reporter.equal("\(name)InstallsItsDocumentExactlyOnce", code.components(separatedBy: "setChild(").count - 1, 1)
        }

        // §6/§7 structural confinement/policy pairing, which is what F1/F2 delete.
        reporter.prove(
            "verticalPolicyAndConfinementAreTheLockedPair",
            verticalCode.contains("setPolicy(horizontal: .never, vertical: .automatic)")
                && verticalCode.contains("guard axis == .horizontal else { return true }")
                && verticalCode.contains("let adjustment = horizontalAdjustment")
                && verticalCode.contains("adjustment.value = adjustment.lower")
                && verticalCode.contains("get { CGPoint(x: 0, y: super.contentOffset.y) }")
                && verticalCode.contains("set { super.contentOffset = CGPoint(x: 0, y: newValue.y) }")
        )
        reporter.prove(
            "horizontalPolicyAndConfinementAreTheLockedPair",
            horizontalCode.contains("setPolicy(horizontal: .automatic, vertical: .never)")
                && horizontalCode.contains("guard axis == .vertical else { return true }")
                && horizontalCode.contains("let adjustment = verticalAdjustment")
                && horizontalCode.contains("adjustment.value = adjustment.lower")
                && horizontalCode.contains("get { CGPoint(x: super.contentOffset.x, y: 0) }")
                && horizontalCode.contains("set { super.contentOffset = CGPoint(x: newValue.x, y: 0) }")
        )
        reporter.prove(
            "verticalDocumentIsAnInnerUVStackAndHorizontalIsAUHStack",
            verticalCode.contains("let innerStack = UVStack()")
                && horizontalCode.contains("let innerStack = UHStack()")
        )

        // LinuxScrollView.swift: the frozen public/open/package inventory is byte-identical, so the new
        // seam is internal only.
        reporter.equal(
            "scrollViewPublicSurfaceIsUnchangedFromTheFrozenBaseline",
            stackDeclarationLines(in: scrollViewCode, prefixes: ["public ", "open "]),
            stackFrozenScrollViewPublicDeclarations
        )
        reporter.equal(
            "scrollViewPackageSurfaceIsUnchangedFromTheFrozenBaseline",
            stackDeclarationLines(in: scrollViewCode, prefixes: ["package func "]),
            stackFrozenScrollViewPackageDeclarations
        )
        reporter.prove(
            "seamDiscriminatorAndHookAreBothInternal",
            scrollViewCode.contains("internal enum _GTKScrollDirection {")
                && scrollViewCode.contains("internal func _prepareNativeScrollChange(for axis: _GTKScrollDirection) -> Bool {")
        )
        reporter.prove(
            "noPublicOrPackageEscapeForTheSeam",
            !scrollViewCode.contains("public func _prepareNativeScrollChange")
                && !scrollViewCode.contains("open func _prepareNativeScrollChange")
                && !scrollViewCode.contains("package func _prepareNativeScrollChange")
                && !scrollViewCode.contains("public enum _GTKScrollDirection")
                && !scrollViewCode.contains("package enum _GTKScrollDirection")
                && !scrollViewCode.contains("public var _GTKScrollDirection")
        )
        reporter.prove("scrollViewBaseHookStillDefaultsToTrue", scrollViewCode.contains("internal func _prepareNativeScrollChange(for axis: _GTKScrollDirection) -> Bool {\n        true\n    }"))
        reporter.prove(
            "bothCallbacksConsultTheSeamBeforePublishing",
            scrollViewCode.contains("if self._prepareNativeScrollChange(for: .horizontal) {")
                && scrollViewCode.contains("if self._prepareNativeScrollChange(for: .vertical) {")
        )

        // T22's ordering claim has no behavioral witness (a normalization before connections and one
        // after both leave the value at `lower`), so it is pinned structurally exactly as §B locks it:
        // the two discarded seam calls sit inside `_attachGTKRuntime`, before `attachedRuntime = runtime`
        // and before any connection is created.
        if let attachStart = scrollViewCode.range(of: "package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {"),
           let hookHorizontal = scrollViewCode.range(
                of: "_ = _prepareNativeScrollChange(for: .horizontal)",
                range: attachStart.upperBound..<scrollViewCode.endIndex
           ),
           let hookVertical = scrollViewCode.range(
                of: "_ = _prepareNativeScrollChange(for: .vertical)",
                range: hookHorizontal.upperBound..<scrollViewCode.endIndex
           ),
           let runtimeAssignment = scrollViewCode.range(
                of: "attachedRuntime = runtime",
                range: hookVertical.upperBound..<scrollViewCode.endIndex
           ),
           let firstConnection = scrollViewCode.range(
                of: "GTKSignalConnection.connectValueChanged",
                range: runtimeAssignment.upperBound..<scrollViewCode.endIndex
           ) {
            reporter.prove(
                "attachTimeNormalizationPrecedesTheRuntimeAssignmentAndBothConnections",
                hookHorizontal.lowerBound < runtimeAssignment.lowerBound
                    && runtimeAssignment.lowerBound < firstConnection.lowerBound
            )
        } else {
            reporter.prove("attachTimeNormalizationPrecedesTheRuntimeAssignmentAndBothConnections", false)
        }

        // §11 deliberate fact: the inherited static `subviews` factory is NOT shadowed by the products, so
        // it stays reachable and still returns a base `UScrollView`. The row asserts the products do not
        // DECLARE one (above), never that the inherited one is unreachable.
        MainActor.assumeIsolated {
            gtk_init()
            let document = UView()
            let inheritedFactory = UScrollView.subviews { document }
            reporter.prove("inheritedStaticFactoryStillReturnsABaseScrollView", type(of: inheritedFactory) == UScrollView.self)
            reporter.prove("inheritedStaticFactoryInstalledTheSuppliedDocument", stackHolds(inheritedFactory, document))
        }

        reporter.finish()
    }

    // T25 — V scalar `BaseView` initializer (§6, F5): the supplied view becomes the single first child of
    // the one inner `UVStack`, which stays the installed document. Containment is proved by walking the
    // ancestor chain, because GTK4 may insert a `GtkViewport` between the document and the scroll.
    func testVerticalScalarInitializerKeepsTheInnerStackAsTheOneDocument() {
        let reporter = StackReporter(row: "T25")
        MainActor.assumeIsolated {
            gtk_init()
            let child = UView()
            let stack = UVScrollStack(child)
            let inner = stack.innerStack
            let innerIdentity = stackNativeIdentity(inner)
            let stackIdentity = stackNativeIdentity(stack)
            let childIdentity = stackNativeIdentity(child)

            reporter.prove("documentIsExactlyTheInnerUVStack", type(of: inner) == UVStack.self)
            reporter.prove("documentIdentityIsStable", stack.innerStack === inner)
            reporter.equal("suppliedChildIsTheFirstAndOnlyCuratedChild", inner.children.count, 1)
            reporter.prove("suppliedChildIsTheOnlyCuratedChild", inner.children.first === child)
            reporter.prove("innerStackIsTheDocument", stackHolds(stack, inner))
            reporter.prove("suppliedChildIsHeldThroughTheWalk", stackHolds(stack, child))

            let spine = stackDocumentSpine(stack, to: inner)
            reporter.prove("spineReachesTheInnerStack", spine.reachedDocument)
            reporter.prove("spineHasExactlyOneChildPerLevel", spine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 })
            reporter.prove("documentSlotResolvesToTheInnerStack", stackSlotResolvesToTheSingleDocument(stack, inner))

            // The supplied child is NOT the native document: the walk from it reaches the inner stack
            // strictly before it reaches the scrolled window, and the document slot is not the child.
            let ancestors = stackNativeAncestors(child)
            let innerIndex = ancestors.firstIndex(of: innerIdentity)
            let scrollIndex = ancestors.firstIndex(of: stackIdentity)
            reporter.prove("walkReachesTheInnerStackFromTheChild", innerIndex != nil)
            reporter.prove("walkReachesTheScrolledWindowFromTheChild", scrollIndex != nil)
            if let innerIndex, let scrollIndex {
                reporter.prove("innerStackPrecedesTheScrolledWindowInTheWalk", innerIndex < scrollIndex)
            } else {
                reporter.prove("innerStackPrecedesTheScrolledWindowInTheWalk", false)
            }
            // Honest scope: `gtk_scrolled_window_get_child()` reports GTK's toolkit-owned wrapper rather
            // than the logical child, so this key only rules out the supplied child sitting DIRECTLY in
            // the native slot. Under the F5 mutation it still passes; the keys that genuinely fail there
            // include `walkReachesTheInnerStackFromTheChild`, `innerStackIsTheDocument`,
            // `spineReachesTheInnerStack`, and `documentSlotResolvesToTheInnerStack`.
            reporter.prove("nativeDocumentSlotIsNotDirectlyTheSuppliedChild", stackDocumentSlot(stack) != childIdentity)

            // §6 policy assertion. This is deliberately NOT cited as an F5 witness: the inherited
            // `UScrollView.init(_:)` convenience initializer delegates to `self.init()`, so the overridden
            // designated initializer still materializes `never`/`automatic` before the base replacement
            // path installs the supplied child — the preserved F5 log records this key as PASS. The F5
            // falsification lands on the document/curated-child keys named in the annotation above, plus
            // `suppliedChildIsTheFirstAndOnlyCuratedChild`, `suppliedChildIsTheOnlyCuratedChild`, and
            // `secondScalarStackRoutesItsOwnChild`.
            let policy = stackNativePolicy(stack)
            reporter.prove(
                "confinedPolicySurvivedTheScalarInitializer",
                policy.horizontal == GTK_POLICY_NEVER && policy.vertical == GTK_POLICY_AUTOMATIC
            )
            reporter.equal("scalarRouteStartsUnscrolled", stack.contentOffset, CGPoint(x: 0, y: 0))
            reporter.equal("scalarRouteRegistersNoConnectionsWhileDetached", stackSignalConnections(stack).count, 0)

            let second = UVScrollStack(UView())
            reporter.prove("secondScalarStackHasItsOwnDocument", second.innerStack !== inner)
            reporter.equal("secondScalarStackRoutesItsOwnChild", second.innerStack.children.count, 1)
        }
        reporter.finish()
    }

    // T26 — H mirror of T25 (§7).
    func testHorizontalScalarInitializerKeepsTheInnerStackAsTheOneDocument() {
        let reporter = StackReporter(row: "T26")
        MainActor.assumeIsolated {
            gtk_init()
            let child = UView()
            let stack = UHScrollStack(child)
            let inner = stack.innerStack
            let innerIdentity = stackNativeIdentity(inner)
            let stackIdentity = stackNativeIdentity(stack)
            let childIdentity = stackNativeIdentity(child)

            reporter.prove("documentIsExactlyTheInnerUHStack", type(of: inner) == UHStack.self)
            reporter.prove("documentIdentityIsStable", stack.innerStack === inner)
            reporter.equal("suppliedChildIsTheFirstAndOnlyCuratedChild", inner.children.count, 1)
            reporter.prove("suppliedChildIsTheOnlyCuratedChild", inner.children.first === child)
            reporter.prove("innerStackIsTheDocument", stackHolds(stack, inner))
            reporter.prove("suppliedChildIsHeldThroughTheWalk", stackHolds(stack, child))

            let spine = stackDocumentSpine(stack, to: inner)
            reporter.prove("spineReachesTheInnerStack", spine.reachedDocument)
            reporter.prove("spineHasExactlyOneChildPerLevel", spine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 })
            reporter.prove("documentSlotResolvesToTheInnerStack", stackSlotResolvesToTheSingleDocument(stack, inner))

            let ancestors = stackNativeAncestors(child)
            let innerIndex = ancestors.firstIndex(of: innerIdentity)
            let scrollIndex = ancestors.firstIndex(of: stackIdentity)
            reporter.prove("walkReachesTheInnerStackFromTheChild", innerIndex != nil)
            reporter.prove("walkReachesTheScrolledWindowFromTheChild", scrollIndex != nil)
            if let innerIndex, let scrollIndex {
                reporter.prove("innerStackPrecedesTheScrolledWindowInTheWalk", innerIndex < scrollIndex)
            } else {
                reporter.prove("innerStackPrecedesTheScrolledWindowInTheWalk", false)
            }
            // Honest scope, exactly as in T25: `gtk_scrolled_window_get_child()` reports GTK's
            // toolkit-owned wrapper rather than the logical child, so this key only rules out the supplied
            // child sitting DIRECTLY in the native slot and is not the F5 witness. Under F5 the keys that
            // genuinely fail include `walkReachesTheInnerStackFromTheChild`, `innerStackIsTheDocument`,
            // `spineReachesTheInnerStack`, `documentSlotResolvesToTheInnerStack`,
            // `scalarRouteChildCardinalityIsExactlyOne`, and `secondScalarStackRoutesItsOwnChild`.
            reporter.prove("nativeDocumentSlotIsNotDirectlyTheSuppliedChild", stackDocumentSlot(stack) != childIdentity)

            let policy = stackNativePolicy(stack)
            reporter.prove(
                "confinedPolicySurvivedTheScalarInitializer",
                policy.horizontal == GTK_POLICY_AUTOMATIC && policy.vertical == GTK_POLICY_NEVER
            )
            reporter.equal("scalarRouteStartsUnscrolled", stack.contentOffset, CGPoint(x: 0, y: 0))
            reporter.equal("scalarRouteChildCardinalityIsExactlyOne", stack.innerStack.children.count, 1)

            let second = UHScrollStack(UView())
            reporter.prove("secondScalarStackHasItsOwnDocument", second.innerStack !== inner)
            reporter.equal("secondScalarStackRoutesItsOwnChild", second.innerStack.children.count, 1)
        }
        reporter.finish()
    }

    // MARK: - Real Wayland W01-W25

    /// Plan §30 rows W01-W25 on the real logged-in Ubuntu Wayland session, plus the §27 diagnostic gate.
    ///
    /// Every row is backed by a real XCTest assertion *and* by a greppable
    /// `SS_WAYLAND row=Wxx key=<k> result=PASS|FAIL` line, and the whole required-key set is re-asserted
    /// at the end exactly like the sibling scroll-view scenario does, followed by
    /// `SS_WAYLAND_SUMMARY rows=W01-W25 keys=<n>`.
    ///
    /// Row distribution:
    ///
    /// | witness | rows |
    /// |---|---|
    /// | live `GdkDisplay` identity/name plus session environment | W01 (backend half) |
    /// | real `Ultra.App` presented window, `UVScrollStack` + natural tall content | W01 (window half), W02, W04, W06, W08, W10, W18, W20 |
    /// | real `Ultra.App` presented window, `UHScrollStack` + natural wide content | W03, W05, W07, W09, W11, W19, W20 |
    /// | real `Ultra.App` presented window, scalar `BaseView` construction | W25 (both orientations) |
    /// | in-loop runtime-attached products with test-only `gtk_adjustment_configure` | W12-W17, W21, W22, W23 |
    /// | whole-scenario `g_log_set_handler` sink plus every pass status | W24 |
    ///
    /// Two plan facts shape the split. §15/§21 keep W08/W09 as *recorded* natural suppressed ranges — they
    /// may be zero or positive, a zero value is never the confinement proof, and neither row requires
    /// zero — while W12-W17 get their genuinely positive suppressed range from the test-only
    /// `gtk_adjustment_configure` primitive that §22 allows for tests, driven through the *published*
    /// `GTKAdjustment.value` so the synchronous reset is the product's own. §30's backend discriminator is
    /// satisfied from GDK's own live display identity rather than only from `XDG_SESSION_TYPE`, because
    /// this session also exports an Xwayland `DISPLAY`.
    func testRealWaylandScrollStackProductScenario() throws {
        guard ProcessInfo.processInfo.environment["XDG_SESSION_TYPE"] == "wayland" else {
            throw XCTSkip("Requires the real logged-in Ubuntu Wayland session")
        }

        let evidence = StackWaylandEvidence()
        let reporter = StackWaylandReporter(evidence: evidence)
        var passStatuses: [String: Int32] = [:]

        MainActor.assumeIsolated {
            gtk_init()
            // §27: installing resets first, so nothing recorded before this point — including the
            // deliberate sink-liveness emissions below — can ever be attributed to the candidate.
            stackInstallWaylandDiagnostics()

            // MARK: W01 (backend half) — the real display, read from GDK rather than only from the env.

            let sessionType = ProcessInfo.processInfo.environment["XDG_SESSION_TYPE"] ?? "<unset>"
            let waylandSocket = ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"] ?? "<unset>"
            let gdkBackend = ProcessInfo.processInfo.environment["GDK_BACKEND"] ?? "<unset>"
            let x11Socket = ProcessInfo.processInfo.environment["DISPLAY"] ?? "<unset>"
            let displayFacts = stackNativeDisplayFacts()
            reporter.note("W01", "environment XDG_SESSION_TYPE=\(sessionType) WAYLAND_DISPLAY=\(waylandSocket) GDK_BACKEND=\(gdkBackend) DISPLAY=\(x11Socket)")
            reporter.measure("W01", "gdkDisplayName", displayFacts.name)
            reporter.measure("W01", "gdkDisplayClassName", displayFacts.className)
            reporter.prove(
                "W01",
                "gdkDefaultDisplayIsTheWaylandBackend",
                displayFacts.className == "GdkWaylandDisplay" && displayFacts.name.lowercased().contains("wayland"),
                "class=\(displayFacts.className) name=\(displayFacts.name)"
            )
            reporter.prove(
                "W01",
                "gdkDefaultDisplayIsNotTheX11OrXwaylandSocket",
                !displayFacts.name.hasPrefix(":"),
                "name=\(displayFacts.name) DISPLAY=\(x11Socket)"
            )
            reporter.prove("W01", "sessionTypeIsWayland", sessionType == "wayland", "value=\(sessionType)")
            reporter.prove("W01", "waylandSocketIsPublished", waylandSocket.hasPrefix("wayland"), "value=\(waylandSocket)")

            // MARK: W01/W02/W04/W06/W08/W10/W18/W20 — real presented vertical product.

            let vertical = UVScrollStack()
            stackTallVerticalContent(vertical)
            let verticalIdentity = stackNativeIdentity(vertical)
            let verticalInner = vertical.innerStack
            passStatuses["verticalPresented"] = runStackWaylandAppPass(primaryIsVertical: true, product: vertical) { pass in
                let stack = vertical
                let inner = verticalInner

                // W01 (window half) — a real top-level that is realized, mapped, and allocated. The pass
                // body only ever runs while `Ultra.App.run()` owns the process entry thread, because the
                // application is already installed by the time this closure executes.
                reporter.prove("W01", "verticalPassInstalledTheProductHierarchy", stackNativeParent(stack) != nil)
                reporter.prove("W01", "verticalPassProductIsRuntimeAttachedWithTheBasePair", stackStoredAttachedRuntime(of: stack) != nil && Set(stackSignalConnections(stack).keys) == stackBaseConnectionLabels)
                reporter.prove("W01", "verticalPassAllocationProducedANativeLayout", pass.allocated)
                if let root = stackNativeRootWidget(stack) {
                    reporter.prove("W01", "verticalPassTopLevelIsARealUnparentedRoot", gtk_widget_get_parent(UnsafeMutablePointer<GtkWidget>(root)) == nil)
                    reporter.prove("W01", "verticalPassTopLevelIsRealizedAndMapped", stackNativeWidgetIsRealizedAndMapped(root))
                    let rootAllocation = stackNativeWidgetAllocation(root)
                    reporter.measure("W01", "verticalPassTopLevelAllocation", CGPoint(x: CGFloat(rootAllocation.width), y: CGFloat(rootAllocation.height)))
                    reporter.prove("W01", "verticalPassTopLevelHasARealAllocation", rootAllocation.width > 0 && rootAllocation.height > 0, "size=\(rootAllocation.width)x\(rootAllocation.height)")
                } else {
                    reporter.prove("W01", "verticalPassTopLevelIsARealUnparentedRoot", false)
                    reporter.prove("W01", "verticalPassTopLevelIsRealizedAndMapped", false)
                    reporter.prove("W01", "verticalPassTopLevelHasARealAllocation", false)
                }
                let productAllocation = stackNativeWidgetAllocation(verticalIdentity)
                reporter.prove("W01", "verticalPassProductWidgetIsMappedAndAllocated", stackNativeWidgetIsRealizedAndMapped(verticalIdentity) && productAllocation.width > 0 && productAllocation.height > 0, "size=\(productAllocation.width)x\(productAllocation.height)")

                // W02 — one native identity and the exact inner `UVStack` document.
                reporter.equal("W02", "verticalNativeIdentityIsTheOneProductWidget", stackNativeIdentity(stack), verticalIdentity)
                reporter.equal("W02", "verticalNativeIdentitySurvivesThePresentedWindow", stackNativeIdentity(stack as GTKView), verticalIdentity)
                reporter.prove("W02", "verticalDocumentIsExactlyTheInnerUVStack", type(of: inner) == UVStack.self && stack.innerStack === inner)
                reporter.prove("W02", "verticalInnerStackIsNotTheScrolledWindow", stackNativeIdentity(inner) != verticalIdentity)
                reporter.prove("W02", "verticalInnerStackIsHeldThroughTheAncestorWalk", stackHolds(stack, inner))
                let verticalSpine = stackDocumentSpine(stack, to: inner)
                reporter.prove("W02", "verticalDocumentSpineReachesTheInnerStack", verticalSpine.reachedDocument)
                reporter.prove("W02", "verticalDocumentSpineCarriesExactlyOneChildPerLevel", verticalSpine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 }, "counts=\(verticalSpine.levelChildCountsAboveDocument)")
                reporter.prove("W02", "verticalDocumentSlotResolvesToTheSingleDocument", stackSlotResolvesToTheSingleDocument(stack, inner))

                // W04 — both policies read back off the native widget.
                let verticalPolicy = stackNativePolicy(stack)
                reporter.prove("W04", "verticalConfinedPolicyReadsBackNativeNever", verticalPolicy.horizontal == GTK_POLICY_NEVER)
                reporter.prove("W04", "verticalPrimaryPolicyReadsBackNativeAutomatic", verticalPolicy.vertical == GTK_POLICY_AUTOMATIC)
                reporter.measure("W04", "verticalNativePolicyRawValues", CGPoint(x: CGFloat(verticalPolicy.horizontal.rawValue), y: CGFloat(verticalPolicy.vertical.rawValue)))

                // W06 — a real, test-free vertical primary range from GTK allocation.
                let verticalRange = stackRange(stack.verticalAdjustment)
                let verticalSnapshot = stackNativeAdjustmentSnapshot(stack.verticalAdjustment)
                reporter.measure("W06", "verticalPrimaryRangeMeasured", verticalRange)
                reporter.measure("W06", "verticalPrimaryPageSizeMeasured", verticalSnapshot.pageSize)
                reporter.prove("W06", "verticalPrimaryRangeIsGenuinelyPositive", verticalRange > 0, "range=\(verticalRange)")
                reporter.prove("W06", "verticalPublishedAdjustmentIsTheNativeOne", stack.verticalAdjustment.withNativeObject { $0 } == stackNativeAdjustmentPointers(stack).vertical)
                reporter.prove("W06", "verticalPrimaryRangeMatchesTheIndependentNativeReadback", verticalRange == verticalSnapshot.range, "published=\(verticalRange) native=\(verticalSnapshot.range)")

                // W08 — the NATURAL suppressed horizontal range is recorded, never required to be zero.
                let naturalSuppressedRange = stackRange(stack.horizontalAdjustment)
                let naturalSuppressedSnapshot = stackNativeAdjustmentSnapshot(stack.horizontalAdjustment)
                reporter.measure("W08", "verticalNaturalSuppressedHorizontalRange", naturalSuppressedRange)
                reporter.measure("W08", "verticalNaturalSuppressedHorizontalValue", naturalSuppressedSnapshot.value)
                reporter.prove("W08", "verticalNaturalSuppressedRangeIsMeasuredNotAssumed", naturalSuppressedRange == naturalSuppressedSnapshot.range, "published=\(naturalSuppressedRange) native=\(naturalSuppressedSnapshot.range)")
                reporter.prove("W08", "verticalNaturalSuppressedRangeIsRecordedWithItsOwnValueLine", evidence.contains("verticalNaturalSuppressedHorizontalRange"))

                // W10 — a programmatic `contentOffset` write discards x and moves/clamps y. The confined
                // axis is given a genuinely positive range first (test-only §22), so a discarded x cannot
                // be an artifact of a zero-width axis.
                let recorder = StackPublicationRecorder()
                let state = stackRecordingState(recorder)
                _ = stack.scrollPosition(state)
                reporter.prove("W10", "verticalBindingInstallSynthesizedNoPublication", recorder.count == 0)

                let horizontal = stack.horizontalAdjustment
                let verticalAdjustment = stack.verticalAdjustment
                stackConfigureAdjustment(horizontal, value: 0, lower: 0, upper: 3000, pageSize: 10)
                reporter.prove("W10", "verticalConfinedAxisRangeWasForcedPositiveBeforeTheWrite", stackRange(horizontal) > 0, "range=\(stackRange(horizontal))")

                let requested = CGPoint(x: 500, y: verticalRange * 0.5)
                let writeBefore = recorder.count
                stack.contentOffset = requested
                let writeEntries = recorder.entries(since: writeBefore)
                reporter.prove("W10", "verticalProgrammaticXNeverReachedTheNativeAdjustment", horizontal.value == 0, "value=\(horizontal.value)")
                reporter.prove("W10", "verticalProgrammaticXIsNotRememberedOnReRead", stack.contentOffset.x == 0)
                reporter.prove("W10", "verticalProgrammaticYMovedInsideTheNativeRange", verticalAdjustment.value > verticalAdjustment.lower && verticalAdjustment.value < verticalAdjustment.upper - verticalAdjustment.pageSize, "value=\(verticalAdjustment.value)")
                reporter.prove("W10", "verticalProgrammaticOffsetReportsNativeY", stack.contentOffset.y == CGFloat(verticalAdjustment.value) && stack.contentOffset.y > 0)
                reporter.prove("W10", "verticalProgrammaticWritePublishedExactlyOnePoint", writeEntries.count == 1, "entries=\(writeEntries.count)")
                reporter.prove("W10", "verticalProgrammaticPublicationCarriesZeroX", writeEntries.first.map { $0.x == 0 } ?? false)

                let clampBefore = recorder.count
                stack.contentOffset = CGPoint(x: 1500, y: 250_000)
                let clampedY = verticalAdjustment.value
                let nativeBound = verticalAdjustment.upper - verticalAdjustment.pageSize
                let clampEntries = recorder.entries(since: clampBefore)
                reporter.prove("W10", "verticalOutOfRangeYResolvedToTheNativeClamp", clampedY == nativeBound && clampedY < 250_000, "clamped=\(clampedY) bound=\(nativeBound)")
                reporter.prove("W10", "verticalProductOffsetReportsTheNativeClamp", stack.contentOffset.y == CGFloat(clampedY))
                reporter.prove("W10", "verticalClampWriteIgnoredTheConfinedAxisAgain", horizontal.value == 0 && stack.contentOffset.x == 0)
                reporter.prove("W10", "verticalClampWritePublishedExactlyOnePoint", clampEntries.count == 1 && clampEntries.first?.x == 0)

                // W18 — a primary-axis native move publishes a normalized x=0 point.
                let moveBefore = recorder.count
                verticalAdjustment.value = verticalAdjustment.lower + verticalRange * 0.25
                let movedY = verticalAdjustment.value
                let moveEntries = recorder.entries(since: moveBefore)
                reporter.measure("W18", "verticalNativePrimaryMovePublished", moveEntries.first ?? stackSentinelPoint)
                reporter.prove("W18", "verticalNativePrimaryMoveReallyMovedTheAxis", movedY > verticalAdjustment.lower, "value=\(movedY)")
                reporter.prove("W18", "verticalNativePrimaryMovePublishedExactlyOnePoint", moveEntries.count == 1, "entries=\(moveEntries.count)")
                reporter.prove("W18", "verticalNativePrimaryMovePublishedZeroSuppressedComponent", moveEntries.first?.x == 0)
                reporter.prove("W18", "verticalNativePrimaryMovePublishedTheProductOffset", moveEntries.first == stack.contentOffset && state.wrappedValue == stack.contentOffset)

                // W20 — external State mutation drives neither native adjustment of this product. The
                // recorder is a listener on the bound State, so the external assignment itself is recorded;
                // the falsifiable part is that it is the ONLY new assignment and the product never answers
                // it with a native-truth publication.
                let nativeXBefore = horizontal.value
                let nativeYBefore = verticalAdjustment.value
                let offsetBeforeStateWrite = stack.contentOffset
                let externalWriteBefore = recorder.count
                state.wrappedValue = CGPoint(x: 4321, y: 8765)
                let externalEntries = recorder.entries(since: externalWriteBefore)
                reporter.prove("W20", "externalStateWriteDidNotMoveTheVerticalProductAdjustments", horizontal.value == nativeXBefore && verticalAdjustment.value == nativeYBefore, "x=\(horizontal.value) y=\(verticalAdjustment.value)")
                reporter.prove("W20", "externalStateWriteDidNotMoveTheVerticalProductOffset", stack.contentOffset == offsetBeforeStateWrite)
                reporter.prove("W20", "externalStateWriteAddedOnlyItsOwnAssignmentForTheVerticalProduct", externalEntries.count == 1 && externalEntries.first == CGPoint(x: 4321, y: 8765), "entries=\(externalEntries)")
            }

            // MARK: W03/W05/W07/W09/W11/W19/W20 — real presented horizontal product.

            let horizontal = UHScrollStack()
            stackWideHorizontalContent(horizontal)
            let horizontalIdentity = stackNativeIdentity(horizontal)
            let horizontalInner = horizontal.innerStack
            passStatuses["horizontalPresented"] = runStackWaylandAppPass(primaryIsVertical: false, product: horizontal) { pass in
                let stack = horizontal
                let inner = horizontalInner

                reporter.prove("W03", "horizontalPassInstalledTheProductHierarchy", stackNativeParent(stack) != nil)
                reporter.prove("W03", "horizontalPassProductIsRuntimeAttachedWithTheBasePair", stackStoredAttachedRuntime(of: stack) != nil && Set(stackSignalConnections(stack).keys) == stackBaseConnectionLabels)
                reporter.prove("W03", "horizontalPassAllocationProducedANativeLayout", pass.allocated)
                if let root = stackNativeRootWidget(stack) {
                    reporter.prove("W03", "horizontalPassTopLevelIsRealizedAndMapped", stackNativeWidgetIsRealizedAndMapped(root))
                    reporter.prove("W03", "horizontalPassTopLevelHasARealAllocation", stackNativeWidgetAllocation(root).width > 0 && stackNativeWidgetAllocation(root).height > 0)
                } else {
                    reporter.prove("W03", "horizontalPassTopLevelIsRealizedAndMapped", false)
                    reporter.prove("W03", "horizontalPassTopLevelHasARealAllocation", false)
                }

                // W03 — one native identity and the exact inner `UHStack` document.
                reporter.equal("W03", "horizontalNativeIdentityIsTheOneProductWidget", stackNativeIdentity(stack), horizontalIdentity)
                reporter.equal("W03", "horizontalNativeIdentitySurvivesThePresentedWindow", stackNativeIdentity(stack as GTKView), horizontalIdentity)
                reporter.prove("W03", "horizontalDocumentIsExactlyTheInnerUHStack", type(of: inner) == UHStack.self && stack.innerStack === inner)
                reporter.prove("W03", "horizontalInnerStackIsNotTheScrolledWindow", stackNativeIdentity(inner) != horizontalIdentity)
                reporter.prove("W03", "horizontalInnerStackIsHeldThroughTheAncestorWalk", stackHolds(stack, inner))
                let horizontalSpine = stackDocumentSpine(stack, to: inner)
                reporter.prove("W03", "horizontalDocumentSpineReachesTheInnerStack", horizontalSpine.reachedDocument)
                reporter.prove("W03", "horizontalDocumentSpineCarriesExactlyOneChildPerLevel", horizontalSpine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 }, "counts=\(horizontalSpine.levelChildCountsAboveDocument)")
                reporter.prove("W03", "horizontalDocumentSlotResolvesToTheSingleDocument", stackSlotResolvesToTheSingleDocument(stack, inner))

                // W05 — automatic/never read back natively.
                let horizontalPolicy = stackNativePolicy(stack)
                reporter.prove("W05", "horizontalPrimaryPolicyReadsBackNativeAutomatic", horizontalPolicy.horizontal == GTK_POLICY_AUTOMATIC)
                reporter.prove("W05", "horizontalConfinedPolicyReadsBackNativeNever", horizontalPolicy.vertical == GTK_POLICY_NEVER)

                // W07 — a real horizontal primary range from natural wide content.
                let horizontalRange = stackRange(stack.horizontalAdjustment)
                let horizontalSnapshot = stackNativeAdjustmentSnapshot(stack.horizontalAdjustment)
                reporter.measure("W07", "horizontalPrimaryRangeMeasured", horizontalRange)
                reporter.measure("W07", "horizontalPrimaryPageSizeMeasured", horizontalSnapshot.pageSize)
                reporter.prove("W07", "horizontalPrimaryRangeIsGenuinelyPositive", horizontalRange > 0, "range=\(horizontalRange)")
                reporter.prove("W07", "horizontalPublishedAdjustmentIsTheNativeOne", stack.horizontalAdjustment.withNativeObject { $0 } == stackNativeAdjustmentPointers(stack).horizontal)
                reporter.prove("W07", "horizontalPrimaryRangeMatchesTheIndependentNativeReadback", horizontalRange == horizontalSnapshot.range, "published=\(horizontalRange) native=\(horizontalSnapshot.range)")

                // W09 — the NATURAL suppressed vertical range is recorded, not required to be zero.
                let naturalSuppressedRange = stackRange(stack.verticalAdjustment)
                let naturalSuppressedSnapshot = stackNativeAdjustmentSnapshot(stack.verticalAdjustment)
                reporter.measure("W09", "horizontalNaturalSuppressedVerticalRange", naturalSuppressedRange)
                reporter.measure("W09", "horizontalNaturalSuppressedVerticalValue", naturalSuppressedSnapshot.value)
                reporter.prove("W09", "horizontalNaturalSuppressedRangeIsMeasuredNotAssumed", naturalSuppressedRange == naturalSuppressedSnapshot.range, "published=\(naturalSuppressedRange) native=\(naturalSuppressedSnapshot.range)")
                reporter.prove("W09", "horizontalNaturalSuppressedRangeIsRecordedWithItsOwnValueLine", evidence.contains("horizontalNaturalSuppressedVerticalRange"))

                // W11 — H mirror of W10.
                let recorder = StackPublicationRecorder()
                let state = stackRecordingState(recorder)
                _ = stack.scrollPosition(state)
                reporter.prove("W11", "horizontalBindingInstallSynthesizedNoPublication", recorder.count == 0)

                let verticalConfined = stack.verticalAdjustment
                let horizontalAdjustment = stack.horizontalAdjustment
                stackConfigureAdjustment(verticalConfined, value: 0, lower: 0, upper: 3000, pageSize: 10)
                reporter.prove("W11", "horizontalConfinedAxisRangeWasForcedPositiveBeforeTheWrite", stackRange(verticalConfined) > 0, "range=\(stackRange(verticalConfined))")

                let writeBefore = recorder.count
                stack.contentOffset = CGPoint(x: horizontalRange * 0.5, y: 500)
                let writeEntries = recorder.entries(since: writeBefore)
                reporter.prove("W11", "horizontalProgrammaticYNeverReachedTheNativeAdjustment", verticalConfined.value == 0, "value=\(verticalConfined.value)")
                reporter.prove("W11", "horizontalProgrammaticYIsNotRememberedOnReRead", stack.contentOffset.y == 0)
                reporter.prove("W11", "horizontalProgrammaticXMovedInsideTheNativeRange", horizontalAdjustment.value > horizontalAdjustment.lower && horizontalAdjustment.value < horizontalAdjustment.upper - horizontalAdjustment.pageSize, "value=\(horizontalAdjustment.value)")
                reporter.prove("W11", "horizontalProgrammaticOffsetReportsNativeX", stack.contentOffset.x == CGFloat(horizontalAdjustment.value) && stack.contentOffset.x > 0)
                reporter.prove("W11", "horizontalProgrammaticWritePublishedExactlyOnePoint", writeEntries.count == 1, "entries=\(writeEntries.count)")
                reporter.prove("W11", "horizontalProgrammaticPublicationCarriesZeroY", writeEntries.first.map { $0.y == 0 } ?? false)

                let clampBefore = recorder.count
                stack.contentOffset = CGPoint(x: 250_000, y: 1500)
                let clampedX = horizontalAdjustment.value
                let nativeBound = horizontalAdjustment.upper - horizontalAdjustment.pageSize
                let clampEntries = recorder.entries(since: clampBefore)
                reporter.prove("W11", "horizontalOutOfRangeXResolvedToTheNativeClamp", clampedX == nativeBound && clampedX < 250_000, "clamped=\(clampedX) bound=\(nativeBound)")
                reporter.prove("W11", "horizontalProductOffsetReportsTheNativeClamp", stack.contentOffset.x == CGFloat(clampedX))
                reporter.prove("W11", "horizontalClampWriteIgnoredTheConfinedAxisAgain", verticalConfined.value == 0 && stack.contentOffset.y == 0)
                reporter.prove("W11", "horizontalClampWritePublishedExactlyOnePoint", clampEntries.count == 1 && clampEntries.first?.y == 0)

                // W19 — H mirror of W18: a primary-axis native move publishes a normalized y=0 point.
                let moveBefore = recorder.count
                horizontalAdjustment.value = horizontalAdjustment.lower + horizontalRange * 0.25
                let movedX = horizontalAdjustment.value
                let moveEntries = recorder.entries(since: moveBefore)
                reporter.measure("W19", "horizontalNativePrimaryMovePublished", moveEntries.first ?? stackSentinelPoint)
                reporter.prove("W19", "horizontalNativePrimaryMoveReallyMovedTheAxis", movedX > horizontalAdjustment.lower, "value=\(movedX)")
                reporter.prove("W19", "horizontalNativePrimaryMovePublishedExactlyOnePoint", moveEntries.count == 1, "entries=\(moveEntries.count)")
                reporter.prove("W19", "horizontalNativePrimaryMovePublishedZeroSuppressedComponent", moveEntries.first?.y == 0)
                reporter.prove("W19", "horizontalNativePrimaryMovePublishedTheProductOffset", moveEntries.first == stack.contentOffset && state.wrappedValue == stack.contentOffset)

                // W20 (H half) — external State mutation drives neither native adjustment.
                let nativeXBefore = horizontalAdjustment.value
                let nativeYBefore = verticalConfined.value
                let offsetBeforeStateWrite = stack.contentOffset
                let externalWriteBefore = recorder.count
                state.wrappedValue = CGPoint(x: 4321, y: 8765)
                let externalEntries = recorder.entries(since: externalWriteBefore)
                reporter.prove("W20", "externalStateWriteDidNotMoveTheHorizontalProductAdjustments", horizontalAdjustment.value == nativeXBefore && verticalConfined.value == nativeYBefore, "x=\(horizontalAdjustment.value) y=\(verticalConfined.value)")
                reporter.prove("W20", "externalStateWriteDidNotMoveTheHorizontalProductOffset", stack.contentOffset == offsetBeforeStateWrite)
                reporter.prove("W20", "externalStateWriteAddedOnlyItsOwnAssignmentForTheHorizontalProduct", externalEntries.count == 1 && externalEntries.first == CGPoint(x: 4321, y: 8765), "entries=\(externalEntries)")
            }

            // MARK: W25 — scalar `BaseView` construction, both orientations, containment by walking.

            let verticalScalarChild = stackTallScalarChild()
            let verticalScalar = UVScrollStack(verticalScalarChild)
            passStatuses["verticalScalar"] = runStackWaylandAppPass(primaryIsVertical: true, product: verticalScalar) { pass in
                let stack = verticalScalar
                let inner = stack.innerStack
                let child = verticalScalarChild
                let innerIdentity = stackNativeIdentity(inner)
                let productIdentity = stackNativeIdentity(stack)
                let childIdentity = stackNativeIdentity(child)

                // Exactly one product `GtkScrolledWindow` identity, and exactly one document.
                reporter.equal("W25", "verticalScalarOneProductScrolledWindowIdentity", stackNativeIdentity(stack as UScrollView), productIdentity)
                reporter.prove("W25", "verticalScalarInnerStackIsNotASecondScrolledWindow", innerIdentity != productIdentity)
                reporter.prove("W25", "verticalScalarDocumentSlotResolvesToTheSingleDocument", stackSlotResolvesToTheSingleDocument(stack, inner))
                let spine = stackDocumentSpine(stack, to: inner)
                reporter.prove("W25", "verticalScalarSpineCarriesExactlyOneChildPerLevel", spine.reachedDocument && spine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 }, "counts=\(spine.levelChildCountsAboveDocument)")

                // The scrolled window CONTAINS the exact inner stack — proved by walking up, because GTK4
                // may own a `GtkViewport` between the two, so the inner stack's immediate native parent is
                // deliberately never compared against the scrolled-window pointer.
                let innerAncestors = stackNativeAncestors(inner)
                reporter.prove("W25", "verticalScalarWalkFromInnerStackReachesTheScrolledWindow", innerAncestors.contains(productIdentity))
                reporter.prove("W25", "verticalScalarScrolledWindowHoldsTheExactInnerStack", stackHolds(stack, inner))
                reporter.prove("W25", "verticalScalarDocumentIsExactlyTheInnerUVStack", type(of: inner) == UVStack.self && stack.innerStack === inner)

                // The exact inner stack contains the supplied child.
                let childAncestors = stackNativeAncestors(child)
                reporter.prove("W25", "verticalScalarWalkFromSuppliedChildReachesTheExactInnerStack", childAncestors.contains(innerIdentity))
                reporter.prove("W25", "verticalScalarInnerStackHoldsTheSuppliedChild", inner.children.first === child && inner.children.count == 1)
                reporter.equal("W25", "verticalScalarSuppliedChildNativeParentIsTheExactInnerStack", stackNativeParent(child), innerIdentity)

                // Honest scope: `gtk_scrolled_window_get_child()` reports GTK's toolkit-owned wrapper
                // rather than the logical child, so this key only rules out the supplied child sitting
                // DIRECTLY in the native slot. It is not the witness for the F5 mutation — the preserved F5
                // log records the same assertion as PASS in T25/T26 — and the keys that carry this claim
                // are `verticalScalarWalkFromSuppliedChildReachesTheExactInnerStack`,
                // `verticalScalarDocumentIsExactlyTheInnerUVStack`,
                // `verticalScalarScrolledWindowHoldsTheExactInnerStack`, and
                // `verticalScalarDocumentSlotResolvesToTheSingleDocument`.
                reporter.prove("W25", "verticalScalarNativeDocumentSlotIsNotDirectlyTheSuppliedChild", stackDocumentSlot(stack) != childIdentity)
                if let innerIndex = childAncestors.firstIndex(of: innerIdentity),
                   let scrollIndex = childAncestors.firstIndex(of: productIdentity) {
                    reporter.prove("W25", "verticalScalarInnerStackPrecedesTheScrolledWindowInTheWalk", innerIndex < scrollIndex, "inner=\(innerIndex) scroll=\(scrollIndex)")
                } else {
                    reporter.prove("W25", "verticalScalarInnerStackPrecedesTheScrolledWindowInTheWalk", false)
                }
                reporter.prove("W25", "verticalScalarConfinedPolicySurvivedTheScalarRoute", stackNativePolicy(stack).horizontal == GTK_POLICY_NEVER && stackNativePolicy(stack).vertical == GTK_POLICY_AUTOMATIC)

                // Real primary-axis scroll behavior remains available afterwards.
                let range = stackRange(stack.verticalAdjustment)
                reporter.measure("W25", "verticalScalarPrimaryRangeAfterScalarRoute", range)
                reporter.prove("W25", "verticalScalarPrimaryRangeIsStillGenuinelyPositive", range > 0 && pass.allocated, "range=\(range)")
                let recorder = StackPublicationRecorder()
                let state = stackRecordingState(recorder)
                _ = stack.scrollPosition(state)
                stack.verticalAdjustment.value = stack.verticalAdjustment.lower + range * 0.5
                let movedY = stack.verticalAdjustment.value
                reporter.prove("W25", "verticalScalarNativePrimaryMoveStillPublishes", recorder.count == 1 && (recorder.point(at: 0).map { $0.x == 0 && $0.y == CGFloat(movedY) } ?? false), "entries=\(recorder.count)")
                reporter.prove("W25", "verticalScalarProductOffsetStillReportsNativeTruth", stack.contentOffset.y == CGFloat(movedY) && stack.contentOffset.x == 0 && movedY > 0)
            }

            let horizontalScalarChild = stackWideScalarChild()
            let horizontalScalar = UHScrollStack(horizontalScalarChild)
            passStatuses["horizontalScalar"] = runStackWaylandAppPass(primaryIsVertical: false, product: horizontalScalar) { pass in
                let stack = horizontalScalar
                let inner = stack.innerStack
                let child = horizontalScalarChild
                let innerIdentity = stackNativeIdentity(inner)
                let productIdentity = stackNativeIdentity(stack)
                let childIdentity = stackNativeIdentity(child)

                reporter.equal("W25", "horizontalScalarOneProductScrolledWindowIdentity", stackNativeIdentity(stack as UScrollView), productIdentity)
                reporter.prove("W25", "horizontalScalarInnerStackIsNotASecondScrolledWindow", innerIdentity != productIdentity)
                reporter.prove("W25", "horizontalScalarDocumentSlotResolvesToTheSingleDocument", stackSlotResolvesToTheSingleDocument(stack, inner))
                let spine = stackDocumentSpine(stack, to: inner)
                reporter.prove("W25", "horizontalScalarSpineCarriesExactlyOneChildPerLevel", spine.reachedDocument && spine.levelChildCountsAboveDocument.allSatisfy { $0 == 1 }, "counts=\(spine.levelChildCountsAboveDocument)")

                let innerAncestors = stackNativeAncestors(inner)
                reporter.prove("W25", "horizontalScalarWalkFromInnerStackReachesTheScrolledWindow", innerAncestors.contains(productIdentity))
                reporter.prove("W25", "horizontalScalarScrolledWindowHoldsTheExactInnerStack", stackHolds(stack, inner))
                reporter.prove("W25", "horizontalScalarDocumentIsExactlyTheInnerUHStack", type(of: inner) == UHStack.self && stack.innerStack === inner)

                let childAncestors = stackNativeAncestors(child)
                reporter.prove("W25", "horizontalScalarWalkFromSuppliedChildReachesTheExactInnerStack", childAncestors.contains(innerIdentity))
                reporter.prove("W25", "horizontalScalarInnerStackHoldsTheSuppliedChild", inner.children.first === child && inner.children.count == 1)
                reporter.equal("W25", "horizontalScalarSuppliedChildNativeParentIsTheExactInnerStack", stackNativeParent(child), innerIdentity)

                // Same honest scope as the vertical half: the native slot reports GTK's toolkit-owned
                // wrapper rather than the logical child, so this key only rules out the supplied child
                // sitting DIRECTLY in the slot and is not the F5 witness. The keys that carry the claim are
                // `horizontalScalarWalkFromSuppliedChildReachesTheExactInnerStack`,
                // `horizontalScalarDocumentIsExactlyTheInnerUHStack`,
                // `horizontalScalarScrolledWindowHoldsTheExactInnerStack`, and
                // `horizontalScalarDocumentSlotResolvesToTheSingleDocument`.
                reporter.prove("W25", "horizontalScalarNativeDocumentSlotIsNotDirectlyTheSuppliedChild", stackDocumentSlot(stack) != childIdentity)
                if let innerIndex = childAncestors.firstIndex(of: innerIdentity),
                   let scrollIndex = childAncestors.firstIndex(of: productIdentity) {
                    reporter.prove("W25", "horizontalScalarInnerStackPrecedesTheScrolledWindowInTheWalk", innerIndex < scrollIndex, "inner=\(innerIndex) scroll=\(scrollIndex)")
                } else {
                    reporter.prove("W25", "horizontalScalarInnerStackPrecedesTheScrolledWindowInTheWalk", false)
                }
                reporter.prove("W25", "horizontalScalarConfinedPolicySurvivedTheScalarRoute", stackNativePolicy(stack).horizontal == GTK_POLICY_AUTOMATIC && stackNativePolicy(stack).vertical == GTK_POLICY_NEVER)

                let range = stackRange(stack.horizontalAdjustment)
                reporter.measure("W25", "horizontalScalarPrimaryRangeAfterScalarRoute", range)
                reporter.prove("W25", "horizontalScalarPrimaryRangeIsStillGenuinelyPositive", range > 0 && pass.allocated, "range=\(range)")
                let recorder = StackPublicationRecorder()
                let state = stackRecordingState(recorder)
                _ = stack.scrollPosition(state)
                stack.horizontalAdjustment.value = stack.horizontalAdjustment.lower + range * 0.5
                let movedX = stack.horizontalAdjustment.value
                reporter.prove("W25", "horizontalScalarNativePrimaryMoveStillPublishes", recorder.count == 1 && (recorder.point(at: 0).map { $0.y == 0 && $0.x == CGFloat(movedX) } ?? false), "entries=\(recorder.count)")
                reporter.prove("W25", "horizontalScalarProductOffsetStillReportsNativeTruth", stack.contentOffset.x == CGFloat(movedX) && stack.contentOffset.y == 0 && movedX > 0)
            }

            // MARK: W12-W17, W21, W22, W23 — in-loop runtime-attached products with test-only §22 ranges.

            passStatuses["inLoop"] = runScrollStackGTKApp { application in
                let runtime = application.runtime

                // W12/W13/W14 — V forced-positive suppressed range, synchronous reset, zero publication.
                let vertical = UVScrollStack()
                let verticalInner = vertical.innerStack
                let verticalRecorder = StackPublicationRecorder()
                let verticalState = stackRecordingState(verticalRecorder)
                vertical._attachGTKRuntime(runtime)
                _ = vertical.scrollPosition(verticalState)
                reporter.prove("W12", "verticalConnectionsExistSoSilenceIsNotFromMissingObservers", stackSignalConnections(vertical).count == 2)

                let verticalSuppressed = vertical.horizontalAdjustment
                let verticalNaturalRange = stackRange(verticalSuppressed)
                reporter.measure("W12", "verticalForcedPassNaturalSuppressedRange", verticalNaturalRange)
                reporter.equal("W12", "verticalForcedSuppressedAdjustmentIsTheNativeOne", verticalSuppressed.withNativeObject { $0 }, stackNativeAdjustmentPointers(vertical).horizontal)
                stackConfigureAdjustment(verticalSuppressed, value: 0, lower: 0, upper: 1000, pageSize: 10)
                reporter.prove("W12", "verticalForcedSuppressedLowerIsExactlyZero", verticalSuppressed.lower == 0, "lower=\(verticalSuppressed.lower)")
                reporter.prove("W12", "verticalForcedSuppressedRangeIsGenuinelyPositive", stackRange(verticalSuppressed) > 0, "range=\(stackRange(verticalSuppressed))")
                reporter.prove("W12", "verticalForcedSuppressedUpperMinusLowerMinusPageSizeIsPositive", verticalSuppressed.upper - verticalSuppressed.lower - verticalSuppressed.pageSize > 0)
                reporter.prove("W12", "verticalForcedRangeConfigurationPublishedNothing", verticalRecorder.count == 0)

                let verticalEmissions = StackAdjustmentValues()
                let verticalObserver = stackObserveAdjustmentValues(verticalSuppressed, runtime: runtime, recorder: verticalEmissions)
                verticalSuppressed.value = 250
                reporter.prove("W13", "verticalSuppressedValueSnappedBackToLowerSynchronously", verticalSuppressed.value == verticalSuppressed.lower, "value=\(verticalSuppressed.value)")
                reporter.prove("W13", "verticalSuppressedValueIsExactlyZeroAfterTheReset", verticalSuppressed.value == 0)
                reporter.prove("W13", "verticalSuppressedOffsetComponentStaysZero", vertical.contentOffset.x == 0)
                reporter.prove("W13", "verticalSuppressedAxisReallyDeliveredValueChanged", verticalEmissions.count >= 1, "deliveries=\(verticalEmissions.count)")
                reporter.prove("W13", "verticalSuppressedResetLandedInsideTheEmissionPass", verticalEmissions.first.map { $0 == verticalSuppressed.lower } ?? false, "deliveries=\(verticalEmissions.values)")
                reporter.prove("W13", "verticalSuppressedReentrantResetTerminated", verticalEmissions.count <= 2, "deliveries=\(verticalEmissions.count)")
                reporter.prove("W14", "verticalSuppressedOnlyWritePublishedZeroStateEvents", verticalRecorder.count == 0, "entries=\(verticalRecorder.count)")
                reporter.prove("W14", "verticalStateStillHoldsTheUnpublishedSentinel", verticalState.wrappedValue == stackSentinelPoint)
                verticalObserver.disconnect()

                // Selective confinement: after the suppressed attempt a primary move still publishes once.
                let verticalPrimary = vertical.verticalAdjustment
                stackConfigureAdjustment(verticalPrimary, value: 0, lower: 0, upper: 800, pageSize: 20)
                reporter.prove("W14", "verticalForcedPrimaryRangeIsGenuinelyPositive", stackRange(verticalPrimary) > 0)
                verticalPrimary.value = 400
                reporter.prove("W14", "verticalPrimaryMoveAfterSuppressedAttemptPublishedExactlyOnePoint", verticalRecorder.count == 1, "entries=\(verticalRecorder.count)")
                reporter.prove("W14", "verticalPrimaryMoveAfterSuppressedAttemptPublishedANormalizedPoint", verticalRecorder.point(at: 0) == CGPoint(x: 0, y: 400) && verticalState.wrappedValue == vertical.contentOffset)
                reporter.prove("W14", "verticalConfinementIsSelectiveNotGloballyDead", verticalPrimary.value == 400 && stackHolds(vertical, verticalInner))

                // W15/W16/W17 — H mirror.
                let horizontal = UHScrollStack()
                let horizontalInner = horizontal.innerStack
                let horizontalRecorder = StackPublicationRecorder()
                let horizontalState = stackRecordingState(horizontalRecorder)
                horizontal._attachGTKRuntime(runtime)
                _ = horizontal.scrollPosition(horizontalState)
                reporter.prove("W15", "horizontalConnectionsExistSoSilenceIsNotFromMissingObservers", stackSignalConnections(horizontal).count == 2)

                let horizontalSuppressed = horizontal.verticalAdjustment
                reporter.measure("W15", "horizontalForcedPassNaturalSuppressedRange", stackRange(horizontalSuppressed))
                stackConfigureAdjustment(horizontalSuppressed, value: 0, lower: 0, upper: 1000, pageSize: 10)
                reporter.prove("W15", "horizontalForcedSuppressedLowerIsExactlyZero", horizontalSuppressed.lower == 0, "lower=\(horizontalSuppressed.lower)")
                reporter.prove("W15", "horizontalForcedSuppressedRangeIsGenuinelyPositive", stackRange(horizontalSuppressed) > 0, "range=\(stackRange(horizontalSuppressed))")
                reporter.prove("W15", "horizontalForcedSuppressedUpperMinusLowerMinusPageSizeIsPositive", horizontalSuppressed.upper - horizontalSuppressed.lower - horizontalSuppressed.pageSize > 0)
                reporter.prove("W15", "horizontalForcedRangeConfigurationPublishedNothing", horizontalRecorder.count == 0)

                let horizontalEmissions = StackAdjustmentValues()
                let horizontalObserver = stackObserveAdjustmentValues(horizontalSuppressed, runtime: runtime, recorder: horizontalEmissions)
                horizontalSuppressed.value = 250
                reporter.prove("W16", "horizontalSuppressedValueSnappedBackToLowerSynchronously", horizontalSuppressed.value == horizontalSuppressed.lower, "value=\(horizontalSuppressed.value)")
                reporter.prove("W16", "horizontalSuppressedValueIsExactlyZeroAfterTheReset", horizontalSuppressed.value == 0)
                reporter.prove("W16", "horizontalSuppressedOffsetComponentStaysZero", horizontal.contentOffset.y == 0)
                reporter.prove("W16", "horizontalSuppressedAxisReallyDeliveredValueChanged", horizontalEmissions.count >= 1, "deliveries=\(horizontalEmissions.count)")
                reporter.prove("W16", "horizontalSuppressedResetLandedInsideTheEmissionPass", horizontalEmissions.first.map { $0 == horizontalSuppressed.lower } ?? false, "deliveries=\(horizontalEmissions.values)")
                reporter.prove("W16", "horizontalSuppressedReentrantResetTerminated", horizontalEmissions.count <= 2, "deliveries=\(horizontalEmissions.count)")
                reporter.prove("W17", "horizontalSuppressedOnlyWritePublishedZeroStateEvents", horizontalRecorder.count == 0, "entries=\(horizontalRecorder.count)")
                reporter.prove("W17", "horizontalStateStillHoldsTheUnpublishedSentinel", horizontalState.wrappedValue == stackSentinelPoint)
                horizontalObserver.disconnect()

                let horizontalPrimary = horizontal.horizontalAdjustment
                stackConfigureAdjustment(horizontalPrimary, value: 0, lower: 0, upper: 800, pageSize: 20)
                reporter.prove("W17", "horizontalForcedPrimaryRangeIsGenuinelyPositive", stackRange(horizontalPrimary) > 0)
                horizontalPrimary.value = 400
                reporter.prove("W17", "horizontalPrimaryMoveAfterSuppressedAttemptPublishedExactlyOnePoint", horizontalRecorder.count == 1, "entries=\(horizontalRecorder.count)")
                reporter.prove("W17", "horizontalPrimaryMoveAfterSuppressedAttemptPublishedANormalizedPoint", horizontalRecorder.point(at: 0) == CGPoint(x: 400, y: 0) && horizontalState.wrappedValue == horizontal.contentOffset)
                reporter.prove("W17", "horizontalConfinementIsSelectiveNotGloballyDead", horizontalPrimary.value == 400 && stackHolds(horizontal, horizontalInner))

                vertical._detachGTKRuntime()
                horizontal._detachGTKRuntime()

                // W21 — attached add/remove child lifecycle is exact, with no shadow lifecycle.
                let lifecycle = UVScrollStack()
                let lifecycleInner = lifecycle.innerStack
                let document = StackCountingDocument(name: "wayland-lifecycle")
                lifecycle._attachGTKRuntime(runtime)
                reporter.prove("W21", "lifecycleStartsWithTwoBaseConnections", stackSignalConnections(lifecycle).count == 2)
                lifecycle.addArrangedSubview(document)
                reporter.prove("W21", "attachedAppendInvokedTheChildExactlyOnce", document.attachInvocationCount == 1 && document.detachInvocationCount == 0)
                reporter.prove("W21", "attachedChildGotTheApplicationRuntime", document.attachedRuntimeIdentity === runtime)
                reporter.prove("W21", "attachedChildIsTheCuratedInnerStackChild", lifecycleInner.children.first === document && stackHolds(lifecycle, document))
                lifecycle.removeArrangedSubview(document)
                reporter.prove("W21", "attachedRemovalDetachedTheChildExactlyOnce", document.detachInvocationCount == 1 && document.attachInvocationCount == 1)
                reporter.prove("W21", "removedChildDroppedItsRuntimeAndContainment", document.attachedRuntimeIdentity == nil && !stackHolds(lifecycle, document) && stackNativeParent(document) == nil)
                reporter.prove("W21", "removalKeptTheOneDocumentAndTwoConnections", lifecycle.innerStack === lifecycleInner && stackSignalConnections(lifecycle).count == 2)
                lifecycle.addArrangedSubview(document)
                reporter.prove("W21", "reattachedChildAttachedExactlyOnceMore", document.attachInvocationCount == 2 && document.detachInvocationCount == 1)
                reporter.prove("W21", "reattachedChildIsContainedAgain", stackHolds(lifecycle, document))
                lifecycle._detachGTKRuntime()
                reporter.prove("W21", "parentDetachDetachedTheChildOnceMore", document.detachInvocationCount == 2 && document.attachInvocationCount == 2)
                reporter.prove("W21", "detachDroppedBothBaseConnectionsAgain", stackSignalConnections(lifecycle).count == 0)

                // W22 — spacing `State` stays live and is not duplicated over detach/reattach.
                let verticalSpacingStack = UVScrollStack()
                let verticalSpacingInner = verticalSpacingStack.innerStack
                let verticalSpacing = State(wrappedValue: CGFloat(9))
                verticalSpacingStack._attachGTKRuntime(runtime)
                _ = verticalSpacingStack.spacing(verticalSpacing)
                reporter.measure("W22", "verticalSpacingBindingCountAfterOneForward", stackStoredCollectionCount(in: verticalSpacingInner, labelled: "spacingBindings") ?? -1)
                reporter.measure("W22", "verticalSpacingListenerCountAfterOneForward", stackStateListenerCount(verticalSpacing) ?? -1)
                reporter.prove("W22", "verticalSpacingBindingIsOwnedOnceByTheInnerStack", (stackStoredCollectionCount(in: verticalSpacingInner, labelled: "spacingBindings") ?? -1) == 1)
                reporter.prove("W22", "verticalSpacingStateCarriesExactlyOneListener", (stackStateListenerCount(verticalSpacing) ?? -1) == 1)
                reporter.prove("W22", "verticalSpacingWrapperStoresNoOwnBinding", stackOwnLevelListenerStorage(verticalSpacingStack).isEmpty)
                reporter.prove("W22", "verticalSpacingWasLiveBeforeTheDetachCycle", verticalSpacingInner.spacing == 9)
                verticalSpacing.wrappedValue = 17
                reporter.prove("W22", "verticalSpacingUpdateReachedTheNativeBox", verticalSpacingInner.spacing == 17)

                verticalSpacingStack._detachGTKRuntime()
                verticalSpacingStack._attachGTKRuntime(runtime)
                verticalSpacingStack._detachGTKRuntime()
                verticalSpacingStack._attachGTKRuntime(runtime)
                reporter.measure("W22", "verticalSpacingBindingCountAfterReattaches", stackStoredCollectionCount(in: verticalSpacingInner, labelled: "spacingBindings") ?? -1)
                reporter.measure("W22", "verticalSpacingListenerCountAfterReattaches", stackStateListenerCount(verticalSpacing) ?? -1)
                reporter.prove("W22", "verticalSpacingBindingWasNotDuplicatedByReattach", (stackStoredCollectionCount(in: verticalSpacingInner, labelled: "spacingBindings") ?? -1) == 1)
                reporter.prove("W22", "verticalSpacingListenerWasNotDuplicatedByReattach", (stackStateListenerCount(verticalSpacing) ?? -1) == 1)
                verticalSpacing.wrappedValue = 26
                reporter.prove("W22", "verticalSpacingIsStillLiveAfterReattach", verticalSpacingInner.spacing == 26)
                reporter.prove("W22", "verticalSpacingReattachKeptTwoConnections", stackSignalConnections(verticalSpacingStack).count == 2)

                let horizontalSpacingStack = UHScrollStack()
                let horizontalSpacingInner = horizontalSpacingStack.innerStack
                let horizontalSpacing = State(wrappedValue: CGFloat(5))
                horizontalSpacingStack._attachGTKRuntime(runtime)
                _ = horizontalSpacingStack.spacing(horizontalSpacing)
                reporter.prove("W22", "horizontalSpacingBindingIsOwnedOnceByTheInnerStack", (stackStoredCollectionCount(in: horizontalSpacingInner, labelled: "spacingBindings") ?? -1) == 1)
                reporter.prove("W22", "horizontalSpacingStateCarriesExactlyOneListener", (stackStateListenerCount(horizontalSpacing) ?? -1) == 1)
                reporter.prove("W22", "horizontalSpacingWasLiveBeforeTheDetachCycle", horizontalSpacingInner.spacing == 5)
                horizontalSpacingStack._detachGTKRuntime()
                horizontalSpacingStack._attachGTKRuntime(runtime)
                reporter.prove("W22", "horizontalSpacingBindingWasNotDuplicatedByReattach", (stackStoredCollectionCount(in: horizontalSpacingInner, labelled: "spacingBindings") ?? -1) == 1)
                reporter.prove("W22", "horizontalSpacingListenerWasNotDuplicatedByReattach", (stackStateListenerCount(horizontalSpacing) ?? -1) == 1)
                horizontalSpacing.wrappedValue = 21
                reporter.prove("W22", "horizontalSpacingIsStillLiveAfterReattach", horizontalSpacingInner.spacing == 21)
                reporter.prove("W22", "horizontalSpacingWrapperStoresNoOwnBinding", stackOwnLevelListenerStorage(horizontalSpacingStack).isEmpty)
                verticalSpacingStack._detachGTKRuntime()
                horizontalSpacingStack._detachGTKRuntime()

                // W23 — a dirty suppressed value forced while detached normalizes on reattach with no
                // synthetic publication, and each product keeps exactly one horizontal + one vertical
                // connection.
                let dirtyVertical = UVScrollStack()
                let dirtyVerticalInner = dirtyVertical.innerStack
                let dirtyVerticalRecorder = StackPublicationRecorder()
                let dirtyVerticalState = stackRecordingState(dirtyVerticalRecorder)
                dirtyVertical._attachGTKRuntime(runtime)
                _ = dirtyVertical.scrollPosition(dirtyVerticalState)
                dirtyVertical._detachGTKRuntime()
                reporter.prove("W23", "verticalDetachDroppedBothConnections", stackSignalConnections(dirtyVertical).count == 0)
                stackConfigureAdjustment(dirtyVertical.horizontalAdjustment, value: 320, lower: 0, upper: 1000, pageSize: 10)
                reporter.prove("W23", "verticalDetachedDirtySuppressedValueIsReallyNative", dirtyVertical.horizontalAdjustment.value == 320, "value=\(dirtyVertical.horizontalAdjustment.value)")
                reporter.prove("W23", "verticalDetachedDirtyRangeIsGenuinelyPositive", stackRange(dirtyVertical.horizontalAdjustment) > 0)
                reporter.prove("W23", "verticalDetachedDirtyValuePublishedNothing", dirtyVerticalRecorder.count == 0)
                reporter.prove("W23", "verticalDetachedDirtyValueStillReportsZeroOffsetComponent", dirtyVertical.contentOffset.x == 0)
                dirtyVertical._attachGTKRuntime(runtime)
                reporter.prove("W23", "verticalReattachNormalizedSuppressedToLower", dirtyVertical.horizontalAdjustment.value == dirtyVertical.horizontalAdjustment.lower && dirtyVertical.horizontalAdjustment.value == 0)
                reporter.prove("W23", "verticalReattachSynthesizedNoPublication", dirtyVerticalRecorder.count == 0 && dirtyVerticalState.wrappedValue == stackSentinelPoint)
                reporter.prove("W23", "verticalReattachKeptExactlyOneHorizontalAndOneVerticalConnection", stackSignalConnections(dirtyVertical).count == 2 && Set(stackSignalConnections(dirtyVertical).keys) == stackBaseConnectionLabels)
                reporter.prove("W23", "verticalReattachAddedNoOwnLevelConnection", stackOwnLevelSignalConnections(dirtyVertical).isEmpty)
                reporter.prove("W23", "verticalReattachKeptTheOneDocument", dirtyVertical.innerStack === dirtyVerticalInner && stackHolds(dirtyVertical, dirtyVerticalInner))

                let dirtyHorizontal = UHScrollStack()
                let dirtyHorizontalInner = dirtyHorizontal.innerStack
                let dirtyHorizontalRecorder = StackPublicationRecorder()
                let dirtyHorizontalState = stackRecordingState(dirtyHorizontalRecorder)
                dirtyHorizontal._attachGTKRuntime(runtime)
                _ = dirtyHorizontal.scrollPosition(dirtyHorizontalState)
                dirtyHorizontal._detachGTKRuntime()
                reporter.prove("W23", "horizontalDetachDroppedBothConnections", stackSignalConnections(dirtyHorizontal).count == 0)
                stackConfigureAdjustment(dirtyHorizontal.verticalAdjustment, value: 320, lower: 0, upper: 1000, pageSize: 10)
                reporter.prove("W23", "horizontalDetachedDirtySuppressedValueIsReallyNative", dirtyHorizontal.verticalAdjustment.value == 320, "value=\(dirtyHorizontal.verticalAdjustment.value)")
                reporter.prove("W23", "horizontalDetachedDirtyRangeIsGenuinelyPositive", stackRange(dirtyHorizontal.verticalAdjustment) > 0)
                reporter.prove("W23", "horizontalDetachedDirtyValuePublishedNothing", dirtyHorizontalRecorder.count == 0)
                reporter.prove("W23", "horizontalDetachedDirtyValueStillReportsZeroOffsetComponent", dirtyHorizontal.contentOffset.y == 0)
                dirtyHorizontal._attachGTKRuntime(runtime)
                reporter.prove("W23", "horizontalReattachNormalizedSuppressedToLower", dirtyHorizontal.verticalAdjustment.value == dirtyHorizontal.verticalAdjustment.lower && dirtyHorizontal.verticalAdjustment.value == 0)
                reporter.prove("W23", "horizontalReattachSynthesizedNoPublication", dirtyHorizontalRecorder.count == 0 && dirtyHorizontalState.wrappedValue == stackSentinelPoint)
                reporter.prove("W23", "horizontalReattachKeptExactlyOneHorizontalAndOneVerticalConnection", stackSignalConnections(dirtyHorizontal).count == 2 && Set(stackSignalConnections(dirtyHorizontal).keys) == stackBaseConnectionLabels)
                reporter.prove("W23", "horizontalReattachAddedNoOwnLevelConnection", stackOwnLevelSignalConnections(dirtyHorizontal).isEmpty)
                reporter.prove("W23", "horizontalReattachKeptTheOneDocument", dirtyHorizontal.innerStack === dirtyHorizontalInner && stackHolds(dirtyHorizontal, dirtyHorizontalInner))

                // Confinement activity itself never grew a connection of its own.
                reporter.prove("W23", "confinementActivityKeptOwnLevelCardinalityAtZero", stackOwnLevelSignalConnections(dirtyVertical).isEmpty && stackOwnLevelSignalConnections(dirtyHorizontal).isEmpty)

                dirtyVertical._detachGTKRuntime()
                dirtyHorizontal._detachGTKRuntime()
                application.quit()
            }

            for (name, status) in passStatuses.sorted(by: { $0.key < $1.key }) {
                reporter.note("W24", "passStatus \(name)=\(status)")
            }

            // MARK: W24 — candidate-attributable diagnostics are zero, and the run terminated cleanly.

            let diagnostics = stackWaylandDiagnosticSnapshot()
            reporter.measure("W24", "candidateDiagnosticLineCount", diagnostics.count)
            for line in diagnostics {
                print("SS_WAYLAND row=W24 diagnostic=\(line)")
            }
            reporter.prove("W24", "zeroCandidateAttributableGTKWarningsAndCriticals", diagnostics.isEmpty, "lines=\(diagnostics.count)")
            reporter.prove("W24", "everyWaylandPassTerminatedCleanly", passStatuses.count == 5 && passStatuses.values.allSatisfy { $0 == 0 }, "statuses=\(passStatuses)")

            // §27 liveness: the mask above is falsified after the candidate window closes, so a deliberate
            // WARNING and CRITICAL are proven to reach the sink without ever being counted against the
            // candidate. The sink is re-installed by resetting first, exactly as at scenario start; GLib
            // stores one handler per identical (domain, level, function) triple, so re-installing cannot
            // double-record — `livenessCapturedLineCount == 2` is the witness for that.
            stackInstallWaylandDiagnostics()
            reporter.prove("W24", "livenessCaptureStartedFromAnEmptySink", stackWaylandDiagnosticSnapshot().isEmpty)
            g_warn_message(
                "GLib",
                "GTKScrollStackTests.swift",
                0,
                "testRealWaylandScrollStackProductScenario",
                "ultra-gtk-scroll-stack-wayland-sink-liveness-warning"
            )
            XCTAssertEqual(gtk_widget_get_visible(nil), 0, "The NULL widget must be rejected, not dereferenced")
            let liveness = stackWaylandDiagnosticSnapshot()
            let livenessWarning = liveness.filter { $0.contains("ultra-gtk-scroll-stack-wayland-sink-liveness-warning") }
            let livenessCritical = liveness.filter { $0.contains("GTK_IS_WIDGET") }
            reporter.measure("W24", "livenessCapturedLineCount", liveness.count)
            reporter.prove("W24", "sinkCapturedTheDeliberateWarning", livenessWarning.count == 1, "lines=\(liveness)")
            reporter.prove("W24", "sinkCapturedTheDeliberateCritical", livenessCritical.count == 1, "lines=\(liveness)")
            let warningBit = UInt64(G_LOG_LEVEL_WARNING.rawValue)
            let criticalBit = UInt64(G_LOG_LEVEL_CRITICAL.rawValue)
            reporter.prove("W24", "capturedWarningCarriesTheWarningLevelBit", stackWaylandRecordedLevel(livenessWarning.first ?? "").map { $0 & warningBit } == warningBit, "line=\(livenessWarning.first ?? "<nil>")")
            reporter.prove("W24", "capturedCriticalCarriesTheCriticalLevelBit", stackWaylandRecordedLevel(livenessCritical.first ?? "").map { $0 & criticalBit } == criticalBit, "line=\(livenessCritical.first ?? "<nil>")")
            let maskValue = UInt64(stackWaylandDiagnosticMaskValue)
            reporter.prove("W24", "diagnosticMaskIsNotVacuous", (maskValue & warningBit) == warningBit && (maskValue & criticalBit) == criticalBit && (maskValue & UInt64(G_LOG_LEVEL_INFO.rawValue)) == 0, "mask=\(maskValue)")
            stackRemoveWaylandDiagnostics()
        }

        let requiredKeys = [
            // W01
            "gdkDefaultDisplayIsTheWaylandBackend",
            "gdkDefaultDisplayIsNotTheX11OrXwaylandSocket",
            "sessionTypeIsWayland",
            "waylandSocketIsPublished",
            "verticalPassInstalledTheProductHierarchy",
            "verticalPassProductIsRuntimeAttachedWithTheBasePair",
            "verticalPassAllocationProducedANativeLayout",
            "verticalPassTopLevelIsARealUnparentedRoot",
            "verticalPassTopLevelIsRealizedAndMapped",
            "verticalPassTopLevelHasARealAllocation",
            "verticalPassProductWidgetIsMappedAndAllocated",
            "horizontalPassInstalledTheProductHierarchy",
            "horizontalPassProductIsRuntimeAttachedWithTheBasePair",
            "horizontalPassAllocationProducedANativeLayout",
            "horizontalPassTopLevelIsRealizedAndMapped",
            "horizontalPassTopLevelHasARealAllocation",
            // W02
            "verticalNativeIdentityIsTheOneProductWidget",
            "verticalNativeIdentitySurvivesThePresentedWindow",
            "verticalDocumentIsExactlyTheInnerUVStack",
            "verticalInnerStackIsNotTheScrolledWindow",
            "verticalInnerStackIsHeldThroughTheAncestorWalk",
            "verticalDocumentSpineReachesTheInnerStack",
            "verticalDocumentSpineCarriesExactlyOneChildPerLevel",
            "verticalDocumentSlotResolvesToTheSingleDocument",
            // W03
            "horizontalNativeIdentityIsTheOneProductWidget",
            "horizontalNativeIdentitySurvivesThePresentedWindow",
            "horizontalDocumentIsExactlyTheInnerUHStack",
            "horizontalInnerStackIsNotTheScrolledWindow",
            "horizontalInnerStackIsHeldThroughTheAncestorWalk",
            "horizontalDocumentSpineReachesTheInnerStack",
            "horizontalDocumentSpineCarriesExactlyOneChildPerLevel",
            "horizontalDocumentSlotResolvesToTheSingleDocument",
            // W04
            "verticalConfinedPolicyReadsBackNativeNever",
            "verticalPrimaryPolicyReadsBackNativeAutomatic",
            // W05
            "horizontalPrimaryPolicyReadsBackNativeAutomatic",
            "horizontalConfinedPolicyReadsBackNativeNever",
            // W06
            "verticalPrimaryRangeIsGenuinelyPositive",
            "verticalPublishedAdjustmentIsTheNativeOne",
            "verticalPrimaryRangeMatchesTheIndependentNativeReadback",
            // W07
            "horizontalPrimaryRangeIsGenuinelyPositive",
            "horizontalPublishedAdjustmentIsTheNativeOne",
            "horizontalPrimaryRangeMatchesTheIndependentNativeReadback",
            // W08
            "verticalNaturalSuppressedRangeIsMeasuredNotAssumed",
            "verticalNaturalSuppressedRangeIsRecordedWithItsOwnValueLine",
            // W09
            "horizontalNaturalSuppressedRangeIsMeasuredNotAssumed",
            "horizontalNaturalSuppressedRangeIsRecordedWithItsOwnValueLine",
            // W10
            "verticalBindingInstallSynthesizedNoPublication",
            "verticalConfinedAxisRangeWasForcedPositiveBeforeTheWrite",
            "verticalProgrammaticXNeverReachedTheNativeAdjustment",
            "verticalProgrammaticXIsNotRememberedOnReRead",
            "verticalProgrammaticYMovedInsideTheNativeRange",
            "verticalProgrammaticOffsetReportsNativeY",
            "verticalProgrammaticWritePublishedExactlyOnePoint",
            "verticalProgrammaticPublicationCarriesZeroX",
            "verticalOutOfRangeYResolvedToTheNativeClamp",
            "verticalProductOffsetReportsTheNativeClamp",
            "verticalClampWriteIgnoredTheConfinedAxisAgain",
            "verticalClampWritePublishedExactlyOnePoint",
            // W11
            "horizontalBindingInstallSynthesizedNoPublication",
            "horizontalConfinedAxisRangeWasForcedPositiveBeforeTheWrite",
            "horizontalProgrammaticYNeverReachedTheNativeAdjustment",
            "horizontalProgrammaticYIsNotRememberedOnReRead",
            "horizontalProgrammaticXMovedInsideTheNativeRange",
            "horizontalProgrammaticOffsetReportsNativeX",
            "horizontalProgrammaticWritePublishedExactlyOnePoint",
            "horizontalProgrammaticPublicationCarriesZeroY",
            "horizontalOutOfRangeXResolvedToTheNativeClamp",
            "horizontalProductOffsetReportsTheNativeClamp",
            "horizontalClampWriteIgnoredTheConfinedAxisAgain",
            "horizontalClampWritePublishedExactlyOnePoint",
            // W12
            "verticalConnectionsExistSoSilenceIsNotFromMissingObservers",
            "verticalForcedSuppressedAdjustmentIsTheNativeOne",
            "verticalForcedSuppressedLowerIsExactlyZero",
            "verticalForcedSuppressedRangeIsGenuinelyPositive",
            "verticalForcedSuppressedUpperMinusLowerMinusPageSizeIsPositive",
            "verticalForcedRangeConfigurationPublishedNothing",
            // W13
            "verticalSuppressedValueSnappedBackToLowerSynchronously",
            "verticalSuppressedValueIsExactlyZeroAfterTheReset",
            "verticalSuppressedOffsetComponentStaysZero",
            "verticalSuppressedAxisReallyDeliveredValueChanged",
            "verticalSuppressedResetLandedInsideTheEmissionPass",
            "verticalSuppressedReentrantResetTerminated",
            // W14
            "verticalSuppressedOnlyWritePublishedZeroStateEvents",
            "verticalStateStillHoldsTheUnpublishedSentinel",
            "verticalForcedPrimaryRangeIsGenuinelyPositive",
            "verticalPrimaryMoveAfterSuppressedAttemptPublishedExactlyOnePoint",
            "verticalPrimaryMoveAfterSuppressedAttemptPublishedANormalizedPoint",
            "verticalConfinementIsSelectiveNotGloballyDead",
            // W15
            "horizontalConnectionsExistSoSilenceIsNotFromMissingObservers",
            "horizontalForcedSuppressedLowerIsExactlyZero",
            "horizontalForcedSuppressedRangeIsGenuinelyPositive",
            "horizontalForcedSuppressedUpperMinusLowerMinusPageSizeIsPositive",
            "horizontalForcedRangeConfigurationPublishedNothing",
            // W16
            "horizontalSuppressedValueSnappedBackToLowerSynchronously",
            "horizontalSuppressedValueIsExactlyZeroAfterTheReset",
            "horizontalSuppressedOffsetComponentStaysZero",
            "horizontalSuppressedAxisReallyDeliveredValueChanged",
            "horizontalSuppressedResetLandedInsideTheEmissionPass",
            "horizontalSuppressedReentrantResetTerminated",
            // W17
            "horizontalSuppressedOnlyWritePublishedZeroStateEvents",
            "horizontalStateStillHoldsTheUnpublishedSentinel",
            "horizontalForcedPrimaryRangeIsGenuinelyPositive",
            "horizontalPrimaryMoveAfterSuppressedAttemptPublishedExactlyOnePoint",
            "horizontalPrimaryMoveAfterSuppressedAttemptPublishedANormalizedPoint",
            "horizontalConfinementIsSelectiveNotGloballyDead",
            // W18
            "verticalNativePrimaryMoveReallyMovedTheAxis",
            "verticalNativePrimaryMovePublishedExactlyOnePoint",
            "verticalNativePrimaryMovePublishedZeroSuppressedComponent",
            "verticalNativePrimaryMovePublishedTheProductOffset",
            // W19
            "horizontalNativePrimaryMoveReallyMovedTheAxis",
            "horizontalNativePrimaryMovePublishedExactlyOnePoint",
            "horizontalNativePrimaryMovePublishedZeroSuppressedComponent",
            "horizontalNativePrimaryMovePublishedTheProductOffset",
            // W20
            "externalStateWriteDidNotMoveTheVerticalProductAdjustments",
            "externalStateWriteDidNotMoveTheVerticalProductOffset",
            "externalStateWriteAddedOnlyItsOwnAssignmentForTheVerticalProduct",
            "externalStateWriteDidNotMoveTheHorizontalProductAdjustments",
            "externalStateWriteDidNotMoveTheHorizontalProductOffset",
            "externalStateWriteAddedOnlyItsOwnAssignmentForTheHorizontalProduct",
            // W21
            "lifecycleStartsWithTwoBaseConnections",
            "attachedAppendInvokedTheChildExactlyOnce",
            "attachedChildGotTheApplicationRuntime",
            "attachedChildIsTheCuratedInnerStackChild",
            "attachedRemovalDetachedTheChildExactlyOnce",
            "removedChildDroppedItsRuntimeAndContainment",
            "removalKeptTheOneDocumentAndTwoConnections",
            "reattachedChildAttachedExactlyOnceMore",
            "reattachedChildIsContainedAgain",
            "parentDetachDetachedTheChildOnceMore",
            "detachDroppedBothBaseConnectionsAgain",
            // W22
            "verticalSpacingBindingIsOwnedOnceByTheInnerStack",
            "verticalSpacingStateCarriesExactlyOneListener",
            "verticalSpacingWrapperStoresNoOwnBinding",
            "verticalSpacingWasLiveBeforeTheDetachCycle",
            "verticalSpacingUpdateReachedTheNativeBox",
            "verticalSpacingBindingWasNotDuplicatedByReattach",
            "verticalSpacingListenerWasNotDuplicatedByReattach",
            "verticalSpacingIsStillLiveAfterReattach",
            "verticalSpacingReattachKeptTwoConnections",
            "horizontalSpacingBindingIsOwnedOnceByTheInnerStack",
            "horizontalSpacingStateCarriesExactlyOneListener",
            "horizontalSpacingWasLiveBeforeTheDetachCycle",
            "horizontalSpacingBindingWasNotDuplicatedByReattach",
            "horizontalSpacingListenerWasNotDuplicatedByReattach",
            "horizontalSpacingIsStillLiveAfterReattach",
            "horizontalSpacingWrapperStoresNoOwnBinding",
            // W23
            "verticalDetachDroppedBothConnections",
            "verticalDetachedDirtySuppressedValueIsReallyNative",
            "verticalDetachedDirtyRangeIsGenuinelyPositive",
            "verticalDetachedDirtyValuePublishedNothing",
            "verticalDetachedDirtyValueStillReportsZeroOffsetComponent",
            "verticalReattachNormalizedSuppressedToLower",
            "verticalReattachSynthesizedNoPublication",
            "verticalReattachKeptExactlyOneHorizontalAndOneVerticalConnection",
            "verticalReattachAddedNoOwnLevelConnection",
            "verticalReattachKeptTheOneDocument",
            "horizontalDetachDroppedBothConnections",
            "horizontalDetachedDirtySuppressedValueIsReallyNative",
            "horizontalDetachedDirtyRangeIsGenuinelyPositive",
            "horizontalDetachedDirtyValuePublishedNothing",
            "horizontalDetachedDirtyValueStillReportsZeroOffsetComponent",
            "horizontalReattachNormalizedSuppressedToLower",
            "horizontalReattachSynthesizedNoPublication",
            "horizontalReattachKeptExactlyOneHorizontalAndOneVerticalConnection",
            "horizontalReattachAddedNoOwnLevelConnection",
            "horizontalReattachKeptTheOneDocument",
            "confinementActivityKeptOwnLevelCardinalityAtZero",
            // W24
            "zeroCandidateAttributableGTKWarningsAndCriticals",
            "everyWaylandPassTerminatedCleanly",
            "livenessCaptureStartedFromAnEmptySink",
            "sinkCapturedTheDeliberateWarning",
            "sinkCapturedTheDeliberateCritical",
            "capturedWarningCarriesTheWarningLevelBit",
            "capturedCriticalCarriesTheCriticalLevelBit",
            "diagnosticMaskIsNotVacuous",
            // W25
            "verticalScalarOneProductScrolledWindowIdentity",
            "verticalScalarInnerStackIsNotASecondScrolledWindow",
            "verticalScalarDocumentSlotResolvesToTheSingleDocument",
            "verticalScalarSpineCarriesExactlyOneChildPerLevel",
            "verticalScalarWalkFromInnerStackReachesTheScrolledWindow",
            "verticalScalarScrolledWindowHoldsTheExactInnerStack",
            "verticalScalarDocumentIsExactlyTheInnerUVStack",
            "verticalScalarWalkFromSuppliedChildReachesTheExactInnerStack",
            "verticalScalarInnerStackHoldsTheSuppliedChild",
            "verticalScalarSuppliedChildNativeParentIsTheExactInnerStack",
            "verticalScalarNativeDocumentSlotIsNotDirectlyTheSuppliedChild",
            "verticalScalarInnerStackPrecedesTheScrolledWindowInTheWalk",
            "verticalScalarConfinedPolicySurvivedTheScalarRoute",
            "verticalScalarPrimaryRangeIsStillGenuinelyPositive",
            "verticalScalarNativePrimaryMoveStillPublishes",
            "verticalScalarProductOffsetStillReportsNativeTruth",
            "horizontalScalarOneProductScrolledWindowIdentity",
            "horizontalScalarInnerStackIsNotASecondScrolledWindow",
            "horizontalScalarDocumentSlotResolvesToTheSingleDocument",
            "horizontalScalarSpineCarriesExactlyOneChildPerLevel",
            "horizontalScalarWalkFromInnerStackReachesTheScrolledWindow",
            "horizontalScalarScrolledWindowHoldsTheExactInnerStack",
            "horizontalScalarDocumentIsExactlyTheInnerUHStack",
            "horizontalScalarWalkFromSuppliedChildReachesTheExactInnerStack",
            "horizontalScalarInnerStackHoldsTheSuppliedChild",
            "horizontalScalarSuppliedChildNativeParentIsTheExactInnerStack",
            "horizontalScalarNativeDocumentSlotIsNotDirectlyTheSuppliedChild",
            "horizontalScalarInnerStackPrecedesTheScrolledWindowInTheWalk",
            "horizontalScalarConfinedPolicySurvivedTheScalarRoute",
            "horizontalScalarPrimaryRangeIsStillGenuinelyPositive",
            "horizontalScalarNativePrimaryMoveStillPublishes",
            "horizontalScalarProductOffsetStillReportsNativeTruth",
        ]

        for key in requiredKeys {
            XCTAssertTrue(evidence.flag(key), "Real Wayland row failed for key '\(key)'")
        }

        let rows = (1...25).map { String(format: "W%02d", $0) }
        for row in rows {
            XCTAssertTrue(evidence.rows.contains(row), "Real Wayland row \(row) recorded no evidence key")
        }
        XCTAssertEqual(Set(evidence.rows), Set(rows), "W-row coverage drifted")

        // Numeric floors the plan requires from real allocation rather than from a configured fixture.
        XCTAssertGreaterThan(evidence.double("verticalPrimaryRangeMeasured"), 0)
        XCTAssertGreaterThan(evidence.double("horizontalPrimaryRangeMeasured"), 0)
        XCTAssertGreaterThan(evidence.double("verticalPrimaryPageSizeMeasured"), 0)
        XCTAssertGreaterThan(evidence.double("horizontalPrimaryPageSizeMeasured"), 0)
        XCTAssertGreaterThan(evidence.double("verticalScalarPrimaryRangeAfterScalarRoute"), 0)
        XCTAssertGreaterThan(evidence.double("horizontalScalarPrimaryRangeAfterScalarRoute"), 0)
        XCTAssertEqual(evidence.number("candidateDiagnosticLineCount"), 0)
        XCTAssertEqual(evidence.number("livenessCapturedLineCount"), 2)
        XCTAssertEqual(evidence.number("verticalSpacingBindingCountAfterOneForward"), 1)
        XCTAssertEqual(evidence.number("verticalSpacingBindingCountAfterReattaches"), 1)
        XCTAssertEqual(evidence.number("verticalSpacingListenerCountAfterOneForward"), 1)
        XCTAssertEqual(evidence.number("verticalSpacingListenerCountAfterReattaches"), 1)

        print("SS_WAYLAND_SUMMARY rows=W01-W25 keys=\(requiredKeys.count)")
    }
}

// MARK: - T14..T26 shared harness
//
// Everything below is observation-only or test-only scaffolding for the plan §23 rows T14-T26. It uses
// `UltraCGTK` strictly inside the purposes §22 allows (native hierarchy/policy/adjustment observation and
// forced-positive `GtkAdjustment` range configuration), adds no product API, and keeps the `stack`/`Stack`
// prefix so nothing collides with the T01-T13 harness above or with `GTKScrollViewTests.swift`.

/// A point no native adjustment can hold, so a product publication is always distinguishable from the
/// starting value without racing GTK.
private let stackSentinelPoint = CGPoint(x: -1, y: -1)

@MainActor
private func stackRange(_ adjustment: GTKAdjustment) -> Double {
    adjustment.upper - adjustment.lower - adjustment.pageSize
}

/// Observation only: the native `GtkAdjustment` pointers GTK itself reports for this scrolled window, so
/// the adjustments the product reads can be cross-checked against an independent native readback before
/// any test-only configuration is applied to them.
@MainActor
private func stackNativeAdjustmentPointers(
    _ scroll: GTKScrolledWindow
) -> (horizontal: OpaquePointer?, vertical: OpaquePointer?) {
    scroll.withNativeWidget { pointer in
        (
            gtk_scrolled_window_get_hadjustment(pointer).map { OpaquePointer($0) },
            gtk_scrolled_window_get_vadjustment(pointer).map { OpaquePointer($0) }
        )
    }
}

/// Observation only, straight from the raw GTK getters: the same bounds the published `GTKAdjustment`
/// wrapper reports. A row that reads a different adjustment object fails this cross-check instead of
/// quietly measuring the wrong axis.
@MainActor
private func stackNativeAdjustmentSnapshot(
    _ adjustment: GTKAdjustment
) -> (value: Double, lower: Double, upper: Double, pageSize: Double, range: Double) {
    adjustment.withNativeObject { pointer in
        let raw = UnsafeMutablePointer<GtkAdjustment>(pointer)
        let value = gtk_adjustment_get_value(raw)
        let lower = gtk_adjustment_get_lower(raw)
        let upper = gtk_adjustment_get_upper(raw)
        let pageSize = gtk_adjustment_get_page_size(raw)
        return (value, lower, upper, pageSize, upper - lower - pageSize)
    }
}

/// Test-only `UltraCGTK`, allowed by §22 for forced-positive suppressed-range configuration. GTK4's exact
/// parameter order is `(value, lower, upper, page_increment, step_increment, page_size)`, so a genuinely
/// positive range here means `upper - lower - pageSize > 0`.
@MainActor
private func stackConfigureAdjustment(
    _ adjustment: GTKAdjustment,
    value: Double,
    lower: Double,
    upper: Double,
    pageSize: Double
) {
    adjustment.withNativeObject { pointer in
        gtk_adjustment_configure(
            UnsafeMutablePointer<GtkAdjustment>(pointer),
            value,
            lower,
            upper,
            10,
            10,
            pageSize
        )
    }
}

/// Records the adjustment value each native `value-changed` delivery sees, in delivery order.
///
/// The test observer is connected strictly *after* the product's attach-time connection, so GLib runs the
/// product handler first: the value this observer sees on its own first delivery is therefore the value
/// left behind by the product hook inside the same emission pass. A recorded lower bound is direct
/// evidence that the confinement reset happened synchronously rather than later or not at all, and a
/// delivery count of at most two bounds the re-entrant pass the reset itself causes, i.e. the recursion
/// terminates instead of looping.
private final class StackAdjustmentValues: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Double] = []

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var first: Double? {
        lock.lock()
        defer { lock.unlock() }
        return storage.first
    }

    func record(_ value: Double) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }
}

@MainActor
private func stackObserveAdjustmentValues(
    _ adjustment: GTKAdjustment,
    runtime: GTKMainActorRuntime,
    recorder: StackAdjustmentValues
) -> GTKSignalConnection {
    guard let connection = GTKSignalConnection.connectValueChanged(
        to: adjustment,
        runtime: runtime,
        callback: { recorder.record(adjustment.value) }
    ) else {
        preconditionFailure("Failed to connect test GTK adjustment observer")
    }
    return connection
}

/// Signal connections stored on the *subclass's own* first mirror level only — the place a
/// wrapper-owned confinement connection could appear. Zero here is the T23 claim that confinement adds no
/// connection of its own; the inherited base pair is counted separately by `stackSignalConnections`.
@MainActor
private func stackOwnLevelSignalConnections(_ object: AnyObject) -> [String] {
    Mirror(reflecting: object).children.compactMap { child in
        guard child.value is GTKSignalConnection else { return nil }
        return child.label ?? "unnamedConnection"
    }
}

/// Records every value assigned to the bound observation `State`, so a suppressed-axis publication, a
/// partial `(newX, oldY)` pair, or a duplicated publication shows up as an extra entry rather than as a
/// silent final value.
private final class StackPublicationRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CGPoint] = []

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    func record(_ point: CGPoint) {
        lock.lock()
        storage.append(point)
        lock.unlock()
    }

    func point(at index: Int) -> CGPoint? {
        lock.lock()
        defer { lock.unlock() }
        return storage.indices.contains(index) ? storage[index] : nil
    }

    func entries(since index: Int) -> [CGPoint] {
        lock.lock()
        defer { lock.unlock() }
        return Array(storage.dropFirst(index))
    }
}

/// A sentinel-valued observation target with its publication recorder already attached, exactly as the
/// sibling harness does, because `scrollPosition(_:)` is last-target-wins with no listener of its own and
/// the base suppresses publication during a programmatic write.
@MainActor
private func stackRecordingState(_ recorder: StackPublicationRecorder) -> State<CGPoint> {
    let state = State(wrappedValue: stackSentinelPoint)
    state.listen { _, newValue in recorder.record(newValue) }
    return state
}

/// Tall natural content for the vertical fixture: rows only, no sizing API anywhere.
@MainActor
private func stackTallVerticalContent(_ stack: UVScrollStack, rows: Int = 60) {
    for index in 0..<rows {
        stack.addArrangedSubview(UText("ultra-gtk-scroll-stack-row-\(index)"))
    }
}

/// Wide natural content for the horizontal fixture: repeated wide rows, no sizing API.
@MainActor
private func stackWideHorizontalContent(_ stack: UHScrollStack, rows: Int = 8) {
    for index in 0..<rows {
        stack.addArrangedSubview(
            UText("ultra-gtk-wide-row-\(index) ------------------------------------------------ end")
        )
    }
}

/// A runtime-attached scroll stack inside a real presented `Window` whose natural content is large enough
/// to produce a genuine primary-axis range (§21). GTK allocates after presentation, so the primary range
/// is polled rather than assumed, and a timeout is recorded as `allocated == false` and asserted by every
/// row that uses it, so this never degrades into a silently skipped scenario.
@MainActor
private final class StackPresentedScenario {
    let application: GTKApplication
    let stack: UScrollView
    let window: Window
    let nativeWindow: GTKWindow
    let allocated: Bool
    let primaryIsVertical: Bool

    init(
        application: GTKApplication,
        stack: UScrollView,
        window: Window,
        nativeWindow: GTKWindow,
        allocated: Bool,
        primaryIsVertical: Bool
    ) {
        self.application = application
        self.stack = stack
        self.window = window
        self.nativeWindow = nativeWindow
        self.allocated = allocated
        self.primaryIsVertical = primaryIsVertical
    }

    var runtime: GTKMainActorRuntime { application.runtime }
    var verticalRange: Double { stackRange(stack.verticalAdjustment) }
    var horizontalRange: Double { stackRange(stack.horizontalAdjustment) }
    var primaryRange: Double { primaryIsVertical ? verticalRange : horizontalRange }
}

@MainActor
private func awaitStackPrimaryRange(
    _ scroll: UScrollView,
    primaryIsVertical: Bool,
    limit: Int = 250
) async -> Bool {
    var attempts = 0
    while attempts < limit {
        let range = stackRange(
            primaryIsVertical ? scroll.verticalAdjustment : scroll.horizontalAdjustment
        )
        if range > 0 {
            return true
        }
        try? await Task.sleep(for: .milliseconds(20))
        attempts += 1
    }
    return stackRange(
        primaryIsVertical ? scroll.verticalAdjustment : scroll.horizontalAdjustment
    ) > 0
}

/// The presented-window harness. The window must be created and presented synchronously inside
/// activation, exactly like the product `App` path: constructing a `GTKApplicationWindow` from a later
/// main-loop turn makes GTK emit a candidate-attributable `Gtk-CRITICAL`.
private func runPresentedStackScenario(
    primaryIsVertical: Bool,
    width: CGFloat = 280,
    height: CGFloat = 200,
    _ body: @escaping @MainActor (StackPresentedScenario) async -> Void
) -> Int32 {
    MainActor.assumeIsolated {
        gtk_init()
        let application = GTKApplication(
            applicationID: "com.swiftstream.ultra.gtk.scrollstack.presented",
            nonUnique: true
        )
        _ = application.onActivate { application in
            MainActor.assumeIsolated {
                let stack: UScrollView
                if primaryIsVertical {
                    let vertical = UVScrollStack()
                    stackTallVerticalContent(vertical)
                    stack = vertical
                } else {
                    let horizontal = UHScrollStack()
                    stackWideHorizontalContent(horizontal)
                    stack = horizontal
                }
                let window = Window { stack }
                    .title("Ultra GTK scroll stack presented scenario")
                    .size(width, height)
                let nativeWindow = application.makeWindow()
                window._installGTKHierarchy(into: nativeWindow, runtime: application.runtime)
                nativeWindow.present()

                Task { @MainActor in
                    let allocated = await awaitStackPrimaryRange(
                        stack,
                        primaryIsVertical: primaryIsVertical
                    )
                    let scenario = StackPresentedScenario(
                        application: application,
                        stack: stack,
                        window: window,
                        nativeWindow: nativeWindow,
                        allocated: allocated,
                        primaryIsVertical: primaryIsVertical
                    )
                    await body(scenario)
                    window._teardownGTKHierarchy()
                    application.quit()
                }
            }
        }
        return application.run()
    }
}

// MARK: - Real Wayland W01-W25 shared harness
//
// Observation-only or test-only scaffolding for plan §30 W01-W25 and the §27 diagnostic gate. It uses
// `UltraCGTK` strictly inside the purposes §22 allows (native identity/policy/hierarchy/adjustment
// observation, live `GdkDisplay` identity, and forced-positive `gtk_adjustment_configure`), adds no
// product API, and keeps the `stack`/`Stack` prefix so nothing collides with the T01-T26 harness above
// or with the protected `GTKScrollViewTests.swift`.

// MARK: Evidence box and machine-readable printer

/// Row-tagged evidence for the Wayland scenario. Keys are global (like the sibling scroll-view box) so
/// the final required-key assertion can prove that nothing was silently skipped, while `rows` proves
/// that every W01-W25 row actually recorded at least one key.
private final class StackWaylandEvidence: @unchecked Sendable {
    private let lock = NSLock()
    private var booleans: [String: Bool] = [:]
    private var numbers: [String: Int] = [:]
    private var doubles: [String: Double] = [:]
    private var points: [String: CGPoint] = [:]
    private var strings: [String: String] = [:]
    private var rowOrder: [String] = []

    func record(_ key: String, _ value: Bool) {
        lock.lock()
        booleans[key] = value
        lock.unlock()
    }

    func record(_ key: String, _ value: Int) {
        lock.lock()
        numbers[key] = value
        lock.unlock()
    }

    func record(_ key: String, _ value: Double) {
        lock.lock()
        doubles[key] = value
        lock.unlock()
    }

    func record(_ key: String, _ value: CGPoint) {
        lock.lock()
        points[key] = value
        lock.unlock()
    }

    func record(_ key: String, _ value: String) {
        lock.lock()
        strings[key] = value
        lock.unlock()
    }

    func noteRow(_ row: String) {
        lock.lock()
        if !rowOrder.contains(row) { rowOrder.append(row) }
        lock.unlock()
    }

    var rows: [String] {
        lock.lock()
        defer { lock.unlock() }
        return rowOrder
    }

    func flag(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return booleans[key] ?? false
    }

    func number(_ key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return numbers[key] ?? Int.min
    }

    func double(_ key: String) -> Double {
        lock.lock()
        defer { lock.unlock() }
        return doubles[key] ?? -.infinity
    }

    func text(_ key: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return strings[key] ?? "<unset>"
    }

    /// Whether a measurement was actually recorded under `key`, so a "RECORDED" row such as W08/W09 can
    /// assert that its value line exists instead of asserting a value that §15 forbids it to require.
    func contains(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return doubles[key] != nil || numbers[key] != nil || points[key] != nil || strings[key] != nil
    }
}

/// Emits `SS_WAYLAND row=Wxx key=<k> result=PASS|FAIL` for every assertion and backs each row with a real
/// XCTest assertion at its exact call site. `measure` emits `value=` lines for facts the plan requires to
/// be recorded rather than compared (the natural suppressed ranges of §15/§21).
private final class StackWaylandReporter: @unchecked Sendable {
    private let evidence: StackWaylandEvidence

    init(evidence: StackWaylandEvidence) {
        self.evidence = evidence
    }

    func prove(
        _ row: String,
        _ key: String,
        _ condition: Bool,
        _ detail: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        evidence.noteRow(row)
        evidence.record(key, condition)
        let suffix = detail.isEmpty ? "" : " \(detail)"
        print("SS_WAYLAND row=\(row) key=\(key) result=\(condition ? "PASS" : "FAIL")\(suffix)")
        XCTAssertTrue(condition, "SS_WAYLAND row=\(row) key=\(key)\(suffix)", file: file, line: line)
    }

    func equal<T: Equatable>(
        _ row: String,
        _ key: String,
        _ lhs: T,
        _ rhs: T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        prove(row, key, lhs == rhs, "lhs=\(lhs) rhs=\(rhs)", file: file, line: line)
    }

    func measure(_ row: String, _ key: String, _ value: Double) {
        evidence.noteRow(row)
        evidence.record(key, value)
        print("SS_WAYLAND row=\(row) key=\(key) value=\(value)")
    }

    func measure(_ row: String, _ key: String, _ value: Int) {
        evidence.noteRow(row)
        evidence.record(key, value)
        print("SS_WAYLAND row=\(row) key=\(key) value=\(value)")
    }

    func measure(_ row: String, _ key: String, _ value: CGPoint) {
        evidence.noteRow(row)
        evidence.record(key, value)
        print("SS_WAYLAND row=\(row) key=\(key) value=(\(value.x),\(value.y))")
    }

    func measure(_ row: String, _ key: String, _ value: String) {
        evidence.noteRow(row)
        evidence.record(key, value)
        print("SS_WAYLAND row=\(row) key=\(key) value=\(value)")
    }

    func note(_ row: String, _ message: String) {
        evidence.noteRow(row)
        print("SS_WAYLAND row=\(row) \(message)")
    }
}

// MARK: - Diagnostic capture (§27)

/// A live `g_log_set_handler` sink for the warning/critical classes the plan gates on. The capture is
/// installed by *resetting first*, so diagnostics emitted before the candidate window opens — including
/// this file's own deliberate sink-liveness emissions — can never be attributed to the candidate in
/// either execution order.
private final class StackWaylandDiagnosticSink: @unchecked Sendable {
    static let shared = StackWaylandDiagnosticSink()

    private let lock = NSLock()
    private var storage: [String] = []

    func record(_ line: String) {
        lock.lock()
        storage.append(line)
        lock.unlock()
    }

    var snapshot: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var count: Int { snapshot.count }

    func reset() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}

private let stackWaylandDiagnosticDomains = ["Gtk", "Gdk", "GLib", "GLib-GObject", "GLib-GIO"]
private nonisolated(unsafe) var stackWaylandDiagnosticHandlerIDs: [String: guint] = [:]

/// The `level=<raw>` field of a recorded sink line, so liveness can assert the GLib level that really
/// reached the sink rather than matching on message text alone.
private func stackWaylandRecordedLevel(_ line: String) -> UInt64? {
    let prefix = "level="
    guard line.hasPrefix(prefix) else { return nil }
    let body = line.dropFirst(prefix.count)
    guard let colon = body.firstIndex(of: ":") else { return nil }
    return UInt64(body[..<colon])
}

/// ERROR | CRITICAL | WARNING ORed from the real GLib constants, so a `Gtk-WARNING`/`Gtk-CRITICAL`-class
/// diagnostic is genuinely matched. GLib's MESSAGE/INFO/DEBUG levels and GDK's informational `Gdk-Message`
/// chatter are neither a warning nor a critical and stay excluded; §27's "no vacuous mask" is falsified by
/// the deliberate warning/critical emissions inside W24.
private let stackWaylandDiagnosticMaskValue =
    G_LOG_LEVEL_ERROR.rawValue | G_LOG_LEVEL_CRITICAL.rawValue | G_LOG_LEVEL_WARNING.rawValue

@MainActor
private func stackInstallWaylandDiagnostics() {
    StackWaylandDiagnosticSink.shared.reset()
    stackWaylandDiagnosticHandlerIDs.removeAll()
    for domain in stackWaylandDiagnosticDomains {
        let handlerID = g_log_set_handler(
            domain,
            GLogLevelFlags(rawValue: stackWaylandDiagnosticMaskValue),
            { _, level, message, _ in
                let text = message.map { String(cString: $0) } ?? "<nil>"
                StackWaylandDiagnosticSink.shared.record("level=\(level.rawValue): \(text)")
            },
            nil
        )
        stackWaylandDiagnosticHandlerIDs[domain] = guint(truncatingIfNeeded: handlerID)
    }
}

@MainActor
private func stackWaylandDiagnosticSnapshot() -> [String] {
    StackWaylandDiagnosticSink.shared.snapshot
}

@MainActor
private func stackRemoveWaylandDiagnostics() {
    for (domain, handlerID) in stackWaylandDiagnosticHandlerIDs {
        g_log_remove_handler(domain, handlerID)
    }
    stackWaylandDiagnosticHandlerIDs.removeAll()
    StackWaylandDiagnosticSink.shared.reset()
}

// MARK: - Live display and hierarchy observation

/// Observation only: the name GDK gives the display the process actually opened. `XDG_SESSION_TYPE` alone
/// cannot show which backend GDK selected, and this session also exports an Xwayland `DISPLAY`, so §30's
/// discriminator is read from the live `GdkDisplay`: the Wayland backend names itself after the Wayland
/// socket (`wayland-0`), while the X11 backend names itself with the X socket (`:0`), which is exactly the
/// ambiguity §30 asks to remove.
@MainActor
private func stackNativeDisplayFacts() -> (name: String, className: String) {
    guard let display = gdk_display_get_default() else {
        return ("<nil display>", "<nil display>")
    }
    let name = gdk_display_get_name(display).map { String(cString: $0) } ?? "<nil name>"
    let raw = UnsafeMutableRawPointer(display)
    let className = raw.withMemoryRebound(to: GTypeInstance.self, capacity: 1) { instance in
        g_type_name_from_instance(instance).map { String(cString: $0) } ?? "<nil class>"
    }
    return (name, className)
}

/// The top-most native ancestor of a widget, i.e. the real top-level a presented window installed.
@MainActor
private func stackNativeRootWidget(_ view: GTKView) -> OpaquePointer? {
    stackNativeAncestors(view).last
}

@MainActor
private func stackNativeWidgetIsRealizedAndMapped(_ widget: OpaquePointer) -> Bool {
    let raw = UnsafeMutablePointer<GtkWidget>(widget)
    return gtk_widget_get_realized(raw) != 0 && gtk_widget_get_mapped(raw) != 0
}

@MainActor
private func stackNativeWidgetAllocation(_ widget: OpaquePointer) -> (width: Int32, height: Int32) {
    let raw = UnsafeMutablePointer<GtkWidget>(widget)
    return (gtk_widget_get_width(raw), gtk_widget_get_height(raw))
}

/// Listener cardinality inside a `State`, read through the `listeners` -> `values` mirror chain. A second
/// `spacing(_:)` forward or a re-attaching product would show up here as `2`, which is what W22 forbids.
@MainActor
private func stackStateListenerCount(_ object: AnyObject) -> Int? {
    for level in stackMirrorLevels(object) {
        for child in level.children where child.label == "listeners" {
            for inner in Mirror(reflecting: child.value).children where inner.label == "values" {
                return Mirror(reflecting: inner.value).children.count
            }
        }
    }
    return nil
}

// MARK: - W25 natural scalar-route content

/// Tall natural content delivered as ONE supplied `BaseView`, for the W25 scalar route. Rows only: no
/// sizing API is applied anywhere, so a positive primary range can only come from real GTK allocation.
@MainActor
private func stackTallScalarChild(rows: Int = 60) -> UVStack {
    let child = UVStack()
    for index in 0..<rows {
        child.append(UText("ultra-gtk-wayland-scalar-row-\(index)"))
    }
    return child
}

/// Wide natural content delivered as ONE supplied `BaseView`, for the W25 horizontal scalar route.
@MainActor
private func stackWideScalarChild(rows: Int = 8) -> UHStack {
    let child = UHStack()
    for index in 0..<rows {
        child.append(UText("ultra-gtk-wayland-wide-row-\(index) ------------------------------------------------ end"))
    }
    return child
}

// MARK: - Real `Ultra.App` presented pass

/// One presented product inside a pass. `Ultra.App` owns its `GTKApplication` privately and exposes no
/// runtime accessor, and adding one would be new production surface, so the already-created application is
/// observed structurally through the mirror chain, exactly as the sibling scenario does.
@MainActor
private final class StackWaylandPass {
    let application: GTKApplication
    let stack: UScrollView
    let window: Window
    let allocated: Bool
    let primaryIsVertical: Bool

    init(
        application: GTKApplication,
        stack: UScrollView,
        window: Window,
        allocated: Bool,
        primaryIsVertical: Bool
    ) {
        self.application = application
        self.stack = stack
        self.window = window
        self.allocated = allocated
        self.primaryIsVertical = primaryIsVertical
    }

    var runtime: GTKMainActorRuntime { application.runtime }
    var verticalRange: Double { stackRange(stack.verticalAdjustment) }
    var horizontalRange: Double { stackRange(stack.horizontalAdjustment) }
    var primaryRange: Double { primaryIsVertical ? verticalRange : horizontalRange }
}

@MainActor
private final class StackWaylandApp: Ultra.App {
    let configuredWindow: Window

    init(window: Window) {
        configuredWindow = window
        super.init()
    }

    required init() {
        configuredWindow = Window()
        super.init()
    }

    override var body: AppBuilderContent { configuredWindow }
}

@MainActor
private func stackWaylandActiveApplication(_ app: Ultra.App) -> GTKApplication {
    for level in stackMirrorLevels(app) {
        for child in level.children where child.label == "activeApplication" {
            if let application = child.value as? GTKApplication {
                return application
            }
        }
    }
    preconditionFailure("Ultra GTK App exposes no active GTKApplication")
}

/// A real `Ultra.App` pass: the product is installed by the product's own application path into a real
/// presented window on the logged-in Wayland compositor, the body runs once GTK has allocated (polled, so
/// a missing allocation is a recorded failure rather than a silently skipped scenario), and the pass quits
/// cleanly so W24 can assert the termination status.
@MainActor
private func runStackWaylandAppPass(
    primaryIsVertical: Bool,
    product: UScrollView,
    _ body: @escaping @MainActor (StackWaylandPass) async -> Void
) -> Int32 {
    let window = Window { product }
        .title("Ultra GTK scroll stack Wayland product proof")
        .size(280, 200)
    let app = StackWaylandApp(window: window)

    Task { @MainActor in
        let application = stackWaylandActiveApplication(app)
        let allocated = await awaitStackPrimaryRange(product, primaryIsVertical: primaryIsVertical)
        await body(
            StackWaylandPass(
                application: application,
                stack: product,
                window: window,
                allocated: allocated,
                primaryIsVertical: primaryIsVertical
            )
        )
        app._quit()
    }

    return app.run()
}

// MARK: - Production source hygiene input (T24)

private func stackProductionSource(named name: String) throws -> String {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources/Kit/Views/Linux/\(name)")
    return try String(contentsOf: url, encoding: .utf8)
}

/// Source text with whole-line comments removed, so documentation wording about the deferred Apple surface
/// (`animated`, `UIScrollView`, raw GTK names, the retired `State -> native` direction) is never mistaken
/// for code. Same technique as the frozen breadth row in the protected sibling file.
private func stackProductionCodeOnly(named name: String) throws -> String {
    let lines = try stackProductionSource(named: name).components(separatedBy: "\n")
    return lines
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined(separator: "\n")
}

private func stackDeclarationLines(in code: String, prefixes: [String]) -> Set<String> {
    Set(
        code.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in prefixes.contains { line.hasPrefix($0) } }
    )
}

/// Frozen baseline of the Linux `UScrollView` public surface, restated here because the sibling
/// `GTKScrollViewTests.swift` constant is `private` and that file is protected and byte-identical. T24
/// uses it to prove the new seam stayed `internal` only.
private let stackFrozenScrollViewPublicDeclarations: Set<String> = [
    "open class UScrollView: GTKScrolledWindow, DeclarativeProtocol {",
    "public typealias V = UScrollView",
    "public var declarativeView: UScrollView { self }",
    "public override init() {",
    "public convenience init(@BodyBuilder block: BodyBuilder.SingleView) {",
    "public convenience init(_ innerView: BaseView) {",
    "public func body(@BodyBuilder block: BodyBuilder.SingleView) -> Self {",
    "public func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> Self {",
    "public static func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> UScrollView {",
    "public var contentOffset: CGPoint {",
    "public func scrollPosition(_ binding: State<CGPoint>) -> Self {",
    "public override func _didSetChild(_ child: GTKView) {",
    "public override func _didRemoveChild(_ child: GTKView) {",
]

/// Frozen baseline of the Linux `UScrollView` package surface: only the two runtime lifecycle hooks.
private let stackFrozenScrollViewPackageDeclarations: Set<String> = [
    "package func _attachGTKRuntime(_ runtime: GTKMainActorRuntime) {",
    "package func _detachGTKRuntime() {",
]

/// DESIGN_LOCK §C: the exact locked public surface of each product file, including the deliberate absence
/// of an `override` on the scalar initializer (the F5 falsifier).
private let stackFrozenVScrollStackPublicDeclarations: Set<String> = [
    "public typealias VScrollStack = UVScrollStack",
    "open class UVScrollStack: UScrollView {",
    "public override init() {",
    "public convenience init(@BodyBuilder block: BodyBuilder.SingleView) {",
    "public convenience init(_ innerView: BaseView) {",
    "public override func body(@BodyBuilder block: BodyBuilder.SingleView) -> Self {",
    "public override func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> Self {",
    "open func addArrangedSubview(_ view: BaseView) {",
    "open func removeArrangedSubview(_ view: BaseView) {",
    "public func spacing(_ value: CGFloat) -> Self {",
    "public func spacing(_ state: State<CGFloat>) -> Self {",
    "public override var contentOffset: CGPoint {",
]

private let stackFrozenHScrollStackPublicDeclarations: Set<String> = [
    "public typealias HScrollStack = UHScrollStack",
    "open class UHScrollStack: UScrollView {",
    "public override init() {",
    "public convenience init(@BodyBuilder block: BodyBuilder.SingleView) {",
    "public convenience init(_ innerView: BaseView) {",
    "public override func body(@BodyBuilder block: BodyBuilder.SingleView) -> Self {",
    "public override func subviews(@BodyBuilder block: BodyBuilder.SingleView) -> Self {",
    "open func addArrangedSubview(_ view: BaseView) {",
    "open func removeArrangedSubview(_ view: BaseView) {",
    "public func spacing(_ value: CGFloat) -> Self {",
    "public func spacing(_ state: State<CGFloat>) -> Self {",
    "public override var contentOffset: CGPoint {",
]

/// Plan §11 deferred surface plus §22 production bans: none of this may appear in the pair's code, and
/// whole-line documentation is already stripped by `stackProductionCodeOnly(named:)`.
private let stackForbiddenProductTokens: [String] = [
    "UltraCGTK",
    "gtk_",
    "GtkAdjustment",
    "insertArrangedSubview",
    "alignment",
    "distribution",
    "layoutMargin",
    "keyboardDismissMode",
    "animated",
    "setContentOffset",
    "scrollPosition(",
    "State.listen",
    ".listen(",
    "GTKSignalConnection",
    "connectValueChanged",
    "UIScrollView",
    "NSScrollView",
    "Task.sleep",
    "Task {",
    "DispatchQueue",
    "async",
    "await",
]
#endif
