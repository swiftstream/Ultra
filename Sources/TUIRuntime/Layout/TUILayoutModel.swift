import Foundation

package enum TUILayoutEdge: Int, CaseIterable, Comparable, Hashable, Sendable {
    case left = 0
    case top = 1
    case right = 2
    case bottom = 3

    package static func < (lhs: TUILayoutEdge, rhs: TUILayoutEdge) -> Bool { lhs.rawValue < rhs.rawValue }
}

package struct TUILayoutVariableKey: Hashable, Sendable, Comparable {
    package let identity: String
    package let edge: TUILayoutEdge
    package init(identity: String, edge: TUILayoutEdge) { self.identity = identity; self.edge = edge }
    package static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity ? lhs.edge < rhs.edge : lhs.identity < rhs.identity
    }
}

package struct TUILayoutLinearExpression: Sendable {
    package var terms: [TUILayoutVariableKey: Double]
    package var constant: Double

    package init(terms: [TUILayoutVariableKey: Double] = [:], constant: Double = 0) {
        self.terms = terms.filter { $0.value != 0 }
        self.constant = constant
    }

    package static func variable(_ key: TUILayoutVariableKey, coefficient: Double = 1) -> Self {
        Self(terms: [key: coefficient])
    }

    package mutating func add(_ other: Self, scale: Double = 1) {
        constant += other.constant * scale
        for key in other.terms.keys.sorted() {
            let value = (terms[key] ?? 0) + other.terms[key, default: 0] * scale
            if abs(value) <= 1e-14 { terms.removeValue(forKey: key) } else { terms[key] = value }
        }
    }

    package func scaled(by scale: Double) -> Self {
        Self(terms: terms.mapValues { $0 * scale }, constant: constant * scale)
    }

    package func value(in values: [TUILayoutVariableKey: Double]) -> Double {
        constant + terms.keys.sorted().reduce(0) { $0 + terms[$1, default: 0] * values[$1, default: 0] }
    }
}

package enum TUILayoutRelation: Sendable { case equal, lessThanOrEqual, greaterThanOrEqual }

package enum TUILayoutFallbackTier: Int, CaseIterable, Sendable {
    case specializedOrigin = 0
    case specializedFill = 1
    case intrinsicSize = 2
    case stability = 3
}

package enum TUILayoutPriority: Sendable {
    case user(Float)
    case fallback(TUILayoutFallbackTier)

    package static func userStrength(_ strength: Float) -> Self { .user(strength) }
}

/// Backend provenance retained beside the normalized expression so inspection
/// can report which common intent attributes and region were lowered.
package struct TUILayoutConstraintMetadata: Sendable, Equatable {
    package let sourceAttribute: String
    package let destinationAttribute: String
    package let destinationRegion: String

    package init(sourceAttribute: String, destinationAttribute: String, destinationRegion: String) {
        self.sourceAttribute = sourceAttribute
        self.destinationAttribute = destinationAttribute
        self.destinationRegion = destinationRegion
    }
}

package struct TUILayoutConstraintCommand: Sendable {
    /// The normalized expression is constrained against zero.
    package let expression: TUILayoutLinearExpression
    package let relation: TUILayoutRelation
    package let priority: TUILayoutPriority
    package let ordinal: Int
    package let identifier: String
    package let isUserConstraint: Bool
    package let metadata: TUILayoutConstraintMetadata?

    package init(
        expression: TUILayoutLinearExpression,
        relation: TUILayoutRelation = .equal,
        strength: Float,
        ordinal: Int,
        identifier: String = "",
        metadata: TUILayoutConstraintMetadata? = nil
    ) {
        self.expression = expression
        self.relation = relation
        self.priority = .user(strength)
        self.ordinal = ordinal
        self.identifier = identifier
        self.isUserConstraint = true
        self.metadata = metadata
    }

    package init(
        expression: TUILayoutLinearExpression,
        relation: TUILayoutRelation = .equal,
        fallback: TUILayoutFallbackTier,
        ordinal: Int,
        identifier: String = "",
        metadata: TUILayoutConstraintMetadata? = nil
    ) {
        self.expression = expression
        self.relation = relation
        self.priority = .fallback(fallback)
        self.ordinal = ordinal
        self.identifier = identifier
        self.isUserConstraint = false
        self.metadata = metadata
    }

    package func assigningOrdinal(_ ordinal: Int) -> Self {
        switch priority {
        case .user(let strength):
            return Self(expression: expression, relation: relation, strength: strength, ordinal: ordinal, identifier: "user.\(ordinal)", metadata: metadata)
        case .fallback(let tier):
            return Self(expression: expression, relation: relation, fallback: tier, ordinal: ordinal, identifier: identifier, metadata: metadata)
        }
    }
}

package enum TUILayoutBehavior: Sendable, Equatable {
    case free
    case verticalStack(spacing: Int)
}

package struct TUILayoutNode: Sendable {
    package let identity: String
    package let parentIdentity: String?
    package let children: [String]
    package let behavior: TUILayoutBehavior
    package let text: [Int]?
    package let preferredWidth: Int?
    package let preferredHeight: Int?

    package init(
        identity: String,
        parentIdentity: String? = nil,
        children: [String] = [],
        behavior: TUILayoutBehavior = .free,
        text: [Int]? = nil,
        preferredWidth: Int? = nil,
        preferredHeight: Int? = nil
    ) {
        self.identity = identity
        self.parentIdentity = parentIdentity
        self.children = children
        self.behavior = behavior
        self.text = text
        self.preferredWidth = preferredWidth
        self.preferredHeight = preferredHeight
    }
}

package struct TUILayoutProblem: Sendable {
    package let viewportColumns: Int
    package let viewportRows: Int
    package let nodes: [TUILayoutNode]
    package let constraints: [TUILayoutConstraintCommand]
    package let priorFrames: [String: TUIFrame]

    package init(
        viewportColumns: Int,
        viewportRows: Int,
        nodes: [TUILayoutNode],
        constraints: [TUILayoutConstraintCommand] = [],
        priorFrames: [String: TUIFrame] = [:]
    ) {
        self.viewportColumns = viewportColumns
        self.viewportRows = viewportRows
        self.nodes = nodes
        self.constraints = constraints
        self.priorFrames = priorFrames
    }
}

package struct TUILayoutFrameRecord: Sendable, Equatable {
    package let identity: String
    package let frame: TUIFrame
    package let ordinal: Int
    package init(identity: String, frame: TUIFrame, ordinal: Int) { self.identity = identity; self.frame = frame; self.ordinal = ordinal }
}

package struct TUILayoutViolation: Sendable, Equatable {
    package let ordinal: Int
    package let identifier: String
    package let strength: Float
    package let residual: Double
}

package struct TUILayoutConflictReport: Sendable, Equatable {
    package let ordinals: [Int]
    package let descriptions: [String]
}

package enum TUILayoutStatus: String, Sendable { case solved, requiredConflict, invalidInput, intrinsicNonConvergence }

package struct TUILayoutInspection: Sendable, Equatable {
    package let status: TUILayoutStatus
    package let retainedPreorderCount: Int
    package let frames: [TUILayoutFrameRecord]
    package let userConstraintCount: Int
    package let internalFallbackConstraintCount: Int
    package let optionalViolations: [TUILayoutViolation]
    package let requiredConflict: TUILayoutConflictReport?
    package let invalidInputDiagnostics: [String]
    package let intrinsicReflowIterations: Int
    package let quantizationResiduals: [String: Double]
    package let metricSequence: [String]
    package let loweredConstraintMetadata: [TUILayoutConstraintMetadata]

    package init(
        status: TUILayoutStatus,
        retainedPreorderCount: Int,
        frames: [TUILayoutFrameRecord] = [],
        userConstraintCount: Int = 0,
        internalFallbackConstraintCount: Int = 0,
        optionalViolations: [TUILayoutViolation] = [],
        requiredConflict: TUILayoutConflictReport? = nil,
        invalidInputDiagnostics: [String] = [],
        intrinsicReflowIterations: Int = 0,
        quantizationResiduals: [String: Double] = [:],
        metricSequence: [String] = [],
        loweredConstraintMetadata: [TUILayoutConstraintMetadata] = []
    ) {
        self.status = status
        self.retainedPreorderCount = retainedPreorderCount
        self.frames = frames
        self.userConstraintCount = userConstraintCount
        self.internalFallbackConstraintCount = internalFallbackConstraintCount
        self.optionalViolations = optionalViolations
        self.requiredConflict = requiredConflict
        self.invalidInputDiagnostics = invalidInputDiagnostics
        self.intrinsicReflowIterations = intrinsicReflowIterations
        self.quantizationResiduals = quantizationResiduals
        self.metricSequence = metricSequence
        self.loweredConstraintMetadata = loweredConstraintMetadata
    }
}

package enum TUILayoutError: Error, CustomStringConvertible {
    case invalidInput([String])
    case requiredConflict(TUILayoutConflictReport)
    case intrinsicNonConvergence([String])
    case unboundedObjective
    case quantizationOutOfRange(String)

    package var description: String {
        switch self {
        case .invalidInput(let details): return "invalid layout input: " + details.joined(separator: "; ")
        case .requiredConflict(let report): return "required layout conflict: " + report.ordinals.map(String.init).joined(separator: ",")
        case .intrinsicNonConvergence(let sequence): return "intrinsic layout did not converge: " + sequence.joined(separator: " -> ")
        case .unboundedObjective: return "layout objective is unbounded"
        case .quantizationOutOfRange(let identity): return "layout edge is outside Int range: \(identity)"
        }
    }
}

package struct TUILayoutSolution: Sendable {
    package let frames: [TUILayoutFrameRecord]
    package let inspection: TUILayoutInspection
    package let continuousEdges: [TUILayoutVariableKey: Double]
}
