#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

// FOREACH_SCALABLE_DELTA WS1 - permanent semantic scalability coverage.
//
// Every assertion travels the real production ForEach structural path
// (`ForEach._structuralDelta(from:to:)`) exactly like the public
// AnyForEach/enhanced-collection channels do. Large correctness is proven by
// coordinate-correct structural replay against the target collection, not by
// any wall-clock threshold.
private struct ScalabilityIdentifiableRow: Identable {
    typealias Id = Int

    let id: Int
    let payload: Int

    static var idKey: IdKey { \.id }

    static func == (lhs: ScalabilityIdentifiableRow, rhs: ScalabilityIdentifiableRow) -> Bool {
        lhs.id == rhs.id && lhs.payload == rhs.payload
    }
}

final class ForEachStructuralDeltaScalabilityTests: XCTestCase {

    private let scalabilitySizes = [1_000, 10_000, 100_000]

    // MARK: - Helpers

    private func assertAscendingUnique(
        _ indexes: [Int],
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(indexes, indexes.sorted(), "\(label) must be ascending", file: file, line: line)
        XCTAssertEqual(indexes.count, Set(indexes).count, "\(label) must be unique", file: file, line: line)
    }

    /// Coordinate-correct O(n) structural replay (Section 6.10 semantics):
    /// deletions use OLD coordinates, insertions and modifications use NEW
    /// coordinates. Old survivors map positionally onto the non-inserted new
    /// slots because every retained pair is order-preserving after
    /// stabilization; modifications replace their slot content.
    private func assertReplayReproducesNew<Item: Equatable>(
        old: [Item],
        new: [Item],
        deletions: [Int],
        insertions: [Int],
        modifications: [Int],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let deletionSet = Set(deletions)
        let insertionSet = Set(insertions)

        var survivors: [Item] = []
        survivors.reserveCapacity(old.count)
        for oldIndex in old.indices where !deletionSet.contains(oldIndex) {
            survivors.append(old[oldIndex])
        }

        var slots: [Int] = []
        slots.reserveCapacity(new.count)
        for newIndex in new.indices where !insertionSet.contains(newIndex) {
            slots.append(newIndex)
        }

        XCTAssertEqual(survivors.count, slots.count, "survivor/slot count mismatch", file: file, line: line)

        var result = new
        for (slotIndex, newIndex) in slots.enumerated() {
            result[newIndex] = survivors[slotIndex]
        }
        for newIndex in modifications where new.indices.contains(newIndex) {
            result[newIndex] = new[newIndex]
        }

        XCTAssertEqual(result, new, "structural replay must reproduce the target collection", file: file, line: line)
    }

    private func assertDelta<Item: Hashable>(
        old: [Item],
        new: [Item],
        expectedDeletions: [Int],
        expectedInsertions: [Int],
        expectedModifications: [Int],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let delta = ForEach._structuralDelta(from: old, to: new)
        XCTAssertEqual(delta.deletions, expectedDeletions, "deletions", file: file, line: line)
        XCTAssertEqual(delta.insertions, expectedInsertions, "insertions", file: file, line: line)
        XCTAssertEqual(delta.modifications, expectedModifications, "modifications", file: file, line: line)
        assertAscendingUnique(delta.deletions, "deletions", file: file, line: line)
        assertAscendingUnique(delta.insertions, "insertions", file: file, line: line)
        assertAscendingUnique(delta.modifications, "modifications", file: file, line: line)
        assertReplayReproducesNew(
            old: old,
            new: new,
            deletions: delta.deletions,
            insertions: delta.insertions,
            modifications: delta.modifications,
            file: file,
            line: line
        )
    }

    private func plainData(_ size: Int) -> [Int] {
        Array(0..<size)
    }

    private func identifiableData(_ size: Int) -> [ScalabilityIdentifiableRow] {
        (0..<size).map { ScalabilityIdentifiableRow(id: $0, payload: $0) }
    }

    // MARK: - Plain Hashable scaling (1k / 10k / 100k)

    func testPlainAppendBaselineDeltaScales() {
        for size in scalabilitySizes {
            let old = plainData(size)
            assertDelta(
                old: old,
                new: old + [size],
                expectedDeletions: [],
                expectedInsertions: [size],
                expectedModifications: []
            )
        }
    }

    func testPlainPrependBaselineDeltaScales() {
        for size in scalabilitySizes {
            let old = plainData(size)
            assertDelta(
                old: old,
                new: [size] + old,
                expectedDeletions: [],
                expectedInsertions: [0],
                expectedModifications: []
            )
        }
    }

    func testPlainMiddleInsertionBaselineDeltaScales() {
        for size in scalabilitySizes {
            let old = plainData(size)
            let middle = size / 2
            assertDelta(
                old: old,
                new: Array(old[0..<middle]) + [size] + Array(old[middle...]),
                expectedDeletions: [],
                expectedInsertions: [middle],
                expectedModifications: []
            )
        }
    }

    func testPlainSingleDeletionBaselineDeltaScales() {
        for size in scalabilitySizes {
            let old = plainData(size)
            let middle = size / 2
            assertDelta(
                old: old,
                new: Array(old[0..<middle]) + Array(old[(middle + 1)...]),
                expectedDeletions: [middle],
                expectedInsertions: [],
                expectedModifications: []
            )
        }
    }

    func testPlainSmallSubsetReorderDeltaScales() {
        for size in scalabilitySizes {
            let old = plainData(size)
            let middle = size / 2
            // Move the middle element to the front: one structural replacement.
            assertDelta(
                old: old,
                new: [old[middle]] + Array(old[0..<middle]) + Array(old[(middle + 1)...]),
                expectedDeletions: [middle],
                expectedInsertions: [0],
                expectedModifications: []
            )
        }
    }

    func testPlainFullReversalDeltaScales() {
        for size in scalabilitySizes {
            let old = plainData(size)
            // Canonical LIS keeps exactly the last old element at new index 0.
            assertDelta(
                old: old,
                new: old.reversed(),
                expectedDeletions: Array(0..<(size - 1)),
                expectedInsertions: Array(1..<size),
                expectedModifications: []
            )
        }
    }

    // MARK: - Identable scaling (1k / 10k / 100k)

    func testIdentableAppendBaselineDeltaScales() {
        for size in scalabilitySizes {
            let old = identifiableData(size)
            assertDelta(
                old: old,
                new: old + [ScalabilityIdentifiableRow(id: size, payload: size)],
                expectedDeletions: [],
                expectedInsertions: [size],
                expectedModifications: []
            )
        }
    }

    func testIdentablePrependBaselineDeltaScales() {
        for size in scalabilitySizes {
            let old = identifiableData(size)
            assertDelta(
                old: old,
                new: [ScalabilityIdentifiableRow(id: size, payload: size)] + old,
                expectedDeletions: [],
                expectedInsertions: [0],
                expectedModifications: []
            )
        }
    }

    func testIdentableMiddleInsertionBaselineDeltaScales() {
        for size in scalabilitySizes {
            let old = identifiableData(size)
            let middle = size / 2
            assertDelta(
                old: old,
                new: Array(old[0..<middle]) + [ScalabilityIdentifiableRow(id: size, payload: size)] + Array(old[middle...]),
                expectedDeletions: [],
                expectedInsertions: [middle],
                expectedModifications: []
            )
        }
    }

    func testIdentableSingleDeletionBaselineDeltaScales() {
        for size in scalabilitySizes {
            let old = identifiableData(size)
            let middle = size / 2
            assertDelta(
                old: old,
                new: Array(old[0..<middle]) + Array(old[(middle + 1)...]),
                expectedDeletions: [middle],
                expectedInsertions: [],
                expectedModifications: []
            )
        }
    }

    func testIdentableSameIdPayloadModificationDeltaScales() {
        for size in scalabilitySizes {
            let old = identifiableData(size)
            let middle = size / 2
            var new = old
            new[middle] = ScalabilityIdentifiableRow(id: middle, payload: -1)
            assertDelta(
                old: old,
                new: new,
                expectedDeletions: [],
                expectedInsertions: [],
                expectedModifications: [middle]
            )
        }
    }

    func testIdentableSmallSubsetReorderDeltaScales() {
        for size in scalabilitySizes {
            let old = identifiableData(size)
            let middle = size / 2
            assertDelta(
                old: old,
                new: [old[middle]] + Array(old[0..<middle]) + Array(old[(middle + 1)...]),
                expectedDeletions: [middle],
                expectedInsertions: [0],
                expectedModifications: []
            )
        }
    }

    func testIdentableFullReversalDeltaScales() {
        for size in scalabilitySizes {
            let old = identifiableData(size)
            assertDelta(
                old: old,
                new: old.reversed(),
                expectedDeletions: Array(0..<(size - 1)),
                expectedInsertions: Array(1..<size),
                expectedModifications: []
            )
        }
    }

    // MARK: - Large duplicate multiplicity correctness

    func testPlainDuplicateMultisetReorderReplaysReproducesTarget() {
        // Heavy duplicate multiplicity through a half-rotation: exact pairing
        // must stay one-to-one FIFO and the replay must reproduce the target.
        for size in [1_000, 10_000, 100_000] {
            let old = (0..<size).map { $0 % 500 }
            let half = size / 2
            let new = Array(old[half...]) + Array(old[0..<half])

            let delta = ForEach._structuralDelta(from: old, to: new)

            assertAscendingUnique(delta.deletions, "deletions")
            assertAscendingUnique(delta.insertions, "insertions")
            assertAscendingUnique(delta.modifications, "modifications")
            XCTAssertEqual(delta.modifications, [], "plain Hashable data has no identity phase")
            XCTAssertEqual(delta.deletions.count, delta.insertions.count, "same multiset keeps balanced unmatched counts")
            assertReplayReproducesNew(
                old: old,
                new: new,
                deletions: delta.deletions,
                insertions: delta.insertions,
                modifications: delta.modifications
            )
        }
    }

    func testIdentableDuplicateIDPermutationKeepsNoModificationsAndReplaysTarget() {
        // Duplicate identities remain legal; a pure permutation of duplicate-ID
        // rows must match exactly (payloads equal) with no modification events.
        for size in [1_000, 10_000, 100_000] {
            let old = (0..<size).map { ScalabilityIdentifiableRow(id: $0 % 500, payload: $0) }
            let half = size / 2
            let new = Array(old[half...]) + Array(old[0..<half])

            let delta = ForEach._structuralDelta(from: old, to: new)

            XCTAssertEqual(delta.modifications, [], "permutations of duplicate-ID rows are exact matches")
            XCTAssertEqual(delta.deletions.count, delta.insertions.count)
            assertReplayReproducesNew(
                old: old,
                new: new,
                deletions: delta.deletions,
                insertions: delta.insertions,
                modifications: delta.modifications
            )
        }
    }

    // MARK: - Deterministic repetition at scale

    func testRepeatedRunsReturnIdenticalDeltasAtScale() {
        let size = 10_000
        let old = identifiableData(size)
        let half = size / 2
        let new = [old[half]] + Array(old[0..<half]) + Array(old[(half + 1)...])

        let first = ForEach._structuralDelta(from: old, to: new)
        let second = ForEach._structuralDelta(from: old, to: new)
        let third = ForEach._structuralDelta(from: old, to: new)

        XCTAssertEqual(first.deletions, second.deletions)
        XCTAssertEqual(first.insertions, second.insertions)
        XCTAssertEqual(first.modifications, second.modifications)
        XCTAssertEqual(first.deletions, third.deletions)
        XCTAssertEqual(first.insertions, third.insertions)
        XCTAssertEqual(first.modifications, third.modifications)
    }
}
#endif
