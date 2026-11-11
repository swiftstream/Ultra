import Foundation

// P03 placement is consumed, not reimplemented. P06 only runs the accepted
// service over already-solved integer rectangles and records the owners that
// P03 placed (including the accepted placement-time one-cell U+FFFD fallback).

package struct PlacedCell: Sendable, Equatable {
    package let objectID: String
    package let objectIndex: Int
    package let z: Int
    package let style: Style
    package let row: Int
    package let col: Int
    package let kind: CellKind
    package let payload: [Int]
    package let clipLabel: String

    package init(objectID: String, objectIndex: Int, z: Int, style: Style, row: Int, col: Int, kind: CellKind, payload: [Int], clipLabel: String) {
        self.objectID = objectID
        self.objectIndex = objectIndex
        self.z = z
        self.style = style
        self.row = row
        self.col = col
        self.kind = kind
        self.payload = payload
        self.clipLabel = clipLabel
    }
}

package struct OwnerPlacement: Sendable, Equatable {
    package let objectID: String
    package let objectIndex: Int
    package let z: Int
    package let style: Style
    package let clipLabel: String
    package let head: PlacedCell
    package let continuation: PlacedCell?

    package init(objectID: String, objectIndex: Int, z: Int, style: Style, clipLabel: String, head: PlacedCell, continuation: PlacedCell?) {
        self.objectID = objectID
        self.objectIndex = objectIndex
        self.z = z
        self.style = style
        self.clipLabel = clipLabel
        self.head = head
        self.continuation = continuation
    }

    package var isWide: Bool { continuation != nil }

    package var cells: [PlacedCell] {
        if let continuation { return [head, continuation] }
        return [head]
    }

    package var headPayload: [Int] { head.payload }
}

package struct ObjectPlacement: Sendable, Equatable {
    package let objectID: String
    package let objectIndex: Int
    package let z: Int
    package let normalizedRect: Rect
    package let clip: ClipContext
    package let owners: [OwnerPlacement]

    package init(objectID: String, objectIndex: Int, z: Int, normalizedRect: Rect, clip: ClipContext, owners: [OwnerPlacement]) {
        self.objectID = objectID
        self.objectIndex = objectIndex
        self.z = z
        self.normalizedRect = normalizedRect
        self.clip = clip
        self.owners = owners
    }
}

package enum P06Placement {
    package static func effectiveClip(for object: SceneObject, viewport: Viewport) -> ClipContext {
        var rect = viewport.bounds
        var chain = ["viewport"]
        for clip in object.clips {
            rect = rect.intersection(clip.rect)
            chain.append(clip.id)
        }
        return ClipContext(rect: rect, chain: chain)
    }

    package static func place(_ object: SceneObject, objectIndex: Int, viewport: Viewport, service: WidthService) -> ObjectPlacement {
        let rect = object.rect.normalized
        let clip = effectiveClip(for: object, viewport: viewport)
        guard rect.width > 0, rect.height > 0, !object.text.isEmpty else {
            return ObjectPlacement(objectID: object.id, objectIndex: objectIndex, z: object.z, normalizedRect: rect, clip: clip, owners: [])
        }

        let results = service.displayResults(object.text, initialColumn: 0, wrapColumns: rect.width)
        var rowOffset = 0
        var column = 0
        var owners: [OwnerPlacement] = []

        func appendOwner(headRow: Int, headCol: Int, renderedCells: Int, renderedScalars: [Int], hasContinuation: Bool) {
            let payload = SafeText.sanitize(renderedScalars)
            let head = PlacedCell(objectID: object.id, objectIndex: objectIndex, z: object.z, style: object.style,
                                  row: headRow, col: headCol, kind: .head, payload: payload, clipLabel: clip.label)
            if hasContinuation {
                let continuation = PlacedCell(objectID: object.id, objectIndex: objectIndex, z: object.z, style: object.style,
                                              row: headRow, col: headCol + 1, kind: .continuation, payload: [], clipLabel: clip.label)
                owners.append(OwnerPlacement(objectID: object.id, objectIndex: objectIndex, z: object.z, style: object.style,
                                             clipLabel: clip.label, head: head, continuation: continuation))
            } else {
                owners.append(OwnerPlacement(objectID: object.id, objectIndex: objectIndex, z: object.z, style: object.style,
                                             clipLabel: clip.label, head: head, continuation: nil))
            }
            column += renderedCells
        }

        for result in results {
            if result.softWrapBefore {
                rowOffset += 1
                column = 0
            }
            if result.kind == .lineBreak {
                rowOffset += 1
                column = 0
                continue
            }
            if result.kind == .tab {
                if column >= rect.width {
                    rowOffset += 1
                    column = 0
                }
                var remaining = result.measuredCells
                while remaining > 0 && rowOffset < rect.height {
                    let step = min(remaining, rect.width - column)
                    column += step
                    remaining -= step
                    if remaining > 0 {
                        rowOffset += 1
                        column = 0
                    }
                }
                continue
            }
            if result.measuredCells == 0 { continue }
            if column >= rect.width {
                rowOffset += 1
                column = 0
            }
            let remaining = rect.width - column
            guard remaining > 0 else { continue }
            let placed = service.placement(for: result, remaining: remaining)
            guard placed.renderedCells > 0 else { continue }
            guard column + placed.renderedCells <= rect.width else { continue }
            if rowOffset < rect.height {
                let absoluteRow = rect.row + rowOffset
                let absoluteCol = rect.col + column
                appendOwner(headRow: absoluteRow, headCol: absoluteCol, renderedCells: placed.renderedCells,
                            renderedScalars: placed.renderedScalars, hasContinuation: placed.hasContinuation)
            } else {
                column += placed.renderedCells
            }
        }

        return ObjectPlacement(objectID: object.id, objectIndex: objectIndex, z: object.z, normalizedRect: rect, clip: clip, owners: owners)
    }

    package static func placeAll(_ objects: [SceneObject], viewport: Viewport, service: WidthService) -> [ObjectPlacement] {
        objects.enumerated().map { index, object in
            place(object, objectIndex: index, viewport: viewport, service: service)
        }
    }
}
