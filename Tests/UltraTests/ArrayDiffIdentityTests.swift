#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

private struct CollidingValue: Hashable {
    let id: Int

    static func == (lhs: CollidingValue, rhs: CollidingValue) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }
}

private struct CollidingId: Hashable {
    let rawValue: Int

    static func == (lhs: CollidingId, rhs: CollidingId) -> Bool {
        lhs.rawValue == rhs.rawValue
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }
}

private struct IdentifiedItem: Identable {
    typealias Id = CollidingId

    let id: CollidingId
    let title: String

    static var idKey: IdKey { \.id }

    static func == (lhs: IdentifiedItem, rhs: IdentifiedItem) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title
    }
}

final class ArrayDiffIdentityTests: XCTestCase {

    func testPlainHashableValuesWithCollidingHashAreNotCommon() {
        let old = [CollidingValue(id: 1)]
        let new = [CollidingValue(id: 2)]
        let diff = old.difference(new)

        XCTAssertTrue(diff.common.isEmpty)
        XCTAssertEqual(diff.removed.count, 1)
        XCTAssertEqual(diff.removed.first?.index, 0)
        XCTAssertEqual(diff.removed.first?.value.id, 1)
        XCTAssertEqual(diff.inserted.count, 1)
        XCTAssertEqual(diff.inserted.first?.index, 0)
        XCTAssertEqual(diff.inserted.first?.value.id, 2)
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testRemovedInsertedIndexesRemainCorrectUnderHashCollisions() {
        let old = [
            CollidingValue(id: 1),
            CollidingValue(id: 2),
            CollidingValue(id: 3),
        ]
        let new = [
            CollidingValue(id: 2),
            CollidingValue(id: 4),
        ]
        let diff = old.difference(new)

        XCTAssertEqual(diff.common.count, 1)
        XCTAssertEqual(diff.common.first?.old.id, 2)
        XCTAssertEqual(diff.common.first?.new.id, 2)

        let removedIndexes = diff.removed.map { $0.index }.sorted()
        XCTAssertEqual(removedIndexes, [0, 2])

        let insertedIndexes = diff.inserted.map { $0.index }.sorted()
        XCTAssertEqual(insertedIndexes, [1])

        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testIdentableValuesWithSameIdAndChangedPayloadReportAsModified() {
        let old = [IdentifiedItem(id: .init(rawValue: 1), title: "Old")]
        let new = [IdentifiedItem(id: .init(rawValue: 1), title: "New")]
        let diff = old.difference(new)

        XCTAssertTrue(diff.common.isEmpty)
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertTrue(diff.inserted.isEmpty)
        XCTAssertEqual(diff.modified.count, 1)
        XCTAssertEqual(diff.modified.first?.index, 0)
        XCTAssertEqual(diff.modified.first?.value.title, "New")
    }

    func testIdentableValuesWithDifferentIDsAndCollidingHashAreNotModified() {
        let old = [IdentifiedItem(id: .init(rawValue: 1), title: "A")]
        let new = [IdentifiedItem(id: .init(rawValue: 2), title: "A")]
        let diff = old.difference(new)

        XCTAssertTrue(diff.common.isEmpty)
        XCTAssertEqual(diff.removed.count, 1)
        XCTAssertEqual(diff.removed.first?.index, 0)
        XCTAssertEqual(diff.inserted.count, 1)
        XCTAssertEqual(diff.inserted.first?.index, 0)
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testIdentableExistentialUsesIdKeyIdentValueNotIdentHashFallback() {
        let item = IdentifiedItem(id: .init(rawValue: 42), title: "A")
        let any: AnyIdentable = item

        XCTAssertEqual(any.identValue(), AnyHashable(CollidingId(rawValue: 42)))
        XCTAssertNotEqual(any.identValue(), AnyHashable(any.identHash()))
    }

    func testLegacyHashCompareOverloadStillUsesProvidedIntCompare() {
        let old = [CollidingValue(id: 1)]
        let new = [CollidingValue(id: 2)]
        let diff = old.difference(old, new, with: ==)

        XCTAssertEqual(diff.common.count, 1)
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertTrue(diff.inserted.isEmpty)
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testSimpleHashableDiffBehaviorRemainsCompatible() {
        let old = [1, 2, 3]
        let new = [2, 3, 4]
        let diff = old.difference(new)

        XCTAssertEqual(diff.common.count, 2)
        XCTAssertEqual(diff.removed.count, 1)
        XCTAssertEqual(diff.removed.first?.index, 0)
        XCTAssertEqual(diff.inserted.count, 1)
        XCTAssertEqual(diff.inserted.first?.index, 2)
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testDuplicatePlainHashableValuesMatchOneToOne() {
        let old = [
            CollidingValue(id: 1),
            CollidingValue(id: 1),
        ]
        let new = [
            CollidingValue(id: 1),
            CollidingValue(id: 1),
        ]
        let diff = old.difference(new)

        XCTAssertEqual(diff.common.count, 2)
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertTrue(diff.inserted.isEmpty)
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testDuplicatePlainHashableValuesPreserveUnmatchedMultiplicity() {
        let old = [
            CollidingValue(id: 1),
            CollidingValue(id: 1),
            CollidingValue(id: 2),
        ]
        let new = [
            CollidingValue(id: 1),
        ]
        let diff = old.difference(new)

        XCTAssertEqual(diff.common.count, 1)
        let removedIndexes = diff.removed.map { $0.index }.sorted()
        XCTAssertEqual(removedIndexes, [1, 2])
        XCTAssertTrue(diff.inserted.isEmpty)
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testDuplicateIdentableModificationsMatchOneToOne() {
        let old = [
            IdentifiedItem(id: .init(rawValue: 1), title: "Old A"),
            IdentifiedItem(id: .init(rawValue: 1), title: "Old B"),
        ]
        let new = [
            IdentifiedItem(id: .init(rawValue: 1), title: "New A"),
            IdentifiedItem(id: .init(rawValue: 1), title: "New B"),
        ]
        let diff = old.difference(new)

        XCTAssertTrue(diff.common.isEmpty)
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertTrue(diff.inserted.isEmpty)
        XCTAssertEqual(diff.modified.count, 2)
        let modifiedIndexes = diff.modified.map { $0.index }.sorted()
        XCTAssertEqual(modifiedIndexes, [0, 1])
    }

    // MARK: - WS1 FOREACH_SCALABLE_DELTA - ordinary cross-type preservation
    // (behavior recorded from the frozen preimage benchmark harness; not guessed)

    func testWS1CrossTypeIntVsDoubleRecordedBehaviorPreserved() {
        let diff = [1, 2, 3].difference([2.0, 3.0, 4.0])

        XCTAssertEqual(diff.common.count, 2)
        XCTAssertEqual(diff.removed.map { $0.index }.sorted(), [0])
        XCTAssertEqual(diff.inserted.map { $0.index }.sorted(), [2])
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testWS1CrossTypeIntVsUIntRecordedBehaviorPreserved() {
        let diff = [1, 2, 3].difference([2 as UInt, 3 as UInt, 4 as UInt])

        XCTAssertEqual(diff.common.count, 2)
        XCTAssertEqual(diff.removed.map { $0.index }.sorted(), [0])
        XCTAssertEqual(diff.inserted.map { $0.index }.sorted(), [2])
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testWS1CrossTypeSameTypeNumericBehaviorPreserved() {
        let diff = [1, 2, 3].difference([2, 3, 4])

        XCTAssertEqual(diff.common.count, 2)
        XCTAssertEqual(diff.removed.map { $0.index }.sorted(), [0])
        XCTAssertEqual(diff.inserted.map { $0.index }.sorted(), [2])
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testWS1CrossTypeIdenticalIntsRemainAllCommon() {
        let diff = [1, 2, 3].difference([1, 2, 3])

        XCTAssertEqual(diff.common.count, 3)
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertTrue(diff.inserted.isEmpty)
        XCTAssertTrue(diff.modified.isEmpty)
    }

    func testWS1ExactEqualityWinsBeforeIdentityModificationInOrdinaryDifference() {
        let old = [
            IdentifiedItem(id: .init(rawValue: 1), title: "a"),
            IdentifiedItem(id: .init(rawValue: 1), title: "b"),
        ]
        let new = [
            IdentifiedItem(id: .init(rawValue: 1), title: "c"),
            IdentifiedItem(id: .init(rawValue: 1), title: "a"),
        ]
        let diff = old.difference(new)

        // Exact equality pairs old "a" with new "a"; the remaining duplicate ID
        // pairs FIFO as a same-identity modification. Ordinary difference has
        // no reorder stabilization, so it stays a modification (never a
        // structural delete+insert pair).
        XCTAssertEqual(diff.common.count, 1)
        XCTAssertEqual(diff.common.first?.old.title, "a")
        XCTAssertEqual(diff.common.first?.new.title, "a")
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertTrue(diff.inserted.isEmpty)
        XCTAssertEqual(diff.modified.map { $0.index }, [0])
        XCTAssertEqual(diff.modified.first?.value.title, "c")
    }

    func testWS1DuplicateIdentableModificationsPairFIFOInNewOrder() {
        let old = [
            IdentifiedItem(id: .init(rawValue: 1), title: "Old A"),
            IdentifiedItem(id: .init(rawValue: 1), title: "Old B"),
        ]
        let new = [
            IdentifiedItem(id: .init(rawValue: 1), title: "New A"),
            IdentifiedItem(id: .init(rawValue: 1), title: "New B"),
        ]
        let diff = old.difference(new)

        XCTAssertEqual(diff.modified.map { $0.index }, [0, 1], "modified entries stay in new-index order")
        XCTAssertEqual(diff.modified.map { $0.value.title }, ["New A", "New B"], "FIFO identity pairing is deterministic")
        XCTAssertTrue(diff.removed.isEmpty)
        XCTAssertTrue(diff.inserted.isEmpty)
    }
}
#endif
