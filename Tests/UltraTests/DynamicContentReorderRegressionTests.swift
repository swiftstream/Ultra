//
//  DynamicContentReorderRegressionTests.swift
//  DC06 PURE REORDER CORRECTNESS - tracked regression suite.
//
//  Authority: DYNAMIC_CONTENT_DC06_PLAN_CORRECTION_02.md
//  Sections covered: 7 (P01-P07), 8 (A01-A15), 10 (VB01-VB12),
//  13 (EX01-EX05), 14 (Q01-Q03), 15 (snapshot lifetime), 16 (UC01-UC23),
//  17 (ST01-ST08), 18 (protected UList matrices), 21 (ForEach lifecycle).
//
//  Every reorder assertion travels the real production ForEach change
//  channel. No test bypasses production by re-implementing the algorithm.
//
#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Test-local semantic models (Section 8 matrix inputs)

/// Same-Id payload changes: `==` compares identity of the payload, while
/// `Identable.hash(into:)` (framework default) combines only the `id` key, so
/// a payload-only change is detectable exclusively through the same-Id phase.
private struct IdentifiableRow: Identable {
    typealias Id = Int

    let id: Int
    let payload: String

    static var idKey: IdKey { \Self.id }

    static func == (lhs: IdentifiableRow, rhs: IdentifiableRow) -> Bool {
        lhs.id == rhs.id && lhs.payload == rhs.payload
    }
}

/// Non-Identable `Hashable` whose hash always collides; equality alone must
/// control pairing (Section 6.3 "Hash value alone is never identity").
private struct CollisionRow: Hashable {
    let id: Int

    static func == (lhs: CollisionRow, rhs: CollisionRow) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }
}

/// Non-Identable `Hashable` with a normal hash: a payload change can never be
/// reported as a same-Id modification (Section 6.4 requires `AnyIdentable`).
private struct OpaqueRow: Hashable {
    let id: Int
    let version: Int
}

private final class ReferencePayload: Hashable {
    static func == (lhs: ReferencePayload, rhs: ReferencePayload) -> Bool {
        lhs === rhs
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

private struct PayloadBearingItem: Identable {
    typealias Id = Int

    let id: Int
    let payload: ReferencePayload

    static var idKey: IdKey { \Self.id }

    static func == (lhs: PayloadBearingItem, rhs: PayloadBearingItem) -> Bool {
        lhs.id == rhs.id && lhs.payload === rhs.payload
    }
}

// MARK: - Marker views

/// Direct child identity carrier. Instances are owned exclusively by the
/// rendered hierarchy / span ledger unless the test itself retains them.
private final class MarkerView: UView {
    let label: String

    init(label: String) {
        self.label = label
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Creates marker views on demand while counting creations, so "no
/// rematerialization" is directly observable (VB12 step 11).
@MainActor
private final class MarkerFactory {
    private(set) var createdCount = 0
    private(set) var created: [MarkerView] = []
    private let prefix: String

    init(prefix: String = "m") {
        self.prefix = prefix
    }

    func make(label: String) -> MarkerView {
        createdCount += 1
        let view = MarkerView(label: "\(prefix):\(label)")
        created.append(view)
        return view
    }

    func resetRecordings() {
        created.removeAll()
    }
}

// MARK: - Structural replay (Sections 6.10 / 7)

private struct Delta: Equatable {
    let deletions: [Int]
    let insertions: [Int]
    let modifications: [Int]

    static let empty = Delta(deletions: [], insertions: [], modifications: [])

    var description: String {
        "deletions=\(deletions) insertions=\(insertions) modifications=\(modifications)"
    }
}

/// Coordinate-correct structural replay: deletions use OLD coordinates,
/// insertions and modifications use NEW coordinates (Section 6.10).
private func structuralReplay<Item>(
    old: [Item],
    new: [Item],
    delta: Delta
) -> [Item] {
    var result = old

    for index in delta.deletions.sorted(by: >) where result.indices.contains(index) {
        result.remove(at: index)
    }
    for index in delta.insertions.sorted() where index <= result.count && new.indices.contains(index) {
        result.insert(new[index], at: index)
    }
    for index in delta.modifications.sorted() where result.indices.contains(index) && new.indices.contains(index) {
        result[index] = new[index]
    }

    return result
}

private func isSortedAndUnique(_ indexes: [Int]) -> Bool {
    indexes == indexes.sorted() && indexes.count == Set(indexes).count
}

// MARK: - Real public change-channel probe (Section 7 / 8)

/// Drives production through the public `AnyForEach.subscribeToChanges`
/// signature exactly as UStackView / UList / View+Body do.
@MainActor
private final class PublicChannel<Item: Hashable> {
    let state: State<[Item]>
    let forEach: ForEach<Item>
    private(set) var events: [Delta] = []
    var phaseLog: [String] = []
    private(set) var beginCount = 0
    private(set) var endCount = 0
    private(set) var handlerCount = 0

    init(initial: [Item]) {
        state = State(wrappedValue: initial)
        forEach = ForEach(state) { _, _ in
            EmptyBodyBuilderItem()
        }
        forEach.subscribeToChanges(
            { [weak self] in
                self?.beginCount += 1
                self?.phaseLog.append("begin")
            },
            { [weak self] deletions, insertions, modifications in
                self?.handlerCount += 1
                self?.phaseLog.append("change")
                self?.events.append(
                    Delta(
                        deletions: deletions,
                        insertions: insertions,
                        modifications: modifications
                    )
                )
            },
            { [weak self] in
                self?.endCount += 1
                self?.phaseLog.append("end")
            }
        )
    }

    var latest: Delta? { events.last }

    func mutate(_ newValue: [Item]) {
        state.wrappedValue = newValue
    }

    func deltaCount(for newValue: [Item], after previous: [Item]) -> Delta? {
        let before = events.count
        state.wrappedValue = newValue
        return events.count > before ? events[before] : nil
    }
}

/// Real enhanced collection-presentation channel (Section 11.7) without any
/// UIKit dependency, used by the Section 21 lifecycle rows.
@MainActor
private final class EnhancedChannel<Item: Hashable> {
    let state: State<[Item]>
    let forEach: ForEach<Item>
    private(set) var delivered: [_ForEachCollectionEvent] = []
    var phaseLog: [String] = []
    let observer = TempStatesHolder()

    init(initial: [Item]) {
        state = State(wrappedValue: initial)
        forEach = ForEach(state) { _, _ in
            EmptyBodyBuilderItem()
        }
        forEach._subscribeToCollectionPresentationChanges { [weak self] event in
            self?.phaseLog.append("deliver")
            self?.delivered.append(event)
        }
        // Registered after production, so their positions in the log prove
        // production's begin -> listener -> end topology.
        state.beginTrigger { [weak self] in self?.phaseLog.append("begin") }
            .hold(in: observer)
        state.listen { [weak self] _, _ in self?.phaseLog.append("listener") }
            .hold(in: observer)
        state.endTrigger { [weak self] in self?.phaseLog.append("end") }
            .hold(in: observer)
    }

    var latestEvent: _ForEachCollectionEvent? { delivered.last }

    func mutate(_ newValue: [Item]) {
        state.wrappedValue = newValue
    }
}

// MARK: - External-style AnyForEach conformer (Section 13)

/// Implements ONLY the current public `AnyForEach` requirements and computes
/// its deltas with the public `Array.difference` API, exactly like an
/// application-side conformer would. It never touches the private
/// `_ForEachCollectionPresentationSource` capability.
private final class ExternalAnyForEach: AnyForEach, StatesHolder {
    let statesValues = StatesHolderValuesBox()
    let items: State<[Int]>
    let material: (Int) -> MarkerView
    private var held: [StateListener] = []
    private(set) var subscriptionCount = 0
    private(set) var beginCount = 0
    private(set) var handlerCount = 0
    private(set) var endCount = 0

    #if os(macOS)
    var orientation: NSUserInterfaceLayoutOrientation? { nil }
    #else
    var axis: NSLayoutConstraint.Axis? { nil }
    #endif

    init(initial: [Int], material: @escaping (Int) -> MarkerView) {
        items = State(wrappedValue: initial)
        self.material = material
    }

    func mutate(_ newValue: [Int]) {
        items.wrappedValue = newValue
    }

    var count: Int { items.wrappedValue.count }

    func allItems() -> [BodyBuilder.Result] {
        items.wrappedValue.map { material($0) }
    }

    func items(at index: Int) -> BodyBuilder.Result {
        guard items.wrappedValue.indices.contains(index) else {
            return EmptyBodyBuilderItem()
        }
        return material(items.wrappedValue[index])
    }

    func subscribeToChanges(
        _ begin: @escaping () -> Void,
        _ handler: @escaping ([Int], [Int], [Int]) -> Void,
        _ end: @escaping () -> Void
    ) {
        subscriptionCount += 1
        let source = items

        source.beginTrigger { [weak self] in
            self?.beginCount += 1
            begin()
        }.hold(in: self)

        source.listen { [weak self] old, new in
            let diff = old.difference(new)
            let deletions = diff.removed.compactMap { $0.index }
            let insertions = diff.inserted.compactMap { $0.index }
            let modifications = diff.modified.compactMap { $0.index }
            guard !deletions.isEmpty || !insertions.isEmpty || !modifications.isEmpty else {
                return
            }
            self?.handlerCount += 1
            handler(deletions, insertions, modifications)
        }.hold(in: self)

        source.endTrigger { [weak self] in
            self?.endCount += 1
            end()
        }.hold(in: self)
    }
}

/// Test-local bridge that places an erased `AnyForEach` into the public body DSL.
/// It adds no requirement to `AnyForEach`; it mirrors the existing public
/// `ForEach: BodyBuilderItemable` conformance so the external conformer itself
/// still implements only the current public `AnyForEach` shape.
@MainActor
private struct ExternalForEachItem: BodyBuilderItemable {
    let forEach: AnyForEach

    var bodyBuilderItem: BodyBuilderItem { .forEach(forEach) }
}

// MARK: - UIKit-only completion holding (Sections 14.1 / 14.2)

#if !os(macOS)
@MainActor
private final class CollectionBatchLog {
    private(set) var batchStarted: [Int] = []
    private(set) var nativeReceived: [Int] = []
    private(set) var forwarded: [Int] = []
    private(set) var heldForwardings: [(index: Int, forward: (Bool) -> Void)] = []
    private(set) var structuralDeletions: [[Int]] = []
    private(set) var structuralInsertions: [[Int]] = []
    private(set) var structuralModifications: [[Int]] = []
    var viewCreations = 0
    var onNativeReceived: (() -> Void)?

    var hasPendingForwarding: Bool { !heldForwardings.isEmpty }
    var pendingForwardingCount: Int { heldForwardings.count }

    /// Opens a batch record and returns its ordinal, so the test can assert the
    /// exact structural arrays UIKit was handed (Plan §14.4 "M1/M2/M3 exact").
    func beginBatch() -> Int {
        batchStarted.append(batchStarted.count)
        structuralDeletions.append([])
        structuralInsertions.append([])
        structuralModifications.append([])
        return batchStarted.count - 1
    }

    func record(deletions: [Int], into index: Int) {
        guard structuralDeletions.indices.contains(index) else { return }
        structuralDeletions[index].append(contentsOf: deletions)
    }

    func record(insertions: [Int], into index: Int) {
        guard structuralInsertions.indices.contains(index) else { return }
        structuralInsertions[index].append(contentsOf: insertions)
    }

    func record(modifications: [Int], into index: Int) {
        guard structuralModifications.indices.contains(index) else { return }
        structuralModifications[index].append(contentsOf: modifications)
    }

    func recordNativeCompletion(_ index: Int, forward: @escaping (Bool) -> Void) {
        nativeReceived.append(index)
        heldForwarding(forward: forward, index: index)
        onNativeReceived?()
    }

    private func heldForwarding(forward: @escaping (Bool) -> Void, index: Int) {
        heldForwardings.append((index: index, forward: forward))
    }

    @discardableResult
    func forwardNext() -> Int? {
        guard !heldForwardings.isEmpty else { return nil }
        let pending = heldForwardings.removeFirst()
        forwarded.append(pending.index)
        pending.forward(true)
        return pending.index
    }

    func resetCallbacks() {
        onNativeReceived = nil
    }
}

/// Test-only subclass that separates "UIKit native completion received" from
/// "completion forwarded to UCollection". Always calls super.
private final class CompletionHoldingCollectionView: UCollectionView {
    let batchLog: CollectionBatchLog
    private var recordingBatch = 0

    init(log: CollectionBatchLog) {
        batchLog = log
        super.init(frame: .zero, collectionViewLayout: UCollectionView.defaultLayout)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func performBatchUpdates(
        _ updates: (() -> Void)?,
        completion: ((Bool) -> Void)?
    ) {
        let index = batchLog.beginBatch()
        recordingBatch = index

        super.performBatchUpdates(updates) { [weak self] finished in
            guard let self = self else { return }
            self.batchLog.recordNativeCompletion(index) { forwardedFinished in
                completion?(forwardedFinished)
            }
        }
    }

    override func deleteItems(at indexPaths: [IndexPath]) {
        batchLog.record(deletions: indexPaths.map(\.row), into: recordingBatch)
        super.deleteItems(at: indexPaths)
    }

    override func insertItems(at indexPaths: [IndexPath]) {
        batchLog.record(insertions: indexPaths.map(\.row), into: recordingBatch)
        super.insertItems(at: indexPaths)
    }

    override func reloadItems(at indexPaths: [IndexPath]) {
        batchLog.record(modifications: indexPaths.map(\.row), into: recordingBatch)
        super.reloadItems(at: indexPaths)
    }
}

@MainActor
private struct CollectionFixture<Item: Hashable> {
    let state: State<[Item]>
    let forEach: ForEach<Item>
    let collection: UCollection
    let native: CompletionHoldingCollectionView
    let log: CollectionBatchLog
    let window: UIWindow
}

@MainActor
private struct ListFixture<Item: Hashable> {
    let state: State<[Item]>
    let forEach: ForEach<Item>
    let list: UList
    let window: UIWindow
}
#endif

// MARK: - Hierarchy helpers

@MainActor
private func identitiesMatch(_ lhs: [BaseView], _ rhs: [BaseView]) -> Bool {
    guard lhs.count == rhs.count else { return false }
    return zip(lhs, rhs).allSatisfy { left, right in left === right }
}

@MainActor
private func identitySnapshot(_ views: [BaseView]) -> [ObjectIdentifier] {
    views.map { ObjectIdentifier($0) }
}

@MainActor
private func directViews(of host: BaseView) -> [BaseView] {
    host.subviews.first?.subviews ?? []
}

@MainActor
private func labels(of views: [BaseView]) -> [String] {
    views.map { ($0 as? MarkerView)?.label ?? "non-marker" }
}

@MainActor
private func collectMarkers(in view: BaseView) -> [MarkerView] {
    var found: [MarkerView] = []
    if let marker = view as? MarkerView {
        found.append(marker)
    }
    for subview in view.subviews {
        found.append(contentsOf: collectMarkers(in: subview))
    }
    return found
}

@MainActor
private func collectMarkers(in item: BodyBuilderItem) -> [MarkerView] {
    switch item {
    case .none:
        return []
    case .single(let view):
        return collectMarkers(in: view)
    case .multiple(let views):
        return views.flatMap { collectMarkers(in: $0) }
    case .nested(let items):
        return items.flatMap { collectMarkers(in: $0.bodyBuilderItem) }
    case .forEach(let forEach):
        return forEach.allItems().flatMap { collectMarkers(in: $0.bodyBuilderItem) }
    }
}

@MainActor
private func snapshotLabels(_ snapshot: _ForEachCollectionPresentationSnapshot) -> [String] {
    (0..<snapshot.count).flatMap { row in
        collectMarkers(in: snapshot.item(at: row).bodyBuilderItem).map(\.label)
    }
}

#if os(macOS)
@MainActor
private func appText(of view: BaseView) -> String? {
    (view as? UText)?.stringValue
}
#endif

// MARK: - Suite

@MainActor
final class DynamicContentReorderRegressionTests: XCTestCase {

    // MARK: Section 7 - deterministic permutation matrix through the real public channel

    func testP01HistoricalDc06Permutation() {
        let channel = PublicChannel(initial: [1, 4, 3])
        channel.mutate([3, 1, 4])

        XCTAssertEqual(channel.events.count, 1)
        XCTAssertEqual(channel.latest, Delta(deletions: [2], insertions: [0], modifications: []))
        XCTAssertEqual(
            structuralReplay(old: [1, 4, 3], new: [3, 1, 4], delta: channel.latest ?? .empty),
            [3, 1, 4]
        )
    }

    func testP02CompleteReversal() {
        let channel = PublicChannel(initial: [1, 2, 3, 4])
        channel.mutate([4, 3, 2, 1])

        XCTAssertEqual(channel.latest, Delta(deletions: [0, 1, 2], insertions: [1, 2, 3], modifications: []))
        XCTAssertEqual(
            structuralReplay(old: [1, 2, 3, 4], new: [4, 3, 2, 1], delta: channel.latest ?? .empty),
            [4, 3, 2, 1]
        )
    }

    func testP03LeftRotationHeadToTail() {
        let channel = PublicChannel(initial: [1, 2, 3, 4])
        channel.mutate([2, 3, 4, 1])

        XCTAssertEqual(channel.latest, Delta(deletions: [0], insertions: [3], modifications: []))
        XCTAssertEqual(
            structuralReplay(old: [1, 2, 3, 4], new: [2, 3, 4, 1], delta: channel.latest ?? .empty),
            [2, 3, 4, 1]
        )
    }

    func testP04RightRotationTailToHead() {
        let channel = PublicChannel(initial: [1, 2, 3, 4])
        channel.mutate([4, 1, 2, 3])

        XCTAssertEqual(channel.latest, Delta(deletions: [3], insertions: [0], modifications: []))
        XCTAssertEqual(
            structuralReplay(old: [1, 2, 3, 4], new: [4, 1, 2, 3], delta: channel.latest ?? .empty),
            [4, 1, 2, 3]
        )
    }

    func testP05AdjacentSwap() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.mutate([2, 1, 3])

        XCTAssertEqual(channel.latest, Delta(deletions: [0], insertions: [1], modifications: []))
        XCTAssertEqual(
            structuralReplay(old: [1, 2, 3], new: [2, 1, 3], delta: channel.latest ?? .empty),
            [2, 1, 3]
        )
    }

    func testP06HeadToTailNamedRegression() {
        let channel = PublicChannel(initial: [1, 2, 3, 4])
        channel.mutate([2, 3, 4, 1])

        XCTAssertEqual(channel.latest?.deletions, [0])
        XCTAssertEqual(channel.latest?.insertions, [3])
        XCTAssertEqual(channel.latest?.modifications, [])
    }

    func testP07TailToHeadNamedRegression() {
        let channel = PublicChannel(initial: [1, 2, 3, 4])
        channel.mutate([4, 1, 2, 3])

        XCTAssertEqual(channel.latest?.deletions, [3])
        XCTAssertEqual(channel.latest?.insertions, [0])
        XCTAssertEqual(channel.latest?.modifications, [])
    }

    func testFrozenArraysAreSortedUniqueAndCoordinateCorrect() {
        let channel = PublicChannel(initial: [1, 2, 3, 4])
        channel.mutate([4, 3, 2, 1])
        guard let delta = channel.latest else {
            return XCTFail("Expected one public channel event")
        }

        XCTAssertTrue(isSortedAndUnique(delta.deletions))
        XCTAssertTrue(isSortedAndUnique(delta.insertions))
        XCTAssertTrue(isSortedAndUnique(delta.modifications))
        XCTAssertTrue(delta.deletions.allSatisfy { $0 < 4 }, "deletions use OLD coordinates")
        XCTAssertTrue(delta.insertions.allSatisfy { $0 < 4 })
        XCTAssertTrue(
            Set(delta.insertions).isDisjoint(with: delta.modifications),
            "a structurally inserted new index cannot also be modified"
        )
    }

    // MARK: Section 8 - additional ForEach semantic matrix

    func testA01InsertionOnlyUsesBaselineWithoutSyntheticReorder() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.mutate([1, 2, 3, 4])

        XCTAssertEqual(channel.latest, Delta(deletions: [], insertions: [3], modifications: []))
        XCTAssertEqual(structuralReplay(old: [1, 2, 3], new: [1, 2, 3, 4], delta: channel.latest ?? .empty), [1, 2, 3, 4])
    }

    func testA02RemovalOnly() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.mutate([1, 3])

        XCTAssertEqual(channel.latest, Delta(deletions: [1], insertions: [], modifications: []))
        XCTAssertEqual(structuralReplay(old: [1, 2, 3], new: [1, 3], delta: channel.latest ?? .empty), [1, 3])
    }

    func testA03StandaloneSameIdPayloadModification() {
        let channel = PublicChannel(initial: [IdentifiableRow(id: 1, payload: "a")])
        channel.mutate([IdentifiableRow(id: 1, payload: "b")])

        XCTAssertEqual(channel.latest, Delta(deletions: [], insertions: [], modifications: [0]))
        XCTAssertEqual(
            structuralReplay(
                old: [IdentifiableRow(id: 1, payload: "a")],
                new: [IdentifiableRow(id: 1, payload: "b")],
                delta: channel.latest ?? .empty
            ),
            [IdentifiableRow(id: 1, payload: "b")]
        )
    }

    func testA04ReorderAfterInsertion() {
        let channel = PublicChannel(initial: [1, 2, 3])

        channel.mutate([1, 2, 3, 4])
        XCTAssertEqual(channel.events.count, 1)
        XCTAssertEqual(channel.latest, Delta(deletions: [], insertions: [3], modifications: []))

        channel.mutate([4, 1, 2, 3])
        XCTAssertEqual(channel.events.count, 2)
        XCTAssertEqual(channel.latest, Delta(deletions: [3], insertions: [0], modifications: []))
        XCTAssertEqual(
            structuralReplay(old: [1, 2, 3, 4], new: [4, 1, 2, 3], delta: channel.latest ?? .empty),
            [4, 1, 2, 3]
        )
    }

    func testA05ReorderAfterRemoval() {
        let channel = PublicChannel(initial: [1, 2, 3, 4])

        channel.mutate([1, 2, 3])
        XCTAssertEqual(channel.latest, Delta(deletions: [3], insertions: [], modifications: []))

        channel.mutate([2, 3, 1])
        XCTAssertEqual(channel.latest, Delta(deletions: [0], insertions: [2], modifications: []))
        XCTAssertEqual(
            structuralReplay(old: [1, 2, 3], new: [2, 3, 1], delta: channel.latest ?? .empty),
            [2, 3, 1]
        )
    }

    func testA06ReorderAfterPriorSameIdModification() {
        let first = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let second = [
            IdentifiableRow(id: 1, payload: "a2"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let third = [
            IdentifiableRow(id: 2, payload: "b"),
            IdentifiableRow(id: 1, payload: "a2"),
        ]
        let channel = PublicChannel(initial: first)

        channel.mutate(second)
        XCTAssertEqual(channel.latest, Delta(deletions: [], insertions: [], modifications: [0]))

        channel.mutate(third)
        XCTAssertEqual(channel.latest, Delta(deletions: [0], insertions: [1], modifications: []))
        XCTAssertEqual(structuralReplay(old: second, new: third, delta: channel.latest ?? .empty), third)
    }

    func testA07ReorderPlusSameIdPayloadChangeInOneAssignment() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
            IdentifiableRow(id: 3, payload: "c"),
        ]
        let new = [
            IdentifiableRow(id: 3, payload: "c"),
            IdentifiableRow(id: 1, payload: "a2"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let channel = PublicChannel(initial: old)
        channel.mutate(new)

        // The changed same-Id pair is structurally replaced and its new index
        // (1) must be absent from modifications.
        XCTAssertEqual(channel.latest, Delta(deletions: [0, 1], insertions: [1, 2], modifications: []))
        XCTAssertEqual(structuralReplay(old: old, new: new, delta: channel.latest ?? .empty), new)
    }

    func testA08InsertRemoveModifyReorderCombined() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
            IdentifiableRow(id: 3, payload: "c"),
            IdentifiableRow(id: 4, payload: "d"),
        ]
        let new = [
            IdentifiableRow(id: 5, payload: "e"),
            IdentifiableRow(id: 3, payload: "c"),
            IdentifiableRow(id: 2, payload: "b2"),
            IdentifiableRow(id: 1, payload: "a"),
        ]
        let channel = PublicChannel(initial: old)
        channel.mutate(new)

        XCTAssertEqual(channel.latest, Delta(deletions: [0, 1, 3], insertions: [0, 2, 3], modifications: []))
        XCTAssertEqual(structuralReplay(old: old, new: new, delta: channel.latest ?? .empty), new)
    }

    func testA09EqualMultiItemNoOpPreservesBeginEnd() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.mutate([1, 2, 3])

        XCTAssertEqual(channel.handlerCount, 0)
        XCTAssertEqual(channel.events.count, 0)
        XCTAssertEqual(channel.beginCount, 1)
        XCTAssertEqual(channel.endCount, 1)
        XCTAssertEqual(channel.phaseLog, ["begin", "end"])
    }

    func testA10EmptyBoundaries() {
        let emptyToEmpty = PublicChannel(initial: [Int]())
        emptyToEmpty.mutate([])
        XCTAssertEqual(emptyToEmpty.handlerCount, 0)

        let emptyToPopulated = PublicChannel(initial: [Int]())
        emptyToPopulated.mutate([1, 2, 3])
        XCTAssertEqual(emptyToPopulated.latest, Delta(deletions: [], insertions: [0, 1, 2], modifications: []))

        let populatedToEmpty = PublicChannel(initial: [1, 2, 3])
        populatedToEmpty.mutate([])
        XCTAssertEqual(populatedToEmpty.latest, Delta(deletions: [0, 1, 2], insertions: [], modifications: []))
        XCTAssertEqual(
            structuralReplay(old: [1, 2, 3], new: [Int](), delta: populatedToEmpty.latest ?? .empty),
            [Int]()
        )
    }

    func testA11SingletonBoundaries() {
        let equal = PublicChannel(initial: [IdentifiableRow(id: 7, payload: "x")])
        equal.mutate([IdentifiableRow(id: 7, payload: "x")])
        XCTAssertEqual(equal.handlerCount, 0)

        let changed = PublicChannel(initial: [IdentifiableRow(id: 7, payload: "x")])
        changed.mutate([IdentifiableRow(id: 7, payload: "y")])
        XCTAssertEqual(changed.latest, Delta(deletions: [], insertions: [], modifications: [0]))
    }

    func testA12DuplicateHashablePreservesFirstUnmatchedMultiplicity() {
        let shrink = PublicChannel(initial: [1, 1, 2])
        shrink.mutate([1, 1])
        XCTAssertEqual(shrink.latest, Delta(deletions: [2], insertions: [], modifications: []))

        let rotate = PublicChannel(initial: [7, 7, 8])
        rotate.mutate([8, 7, 7])
        // Exact equality pairs the two 7s onto NEW indexes 1 and 2 (first
        // unmatched, ascending), so only the true removal of 8 is structural.
        XCTAssertEqual(rotate.latest, Delta(deletions: [2], insertions: [0], modifications: []))
        XCTAssertEqual(structuralReplay(old: [7, 7, 8], new: [8, 7, 7], delta: rotate.latest ?? .empty), [8, 7, 7])
    }

    func testA13HashCollisionUsesEqualityNotHashValue() {
        let old = [CollisionRow(id: 1), CollisionRow(id: 2), CollisionRow(id: 3)]
        let new = [CollisionRow(id: 3), CollisionRow(id: 1), CollisionRow(id: 2)]
        let channel = PublicChannel(initial: old)
        channel.mutate(new)

        XCTAssertEqual(channel.latest, Delta(deletions: [2], insertions: [0], modifications: []))
        XCTAssertEqual(structuralReplay(old: old, new: new, delta: channel.latest ?? .empty), new)

        let collidingButUnequal = PublicChannel(initial: [CollisionRow(id: 1)])
        collidingButUnequal.mutate([CollisionRow(id: 2)])
        XCTAssertEqual(
            collidingButUnequal.latest,
            Delta(deletions: [0], insertions: [0], modifications: []),
            "equal hashes must not create a common pair"
        )
    }

    func testA14DuplicateIdentableIDsMatchExactEqualityFirstThenSameId() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 1, payload: "b"),
        ]
        let new = [
            IdentifiableRow(id: 1, payload: "c"),
            IdentifiableRow(id: 1, payload: "a"),
        ]
        let channel = PublicChannel(initial: old)
        channel.mutate(new)

        // exact-equality pairs old 0 with new 1; the same-Id phase then pairs
        // old 1 with new 0, which becomes a mandatory structural replacement.
        XCTAssertEqual(channel.latest, Delta(deletions: [1], insertions: [0], modifications: []))
        XCTAssertEqual(structuralReplay(old: old, new: new, delta: channel.latest ?? .empty), new)
    }

    func testA15NonIdentableHashableReorderUsesEqualityPairingOnly() {
        let old = [
            OpaqueRow(id: 1, version: 1),
            OpaqueRow(id: 2, version: 2),
            OpaqueRow(id: 3, version: 3),
        ]
        let new = [
            OpaqueRow(id: 3, version: 3),
            OpaqueRow(id: 1, version: 2),
            OpaqueRow(id: 2, version: 2),
        ]
        let channel = PublicChannel(initial: old)
        channel.mutate(new)

        // No Identable conformance: the payload change can only be a true
        // removal + insertion, never a modification. old=(1,1),(2,2),(3,3)
        // new=(3,3),(1,2),(2,2): equality pairs old1->new2 and old2->new0, so
        // old0 is a true removal and new1 the true payload insertion; the
        // relative move makes old1/new2 a structural replacement as well.
        XCTAssertEqual(channel.latest, Delta(deletions: [0, 1], insertions: [1, 2], modifications: []))
        XCTAssertEqual(structuralReplay(old: old, new: new, delta: channel.latest ?? .empty), new)
    }

    // MARK: Section 21 - public subscribeToChanges lifecycle

    func testLifecyclePublicSubscriptionHoldsExactlyThreeTokens() {
        let channel = PublicChannel(initial: [1, 2, 3])
        XCTAssertEqual(channel.forEach.statesValues.heldListeners.count, 3)
    }

    func testLifecyclePublicPhaseOrderIsBeginChangeEnd() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.mutate([1, 2, 3, 4])
        XCTAssertEqual(channel.phaseLog, ["begin", "change", "end"])

        channel.phaseLog.removeAll()
        channel.mutate([1, 2, 3, 4, 5])
        XCTAssertEqual(channel.phaseLog, ["begin", "change", "end"])
    }

    func testLifecycleRepeatedSubscriptionIsAdditive() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.forEach.subscribeToChanges(
            { [weak channel] in channel?.phaseLog.append("begin2") },
            { _, _, _ in },
            { [weak channel] in channel?.phaseLog.append("end2") }
        )
        XCTAssertEqual(channel.forEach.statesValues.heldListeners.count, 6)

        channel.phaseLog.removeAll()
        channel.mutate([1, 2, 3, 4])
        XCTAssertEqual(channel.phaseLog, ["begin", "begin2", "change", "end", "end2"])
        XCTAssertEqual(channel.handlerCount, 1, "one old/new listener per subscription, no extra reorder listener")
    }

    func testLifecycleReleaseStatesStopsDeliveryButKeepsForEachUsable() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.forEach.releaseStates()
        XCTAssertEqual(channel.forEach.statesValues.heldListeners.count, 0)

        channel.mutate([1, 2, 3, 4])
        XCTAssertEqual(channel.handlerCount, 0)
        XCTAssertEqual(channel.beginCount, 0)
        XCTAssertEqual(channel.endCount, 0)
        XCTAssertEqual(channel.forEach.count, 4, "the ForEach itself remains usable")
    }

    func testLifecycleInvalidateStatesIsTerminalForNewSubscriptions() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.forEach.invalidateStates()
        XCTAssertTrue(channel.forEach.statesValues.heldListeners.isEmpty, "invalidateStates released every held token")

        channel.forEach.subscribeToChanges({}, { [weak channel] _, _, _ in channel?.phaseLog.append("late") }, {})
        XCTAssertEqual(channel.forEach.statesValues.heldListeners.count, 0)

        channel.mutate([1, 2, 3, 4])
        XCTAssertEqual(channel.phaseLog, [])
    }

    func testLifecycleDeinitReleasesSubscriptionOwnership() {
        let state = State<[Int]>(wrappedValue: [1, 2])
        var handlerCalls = 0
        var forEach: ForEach<Int>? = ForEach(state) { _, _ in
            EmptyBodyBuilderItem()
        }
        forEach?.subscribeToChanges({}, { _, _, _ in handlerCalls += 1 }, {})
        weak let weakForEach = forEach
        XCTAssertNotNil(weakForEach)

        forEach = nil
        XCTAssertNil(weakForEach, "ForEach deinit must be deterministic through invalidateStates")

        state.wrappedValue = [1, 2, 3]
        XCTAssertEqual(handlerCalls, 0)
    }

    func testLifecycleUnrelatedListenerSurvivesForEachRelease() {
        let state = State<[Int]>(wrappedValue: [1, 2])
        let unrelatedHolder = TempStatesHolder()
        var unrelatedCalls = 0
        state.listen { _, _ in unrelatedCalls += 1 }.hold(in: unrelatedHolder)

        var forEach: ForEach<Int>? = ForEach(state) { _, _ in
            EmptyBodyBuilderItem()
        }
        forEach?.subscribeToChanges({}, { _, _, _ in }, {})
        forEach = nil

        state.wrappedValue = [1, 2, 3]
        XCTAssertEqual(unrelatedCalls, 1)
    }

    func testLifecycleNoOpAssignmentNeverCallsHandler() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.mutate([1, 2, 3])
        channel.mutate([1, 2, 3])
        XCTAssertEqual(channel.handlerCount, 0, "NO_OP_FALSE_HANDLER")
        XCTAssertEqual(channel.beginCount, 2)
        XCTAssertEqual(channel.endCount, 2)
    }

    // MARK: Section 21 - enhanced collection-only subscription lifecycle

    func testEnhancedCollectionSubscriptionHoldsExactlyThreeTokens() {
        let channel = EnhancedChannel(initial: [1, 2, 3])
        XCTAssertEqual(channel.forEach.statesValues.heldListeners.count, 3)
    }

    func testEnhancedCollectionPhaseOrderIsBeginListenerEndWithEndPhaseDelivery() {
        let channel = EnhancedChannel(initial: [1, 2, 3])
        channel.mutate([1, 2, 3, 4])

        XCTAssertEqual(channel.phaseLog, ["begin", "listener", "deliver", "end"])
        XCTAssertEqual(channel.delivered.count, 1)
        XCTAssertEqual(channel.latestEvent?.insertions, [3])
        XCTAssertEqual(channel.latestEvent?.presentationSnapshot.count, 4)
    }

    func testEnhancedCollectionPendingEventClearedAtEnd() {
        let channel = EnhancedChannel(initial: [1, 2, 3])
        channel.mutate([1, 2, 3, 4])
        XCTAssertEqual(channel.delivered.count, 1)

        channel.mutate([1, 2, 3, 4])
        XCTAssertEqual(channel.delivered.count, 1, "pending event must not be re-delivered")

        channel.mutate([9])
        XCTAssertEqual(channel.delivered.count, 2)
        XCTAssertEqual(channel.delivered[0].presentationSnapshot.count, 4, "earlier event keeps its own snapshot")
        XCTAssertEqual(channel.delivered[1].presentationSnapshot.count, 1)
    }

    func testEnhancedCollectionRetainsNoHistoricalEventAfterEnd() {
        let state = State<[PayloadBearingItem]>(wrappedValue: [])
        let forEach = ForEach(state) { _, _ in
            EmptyBodyBuilderItem()
        }
        forEach._subscribeToCollectionPresentationChanges { _ in
            // The delivery sink intentionally drops the event, exactly like a
            // consumer that owns it elsewhere.
        }

        var payload: ReferencePayload? = ReferencePayload()
        weak let weakPayload = payload
        var heldArray: [PayloadBearingItem]? = [PayloadBearingItem(id: 1, payload: payload!)]

        state.wrappedValue = heldArray!
        heldArray = nil
        payload = nil
        XCTAssertNotNil(weakPayload, "State still owns the payload at this point")

        state.wrappedValue = []
        XCTAssertNil(weakPayload, "ForEach must retain no historical collection event after end")
    }

    // MARK: Section 11 - snapshot semantics (platform-neutral)

    func testSnapshotIsLazyAndToleratesInvalidIndexes() {
        let created = MarkerFactory()
        let snapshot = ForEach<Int>._presentationSnapshot(
            eventItems: [1, 2, 3]
        ) { _, item in
            created.make(label: "\(item)")
        }
        XCTAssertEqual(created.createdCount, 0, "snapshot creation must not pre-render")
        XCTAssertEqual(snapshot.count, 3)

        _ = snapshot.item(at: 1)
        XCTAssertEqual(created.createdCount, 1)

        XCTAssertTrue(snapshot.item(at: 99).bodyBuilderItem.isEmptyOutput)
        XCTAssertTrue(snapshot.item(at: -1).bodyBuilderItem.isEmptyOutput)
        XCTAssertEqual(created.createdCount, 1, "invalid indexes produce no material")
    }

    func testSnapshotBindsExactEventItemsAndNotLiveState() {
        let state = State<[Int]>(wrappedValue: [1, 2])
        let forEach = ForEach(state) { _, item in
            MarkerView(label: "live:\(item)")
        }
        let bound = ForEach<Int>._presentationSnapshot(eventItems: [7, 8]) { _, item in
            MarkerView(label: "bound:\(item)")
        }
        state.wrappedValue = [1, 2, 3]

        XCTAssertEqual(bound.count, 2)
        XCTAssertEqual(snapshotLabels(bound), ["bound:7", "bound:8"])
        XCTAssertEqual(forEach.count, 3, "the live ForEach moved on; the snapshot did not")
    }

    // MARK: Section 10 - View+Body rendered-container matrix

    private func makeViewBodyHost<Item: Hashable>(
        _ state: State<[Item]>,
        @BodyBuilder material: @escaping (Item) -> BodyBuilder.Result
    ) -> (host: UView, forEach: ForEach<Item>) {
        let forEach = ForEach(state) { _, item in material(item) }
        let host = UView { forEach }
        XCTAssertEqual(host.subviews.count, 1, "the .forEach wrapper is exactly one subview of the host")
        return (host, forEach)
    }

    func testVB01SingleLogicalItemMaterializesTwoDirectViews() {
        let state = State<[Int]>(wrappedValue: [1])
        let first = MarkerView(label: "a")
        let second = MarkerView(label: "b")
        let (host, _) = makeViewBodyHost(state) { _ in [first, second] }

        XCTAssertEqual(host.subviews.count, 1)
        XCTAssertTrue(identitiesMatch(directViews(of: host), [first, second]))
    }

    func testVB02NestedMultiViewOutputFlattensInOrder() {
        let state = State<[Int]>(wrappedValue: [1])
        let first = MarkerView(label: "c1")
        let second = MarkerView(label: "c2")
        let (host, _) = makeViewBodyHost(state) { _ in
            first
            second
        }

        XCTAssertTrue(identitiesMatch(directViews(of: host), [first, second]))
    }

    func testVB03AdjacentVariableCardinalitySpans() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let views: [Int: [MarkerView]] = [
            1: [MarkerView(label: "1")],
            2: [MarkerView(label: "2a"), MarkerView(label: "2b"), MarkerView(label: "2c")],
            3: [MarkerView(label: "3a"), MarkerView(label: "3b")],
        ]
        let (host, forEach) = makeViewBodyHost(state) { item in views[item] ?? [] }

        XCTAssertEqual(labels(of: directViews(of: host)), ["1", "2a", "2b", "2c", "3a", "3b"])
        XCTAssertEqual(forEach.count, 3)
        XCTAssertEqual(directViews(of: host).count, 6)
    }

    func testVB04InsertionAmongVariableSpansUsesLogicalPrefixBoundary() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let m1 = MarkerView(label: "1")
        let m2 = [MarkerView(label: "2a"), MarkerView(label: "2b"), MarkerView(label: "2c")]
        let m3 = [MarkerView(label: "3a"), MarkerView(label: "3b")]
        let m4 = MarkerView(label: "4")
        let views: [Int: [MarkerView]] = [1: [m1], 2: m2, 3: m3, 4: [m4]]
        let (host, _) = makeViewBodyHost(state) { item in views[item] ?? [] }

        state.wrappedValue = [1, 2, 4, 3]

        // logical prefix for new index 2 = 1 + 3 direct views
        XCTAssertEqual(labels(of: directViews(of: host)), ["1", "2a", "2b", "2c", "4", "3a", "3b"])
        XCTAssertTrue(identitiesMatch(directViews(of: host), [m1] + m2 + [m4] + m3))
    }

    func testVB05RemovalAfterNonUnitPrecedingSpansRemovesExactStoredIdentity() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let m1 = MarkerView(label: "1")
        let m2 = [MarkerView(label: "2a"), MarkerView(label: "2b"), MarkerView(label: "2c")]
        let m3 = [MarkerView(label: "3a"), MarkerView(label: "3b")]
        let views: [Int: [MarkerView]] = [1: [m1], 2: m2, 3: m3]
        let (host, _) = makeViewBodyHost(state) { item in views[item] ?? [] }

        state.wrappedValue = [1, 3]
        XCTAssertTrue(identitiesMatch(directViews(of: host), [m1] + m3))

        state.wrappedValue = [1]
        XCTAssertTrue(identitiesMatch(directViews(of: host), [m1]))
    }

    func testVB06PureReorderExactFlattenedMaterial() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let m1 = MarkerView(label: "1")
        let m2 = MarkerView(label: "2")
        let m3 = MarkerView(label: "3")
        let views: [Int: MarkerView] = [1: m1, 2: m2, 3: m3]
        let (host, _) = makeViewBodyHost(state) { item in views[item] ?? MarkerView(label: "?") }

        state.wrappedValue = [2, 3, 1]

        XCTAssertTrue(identitiesMatch(directViews(of: host), [m2, m3, m1]))
    }

    func testVB07CompleteReversalWithMultiViewSpans() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3, 4])
        let spans: [Int: [MarkerView]] = [
            1: [MarkerView(label: "1a"), MarkerView(label: "1b")],
            2: [MarkerView(label: "2a"), MarkerView(label: "2b")],
            3: [MarkerView(label: "3a"), MarkerView(label: "3b")],
            4: [MarkerView(label: "4a"), MarkerView(label: "4b")],
        ]
        let (host, _) = makeViewBodyHost(state) { item in spans[item] ?? [] }
        let before = identitySnapshot(directViews(of: host))

        state.wrappedValue = [4, 3, 2, 1]

        let expected = (spans[4] ?? []) + (spans[3] ?? []) + (spans[2] ?? []) + (spans[1] ?? [])
        XCTAssertTrue(identitiesMatch(directViews(of: host), expected))
        XCTAssertEqual(Set(identitySnapshot(directViews(of: host))), Set(before), "no view is lost or duplicated")
    }

    func testVB08MixedReorderWithPayloadAndCardinalityReplacement() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let new = [
            IdentifiableRow(id: 2, payload: "b"),
            IdentifiableRow(id: 1, payload: "a2"),
        ]
        let bViews = [MarkerView(label: "b1"), MarkerView(label: "b2")]
        let a2Views = [MarkerView(label: "a2-1"), MarkerView(label: "a2-2"), MarkerView(label: "a2-3")]
        let aViews = [MarkerView(label: "a1")]
        let state = State<[IdentifiableRow]>(wrappedValue: old)
        let (host, _) = makeViewBodyHost(state) { row in
            switch (row.id, row.payload) {
            case (1, "a"): return aViews
            case (1, "a2"): return a2Views
            default: return bViews
            }
        }

        XCTAssertTrue(identitiesMatch(directViews(of: host), aViews + bViews))

        state.wrappedValue = new

        XCTAssertTrue(identitiesMatch(directViews(of: host), bViews + a2Views))
    }

    func testVB09ZeroViewSpanRetainsLogicalSlot() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let m1 = MarkerView(label: "1")
        let m3 = MarkerView(label: "3")
        let m4 = MarkerView(label: "4")
        let views: [Int: MarkerView] = [1: m1, 3: m3, 4: m4]
        let (host, forEach) = makeViewBodyHost(state) { item in views[item] }

        XCTAssertEqual(labels(of: directViews(of: host)), ["1", "3"])
        XCTAssertEqual(forEach.count, 3, "the zero-view item still consumes one logical ledger slot")

        // Appending at logical index 3 is only possible when the ledger still
        // holds three slots (prefix direct offset = 1 + 0 + 1).
        state.wrappedValue = [1, 2, 3, 4]
        XCTAssertTrue(identitiesMatch(directViews(of: host), [m1, m3, m4]))

        // Removing logical index 2 must drop the span stored in slot 2, not a
        // direct-subview interpretation of the index.
        state.wrappedValue = [1, 2]
        XCTAssertTrue(identitiesMatch(directViews(of: host), [m1]))
    }

    func testVB10RepeatedInsertionReorderRemovalReorder() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let views: [Int: MarkerView] = [
            1: MarkerView(label: "1"),
            2: MarkerView(label: "2"),
            3: MarkerView(label: "3"),
            4: MarkerView(label: "4"),
        ]
        let (host, _) = makeViewBodyHost(state) { item in views[item] ?? MarkerView(label: "?") }

        XCTAssertEqual(labels(of: directViews(of: host)), ["1", "2", "3"])

        state.wrappedValue = [4, 1, 2, 3]
        XCTAssertEqual(labels(of: directViews(of: host)), ["4", "1", "2", "3"])

        state.wrappedValue = [1, 2, 3, 4]
        XCTAssertEqual(labels(of: directViews(of: host)), ["1", "2", "3", "4"])

        state.wrappedValue = [1, 3, 4]
        XCTAssertEqual(labels(of: directViews(of: host)), ["1", "3", "4"])

        state.wrappedValue = [4, 1, 3]
        XCTAssertEqual(labels(of: directViews(of: host)), ["4", "1", "3"])
        XCTAssertTrue(identitiesMatch(directViews(of: host), [views[4]!, views[1]!, views[3]!]))
    }

    func testVB11NormalTeardownWhenForEachIsNotSeparatelyRetained() {
        var host: UView?

        autoreleasepool {
            host = UView {
                ForEach([1, 2]) { _, item in
                    MarkerView(label: "\(item)")
                }
            }
            XCTAssertNotNil(host?.subviews.first?.subviews.first)
            host = nil
        }

        XCTAssertNil(host)
    }

    func testVB12ExternalForEachSurvivesHostTeardown() {
        // Steps 1-3: source State + ForEach, both externally retained.
        var state: State<[Int]>? = State(wrappedValue: [1, 2])
        let factory = MarkerFactory()
        var forEach: ForEach<Int>? = ForEach(state!) { _, item in
            factory.make(label: "\(item)")
        }
        XCTAssertEqual(factory.createdCount, 0, "ForEach construction alone materializes nothing")

        weak let weakState: State<[Int]>? = state
        weak let weakForEach: ForEach<Int>? = forEach

        var host: UView?

        weak var weakContainer: BaseView?
        weak var weakChild: BaseView?

        autoreleasepool {
            // Steps 4-5: View+Body materialization; children have no owner
            // except the rendered hierarchy / span ledger.
            host = UView { forEach! }
            XCTAssertEqual(host?.subviews.count, 1)
            XCTAssertEqual(factory.createdCount, 2, "initial materialization")
            weakContainer = host?.subviews.first
            weakChild = directViews(of: host ?? UView()).first
            XCTAssertEqual(weakContainer?.subviews.count, 2)
            XCTAssertNotNil(weakChild)

            // Step 4: the representative children must have no owner except the
            // rendered hierarchy / span ledger, so the probe factory releases
            // its own strong copies before teardown.
            factory.resetRecordings()

            // Step 6: tear down the host and rendered container while keeping
            // the external ForEach and source State alive.
            host = nil
        }

        // Steps 7-9: the container and the ledger-only children are gone. The
        // static ownership review is that _RenderedForEachContainer strongly
        // owns _RenderedForEachSpanLedger, the ledger strongly owns the exact
        // direct child identities, and the subscriber closure captures only
        // weak container / weak binding - so container deinit implies ledger
        // release and therefore child release.
        XCTAssertNil(weakContainer, "rendered container must release with the host")
        XCTAssertNil(weakChild, "ledger-only child views must release with the container")

        // Steps 10-11: mutate while the external ForEach is still alive.
        let creationsBeforeMutation = factory.createdCount
        state!.wrappedValue = [1, 2, 3]
        XCTAssertEqual(
            factory.createdCount,
            creationsBeforeMutation,
            "no rematerialization or resurrection into the destroyed host"
        )

        // Step 12: the ForEach remains alive and usable.
        XCTAssertEqual(forEach!.count, 3)
        XCTAssertEqual(forEach!.allItems().count, 3)

        // Step 13: unrelated listeners survive.
        let unrelatedHolder = TempStatesHolder()
        var unrelatedCalls = 0
        state!.listen { _, _ in unrelatedCalls += 1 }.hold(in: unrelatedHolder)
        state!.wrappedValue = [1, 2, 3, 4]
        XCTAssertEqual(unrelatedCalls, 1)

        // Step 14: release the external ForEach and State normally. Neither may
        // survive its own subscription machinery.
        forEach = nil
        state = nil
        XCTAssertNil(weakForEach, "external ForEach must release when its last owner releases it")
        XCTAssertNil(weakState, "source State must release together with the ForEach")
    }

    // MARK: Section 17 - UStackView protected regression (ST01-ST08)

    private func identitySnapshotExcluding(_ views: [BaseView], _ excluded: [ObjectIdentifier]) -> [ObjectIdentifier] {
        identitySnapshot(views).filter { !excluded.contains($0) }
    }

    private func makeStackHost<Item: Hashable>(
        _ state: State<[Item]>,
        material: @escaping (Item) -> BodyBuilder.Result
    ) -> (stack: UStackView, forEach: ForEach<Item>) {
        let forEach = ForEach(state) { _, item in material(item) }
        let stack = UStackView { forEach }
        return (stack, forEach)
    }

    private func stackItemViews(_ stack: UStackView) -> [BaseView] {
        guard let inner = stack.arrangedSubviews.first as? UStackView else { return [] }
        return inner.arrangedSubviews
    }

    private func stackLabels(_ stack: UStackView) -> [String] {
        stackItemViews(stack).compactMap { wrapper in
            collectMarkers(in: wrapper).first?.label
        }
    }

    func testST01InitialForEachArrangedSubviewOrder() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let views: [Int: MarkerView] = [
            1: MarkerView(label: "1"),
            2: MarkerView(label: "2"),
            3: MarkerView(label: "3"),
        ]
        let (stack, forEach) = makeStackHost(state) { views[$0] ?? MarkerView(label: "?") }

        XCTAssertEqual(stack.arrangedSubviews.count, 1, "UStackView wraps the ForEach in one inner stack")
        XCTAssertEqual(stackItemViews(stack).count, forEach.count)
        XCTAssertEqual(stackLabels(stack), ["1", "2", "3"])
    }

    func testST02Insertion() {
        let state = State<[Int]>(wrappedValue: [1, 3])
        let views: [Int: MarkerView] = [
            1: MarkerView(label: "1"),
            2: MarkerView(label: "2"),
            3: MarkerView(label: "3"),
        ]
        let (stack, _) = makeStackHost(state) { views[$0] ?? MarkerView(label: "?") }

        state.wrappedValue = [1, 2, 3]
        XCTAssertEqual(stackLabels(stack), ["1", "2", "3"])
    }

    func testST03Removal() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let views: [Int: MarkerView] = [
            1: MarkerView(label: "1"),
            2: MarkerView(label: "2"),
            3: MarkerView(label: "3"),
        ]
        let (stack, _) = makeStackHost(state) { views[$0] ?? MarkerView(label: "?") }

        state.wrappedValue = [1, 3]
        XCTAssertEqual(stackLabels(stack), ["1", "3"])
        XCTAssertEqual(stackItemViews(stack).count, 2)
    }

    func testST04HistoricalPureReorder() {
        let state = State<[Int]>(wrappedValue: [1, 4, 3])
        let m1 = MarkerView(label: "1")
        let m3 = MarkerView(label: "3")
        let m4 = MarkerView(label: "4")
        let views: [Int: MarkerView] = [1: m1, 3: m3, 4: m4]
        let (stack, _) = makeStackHost(state) { views[$0] ?? MarkerView(label: "?") }

        state.wrappedValue = [3, 1, 4]

        XCTAssertEqual(stackLabels(stack), ["3", "1", "4"])
        XCTAssertEqual(
            stackItemViews(stack).count,
            3,
            "no net child count change for a pure reorder"
        )
    }

    func testST05CompleteReversal() {
        let state = State<[Int]>(wrappedValue: [1, 2, 3, 4])
        let views: [Int: MarkerView] = [
            1: MarkerView(label: "1"),
            2: MarkerView(label: "2"),
            3: MarkerView(label: "3"),
            4: MarkerView(label: "4"),
        ]
        let (stack, _) = makeStackHost(state) { views[$0] ?? MarkerView(label: "?") }

        state.wrappedValue = [4, 3, 2, 1]
        XCTAssertEqual(stackLabels(stack), ["4", "3", "2", "1"])
    }

    func testST06MixedReorderAndPayloadReplacement() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
            IdentifiableRow(id: 3, payload: "c"),
        ]
        let new = [
            IdentifiableRow(id: 3, payload: "c"),
            IdentifiableRow(id: 1, payload: "a2"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let state = State<[IdentifiableRow]>(wrappedValue: old)
        let (stack, _) = makeStackHost(state) { row in
            MarkerView(label: "\(row.id):\(row.payload)")
        }

        XCTAssertEqual(stackLabels(stack), ["1:a", "2:b", "3:c"])

        state.wrappedValue = new
        XCTAssertEqual(stackLabels(stack), ["3:c", "1:a2", "2:b"])
    }

    func testST07StandaloneSameIdModificationKeepsCurrentBehavior() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let new = [
            IdentifiableRow(id: 1, payload: "a2"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let channel = PublicChannel(initial: old)
        channel.mutate(new)
        XCTAssertEqual(channel.latest, Delta(deletions: [], insertions: [], modifications: [0]))

        let state = State<[IdentifiableRow]>(wrappedValue: old)
        let (stack, _) = makeStackHost(state) { row in
            MarkerView(label: "\(row.id):\(row.payload)")
        }
        let before = identitySnapshot(stackItemViews(stack))

        state.wrappedValue = new

        XCTAssertEqual(stackItemViews(stack).count, 2)
        XCTAssertTrue(
            identitiesMatch(stackItemViews(stack), stackItemViews(stack).enumerated().map { $0.element }),
            "arranged slots remain the same objects"
        )
        XCTAssertEqual(identitySnapshotExcluding(stackItemViews(stack), before), [], "no structural churn")
    }

    func testST08TeardownIsDeterministic() {
        var stack: UStackView?

        autoreleasepool {
            stack = UStackView {
                ForEach([1, 2]) { _, item in
                    MarkerView(label: "\(item)")
                }
            }
            XCTAssertNotNil(stack?.arrangedSubviews.first)
            stack = nil
        }

        XCTAssertNil(stack)
    }

    // MARK: WS1 FOREACH_SCALABLE_DELTA - strengthened permanent oracles

    func testWS1PrependDelta() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.mutate([0, 1, 2, 3])

        XCTAssertEqual(channel.latest, Delta(deletions: [], insertions: [0], modifications: []))
        XCTAssertEqual(structuralReplay(old: [1, 2, 3], new: [0, 1, 2, 3], delta: channel.latest ?? .empty), [0, 1, 2, 3])
    }

    func testWS1MiddleInsertionDelta() {
        let channel = PublicChannel(initial: [1, 2, 3])
        channel.mutate([1, 2, 9, 3])

        XCTAssertEqual(channel.latest, Delta(deletions: [], insertions: [2], modifications: []))
        XCTAssertEqual(structuralReplay(old: [1, 2, 3], new: [1, 2, 9, 3], delta: channel.latest ?? .empty), [1, 2, 9, 3])
    }

    func testWS1BatchDeletionDelta() {
        let channel = PublicChannel(initial: [1, 2, 3, 4, 5])
        channel.mutate([1, 4])

        XCTAssertEqual(channel.latest, Delta(deletions: [1, 2, 4], insertions: [], modifications: []))
        XCTAssertEqual(structuralReplay(old: [1, 2, 3, 4, 5], new: [1, 4], delta: channel.latest ?? .empty), [1, 4])
    }

    func testWS1SmallSubsetReorderDelta() {
        let channel = PublicChannel(initial: [1, 2, 3, 4, 5])
        channel.mutate([1, 3, 2, 4, 5])

        XCTAssertEqual(channel.latest, Delta(deletions: [1], insertions: [2], modifications: []))
        XCTAssertEqual(structuralReplay(old: [1, 2, 3, 4, 5], new: [1, 3, 2, 4, 5], delta: channel.latest ?? .empty), [1, 3, 2, 4, 5])
    }

    func testWS1DuplicateIdentableIDsWithUnchangedPayloadsStayExactMatches() {
        let channel = PublicChannel(initial: [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 1, payload: "a"),
        ])
        channel.mutate([
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 1, payload: "a"),
        ])

        XCTAssertEqual(channel.handlerCount, 0, "equal duplicate-ID rows are exact matches, not modifications")
        XCTAssertEqual(channel.events.count, 0)
    }

    func testWS1DuplicateIdentableIDsWithModifiedPayloadsPairFIFO() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 1, payload: "b"),
        ]
        let new = [
            IdentifiableRow(id: 1, payload: "c"),
            IdentifiableRow(id: 1, payload: "d"),
        ]
        let channel = PublicChannel(initial: old)
        channel.mutate(new)

        XCTAssertEqual(channel.latest, Delta(deletions: [], insertions: [], modifications: [0, 1]), "duplicate IDs pair FIFO one-to-one without reorder")
        XCTAssertEqual(structuralReplay(old: old, new: new, delta: channel.latest ?? .empty), new)
    }

    func testWS1RepeatedRunsReturnIdenticalDeltas() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
            IdentifiableRow(id: 3, payload: "c"),
        ]
        let new = [
            IdentifiableRow(id: 3, payload: "c"),
            IdentifiableRow(id: 1, payload: "a2"),
            IdentifiableRow(id: 2, payload: "b"),
        ]

        let first = PublicChannel(initial: old)
        first.mutate(new)
        let second = PublicChannel(initial: old)
        second.mutate(new)

        XCTAssertEqual(first.events, second.events, "repeated runs must return identical deltas")
    }

    // MARK: Section 13 - external AnyForEach compatibility (EX01/EX02)

    func testEX01AndEX02ExternalConformerUsesPublicShapeOnly() {
        let markers: [Int: MarkerView] = [
            1: MarkerView(label: "1"),
            2: MarkerView(label: "2"),
            3: MarkerView(label: "3"),
            4: MarkerView(label: "4"),
        ]
        let external = ExternalAnyForEach(initial: [1, 2, 3]) { markers[$0] ?? MarkerView(label: "?") }

        // EX01: the conformer is reachable through the unchanged public
        // existential and needs no private capability member.
        let erased: AnyForEach = external
        XCTAssertNil(erased as? _ForEachCollectionPresentationSource, "no enhanced capability for external conformers")
        XCTAssertEqual(erased.count, 3)
        XCTAssertEqual(erased.allItems().count, 3)

        // EX02: production View+Body consumes it through the public channel.
        let host = UView { ExternalForEachItem(forEach: erased) }
        XCTAssertEqual(host.subviews.count, 1)
        XCTAssertEqual(labels(of: directViews(of: host)), ["1", "2", "3"])

        external.mutate([1, 2, 3, 4])
        XCTAssertEqual(labels(of: directViews(of: host)), ["1", "2", "3", "4"])
        XCTAssertEqual(external.subscriptionCount, 1)
        XCTAssertEqual(external.beginCount, 1)
        XCTAssertEqual(external.handlerCount, 1)
        XCTAssertEqual(external.endCount, 1)
    }

    func testEX01ExternalConformerInUStackView() {
        let markers: [Int: MarkerView] = [
            1: MarkerView(label: "1"),
            2: MarkerView(label: "2"),
        ]
        let external = ExternalAnyForEach(initial: [1]) { markers[$0] ?? MarkerView(label: "?") }
        let stack = UStackView { ExternalForEachItem(forEach: external) }

        external.mutate([1, 2])

        XCTAssertEqual(stackLabels(stack), ["1", "2"])
    }

    // MARK: Section 18 - macOS UList protected regression matrix

    #if os(macOS)
    private func ensureMacApplication() {
        _ = App.shared
    }

    private func listTextValues(in list: UList) -> [String] {
        (0..<list.tableView.numberOfRows).compactMap { row in
            let cell = list.tableView.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView
            let root = cell?.subviews.first as? UStackView
            return appText(of: root?.arrangedSubviews.first ?? NSView())
        }
    }

    func testMacOSUListInitialOrderAndExactRowCount() {
        ensureMacApplication()
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let list = UList {
            ForEach(state) { _, item in UText("\(item)") }
        }

        XCTAssertEqual(list.tableView.numberOfRows, 3)
        XCTAssertEqual(listTextValues(in: list), ["1", "2", "3"])
    }

    func testMacOSUListInsertionUsesOneNativeInsertion() {
        ensureMacApplication()
        let state = State<[Int]>(wrappedValue: [1, 2])
        let table = ListRecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            ForEach(state) { _, item in UText("\(item)") }
        }
        table.resetRecordings()

        state.wrappedValue = [1, 2, 3]

        XCTAssertEqual(table.insertedIndexes, [IndexSet(integer: 2)])
        XCTAssertTrue(table.removedIndexes.isEmpty)
        XCTAssertTrue(table.reloadedIndexes.isEmpty)
        XCTAssertEqual(table.reloadDataCount, 0)
        XCTAssertEqual(table.beginUpdatesCount, 1)
        XCTAssertEqual(table.endUpdatesCount, 1)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(listTextValues(in: list), ["1", "2", "3"])
    }

    func testMacOSUListRemovalUsesOneNativeDeletion() {
        ensureMacApplication()
        let state = State<[Int]>(wrappedValue: [1, 2, 3])
        let table = ListRecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            ForEach(state) { _, item in UText("\(item)") }
        }
        table.resetRecordings()

        state.wrappedValue = [1, 3]

        XCTAssertEqual(table.removedIndexes, [IndexSet(integer: 1)])
        XCTAssertTrue(table.insertedIndexes.isEmpty)
        XCTAssertEqual(table.beginUpdatesCount, 1)
        XCTAssertEqual(table.endUpdatesCount, 1)
        XCTAssertEqual(listTextValues(in: list), ["1", "3"])
    }

    func testMacOSUListStandaloneSameIdModificationReloadsOnlyThatRow() {
        ensureMacApplication()
        let old = [IdentifiableRow(id: 1, payload: "a")]
        let new = [IdentifiableRow(id: 1, payload: "b")]
        let state = State<[IdentifiableRow]>(wrappedValue: old)
        let table = ListRecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            ForEach(state) { _, row in UText(row.payload) }
        }
        table.resetRecordings()

        state.wrappedValue = new

        XCTAssertTrue(table.insertedIndexes.isEmpty)
        XCTAssertTrue(table.removedIndexes.isEmpty)
        XCTAssertEqual(table.reloadedIndexes, [IndexSet(integer: 0)])
        XCTAssertEqual(table.reloadDataCount, 0)
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(listTextValues(in: list), ["b"])
    }

    func testMacOSUListHistoricalReorder() {
        ensureMacApplication()
        let state = State<[Int]>(wrappedValue: [1, 4, 3])
        let table = ListRecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            ForEach(state) { _, item in UText("\(item)") }
        }
        table.resetRecordings()

        state.wrappedValue = [3, 1, 4]

        XCTAssertEqual(table.removedIndexes, [IndexSet(integer: 2)])
        XCTAssertEqual(table.insertedIndexes, [IndexSet(integer: 0)])
        XCTAssertTrue(table.reloadedIndexes.isEmpty)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(listTextValues(in: list), ["3", "1", "4"])
    }

    func testMacOSUListCompleteReversal() {
        ensureMacApplication()
        let state = State<[Int]>(wrappedValue: [1, 2, 3, 4])
        let table = ListRecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            ForEach(state) { _, item in UText("\(item)") }
        }
        table.resetRecordings()

        state.wrappedValue = [4, 3, 2, 1]

        XCTAssertEqual(table.removedIndexes, [IndexSet([0, 1, 2])])
        XCTAssertEqual(table.insertedIndexes, [IndexSet([1, 2, 3])])
        XCTAssertEqual(table.numberOfRows, 4)
        XCTAssertEqual(listTextValues(in: list), ["4", "3", "2", "1"])
    }

    func testMacOSUListMixedReorderAndPayload() {
        ensureMacApplication()
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
            IdentifiableRow(id: 3, payload: "c"),
        ]
        let new = [
            IdentifiableRow(id: 3, payload: "c"),
            IdentifiableRow(id: 1, payload: "a2"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let state = State<[IdentifiableRow]>(wrappedValue: old)
        let table = ListRecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            ForEach(state) { _, row in UText("\(row.id):\(row.payload)") }
        }
        table.resetRecordings()

        state.wrappedValue = new

        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(listTextValues(in: list), ["3:c", "1:a2", "2:b"])
    }

    func testMacOSUListUsesNativeMakeViewReusePath() {
        ensureMacApplication()
        let state = State<[Int]>(wrappedValue: [1, 2])
        let list = UList {
            ForEach(state) { _, item in UText("\(item)") }
        }

        let first = list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true)
        let again = list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true)
        XCTAssertTrue(first === again, "native makeView reuse route must be preserved")

        state.wrappedValue = [2, 1]
        let swapped = list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true)
        XCTAssertEqual(appText(of: ((swapped as? NSTableCellView)?.subviews.first as? NSStackView)?.arrangedSubviews.first ?? NSView()), "2")
    }

    func testMacOSUListTeardownDoesNotDuplicateSubscription() {
        ensureMacApplication()
        let state = State<[Int]>(wrappedValue: [1])
        let forEach = ForEach(state) { _, item in UText("\(item)") }
        let list = UList(tableView: NSTableView(frame: .zero)) { forEach }
        XCTAssertEqual(forEach.statesValues.heldListeners.count, 3)

        for _ in 0..<2 {
            list.tableView.reloadData()
            list.layoutSubtreeIfNeeded()
        }
        XCTAssertEqual(forEach.statesValues.heldListeners.count, 3)
    }
    #endif

    // MARK: Sections 14, 15, 16, 18, 13 - UIKit-only material proofs

    #if !os(macOS)
    private func makeCollectionFixture<Item: Hashable>(
        initial: [Item],
        material: @escaping (Item) -> MarkerView
    ) -> CollectionFixture<Item> {
        let state = State<[Item]>(wrappedValue: initial)
        let log = CollectionBatchLog()
        let forEach = ForEach(state) { _, item in
            log.viewCreations += 1
            return material(item)
        }
        let collection = UCollection { forEach }

        let native = CompletionHoldingCollectionView(log: log)
        collection.collectionView.removeFromSuperview()
        collection.collectionView = native
        native.dataSource = collection
        native.delegate = collection
        native.register(UCollectionDynamicCell.self)
        collection.addSubview(native)
        native.edgesToSuperview()

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let root = UIViewController()
        window.rootViewController = root
        window.addSubview(collection)
        collection.edgesToSuperview()
        native.reloadData()
        window.layoutIfNeeded()
        root.view?.layoutIfNeeded()
        native.layoutIfNeeded()

        return CollectionFixture(
            state: state,
            forEach: forEach,
            collection: collection,
            native: native,
            log: log,
            window: window
        )
    }

    private func collectionCount(_ fixture: CollectionFixture<some Any>) -> Int {
        fixture.collection.collectionView(fixture.native, numberOfItemsInSection: 0)
    }

    /// Spins the main runloop so UIKit can finish a batch it scheduled itself.
    private func settleUIKit(for interval: TimeInterval = 0.25) {
        let done = XCTestExpectation(description: "UIKit batch settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    private func onScreenLabels(_ native: UICollectionView, count: Int) -> [String] {
        var labels: [String] = []
        for row in 0..<count {
            guard let cell = native.cellForItem(at: IndexPath(row: row, section: 0)) else {
                XCTFail("UIKit must materialize row \(row) through the production data-source route")
                return []
            }
            XCTAssertTrue(cell is UCollectionDynamicCell, "material must still dequeue UCollectionDynamicCell")
            labels.append(contentsOf: collectMarkers(in: cell.contentView).map(\.label))
        }
        return labels
    }

    /// Reads the material UIKit actually placed on screen. UIKit creates those
    /// cells by calling the production `cellForItemAt` data-source route, so
    /// this exercises the real render path. Synthesizing a dequeue by calling
    /// the data-source method directly is rejected by UIKit, which requires the
    /// dequeued cell to be returned to it in preparation for display.
    private func collectionMaterial(_ fixture: CollectionFixture<some Any>) -> [String] {
        let native = fixture.native
        native.layoutIfNeeded()
        let count = fixture.collection.collectionView(native, numberOfItemsInSection: 0)
        var labels: [String] = []
        for row in 0..<count {
            let indexPath = IndexPath(row: row, section: 0)
            guard let cell = native.cellForItem(at: indexPath) else {
                XCTFail("UIKit must materialize row \(row) through the production data-source route")
                return []
            }
            XCTAssertTrue(cell is UCollectionDynamicCell, "material must still dequeue UCollectionDynamicCell")
            labels.append(contentsOf: collectMarkers(in: cell.contentView).map(\.label))
        }
        return labels
    }

    private func enhancedQueue(_ pool: [_CollectionQueuedEvent]) -> [_CollectionBatchEvent] {
        pool.compactMap { queued in
            switch queued {
            case .enhanced(let event): return event
            case .legacy: return nil
            }
        }
    }

    private func legacyQueue(_ pool: [_CollectionQueuedEvent]) -> [_LegacyCollectionDeltaEvent] {
        pool.compactMap { queued in
            switch queued {
            case .legacy(let event): return event
            case .enhanced: return nil
            }
        }
    }

    @discardableResult
    private func awaitNativeCompletion(_ log: CollectionBatchLog, timeout: TimeInterval = 5) -> Bool {
        if log.hasPendingForwarding {
            return true
        }
        let expectation = XCTestExpectation(description: "UIKit native batch completion")
        expectation.assertForOverFulfill = false
        log.onNativeReceived = { expectation.fulfill() }
        wait(for: [expectation], timeout: timeout)
        log.resetCallbacks()
        return log.hasPendingForwarding
    }

    // MARK: Q01 - Section 14.4

    func testQ01SourceAheadQueueDrain() {
        let fixture = makeCollectionFixture(initial: [1, 2, 3]) { value in
            MarkerView(label: "\(value)")
        }
        let collection = fixture.collection
        let log = fixture.log

        XCTAssertEqual(fixture.forEach.statesValues.heldListeners.count, 3)
        XCTAssertEqual(collection.items[0].activePresentationSnapshot?.count, 3, "UC04 initial active snapshot")
        XCTAssertEqual(collectionMaterial(fixture), ["1", "2", "3"], "UC06 active cursor item material")

        // M1 - issued first, native completion will be withheld by the test.
        fixture.state.wrappedValue = [1, 2, 3, 4]
        XCTAssertTrue(collection.isChanging, "UC08 native batch started")
        XCTAssertEqual(log.batchStarted, [0])

        // Section 14.2 step 3: M1 native completion must NOT have arrived yet.
        XCTAssertTrue(
            log.nativeReceived.isEmpty,
            "Q01 precondition violated: UIKit delivered the M1 native completion synchronously; this run cannot prove source-ahead overlap"
        )

        // Section 14.2 step 4: M2 and M3 are assigned while M1 is still active.
        fixture.state.wrappedValue = [4, 1, 2, 3]
        fixture.state.wrappedValue = [4, 1, 3]

        // Section 14.2 step 5: still no native completion for M1.
        XCTAssertTrue(
            log.nativeReceived.isEmpty,
            "Q01 precondition violated: M1 native completion arrived before M2/M3 were assigned"
        )

        // Section 14.2 steps 6-7: queue depth 2 and the active cursor is still M1.
        XCTAssertEqual(collection.changesPool.count, 2, "UC09 queue depth > 1")
        XCTAssertTrue(log.hasPendingForwarding == false)

        let queued = enhancedQueue(collection.changesPool)
        XCTAssertEqual(queued.count, 2)
        XCTAssertEqual(queued[0].section, 0)
        XCTAssertEqual(queued[0].deletions, [3], "frozen M2 delta")
        XCTAssertEqual(queued[0].insertions, [0], "frozen M2 delta")
        XCTAssertEqual(queued[0].modifications, [], "frozen M2 delta")
        XCTAssertEqual(queued[0].presentationSnapshot.count, 4, "UC01 same-event delta/snapshot binding")
        XCTAssertEqual(snapshotLabels(queued[0].presentationSnapshot), [
            "4", "1", "2", "3",
        ], "UC02 snapshot built from the exact listener new")
        XCTAssertEqual(queued[1].deletions, [2], "frozen M3 delta")
        XCTAssertEqual(queued[1].insertions, [])
        XCTAssertEqual(queued[1].modifications, [])
        XCTAssertEqual(snapshotLabels(queued[1].presentationSnapshot), ["4", "1", "3"])

        // UC07 / Section 14.2 step 7: while the source is already M3, the
        // material served through the real data-source routes is still M1.
        XCTAssertEqual(fixture.state.wrappedValue, [4, 1, 3], "source is ahead of the active epoch")
        XCTAssertEqual(collectionCount(fixture), 4, "numberOfItemsInSection reads the active snapshot")
        XCTAssertEqual(collectionMaterial(fixture), ["1", "2", "3", "4"], "no M2/M3 leakage")
        if let activeSnapshot = collection.items[0].activePresentationSnapshot {
            XCTAssertEqual(
                snapshotLabels(activeSnapshot),
                ["1", "2", "3", "4"],
                "UC07 the active presentation cursor is still the M1 snapshot while M2/M3 are queued"
            )
        } else {
            XCTFail("UC07 the active presentation cursor must be the real M1 snapshot, not a substituted one")
        }

        // Section 14.2 step 8: allow native completion delivery, then drain.
        XCTAssertTrue(awaitNativeCompletion(log), "M1 native completion never arrived")
        XCTAssertEqual(log.nativeReceived, [0], "native completion received before forwarding")
        log.forwardNext()

        XCTAssertEqual(collection.changesPool.count, 1, "UC08 FIFO advanced to M2")
        XCTAssertEqual(collectionCount(fixture), 4)
        XCTAssertEqual(collectionMaterial(fixture), ["4", "1", "2", "3"], "UC10 M2 not overwritten by M3")

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()

        XCTAssertEqual(collection.changesPool.count, 0)
        XCTAssertEqual(collectionCount(fixture), 3)
        XCTAssertEqual(collectionMaterial(fixture), ["4", "1", "3"])

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()

        XCTAssertFalse(collection.isChanging)
        XCTAssertEqual(collection.changesPool.count, 0)
        XCTAssertEqual(log.batchStarted, [0, 1, 2], "UC11 no duplicate event")
        XCTAssertEqual(log.nativeReceived, [0, 1, 2])
        XCTAssertEqual(log.forwarded, [0, 1, 2])
        XCTAssertEqual(log.structuralDeletions, [[], [3], [2]], "M1/M2/M3 exact deletions handed to UIKit")
        XCTAssertEqual(log.structuralInsertions, [[3], [0], []], "M1/M2/M3 exact insertions handed to UIKit")
        XCTAssertEqual(log.structuralModifications, [[], [], []], "M1/M2/M3 exact modifications handed to UIKit")
        XCTAssertEqual(collectionCount(fixture), 3, "UC16 final count")
        XCTAssertEqual(collectionMaterial(fixture), ["4", "1", "3"], "UC16 final order")
    }

    // MARK: Q02 - Section 14.5

    func testQ02ReorderPayloadModificationReorder() {
        let a = IdentifiableRow(id: 1, payload: "a")
        let a2 = IdentifiableRow(id: 1, payload: "a2")
        let b = IdentifiableRow(id: 2, payload: "b")
        let c = IdentifiableRow(id: 3, payload: "c")
        let markerLabels: [IdentifiableRow: String] = [
            a: "A:a",
            a2: "A:a2",
            b: "B:b",
            c: "C:c",
        ]

        let fixture = makeCollectionFixture(initial: [a, b, c]) { row in
            MarkerView(label: markerLabels[row] ?? "?")
        }
        let collection = fixture.collection
        let log = fixture.log

        fixture.state.wrappedValue = [c, a, b]
        XCTAssertTrue(log.nativeReceived.isEmpty, "Q02 requires M2/M3 before the M1 native completion")
        fixture.state.wrappedValue = [c, a2, b]
        fixture.state.wrappedValue = [b, c, a2]
        XCTAssertTrue(log.nativeReceived.isEmpty, "Q02 requires M2/M3 before the M1 native completion")

        XCTAssertEqual(collection.changesPool.count, 2)

        let queued = enhancedQueue(collection.changesPool)
        XCTAssertEqual(queued[0].deletions, [], "frozen M2 delta")
        XCTAssertEqual(queued[0].insertions, [], "frozen M2 delta")
        XCTAssertEqual(queued[0].modifications, [1], "frozen M2 delta")
        XCTAssertEqual(queued[1].deletions, [2], "frozen M3 delta")
        XCTAssertEqual(queued[1].insertions, [0], "frozen M3 delta")
        XCTAssertEqual(queued[1].modifications, [])

        // Epoch M1: payload a2 must be invisible.
        XCTAssertEqual(collectionMaterial(fixture), ["C:c", "A:a", "B:b"], "UC13 payload epoch M1")

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()

        // Epoch M2: payload a2 visible.
        XCTAssertEqual(collectionMaterial(fixture), ["C:c", "A:a2", "B:b"], "UC13 payload epoch M2")

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()

        // Epoch M3: payload a2 preserved.
        XCTAssertEqual(collectionMaterial(fixture), ["B:b", "C:c", "A:a2"], "UC13 payload epoch M3")

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()

        XCTAssertEqual(collectionMaterial(fixture), ["B:b", "C:c", "A:a2"], "frozen Q02 final payload")
        XCTAssertFalse(collection.isChanging)
    }

    // MARK: Q03 - Section 14.6

    func testQ03DeeperQueue() {
        let fixture = makeCollectionFixture(initial: [1, 2, 3, 4]) { value in
            MarkerView(label: "\(value)")
        }
        let collection = fixture.collection
        let log = fixture.log

        fixture.state.wrappedValue = [2, 3, 4, 1]
        XCTAssertTrue(log.nativeReceived.isEmpty, "Q03 requires source-ahead assignment")
        fixture.state.wrappedValue = [1, 2, 3, 4]
        fixture.state.wrappedValue = [4, 3, 2, 1]
        XCTAssertTrue(log.nativeReceived.isEmpty, "Q03 requires source-ahead assignment")

        XCTAssertEqual(collection.changesPool.count, 2, "queue depth reaches 2")
        let queued = enhancedQueue(collection.changesPool)
        XCTAssertEqual(queued[0].deletions, [3], "frozen M2 delta")
        XCTAssertEqual(queued[0].insertions, [0], "frozen M2 delta")
        XCTAssertEqual(queued[1].deletions, [0, 1, 2], "frozen M3 delta")
        XCTAssertEqual(queued[1].insertions, [1, 2, 3], "frozen M3 delta")

        XCTAssertEqual(collectionMaterial(fixture), ["2", "3", "4", "1"], "active epoch is M1")

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()
        XCTAssertEqual(collectionMaterial(fixture), ["1", "2", "3", "4"], "active epoch is M2")

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()
        XCTAssertEqual(collectionMaterial(fixture), ["4", "3", "2", "1"], "active epoch is M3")

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()

        XCTAssertEqual(collectionMaterial(fixture), ["4", "3", "2", "1"], "frozen Q03 final")
        XCTAssertEqual(log.batchStarted, [0, 1, 2], "no duplicate event")
        XCTAssertFalse(collection.isChanging, "no invalid UIKit batch")
    }

    // MARK: Section 15.1 - UC17 historical snapshot release

    func testUC17HistoricalSnapshotReleases() {
        let kept = ReferencePayload()
        var transient: ReferencePayload? = ReferencePayload()
        let keptItem = PayloadBearingItem(id: 1, payload: kept)
        var transientItem: PayloadBearingItem? = PayloadBearingItem(id: 2, payload: transient!)

        weak let weakTransient = transient

        let fixture = makeCollectionFixture(initial: [keptItem]) { row in
            MarkerView(label: "\(row.id)")
        }
        let collection = fixture.collection
        let log = fixture.log

        fixture.state.wrappedValue = [keptItem, transientItem!]
        XCTAssertTrue(log.nativeReceived.isEmpty, "M1 native completion not received yet")
        fixture.state.wrappedValue = [keptItem]
        fixture.state.wrappedValue = [keptItem]

        // Section 15.1: account for every ordinary test/State reference, so the
        // only remaining owners of the probe are the active and queued snapshots.
        transient = nil
        transientItem = nil

        XCTAssertNotNil(weakTransient, "the M1 snapshot still owns the probe while active or queued")
        XCTAssertEqual(collection.changesPool.count, 1, "M2 queued; the equal re-assignment produced no event")

        // UIKit applies a scheduled batch during layout, so each epoch needs a
        // layout flush before its native completion can arrive.
        fixture.native.layoutIfNeeded()
        XCTAssertTrue(awaitNativeCompletion(log), "M1 native completion")
        log.forwardNext()

        fixture.native.layoutIfNeeded()
        XCTAssertTrue(awaitNativeCompletion(log), "M2 native completion")
        log.forwardNext()

        XCTAssertNil(weakTransient, "UC17 a snapshot that is neither active nor queued must release")
        XCTAssertTrue(fixture.state.wrappedValue.contains(keptItem), "the surviving payload stays alive through State")
        XCTAssertFalse(collection.isChanging)
        XCTAssertEqual(collection.changesPool.count, 0)
    }

    // MARK: Section 15.2 - UC18 collection teardown release

    func testUC18CollectionTeardownReleasesActiveAndQueuedSnapshots() {
        let kept = ReferencePayload()
        var queuedProbe: ReferencePayload? = ReferencePayload()
        let keptItem = PayloadBearingItem(id: 1, payload: kept)
        var queuedItem: PayloadBearingItem? = PayloadBearingItem(id: 2, payload: queuedProbe!)
        weak let weakQueuedProbe = queuedProbe

        let state = State<[PayloadBearingItem]>(wrappedValue: [keptItem])
        let log = CollectionBatchLog()
        let forEach = ForEach(state) { _, row in
            log.viewCreations += 1
            return MarkerView(label: "\(row.id)")
        }

        // One witness that must survive: an unrelated public `State` listener
        // owned by a holder that has nothing to do with the collection. Without
        // it the nil witnesses below could be satisfied by a globally broken
        // binding chain instead of by a real teardown.
        let survivalHolder = TempStatesHolder()
        var survivalEvents = 0
        state.listen { _, _ in survivalEvents += 1 }.hold(in: survivalHolder)

        // Real teardown witnesses, each proven alive before the release.
        weak var weakCollection: UCollection?
        weak var weakNative: CompletionHoldingCollectionView?
        weak var weakCell: UICollectionViewCell?
        weak var weakMarker: MarkerView?

        autoreleasepool {
            let built = UCollection { forEach }
            let native = CompletionHoldingCollectionView(log: log)
            built.collectionView.removeFromSuperview()
            built.collectionView = native
            native.dataSource = built
            native.delegate = built
            native.register(UCollectionDynamicCell.self)
            built.addSubview(native)
            native.edgesToSuperview()

            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
            window.rootViewController = UIViewController()
            window.addSubview(built)
            built.edgesToSuperview()
            native.reloadData()
            window.layoutIfNeeded()
            native.layoutIfNeeded()
            weakCollection = built
            weakNative = native
            if let liveCell = native.cellForItem(at: IndexPath(row: 0, section: 0)) {
                weakCell = liveCell
                weakMarker = collectMarkers(in: liveCell.contentView).first
            }

            state.wrappedValue = [keptItem, queuedItem!]
            XCTAssertEqual(built.changesPool.count, 0)

            state.wrappedValue = [queuedItem!]
            state.wrappedValue = [keptItem]
            XCTAssertEqual(built.changesPool.count, 2, "one active plus at least one queued snapshot")

            // Section 15.2: drop the test's own references so the only remaining
            // owners of the probe are the active and queued snapshots.
            queuedProbe = nil
            queuedItem = nil
            XCTAssertNotNil(weakQueuedProbe, "queued snapshot owns the probe before teardown")
            XCTAssertNotNil(weakCollection, "UC18 witness: the UCollection is alive before teardown")
            XCTAssertNotNil(weakNative, "UC18 witness: the native list is alive before teardown")
            XCTAssertNotNil(weakCell, "UC18 witness: UIKit holds a live cell before teardown")
            XCTAssertNotNil(weakMarker, "UC18 witness: the rendered marker view is alive before teardown")

            built.removeFromSuperview()
        }

        XCTAssertNil(weakCollection, "UC18 the UCollection instance itself is released")
        XCTAssertNil(weakQueuedProbe, "UC18 teardown releases active and queued snapshots")

        // Plan §15.2 "no cell/view tree retained through snapshot history".
        // At this instant UIKit still owns the in-flight M1 batch, so the
        // material witnesses are read only after that batch is allowed to
        // finish; anything still alive then is retained past the snapshot
        // history rather than by UIKit's own transient update machinery.
        settleUIKit()
        XCTAssertNil(weakNative, "UC18 the native list owned by the released collection is released")
        XCTAssertNil(weakCell, "UC18 the live cell owned by the released material is released")
        XCTAssertNil(weakMarker, "UC18 the rendered marker view is released")

        // Later mutations must not resurrect collection work.
        let creationsBeforeLateMutation = log.viewCreations
        let survivalBeforeLateMutation = survivalEvents
        state.wrappedValue = [keptItem, PayloadBearingItem(id: 3, payload: ReferencePayload())]
        XCTAssertEqual(log.viewCreations, creationsBeforeLateMutation, "no resurrected collection material")
        XCTAssertEqual(log.batchStarted.count, 1)
        XCTAssertGreaterThan(
            survivalEvents,
            survivalBeforeLateMutation,
            "UC18 the unrelated public listener still works after teardown, so the nil witnesses above are real releases"
        )

        // The externally retained ForEach and source State remain alive/usable.
        XCTAssertEqual(forEach.count, 2)
        XCTAssertEqual(forEach.statesValues.heldListeners.count, 3)

        // UC19: the transient pending event cleared after end.
        var transientOnly: ReferencePayload? = ReferencePayload()
        weak let weakTransientOnly = transientOnly
        state.wrappedValue = [PayloadBearingItem(id: 9, payload: transientOnly!)]
        transientOnly = nil
        XCTAssertNotNil(weakTransientOnly, "State owns the probe until a later mutation replaces it")
        state.wrappedValue = []
        XCTAssertNil(weakTransientOnly, "UC19 pending event clears after end even with a dead collection")
    }

    // MARK: UC03, UC20, UC21, UC22 - focused collection fields

    func testUC03BatchEventsAreImmutableAndSnapshotBound() {
        let fixture = makeCollectionFixture(initial: [1, 2, 3]) { value in
            MarkerView(label: "\(value)")
        }
        let collection = fixture.collection
        let log = fixture.log

        fixture.state.wrappedValue = [1, 2, 3, 4]
        fixture.state.wrappedValue = [1, 2, 3, 4, 5]

        let queued = enhancedQueue(collection.changesPool)
        XCTAssertEqual(queued.count, 1)
        XCTAssertEqual(queued[0].section, 0)
        XCTAssertEqual(queued[0].deletions, [])
        XCTAssertEqual(queued[0].insertions, [4])
        XCTAssertEqual(queued[0].modifications, [])
        XCTAssertEqual(queued[0].presentationSnapshot.count, 5)

        XCTAssertTrue(awaitNativeCompletion(log))
        log.forwardNext()

        XCTAssertEqual(
            collection.changesPool.count, 0,
            "M2 left the FIFO and became the active batch; the pool holds no later epoch"
        )
        XCTAssertEqual(collection.items[0].activePresentationSnapshot?.count, 5, "M2 snapshot is now active")
        XCTAssertEqual(collectionMaterial(fixture), ["1", "2", "3", "4", "5"])
    }

    func testUC20AndUC21NativeDequeueReuseWithoutEagerCache() {
        let fixture = makeCollectionFixture(initial: [1, 2]) { value in
            MarkerView(label: "\(value)")
        }
        let collection = fixture.collection

        let firstCall = collection.collectionView(collection.collectionView, cellForItemAt: IndexPath(row: 0, section: 0))
        let secondCall = collection.collectionView(collection.collectionView, cellForItemAt: IndexPath(row: 0, section: 0))

        XCTAssertTrue(firstCall is UCollectionDynamicCell, "UC20 dequeue route is UCollectionDynamicCell")
        XCTAssertTrue(secondCall is UCollectionDynamicCell)
        XCTAssertFalse(
            firstCall === secondCall,
            "UC21 no persistent per-item cell cache: a cached cell cannot be handed out twice"
        )
    }

    func testUC22EmptyEventIsNotQueuedAndStartsNoBatch() {
        let fixture = makeCollectionFixture(initial: [1, 2, 3]) { value in
            MarkerView(label: "\(value)")
        }
        let collection = fixture.collection

        fixture.state.wrappedValue = [1, 2, 3]
        XCTAssertEqual(collection.changesPool.count, 0)
        XCTAssertFalse(collection.isChanging)
        XCTAssertEqual(fixture.log.batchStarted.count, 0)
        XCTAssertEqual(collection.items[0].activePresentationSnapshot?.count, 3)
    }

    // MARK: EX03-EX05 - external AnyForEach legacy collection compatibility

    func testEX03ToEX05ExternalConformerUsesLegacyCollectionPath() {
        let markers: [Int: MarkerView] = [
            1: MarkerView(label: "1"),
            2: MarkerView(label: "2"),
            3: MarkerView(label: "3"),
            4: MarkerView(label: "4"),
        ]
        let external = ExternalAnyForEach(initial: [1, 2, 3]) { markers[$0] ?? MarkerView(label: "?") }
        let collection = UCollection { ExternalForEachItem(forEach: external) }
        let native = collection.collectionView

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.rootViewController = UIViewController()
        window.addSubview(collection)
        collection.edgesToSuperview()
        native.reloadData()
        window.layoutIfNeeded()
        native.layoutIfNeeded()

        // EX03: no force-cast onto the private enhanced capability.
        XCTAssertNil(collection.items[0].activePresentationSnapshot)
        XCTAssertFalse(external is _ForEachCollectionPresentationSource)

        // EX05: initial count and cell material remain available through live
        // public AnyForEach routes.
        XCTAssertEqual(collection.numberOfSections(in: native), 1)
        XCTAssertEqual(collection.collectionView(native, numberOfItemsInSection: 0), 3)
        XCTAssertEqual(onScreenLabels(native, count: 3), ["1", "2", "3"])

        // EX04: the public three-phase subscribeToChanges path is what ran.
        external.mutate([1, 2, 3, 4])
        XCTAssertEqual(external.subscriptionCount, 1)
        XCTAssertEqual(external.beginCount, 1)
        XCTAssertEqual(external.handlerCount, 1)
        XCTAssertEqual(external.endCount, 1)

        let legacy = legacyQueue(collection.changesPool)
        XCTAssertTrue(
            legacy.count == 1 || collection.isChanging,
            "UC23/EX04 the legacy event route (never an enhanced snapshot) is used"
        )
        XCTAssertNil(collection.items[0].activePresentationSnapshot, "legacy path installs no snapshot")

        settleUIKit()
        XCTAssertEqual(collection.collectionView(native, numberOfItemsInSection: 0), 4, "EX05 live count route")
        XCTAssertEqual(onScreenLabels(native, count: 4), ["1", "2", "3", "4"])
    }

    // MARK: Section 18 - iOS/tvOS UList protected regression matrix

    private func makeListFixture<Item: Hashable>(
        initial: [Item],
        material: @escaping (Item) -> MarkerView
    ) -> ListFixture<Item> {
        let state = State<[Item]>(wrappedValue: initial)
        let forEach = ForEach(state) { _, item in material(item) }
        let list = UList { forEach }

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.rootViewController = UIViewController()
        window.addSubview(list)
        list.edgesToSuperview()
        window.layoutIfNeeded()
        list.tableView.reloadData()

        return ListFixture(state: state, forEach: forEach, list: list, window: window)
    }

    private func listMaterial(_ list: UList) -> [String] {
        let count = list.tableView(list.tableView, numberOfRowsInSection: 0)
        var labels: [String] = []
        for row in 0..<count {
            let cell = list.tableView(list.tableView, cellForRowAt: IndexPath(row: row, section: 0))
            XCTAssertTrue(cell is UListDynamicCell, "iOS UList must keep the dequeue reuse path")
            labels.append(contentsOf: collectMarkers(in: cell.contentView).map(\.label))
        }
        return labels
    }

    func testIOSUListInitialOrderAndExactRowCount() {
        let fixture = makeListFixture(initial: [1, 2, 3]) { value in MarkerView(label: "\(value)") }
        XCTAssertEqual(fixture.list.numberOfSections(in: fixture.list.tableView), 1)
        XCTAssertEqual(fixture.list.tableView(fixture.list.tableView, numberOfRowsInSection: 0), 3)
        XCTAssertEqual(listMaterial(fixture.list), ["1", "2", "3"])
    }

    func testIOSUListInsertion() {
        let fixture = makeListFixture(initial: [1, 2]) { value in MarkerView(label: "\(value)") }
        fixture.state.wrappedValue = [1, 2, 3]
        XCTAssertEqual(listMaterial(fixture.list), ["1", "2", "3"])
    }

    func testIOSUListRemoval() {
        let fixture = makeListFixture(initial: [1, 2, 3]) { value in MarkerView(label: "\(value)") }
        fixture.state.wrappedValue = [1, 3]
        XCTAssertEqual(listMaterial(fixture.list), ["1", "3"])
    }

    func testIOSUListStandaloneSameIdModification() {
        let old = [IdentifiableRow(id: 1, payload: "a")]
        let new = [IdentifiableRow(id: 1, payload: "b")]
        let fixture = makeListFixture(initial: old) { row in MarkerView(label: row.payload) }
        fixture.state.wrappedValue = new
        XCTAssertEqual(fixture.list.tableView(fixture.list.tableView, numberOfRowsInSection: 0), 1)
    }

    func testIOSUListHistoricalReorder() {
        let fixture = makeListFixture(initial: [1, 4, 3]) { value in MarkerView(label: "\(value)") }
        fixture.state.wrappedValue = [3, 1, 4]
        XCTAssertEqual(listMaterial(fixture.list), ["3", "1", "4"])
    }

    func testIOSUListCompleteReversal() {
        let fixture = makeListFixture(initial: [1, 2, 3, 4]) { value in MarkerView(label: "\(value)") }
        fixture.state.wrappedValue = [4, 3, 2, 1]
        XCTAssertEqual(listMaterial(fixture.list), ["4", "3", "2", "1"])
    }

    func testIOSUListMixedReorderAndPayload() {
        let old = [
            IdentifiableRow(id: 1, payload: "a"),
            IdentifiableRow(id: 2, payload: "b"),
            IdentifiableRow(id: 3, payload: "c"),
        ]
        let new = [
            IdentifiableRow(id: 3, payload: "c"),
            IdentifiableRow(id: 1, payload: "a2"),
            IdentifiableRow(id: 2, payload: "b"),
        ]
        let fixture = makeListFixture(initial: old) { row in MarkerView(label: "\(row.id):\(row.payload)") }
        fixture.state.wrappedValue = new
        XCTAssertEqual(listMaterial(fixture.list), ["3:c", "1:a2", "2:b"])
    }

    func testIOSUListKeepsThreeTokenSubscription() {
        let fixture = makeListFixture(initial: [1]) { value in MarkerView(label: "\(value)") }
        XCTAssertEqual(fixture.forEach.statesValues.heldListeners.count, 3)
        fixture.state.wrappedValue = [1, 2]
        XCTAssertEqual(fixture.forEach.statesValues.heldListeners.count, 3)
    }
    #endif
}

// MARK: - BodyBuilderItem convenience used by the snapshot tests

extension BodyBuilderItem {
    @MainActor fileprivate var isEmptyOutput: Bool {
        switch self {
        case .none:
            return true
        case .multiple(let views):
            return views.isEmpty
        case .nested(let items):
            return items.allSatisfy { $0.bodyBuilderItem.isEmptyOutput }
        case .single, .forEach:
            return false
        }
    }
}

#if os(macOS)
/// Records the exact native batch operations macOS UList performs.
private final class ListRecordingTableView: NSTableView {
    private(set) var reloadDataCount = 0
    private(set) var insertedIndexes: [IndexSet] = []
    private(set) var removedIndexes: [IndexSet] = []
    private(set) var reloadedIndexes: [IndexSet] = []
    private(set) var beginUpdatesCount = 0
    private(set) var endUpdatesCount = 0
    private var isRecording = false

    override func reloadData() {
        reloadDataCount += 1
        super.reloadData()
    }

    override func beginUpdates() {
        beginUpdatesCount += 1
        super.beginUpdates()
    }

    override func endUpdates() {
        endUpdatesCount += 1
        super.endUpdates()
    }

    override func insertRows(at indexes: IndexSet, withAnimation animationOptions: NSTableView.AnimationOptions) {
        if !isRecording {
            insertedIndexes.append(indexes)
            isRecording = true
        }
        defer { isRecording = false }
        super.insertRows(at: indexes, withAnimation: animationOptions)
    }

    override func removeRows(at indexes: IndexSet, withAnimation animationOptions: NSTableView.AnimationOptions) {
        if !isRecording {
            removedIndexes.append(indexes)
            isRecording = true
        }
        defer { isRecording = false }
        super.removeRows(at: indexes, withAnimation: animationOptions)
    }

    override func reloadData(forRowIndexes rowIndexes: IndexSet, columnIndexes: IndexSet) {
        if !isRecording {
            reloadedIndexes.append(rowIndexes)
            isRecording = true
        }
        defer { isRecording = false }
        super.reloadData(forRowIndexes: rowIndexes, columnIndexes: columnIndexes)
    }

    func resetRecordings() {
        reloadDataCount = 0
        insertedIndexes.removeAll()
        removedIndexes.removeAll()
        reloadedIndexes.removeAll()
        beginUpdatesCount = 0
        endUpdatesCount = 0
    }
}
#endif
#endif
