import Foundation

// P06 cell/owner model. Candidate-internal; no package API freeze.

package enum CellKind: String, Sendable, Equatable {
    case empty
    case head
    case continuation
}

package struct Style: Sendable, Equatable, Hashable, Comparable {
    package let fg: Int
    package let bg: Int
    package let attrs: Int

    package init(fg: Int = -1, bg: Int = -1, attrs: Int = 0) {
        self.fg = fg
        self.bg = bg
        self.attrs = attrs
    }

    package var id: String { "\(fg):\(bg):\(attrs)" }

    package static let plain = Style(fg: 7, bg: -1, attrs: 0)
    package static let red = Style(fg: 1, bg: -1, attrs: 0)
    package static let blue = Style(fg: 4, bg: -1, attrs: 0)
    package static let underline = Style(fg: 7, bg: -1, attrs: 1)

    package static func < (lhs: Style, rhs: Style) -> Bool {
        if lhs.fg != rhs.fg { return lhs.fg < rhs.fg }
        if lhs.bg != rhs.bg { return lhs.bg < rhs.bg }
        return lhs.attrs < rhs.attrs
    }
}

package struct Cell: Sendable, Equatable {
    package var kind: CellKind
    package var owner: String?
    package var payload: [Int]
    package var style: Style?
    package var z: Int?
    package var clip: String?

    package init(kind: CellKind, owner: String?, payload: [Int], style: Style?, z: Int?, clip: String?) {
        self.kind = kind
        self.owner = owner
        self.payload = payload
        self.style = style
        self.z = z
        self.clip = clip
    }

    package static let empty = Cell(kind: .empty, owner: nil, payload: [], style: nil, z: nil, clip: nil)

    package var isVisible: Bool { kind != .empty }

    /// Visible identity used for FRONT/BACK damage. Provenance (z/clip) is
    /// intentionally excluded: damage follows what a terminal would show.
    package var visual: CellVisual {
        CellVisual(kind: kind, owner: owner, payload: payload, style: style)
    }

    package func payloadString() -> String {
        payload.map { "U+" + String($0, radix: 16, uppercase: true) }.joined(separator: " ")
    }
}

package struct CellVisual: Sendable, Equatable {
    package let kind: CellKind
    package let owner: String?
    package let payload: [Int]
    package let style: Style?

    package init(kind: CellKind, owner: String?, payload: [Int], style: Style?) {
        self.kind = kind
        self.owner = owner
        self.payload = payload
        self.style = style
    }
}

package struct Coord: Sendable, Hashable, Comparable {
    package let row: Int
    package let col: Int

    package init(row: Int, col: Int) {
        self.row = row
        self.col = col
    }

    package static func < (lhs: Coord, rhs: Coord) -> Bool {
        if lhs.row != rhs.row { return lhs.row < rhs.row }
        return lhs.col < rhs.col
    }
}

package struct Rect: Sendable, Equatable {
    package var col: Int
    package var row: Int
    package var width: Int
    package var height: Int

    package init(_ col: Int, _ row: Int, _ width: Int, _ height: Int) {
        self.col = col
        self.row = row
        self.width = width
        self.height = height
    }

    package var normalized: Rect { Rect(col, row, max(0, width), max(0, height)) }

    package var isEmpty: Bool { normalized.width == 0 || normalized.height == 0 }

    package func contains(col c: Int, row r: Int) -> Bool {
        let n = normalized
        return c >= n.col && c < n.col + n.width && r >= n.row && r < n.row + n.height
    }

    package func contains(_ coord: Coord) -> Bool { contains(col: coord.col, row: coord.row) }

    package func intersection(_ other: Rect) -> Rect {
        let a = normalized
        let b = other.normalized
        let c0 = max(a.col, b.col)
        let r0 = max(a.row, b.row)
        let c1 = min(a.col + a.width, b.col + b.width)
        let r1 = min(a.row + a.height, b.row + b.height)
        return Rect(c0, r0, max(0, c1 - c0), max(0, r1 - r0))
    }

    package var id: String { "\(col),\(row),\(width)x\(height)" }
}

package struct Viewport: Sendable, Equatable {
    package let cols: Int
    package let rows: Int

    package init(cols: Int, rows: Int) {
        self.cols = max(0, cols)
        self.rows = max(0, rows)
    }

    package var bounds: Rect { Rect(0, 0, cols, rows) }
}

package struct ClipSpec: Sendable, Equatable {
    package let id: String
    package let rect: Rect

    package init(id: String, rect: Rect) {
        self.id = id
        self.rect = rect
    }
}

package struct ClipContext: Sendable, Equatable {
    package let rect: Rect
    package let chain: [String]

    package init(rect: Rect, chain: [String]) {
        self.rect = rect
        self.chain = chain
    }

    package var label: String { chain.joined(separator: "+") }
    package var isVisible: Bool { !rect.isEmpty }
}

package struct SceneObject: Sendable, Equatable {
    package let id: String
    package let z: Int
    package let rect: Rect
    package let clips: [ClipSpec]
    package let style: Style
    package let text: [Int]

    package init(id: String, z: Int = 0, rect: Rect, clips: [ClipSpec] = [], style: Style = .plain, text: [Int]) {
        self.id = id
        self.z = z
        self.rect = rect
        self.clips = clips
        self.style = style
        self.text = text
    }
}

package struct Fixture: Sendable, Equatable {
    package let id: String
    package let viewport: Viewport
    package let frames: [[SceneObject]]

    package init(id: String, viewport: Viewport, frames: [[SceneObject]]) {
        self.id = id
        self.viewport = viewport
        self.frames = frames
    }
}

package enum SafeText {
    package static func isControlScalar(_ scalar: Int) -> Bool {
        (0...0x1F).contains(scalar) || (0x7F...0x9F).contains(scalar)
    }

    package static func isInvalidScalar(_ scalar: Int) -> Bool {
        scalar < 0 || scalar > 0x10FFFF || (0xD800...0xDFFF).contains(scalar)
    }

    /// Defense in depth: P03 already replaces raw controls at placement time.
    /// The encoder boundary sanitizes again so payload can never carry a control
    /// scalar into renderer byte output.
    package static func sanitize(_ scalars: [Int]) -> [Int] {
        scalars.map { isControlScalar($0) || isInvalidScalar($0) ? 0xFFFD : $0 }
    }

    package static func string(_ scalars: [Int]) -> String {
        scalars.compactMap { UnicodeScalar($0) }.map { String($0) }.joined()
    }
}
