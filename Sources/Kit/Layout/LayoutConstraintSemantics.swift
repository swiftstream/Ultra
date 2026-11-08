import Foundation

internal enum _LayoutRelation: Hashable {
    case equal
    case lessThanOrEqual
    case greaterThanOrEqual
}

internal enum _LayoutAttribute: Hashable {
    case top
    case topMargin
    case bottom
    case bottomMargin
    case leading
    case leadingMargin
    case left
    case leftMargin
    case trailing
    case trailingMargin
    case right
    case rightMargin
    case centerX
    case centerXWithinMargins
    case centerY
    case centerYWithinMargins
    case firstBaseline
    case lastBaseline
    case width
    case height
    case notAnAttribute
}

internal enum _LayoutRegion: Hashable {
    case bounds
    case safeContent
}

internal struct _LayoutStrength: Equatable {
    internal let rawValue: Float

    internal init(_ rawValue: Float) {
        self.rawValue = rawValue
    }
}
