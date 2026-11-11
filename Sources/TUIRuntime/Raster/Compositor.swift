import Foundation

// Layer-aware, recomposable P06 compositor.
//
// Accepted P03 placement happens first (including its placement-time one-cell
// U+FFFD fallback). After that owners are accepted in DESCENDING stable
// priority: higher z first, and for equal z the later declared/placed object
// wins. A narrow owner claims its cell only while that cell is still free; a
// two-cell wide owner is an INDIVISIBLE compositing primitive that claims both
// cells atomically or is suppressed and claims neither. Because a suppressed
// owner is simply absent from the accepted set, it can never ghost-occlude a
// lower owner; lower layers are accepted from the remaining free cells. Final
// cells and hits are materialized only from accepted visible owners.

package enum WideStatus: String, Sendable, Equatable {
    case notWide = "NOT_WIDE"
    case valid = "VALID"
    case suppressed = "SUPPRESSED_PARTIAL_VISIBILITY"
}

package struct OwnerDecision: Sendable, Equatable {
    package let objectID: String
    package let objectIndex: Int
    package let z: Int
    package let row: Int
    package let col: Int
    package let widthCells: Int
    package let clipLabel: String
    package let insideClip: Bool
    package var occluded: Bool

    package init(objectID: String, objectIndex: Int, z: Int, row: Int, col: Int, widthCells: Int, clipLabel: String, insideClip: Bool, occluded: Bool) {
        self.objectID = objectID
        self.objectIndex = objectIndex
        self.z = z
        self.row = row
        self.col = col
        self.widthCells = widthCells
        self.clipLabel = clipLabel
        self.insideClip = insideClip
        self.occluded = occluded
    }

    package var status: WideStatus {
        if widthCells == 2 {
            return (insideClip && !occluded) ? .valid : .suppressed
        }
        return .notWide
    }

    /// Wide owners are visible only when compositing-valid. Single owners are
    /// visible only when their cell survives the effective clip and no accepted
    /// higher contribution owns that cell.
    package var visible: Bool {
        if widthCells == 2 { return status == .valid }
        return insideClip && !occluded
    }

    package static func rank(z: Int, objectIndex: Int) -> (Int, Int) { (z, objectIndex) }
}

package struct Composition: Sendable {
    package let viewport: Viewport
    package let cells: [[Cell]]
    package let hits: [[String?]]
    package let placements: [ObjectPlacement]
    package let decisions: [OwnerDecision]

    package init(viewport: Viewport, cells: [[Cell]], hits: [[String?]], placements: [ObjectPlacement], decisions: [OwnerDecision]) {
        self.viewport = viewport
        self.cells = cells
        self.hits = hits
        self.placements = placements
        self.decisions = decisions
    }

    package func hit(row: Int, col: Int) -> String? {
        guard row >= 0, row < hits.count, col >= 0, col < hits[row].count else { return nil }
        return hits[row][col]
    }

    package var visibleCellCount: Int {
        cells.reduce(0) { partial, row in partial + row.filter(\.isVisible).count }
    }

    package var decisionsByObject: [Int: [OwnerDecision]] {
        Dictionary(grouping: decisions, by: \.objectIndex)
    }
}

private struct ActiveOwner {
    let owner: OwnerPlacement
    let decisionIndex: Int
}

package enum P06Compositor {
    package static func compose(objects: [SceneObject], viewport: Viewport, service: WidthService) -> Composition {
        let placements = P06Placement.placeAll(objects, viewport: viewport, service: service)

        var decisions: [OwnerDecision] = []
        var active: [ActiveOwner] = []

        for placement in placements {
            for owner in placement.owners {
                let inside = owner.cells.allSatisfy { placement.clip.rect.contains(col: $0.col, row: $0.row) }
                let decision = OwnerDecision(objectID: owner.objectID, objectIndex: owner.objectIndex, z: owner.z,
                                             row: owner.head.row, col: owner.head.col, widthCells: owner.cells.count,
                                             clipLabel: placement.clip.label, insideClip: inside, occluded: false)
                decisions.append(decision)
                if inside {
                    active.append(ActiveOwner(owner: owner, decisionIndex: decisions.count - 1))
                }
            }
        }

        // Descending accepted priority. Higher z first; for equal z the later
        // declared/placed contribution wins, preserving the accepted stable
        // equal-z rule. Owners of the same object never overlap cells, so the
        // enumeration tie-break is only a deterministic total order.
        let priority = active.indices.sorted { lhs, rhs in
            let left = OwnerDecision.rank(z: active[lhs].owner.z, objectIndex: active[lhs].owner.objectIndex)
            let right = OwnerDecision.rank(z: active[rhs].owner.z, objectIndex: active[rhs].owner.objectIndex)
            if left.0 != right.0 { return left.0 > right.0 }
            if left.1 != right.1 { return left.1 > right.1 }
            return lhs > rhs
        }

        var accepted = Set<Int>()
        var occupied: [Coord: Int] = [:]
        for index in priority {
            let owner = active[index].owner
            let coords = owner.cells.map { Coord(row: $0.row, col: $0.col) }
            let available = coords.allSatisfy { coord in
                coord.row >= 0 && coord.row < viewport.rows
                    && coord.col >= 0 && coord.col < viewport.cols
                    && occupied[coord] == nil
            }
            if available {
                for coord in coords { occupied[coord] = index }
                accepted.insert(index)
            } else {
                // A narrow cell hidden by a higher accepted owner and a wide
                // pair with either cell taken both claim nothing.
                decisions[active[index].decisionIndex].occluded = true
            }
        }

        var grid = Array(repeating: Array(repeating: Cell.empty, count: viewport.cols), count: viewport.rows)
        for index in priority where accepted.contains(index) {
            let owner = active[index].owner
            for placedCell in owner.cells {
                switch placedCell.kind {
                case .head:
                    grid[placedCell.row][placedCell.col] = Cell(kind: .head, owner: owner.objectID, payload: placedCell.payload,
                                                                style: owner.style, z: owner.z, clip: owner.clipLabel)
                case .continuation:
                    grid[placedCell.row][placedCell.col] = Cell(kind: .continuation, owner: owner.objectID, payload: [],
                                                                style: owner.style, z: owner.z, clip: owner.clipLabel)
                case .empty:
                    break
                }
            }
        }

        var hits = Array(repeating: Array(repeating: String?.none, count: viewport.cols), count: viewport.rows)
        for row in 0..<viewport.rows {
            for col in 0..<viewport.cols {
                let cell = grid[row][col]
                if cell.kind == .head || cell.kind == .continuation {
                    hits[row][col] = cell.owner
                }
            }
        }

        return Composition(viewport: viewport, cells: grid, hits: hits, placements: placements, decisions: decisions)
    }

    /// Invariant guard used by tests/evidence: a continuation without a visible
    /// head of the same owner is an orphan and must never escape composition.
    package static func orphanContinuations(_ composition: Composition) -> [Coord] {
        var orphans: [Coord] = []
        let cells = composition.cells
        guard !cells.isEmpty else { return [] }
        for row in cells.indices {
            for col in cells[row].indices {
                let cell = cells[row][col]
                guard cell.kind == .continuation, let owner = cell.owner else { continue }
                let headCol = col - 1
                let hasHead = headCol >= 0 && headCol < cells[row].count
                    && cells[row][headCol].kind == .head && cells[row][headCol].owner == owner
                if !hasHead { orphans.append(Coord(row: row, col: col)) }
            }
        }
        return orphans
    }
}

package struct ChangedRun: Sendable, Equatable {
    package let row: Int
    package let start: Int
    package let count: Int
    package let epoch: Int
    package let cells: [Cell]

    package init(row: Int, start: Int, count: Int, epoch: Int, cells: [Cell]) {
        self.row = row
        self.start = start
        self.count = count
        self.epoch = epoch
        self.cells = cells
    }
}

package enum ChangedRuns {
    package static func build(damage: [Coord], cells: [[Cell]], epoch: Int) -> [ChangedRun] {
        guard !damage.isEmpty else { return [] }
        let grouped = Dictionary(grouping: damage, by: \.row)
        var runs: [ChangedRun] = []
        for row in grouped.keys.sorted() {
            let columns = grouped[row]!.map(\.col).sorted()
            var start: Int?
            var previous = Int.min
            for column in columns {
                if start != nil, column == previous + 1 {
                    previous = column
                    continue
                }
                if let currentStart = start {
                    runs.append(makeRun(row: row, start: currentStart, end: previous, cells: cells, epoch: epoch))
                }
                start = column
                previous = column
            }
            if let currentStart = start {
                runs.append(makeRun(row: row, start: currentStart, end: previous, cells: cells, epoch: epoch))
            }
        }
        return runs
    }

    private static func makeRun(row: Int, start: Int, end: Int, cells: [[Cell]], epoch: Int) -> ChangedRun {
        var slice: [Cell] = []
        if row >= 0, row < cells.count {
            for column in start...end {
                if column >= 0, column < cells[row].count {
                    slice.append(cells[row][column])
                }
            }
        }
        return ChangedRun(row: row, start: start, count: end - start + 1, epoch: epoch, cells: slice)
    }
}

package struct GeometryDelta: Sendable, Equatable {
    package let added: [Coord]
    package let removed: [Coord]

    package init(added: [Coord], removed: [Coord]) {
        self.added = added
        self.removed = removed
    }

    package var isEmpty: Bool { added.isEmpty && removed.isEmpty }
}

package struct FrameResult: Sendable {
    package let epoch: Int
    package let viewport: Viewport
    package let cells: [[Cell]]
    package let damage: [Coord]
    package let runs: [ChangedRun]

    package init(epoch: Int, viewport: Viewport, cells: [[Cell]], damage: [Coord], runs: [ChangedRun]) {
        self.epoch = epoch
        self.viewport = viewport
        self.cells = cells
        self.damage = damage
        self.runs = runs
    }

    package func hit(row: Int, col: Int) -> String? {
        guard row >= 0, row < cells.count, col >= 0, col < cells[row].count else { return nil }
        let cell = cells[row][col]
        return (cell.kind == .head || cell.kind == .continuation) ? cell.owner : nil
    }
}

package final class RasterSurface {
    package private(set) var cols: Int
    package private(set) var rows: Int
    package private(set) var front: [[Cell]]
    package private(set) var epoch: Int

    package init(viewport: Viewport) {
        cols = viewport.cols
        rows = viewport.rows
        epoch = 0
        front = Array(repeating: Array(repeating: Cell.empty, count: cols), count: rows)
    }

    @discardableResult
    package func resize(to viewport: Viewport) -> GeometryDelta {
        let newCols = viewport.cols
        let newRows = viewport.rows
        var added: [Coord] = []
        var removed: [Coord] = []
        for row in 0..<max(rows, newRows) {
            for col in 0..<max(cols, newCols) {
                let existed = row < rows && col < cols
                let exists = row < newRows && col < newCols
                if exists && !existed { added.append(Coord(row: row, col: col)) }
                if existed && !exists { removed.append(Coord(row: row, col: col)) }
            }
        }
        var grid = Array(repeating: Array(repeating: Cell.empty, count: newCols), count: newRows)
        for row in 0..<min(rows, newRows) {
            for col in 0..<min(cols, newCols) {
                grid[row][col] = front[row][col]
            }
        }
        front = grid
        cols = newCols
        rows = newRows
        return GeometryDelta(added: added.sorted(), removed: removed.sorted())
    }

    package func commit(_ composition: Composition) -> FrameResult {
        epoch += 1
        let back = composition.cells
        var damage: [Coord] = []
        for row in 0..<min(rows, back.count) {
            for col in 0..<min(cols, back[row].count) {
                if front[row][col].visual != back[row][col].visual {
                    damage.append(Coord(row: row, col: col))
                }
            }
        }
        let runs = ChangedRuns.build(damage: damage, cells: back, epoch: epoch)
        front = back
        return FrameResult(epoch: epoch, viewport: Viewport(cols: cols, rows: rows), cells: back, damage: damage, runs: runs)
    }
}
