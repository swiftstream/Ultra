// Backend-neutral, package-internal collection structural-delta substrate.
//
// Frozen authority: FOREACH_SCALABLE_DELTA_PLAN_V1_FROZEN.md (Sol audit CLEAN,
// PRIMARY accepted) via GLM_WS1_POWER_WAVE_AUTHORITY.md sections 3/4.
//
// Semantics (frozen, do not redesign):
// - Phase A: exact Hashable occurrence matching through `AnyHashable` buckets,
//   expected O(n); each new occurrence index bucket is stored ascending and
//   consumed by an integer cursor (never `removeFirst()`), so duplicate equal
//   values stay one-to-one FIFO and real Hashable equality controls pairing.
// - Phase B: same-identity changed-payload matching, only after exact
//   matching, only over unmatched values, FIFO by identity buckets consumed
//   through cursors. Identity is supplied by the caller; this substrate never
//   references AnyIdentable, UI, or backend types.
// - Baseline delta: unmatched old -> deletions, unmatched new -> insertions,
//   same-identity-modified new -> modifications; deterministic ascending
//   indexes.
// - Reorder: matched pairs ordered by old index; if projected new indexes are
//   strictly increasing the baseline delta is returned as-is; otherwise the
//   canonical O(n log n) minimal-tail patience LIS stabilizes exact-equality
//   pairs. Same-identity-modified pairs always become delete+insert pairs.

// MARK: - Occurrence matching

/// Kind of a matched old/new occurrence pair.
package enum _CollectionMatchKind {
    case exact
    case sameIdentityModified
}

package struct _CollectionMatchedPair {
    package let oldIndex: Int
    package let newIndex: Int
    package let kind: _CollectionMatchKind

    package init(oldIndex: Int, newIndex: Int, kind: _CollectionMatchKind) {
        self.oldIndex = oldIndex
        self.newIndex = newIndex
        self.kind = kind
    }
}

package struct _CollectionOccurrenceMatch {
    /// Exact pairs in old-index discovery order, followed by
    /// same-identity-modified pairs in new-index discovery order.
    package let pairs: [_CollectionMatchedPair]
    /// Unmatched old indexes, ascending (deletions baseline).
    package let unmatchedOldIndexes: [Int]
    /// Unmatched new indexes, ascending (insertions baseline).
    package let unmatchedNewIndexes: [Int]
}

/// Occurrence bucket that stores indexes ascending and consumes them FIFO by
/// an integer cursor; popping is O(1) amortized and never uses `removeFirst()`.
private struct _CollectionOccurrenceBucket {
    private var indexes: [Int] = []
    private var cursor: Int = 0

    mutating func append(_ index: Int) {
        indexes.append(index)
    }

    mutating func takeNext() -> Int? {
        guard cursor < indexes.count else { return nil }
        defer { cursor += 1 }
        return indexes[cursor]
    }
}

/// Canonical occurrence matcher shared by ordinary ForEach reconciliation and
/// ordinary `Array.difference`.
///
/// Exact keys are normalized through `AnyHashable` so cross-type old/new
/// arrays keep their established equality semantics (equal values share one
/// bucket; colliding-but-unequal hashes never match). Identity extractors are
/// optional and caller-supplied; values without identity never participate in
/// the same-identity phase.
package func _collectionOccurrenceMatch<Old, New>(
    old: [Old],
    new: [New],
    exactKeyOfOld: (Old) -> AnyHashable,
    exactKeyOfNew: (New) -> AnyHashable,
    identityOfOld: ((Old) -> AnyHashable?)?,
    identityOfNew: ((New) -> AnyHashable?)?
) -> _CollectionOccurrenceMatch {
    var matchedOld = [Bool](repeating: false, count: old.count)
    var matchedNew = [Bool](repeating: false, count: new.count)
    var pairs: [_CollectionMatchedPair] = []
    pairs.reserveCapacity(min(old.count, new.count))

    // Phase A: exact equality occurrence matching (old ascending, earliest
    // unused equal new occurrence wins).
    var newBuckets: [AnyHashable: _CollectionOccurrenceBucket] = [:]
    newBuckets.reserveCapacity(new.count)
    for newIndex in new.indices {
        newBuckets[exactKeyOfNew(new[newIndex]), default: _CollectionOccurrenceBucket()].append(newIndex)
    }

    for oldIndex in old.indices {
        let key = exactKeyOfOld(old[oldIndex])
        guard var bucket = newBuckets[key], let newIndex = bucket.takeNext() else { continue }
        newBuckets[key] = bucket
        matchedOld[oldIndex] = true
        matchedNew[newIndex] = true
        pairs.append(_CollectionMatchedPair(oldIndex: oldIndex, newIndex: newIndex, kind: .exact))
    }

    // Phase B: same-identity changed-payload matching over unmatched values
    // only. Unmatched old indexes are bucketed by identity in old-index
    // order; unmatched new indexes are visited ascending; FIFO cursor
    // consumption keeps duplicate identities deterministic.
    if let identityOfOld, let identityOfNew {
        var identityBuckets: [AnyHashable: _CollectionOccurrenceBucket] = [:]
        for oldIndex in old.indices where !matchedOld[oldIndex] {
            if let identity = identityOfOld(old[oldIndex]) {
                identityBuckets[identity, default: _CollectionOccurrenceBucket()].append(oldIndex)
            }
        }

        for newIndex in new.indices where !matchedNew[newIndex] {
            guard let identity = identityOfNew(new[newIndex]),
                  var bucket = identityBuckets[identity],
                  let oldIndex = bucket.takeNext() else { continue }
            identityBuckets[identity] = bucket
            matchedOld[oldIndex] = true
            matchedNew[newIndex] = true
            pairs.append(_CollectionMatchedPair(oldIndex: oldIndex, newIndex: newIndex, kind: .sameIdentityModified))
        }
    }

    var unmatchedOldIndexes: [Int] = []
    unmatchedOldIndexes.reserveCapacity(old.count)
    for oldIndex in old.indices where !matchedOld[oldIndex] {
        unmatchedOldIndexes.append(oldIndex)
    }

    var unmatchedNewIndexes: [Int] = []
    unmatchedNewIndexes.reserveCapacity(new.count)
    for newIndex in new.indices where !matchedNew[newIndex] {
        unmatchedNewIndexes.append(newIndex)
    }

    return _CollectionOccurrenceMatch(
        pairs: pairs,
        unmatchedOldIndexes: unmatchedOldIndexes,
        unmatchedNewIndexes: unmatchedNewIndexes
    )
}

// MARK: - Structural delta

package struct _CollectionStructuralDelta {
    package let deletions: [Int]
    package let insertions: [Int]
    package let modifications: [Int]

    package init(deletions: [Int], insertions: [Int], modifications: [Int]) {
        self.deletions = deletions
        self.insertions = insertions
        self.modifications = modifications
    }
}

/// Same-type structural reconciliation used by ordinary ForEach: occurrence
/// matching, baseline delta, reorder detection, and canonical LIS
/// stabilization. Expected O(n) matching with an O(n log n) worst relevant
/// phase (pair ordering / LIS / final index sorting).
package func _collectionStructuralDelta<Value: Hashable>(
    old: [Value],
    new: [Value],
    identity: ((Value) -> AnyHashable?)?
) -> _CollectionStructuralDelta {
    let match = _collectionOccurrenceMatch(
        old: old,
        new: new,
        exactKeyOfOld: { AnyHashable($0) },
        exactKeyOfNew: { AnyHashable($0) },
        identityOfOld: identity,
        identityOfNew: identity
    )

    var deletions = Set(match.unmatchedOldIndexes)
    var insertions = Set(match.unmatchedNewIndexes)
    var modifications = Set(
        match.pairs.lazy
            .filter { $0.kind == .sameIdentityModified }
            .map(\.newIndex)
    )

    let orderedPairs = match.pairs.sorted { $0.oldIndex < $1.oldIndex }
    let projectedNewIndexes = orderedPairs.map(\.newIndex)

    var hasRelativeReorder = false
    if projectedNewIndexes.count > 1 {
        for index in 1..<projectedNewIndexes.count
        where projectedNewIndexes[index] < projectedNewIndexes[index - 1] {
            hasRelativeReorder = true
            break
        }
    }

    guard hasRelativeReorder else {
        return _CollectionStructuralDelta(
            deletions: deletions.sorted(),
            insertions: insertions.sorted(),
            modifications: modifications.sorted()
        )
    }

    // During a reorder a same-identity-modified pair keeps its structural
    // replacement behavior: old index becomes deletion, new index becomes
    // insertion, and the modification at that new index is removed.
    for pair in orderedPairs where pair.kind == .sameIdentityModified {
        deletions.insert(pair.oldIndex)
        insertions.insert(pair.newIndex)
        modifications.remove(pair.newIndex)
    }

    // Only exact-equality pairs are eligible for stable retention.
    let exactPairs = orderedPairs.filter { $0.kind == .exact }
    let stablePositions = Set(_collectionCanonicalLISPositions(exactPairs.map(\.newIndex)))
    for (position, pair) in exactPairs.enumerated() where !stablePositions.contains(position) {
        deletions.insert(pair.oldIndex)
        insertions.insert(pair.newIndex)
    }

    return _CollectionStructuralDelta(
        deletions: deletions.sorted(),
        insertions: insertions.sorted(),
        modifications: modifications.sorted()
    )
}

// MARK: - Canonical LIS

/// Strictly lower bound (first index whose value is not smaller) in an
/// ascending `values` prefix array; O(log n).
private func _collectionLowerBound(in values: [Int], for value: Int) -> Int {
    var low = 0
    var high = values.count
    while low < high {
        let middle = (low + high) / 2
        if values[middle] < value {
            low = middle + 1
        } else {
            high = middle
        }
    }
    return low
}

/// Canonical strictly-increasing longest increasing subsequence positions.
///
/// Standard minimal-tail patience algorithm: process `values` positions in
/// ascending order, binary-search (`lowerBound`) into the current tails,
/// replace a tail only when the candidate is smaller, record the tail of
/// length-1 as the predecessor at processing time, and reconstruct by the
/// predecessor chain from the final maximum-length tail. O(n log n) time and
/// O(n) space; no quadratic DP and no quadratic reconstruction.
package func _collectionCanonicalLISPositions(_ values: [Int]) -> [Int] {
    guard !values.isEmpty else { return [] }

    var tailValues: [Int] = []
    var tailPositions: [Int] = []
    tailValues.reserveCapacity(values.count)
    tailPositions.reserveCapacity(values.count)
    var predecessors = [Int](repeating: -1, count: values.count)

    for position in values.indices {
        let value = values[position]
        let tailSlot = _collectionLowerBound(in: tailValues, for: value)
        if tailSlot > 0 {
            predecessors[position] = tailPositions[tailSlot - 1]
        }
        if tailSlot == tailValues.count {
            tailValues.append(value)
            tailPositions.append(position)
        } else {
            tailValues[tailSlot] = value
            tailPositions[tailSlot] = position
        }
    }

    var chain: [Int] = []
    var position = tailPositions[tailPositions.count - 1]
    while position >= 0 {
        chain.append(position)
        position = predecessors[position]
    }
    return chain.reversed()
}
