import Foundation

package struct TUILayoutSolver: Sendable {
    package static let epsilon = 1e-9

    package init() {}

    package static func tableauInsertionOrder(
        userCommands: [TUILayoutConstraintCommand],
        fallbackCommands: [TUILayoutConstraintCommand]
    ) -> [TUILayoutConstraintCommand] {
        userCommands + fallbackCommands
    }

    package func solve(_ problem: TUILayoutProblem, widthService: WidthService) throws -> TUILayoutSolution {
        let orderedNodes = try validate(problem)
        var metrics = preferredMetrics(for: orderedNodes, widthService: widthService)
        var metricLabels: [String] = []
        var cycleGuard = TUILayoutMetricCycleGuard()
        var iteration = 0

        while iteration < 8 {
            iteration += 1
            let fallbacks = fallbackCommands(
                nodes: orderedNodes,
                viewportColumns: problem.viewportColumns,
                viewportRows: problem.viewportRows,
                metrics: metrics,
                priorFrames: problem.priorFrames
            )
            let commands = Self.tableauInsertionOrder(userCommands: problem.constraints, fallbackCommands: fallbacks)
            let continuous = try solveLinearSystem(commands: commands, nodes: orderedNodes)
            let (frames, residuals) = try quantize(continuous.values, nodes: orderedNodes)
            let nextMetrics = reflowMetrics(nodes: orderedNodes, current: metrics, frames: frames, widthService: widthService)
            let label = metricLabel(nextMetrics, nodes: orderedNodes)
            metricLabels.append(label)
            if metricsEqual(nextMetrics, metrics, nodes: orderedNodes) {
                let violations = violations(commands: commands, values: continuous.values)
                let records = orderedNodes.enumerated().map { index, node in
                    TUILayoutFrameRecord(identity: node.identity, frame: frames[node.identity, default: TUIFrame()], ordinal: index)
                }
                let inspection = TUILayoutInspection(
                    status: .solved,
                    retainedPreorderCount: orderedNodes.count,
                    frames: records,
                    userConstraintCount: problem.constraints.count,
                    internalFallbackConstraintCount: commands.count - problem.constraints.count,
                    optionalViolations: violations,
                    intrinsicReflowIterations: iteration,
                    quantizationResiduals: residuals,
                    metricSequence: metricLabels,
                    loweredConstraintMetadata: problem.constraints.compactMap(\.metadata)
                )
                return TUILayoutSolution(frames: records, inspection: inspection, continuousEdges: continuous.values)
            }
            try cycleGuard.record(label, metricSequence: metricLabels)
            metrics = nextMetrics
        }
        throw TUILayoutError.intrinsicNonConvergence(metricLabels)
    }

    private func validate(_ problem: TUILayoutProblem) throws -> [TUILayoutNode] {
        var issues: [String] = []
        if problem.viewportColumns < 0 || problem.viewportRows < 0 { issues.append("negative viewport") }
        var seen = Set<String>()
        for (index, node) in problem.nodes.enumerated() {
            if !seen.insert(node.identity).inserted { issues.append("duplicate node identity \(node.identity)") }
            if index == 0, node.parentIdentity != nil { issues.append("first node is not root") }
            if index > 0, let parent = node.parentIdentity, !seen.contains(parent) { issues.append("parent \(parent) precedes child \(node.identity) incorrectly") }
            if let width = node.preferredWidth, width < 0 { issues.append("negative preferred width for \(node.identity)") }
            if let height = node.preferredHeight, height < 0 { issues.append("negative preferred height for \(node.identity)") }
        }
        for node in problem.nodes {
            for child in node.children where !problem.nodes.contains(where: { $0.identity == child }) {
                issues.append("missing child \(child) of \(node.identity)")
            }
        }
        for command in problem.constraints {
            for value in command.expression.terms.values where !value.isFinite { issues.append("non-finite coefficient at constraint \(command.ordinal)") }
            if !command.expression.constant.isFinite { issues.append("non-finite constant at constraint \(command.ordinal)") }
            if case .user(let strength) = command.priority, strength.isNaN || strength <= 0 { issues.append("invalid strength at constraint \(command.ordinal)") }
        }
        if !issues.isEmpty { throw TUILayoutError.invalidInput(issues) }
        guard !problem.nodes.isEmpty else { throw TUILayoutError.invalidInput(["empty retained tree"]) }
        return problem.nodes
    }

    private func key(_ identity: String, _ edge: TUILayoutEdge) -> TUILayoutVariableKey {
        TUILayoutVariableKey(identity: identity, edge: edge)
    }

    private func expression(_ terms: [(TUILayoutVariableKey, Double)], constant: Double = 0) -> TUILayoutLinearExpression {
        var result = TUILayoutLinearExpression(constant: constant)
        for (variable, coefficient) in terms { result.add(.variable(variable, coefficient: coefficient)) }
        return result
    }

    private func equality(_ lhs: [(TUILayoutVariableKey, Double)], _ rhs: [(TUILayoutVariableKey, Double)], constant: Double = 0) -> TUILayoutLinearExpression {
        var result = expression(lhs)
        result.add(expression(rhs), scale: -1)
        result.constant -= constant
        return result
    }

    private func fallbackCommands(
        nodes: [TUILayoutNode],
        viewportColumns: Int,
        viewportRows: Int,
        metrics: [String: (Int, Int)],
        priorFrames: [String: TUIFrame]
    ) -> [TUILayoutConstraintCommand] {
        var output: [TUILayoutConstraintCommand] = []
        var ordinal = -100_000
        func append(_ expr: TUILayoutLinearExpression, _ tier: TUILayoutFallbackTier, _ label: String) {
            output.append(TUILayoutConstraintCommand(expression: expr, fallback: tier, ordinal: ordinal, identifier: label))
            ordinal += 1
        }
        guard let root = nodes.first else { return output }
        output.append(required(.init(terms: [key(root.identity, .left): 1]), .equal, ordinal: ordinal, label: "root.left")); ordinal += 1
        output.append(required(.init(terms: [key(root.identity, .top): 1]), .equal, ordinal: ordinal, label: "root.top")); ordinal += 1
        output.append(required(.init(terms: [key(root.identity, .right): 1], constant: -Double(viewportColumns)), .equal, ordinal: ordinal, label: "root.right")); ordinal += 1
        output.append(required(.init(terms: [key(root.identity, .bottom): 1], constant: -Double(viewportRows)), .equal, ordinal: ordinal, label: "root.bottom")); ordinal += 1

        for node in nodes.dropFirst() {
            guard let parentID = node.parentIdentity,
                  let parent = nodes.first(where: { $0.identity == parentID }) else { continue }
            let isStackChild: Bool
            if case .verticalStack = parent.behavior { isStackChild = true } else { isStackChild = false }
            if isStackChild {
                append(equality([(key(node.identity, .left), 1)], [(key(parent.identity, .left), 1)]), .specializedOrigin, "stack.left.\(node.identity)")
                let childIndex = parent.children.firstIndex(of: node.identity) ?? 0
                if childIndex == 0 {
                    append(equality([(key(node.identity, .top), 1)], [(key(parent.identity, .top), 1)]), .specializedOrigin, "stack.top.\(node.identity)")
                } else if let previousID = parent.children[safe: childIndex - 1] {
                    let spacing: Int
                    if case .verticalStack(let value) = parent.behavior { spacing = value } else { spacing = 0 }
                    append(equality([(key(node.identity, .top), 1)], [(key(previousID, .bottom), 1)], constant: Double(spacing)), .specializedOrigin, "stack.after.\(node.identity)")
                }
                append(equality([(key(node.identity, .right), 1)], [(key(parent.identity, .right), 1)]), .specializedFill, "stack.right.\(node.identity)")
            } else {
                append(equality([(key(node.identity, .left), 1)], [(key(parent.identity, .left), 1)]), .specializedOrigin, "child.left.\(node.identity)")
                append(equality([(key(node.identity, .top), 1)], [(key(parent.identity, .top), 1)]), .specializedOrigin, "child.top.\(node.identity)")
                append(equality([(key(node.identity, .right), 1)], [(key(parent.identity, .right), 1)]), .specializedFill, "child.right.\(node.identity)")
                append(equality([(key(node.identity, .bottom), 1)], [(key(parent.identity, .bottom), 1)]), .specializedFill, "child.bottom.\(node.identity)")
            }
            if let (width, height) = metrics[node.identity] {
                append(equality([(key(node.identity, .right), 1)], [(key(node.identity, .left), 1)], constant: Double(width)), .intrinsicSize, "intrinsic.width.\(node.identity)")
                append(equality([(key(node.identity, .bottom), 1)], [(key(node.identity, .top), 1)], constant: Double(height)), .intrinsicSize, "intrinsic.height.\(node.identity)")
            }
        }
        for node in nodes {
            // Rectangles are an internal required geometry invariant.
            let width = expression([(key(node.identity, .left), 1), (key(node.identity, .right), -1)])
            let height = expression([(key(node.identity, .top), 1), (key(node.identity, .bottom), -1)])
            output.append(required(width, .lessThanOrEqual, ordinal: ordinal, label: "required.width.\(node.identity)")); ordinal += 1
            output.append(required(height, .lessThanOrEqual, ordinal: ordinal, label: "required.height.\(node.identity)")); ordinal += 1
            if let frame = priorFrames[node.identity] {
                append(.init(terms: [key(node.identity, .left): 1], constant: -Double(frame.x)), .stability, "stable.left.\(node.identity)")
                append(.init(terms: [key(node.identity, .top): 1], constant: -Double(frame.y)), .stability, "stable.top.\(node.identity)")
                append(.init(terms: [key(node.identity, .right): 1], constant: -Double(frame.x + frame.width)), .stability, "stable.right.\(node.identity)")
                append(.init(terms: [key(node.identity, .bottom): 1], constant: -Double(frame.y + frame.height)), .stability, "stable.bottom.\(node.identity)")
            }
        }
        return output
    }

    private func required(_ expression: TUILayoutLinearExpression, _ relation: TUILayoutRelation, ordinal: Int, label: String) -> TUILayoutConstraintCommand {
        TUILayoutConstraintCommand(expression: expression, relation: relation, strength: 1_000, ordinal: ordinal, identifier: label)
    }

    private func preferredMetrics(for nodes: [TUILayoutNode], widthService: WidthService) -> [String: (Int, Int)] {
        var result: [String: (Int, Int)] = [:]
        for node in nodes.reversed() {
            let childMetrics = node.children.compactMap { result[$0] }
            let width: Int
            let height: Int
            if let text = node.text {
                width = max(text.isEmpty ? 0 : 1, naturalWidth(text, service: widthService))
                height = max(1, widthService.wrap(text, columns: max(1, width)).count - 1)
            } else if !childMetrics.isEmpty {
                switch node.behavior {
                case .free:
                    width = childMetrics.map(\.0).max() ?? node.preferredWidth ?? 0
                    height = childMetrics.map(\.1).max() ?? node.preferredHeight ?? 0
                case .verticalStack(let spacing):
                    width = childMetrics.map(\.0).max() ?? 0
                    height = childMetrics.reduce(0) { $0 + $1.1 } + max(0, node.children.count - 1) * spacing
                }
            } else {
                width = node.preferredWidth ?? 0
                height = node.preferredHeight ?? 0
            }
            result[node.identity] = (node.preferredWidth ?? width, node.preferredHeight ?? height)
        }
        return result
    }

    private func naturalWidth(_ scalars: [Int], service: WidthService) -> Int {
        var row = 0
        var maxWidth = 0
        for result in service.displayResults(scalars) {
            if result.kind == .lineBreak { maxWidth = max(maxWidth, row); row = 0 }
            else { row += result.measuredCells }
        }
        return max(maxWidth, row)
    }

    private func reflowMetrics(nodes: [TUILayoutNode], current: [String: (Int, Int)], frames: [String: TUIFrame], widthService: WidthService) -> [String: (Int, Int)] {
        var updated: [String: (Int, Int)] = [:]
        for node in nodes.reversed() {
            var (width, height) = current[node.identity] ?? (0, 0)
            if let scalars = node.text {
                let solvedWidth = max(1, frames[node.identity]?.width ?? width)
                height = max(1, widthService.wrap(scalars, columns: solvedWidth).count - 1)
                width = max(scalars.isEmpty ? 0 : 1, naturalWidth(scalars, service: widthService))
            } else if !node.children.isEmpty {
                let children = node.children.compactMap { updated[$0] }
                switch node.behavior {
                case .free:
                    width = children.map(\.0).max() ?? width
                    height = children.map(\.1).max() ?? height
                case .verticalStack(let spacing):
                    width = children.map(\.0).max() ?? width
                    height = children.reduce(0) { $0 + $1.1 } + max(0, node.children.count - 1) * spacing
                }
            }
            if let explicitWidth = node.preferredWidth { width = explicitWidth }
            if let explicitHeight = node.preferredHeight { height = explicitHeight }
            updated[node.identity] = (width, height)
        }
        return updated
    }

    private func metricLabel(_ metrics: [String: (Int, Int)], nodes: [TUILayoutNode]) -> String {
        nodes.enumerated().map { index, node in
            let value = metrics[node.identity] ?? (0, 0)
            return "\(index):\(node.identity):\(value.0)x\(value.1)"
        }.joined(separator: "|")
    }

    private func metricsEqual(_ lhs: [String: (Int, Int)], _ rhs: [String: (Int, Int)], nodes: [TUILayoutNode]) -> Bool {
        nodes.allSatisfy { node in
            guard let left = lhs[node.identity], let right = rhs[node.identity] else { return lhs[node.identity] == nil && rhs[node.identity] == nil }
            return left.0 == right.0 && left.1 == right.1
        }
    }

    private func quantize(_ values: [TUILayoutVariableKey: Double], nodes: [TUILayoutNode]) throws -> ([String: TUIFrame], [String: Double]) {
        var frames: [String: TUIFrame] = [:]
        var residuals: [String: Double] = [:]
        func integer(_ value: Double, _ label: String) throws -> Int {
            guard value.isFinite else { throw TUILayoutError.invalidInput(["non-finite solved edge \(label)"]) }
            let canonical = abs(value) < Self.epsilon ? 0 : value
            let rounded = canonical.rounded(.toNearestOrAwayFromZero)
            let result = try Self.quantizeEdge(canonical, label: label)
            residuals[label] = rounded - canonical
            return result
        }
        for node in nodes {
            let leftValue = values[key(node.identity, .left), default: 0]
            let topValue = values[key(node.identity, .top), default: 0]
            let rightValue = values[key(node.identity, .right), default: 0]
            let bottomValue = values[key(node.identity, .bottom), default: 0]
            let left = try integer(leftValue, "\(node.identity).left")
            let top = try integer(topValue, "\(node.identity).top")
            let right = try integer(rightValue, "\(node.identity).right")
            let bottom = try integer(bottomValue, "\(node.identity).bottom")
            let width = try Self.quantizedExtent(from: left, to: right, label: "\(node.identity).width")
            let height = try Self.quantizedExtent(from: top, to: bottom, label: "\(node.identity).height")
            frames[node.identity] = TUIFrame(x: left, y: top, width: width, height: height)
        }
        return (frames, residuals)
    }

    package static func quantizeEdge(_ value: Double, label: String) throws -> Int {
        guard value.isFinite else { throw TUILayoutError.invalidInput(["non-finite solved edge \(label)"]) }
        let canonical = abs(value) < epsilon ? 0 : value
        let rounded = canonical.rounded(.toNearestOrAwayFromZero)
        guard rounded >= Double(Int.min), rounded < Double(Int.max) else { throw TUILayoutError.quantizationOutOfRange(label) }
        return Int(rounded)
    }

    package static func quantizedExtent(from leading: Int, to trailing: Int, label: String) throws -> Int {
        let (extent, overflow) = trailing.subtractingReportingOverflow(leading)
        guard !overflow else { throw TUILayoutError.quantizationOutOfRange(label) }
        return max(0, extent)
    }

    private func violations(commands: [TUILayoutConstraintCommand], values: [TUILayoutVariableKey: Double]) -> [TUILayoutViolation] {
        commands.compactMap { command in
            guard case .user(let strength) = command.priority, strength < 1_000 else { return nil }
            let value = command.expression.value(in: values)
            let residual: Double
            switch command.relation {
            case .equal: residual = abs(value)
            case .lessThanOrEqual: residual = max(0, value)
            case .greaterThanOrEqual: residual = max(0, -value)
            }
            guard residual > Self.epsilon else { return nil }
            return TUILayoutViolation(ordinal: command.ordinal, identifier: command.identifier, strength: strength, residual: residual)
        }.sorted { lhs, rhs in lhs.ordinal == rhs.ordinal ? lhs.identifier < rhs.identifier : lhs.ordinal < rhs.ordinal }
    }

    private struct LinearResult {
        let values: [TUILayoutVariableKey: Double]
    }

    private func solveLinearSystem(commands: [TUILayoutConstraintCommand], nodes: [TUILayoutNode]) throws -> LinearResult {
        let keys = nodes.flatMap { node in TUILayoutEdge.allCases.map { key(node.identity, $0) } }
        let keyIndex = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($0.element, $0.offset) })
        let requiredCommands = commands.filter { command in
            switch command.priority {
            case .user(let strength): return strength >= 1_000
            case .fallback: return false
            }
        }
        var softGroups: [(String, [TUILayoutConstraintCommand])] = []
        let userStrengths = Set(commands.compactMap { command -> Float? in
            if case .user(let value) = command.priority, value < 1_000 { return value }
            return nil
        }).sorted(by: >)
        for strength in userStrengths {
            softGroups.append(("user:\(String(format: "%.9g", strength))", commands.filter {
                if case .user(let value) = $0.priority { return value == strength && value < 1_000 }
                return false
            }))
        }
        for tier in TUILayoutFallbackTier.allCases {
            softGroups.append(("fallback:\(tier.rawValue)", commands.filter {
                if case .fallback(let value) = $0.priority { return value == tier }
                return false
            }))
        }
        let optional = commands.filter {
            switch $0.priority { case .user(let s): return s < 1_000; case .fallback: return true }
        }
        var errorIndex: [Int: Int] = [:]
        let firstError = keys.count * 2
        for (offset, command) in optional.enumerated() { errorIndex[command.ordinal] = firstError + offset }
        let variableCount = firstError + optional.count
        var matrix: [TUILayoutSparseRow] = []
        var bounds: [Double] = []

        func coefficients(_ expression: TUILayoutLinearExpression, scale: Double = 1, error: Int? = nil) -> TUILayoutSparseRow {
            var row: TUILayoutSparseRow = [:]
            func add(_ column: Int, _ amount: Double) {
                let result = row[column, default: 0] + amount
                if result == 0 { row.removeValue(forKey: column) }
                else { row[column] = result }
            }
            for variable in expression.terms.keys.sorted() {
                guard let index = keyIndex[variable] else { continue }
                let value = expression.terms[variable, default: 0] * scale
                add(index * 2, value)
                add(index * 2 + 1, -value)
            }
            if let error { add(error, -1) }
            return row
        }
        func append(_ row: TUILayoutSparseRow, _ bound: Double) { matrix.append(row); bounds.append(bound) }
        func appendCommand(_ command: TUILayoutConstraintCommand, allowError: Bool) {
            let err = allowError ? errorIndex[command.ordinal] : nil
            switch command.relation {
            case .equal:
                append(coefficients(command.expression, error: err), -command.expression.constant)
                append(coefficients(command.expression, scale: -1, error: err), command.expression.constant)
            case .lessThanOrEqual:
                append(coefficients(command.expression, error: err), -command.expression.constant)
            case .greaterThanOrEqual:
                append(coefficients(command.expression, scale: -1, error: err), command.expression.constant)
            }
        }
        for command in commands {
            let required: Bool
            switch command.priority { case .user(let s): required = s >= 1_000; case .fallback: required = false }
            appendCommand(command, allowError: !required)
        }
        // All free geometry variables are split into nonnegative positive/negative columns.
        var feasibleSolution: [Double]? = nil
        if optional.isEmpty {
            let c: TUILayoutSparseRow = [:]
            var simplex = Simplex(a: matrix, b: bounds, c: c, variableCount: variableCount)
            let lp = simplex.solve()
            guard lp.status == .optimal, let x = lp.solution else {
                throw conflict(requiredCommands)
            }
            feasibleSolution = x
        } else {
            for (_, group) in softGroups {
                guard !group.isEmpty else { continue }
                var objective: TUILayoutSparseRow = [:]
                for command in group {
                    if let index = errorIndex[command.ordinal] { objective[index] = -1 }
                }
                var simplex = Simplex(a: matrix, b: bounds, c: objective, variableCount: variableCount)
                let lp = simplex.solve()
                guard lp.status == .optimal, let solution = lp.solution else {
                    if lp.status == .infeasible { throw conflict(requiredCommands) }
                    if lp.status == .unbounded { throw TUILayoutError.unboundedObjective }
                    throw conflict(requiredCommands)
                }
                feasibleSolution = solution
                let optimum = group.reduce(0.0) { partial, command in
                    partial + (errorIndex[command.ordinal].map { solution[$0] } ?? 0)
                }
                if optimum.isFinite {
                    var lock: TUILayoutSparseRow = [:]
                    for command in group { if let index = errorIndex[command.ordinal] { lock[index] = 1 } }
                    let tolerance = max(Self.epsilon * 10, abs(optimum) * 1e-10)
                    append(lock, optimum + tolerance)
                    append(lock.mapValues { -$0 }, -optimum + tolerance)
                }
            }
        }
        guard let solution = feasibleSolution else { throw conflict(requiredCommands) }
        var result: [TUILayoutVariableKey: Double] = [:]
        for (index, key) in keys.enumerated() { result[key] = solution[index * 2] - solution[index * 2 + 1] }
        return LinearResult(values: result)
    }

    private func conflict(_ commands: [TUILayoutConstraintCommand]) -> TUILayoutError {
        let stable = commands.sorted { $0.ordinal == $1.ordinal ? $0.identifier < $1.identifier : $0.ordinal < $1.ordinal }
        return .requiredConflict(TUILayoutConflictReport(ordinals: stable.map(\.ordinal), descriptions: stable.map(\.identifier)))
    }
}

private typealias TUILayoutSparseRow = [Int: Double]

package struct TUILayoutMetricCycleGuard {
    private var seen = Set<String>()

    package init() {}

    package mutating func record(_ label: String, metricSequence: [String]) throws {
        guard seen.insert(label).inserted else {
            throw TUILayoutError.intrinsicNonConvergence(metricSequence)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private struct Simplex {
    enum Status { case optimal, infeasible, unbounded }
    struct Result { let status: Status; let solution: [Double]?; let objective: Double }

    private let m: Int
    private let n: Int
    private var basis: [Int]
    private var nonbasis: [Int]
    private var table: [TUILayoutSparseRow]
    private let epsilon = 1e-9

    init(a: [TUILayoutSparseRow], b: [Double], c: TUILayoutSparseRow, variableCount: Int) {
        m = b.count
        n = variableCount
        basis = Array(repeating: 0, count: m)
        nonbasis = Array(repeating: 0, count: n + 1)
        table = Array(repeating: [:], count: m + 2)
        for i in 0..<m {
            for (j, value) in a[i].sorted(by: { $0.key < $1.key }) {
                if value != 0 { table[i][j] = value }
            }
            basis[i] = n + i
            table[i][n] = -1
            if b[i] != 0 { table[i][n + 1] = b[i] }
        }
        for j in 0..<n { nonbasis[j] = j }
        for j in c.keys.sorted() where c[j, default: 0] != 0 { table[m][j] = -c[j, default: 0] }
        nonbasis[n] = -1
        table[m + 1][n] = 1
    }

    private func value(_ row: Int, _ column: Int) -> Double {
        table[row][column, default: 0]
    }

    private mutating func setValue(_ value: Double, _ row: Int, _ column: Int) {
        if value == 0 { table[row].removeValue(forKey: column) }
        else { table[row][column] = value }
    }

    mutating func pivot(_ row: Int, _ column: Int) {
        let pivotRow = table[row]
        let inverse = 1 / value(row, column)
        let pivotColumns = pivotRow.keys.sorted()
        for i in 0..<(m + 2) where i != row {
            let columnValue = value(i, column)
            guard columnValue != 0 else { continue }
            for j in pivotColumns where j != column {
                let updated = value(i, j) - pivotRow[j, default: 0] * columnValue * inverse
                setValue(updated, i, j)
            }
            setValue(-columnValue * inverse, i, column)
        }
        for j in pivotColumns where j != column {
            setValue(pivotRow[j, default: 0] * inverse, row, j)
        }
        setValue(inverse, row, column)
        swap(&basis[row], &nonbasis[column])
    }

    mutating func simplex(_ phase: Int) -> Bool {
        let objectiveRow = phase == 1 ? m + 1 : m
        while true {
            var entering: Int? = nil
            for column in 0...n {
                if phase == 2 && nonbasis[column] == -1 { continue }
                let candidate = value(objectiveRow, column)
                if let best = entering {
                    let bestValue = value(objectiveRow, best)
                    if candidate < bestValue - epsilon ||
                        (abs(candidate - bestValue) <= epsilon && nonbasis[column] < nonbasis[best]) {
                        entering = column
                    }
                } else { entering = column }
            }
            guard let column = entering, value(objectiveRow, column) < -epsilon else { return true }
            var leaving: Int? = nil
            for row in 0..<m where value(row, column) > epsilon {
                if let best = leaving {
                    let lhs = value(row, n + 1) / value(row, column)
                    let rhs = value(best, n + 1) / value(best, column)
                    if lhs < rhs - epsilon || (abs(lhs - rhs) <= epsilon && basis[row] < basis[best]) { leaving = row }
                } else { leaving = row }
            }
            guard let row = leaving else { return false }
            pivot(row, column)
        }
    }

    mutating func solve() -> Result {
        if m > 0 {
            var row = 0
            for i in 1..<m where value(i, n + 1) < value(row, n + 1) { row = i }
            if value(row, n + 1) < -epsilon {
                pivot(row, n)
                guard simplex(1), value(m + 1, n + 1) >= -epsilon else { return Result(status: .infeasible, solution: nil, objective: 0) }
                if abs(value(m + 1, n + 1)) > epsilon { return Result(status: .infeasible, solution: nil, objective: 0) }
                if let artificialRow = basis.firstIndex(of: -1) {
                    var column = 0
                    for j in 1...n {
                        let candidate = value(artificialRow, j)
                        let current = value(artificialRow, column)
                        if candidate < current - epsilon ||
                            (abs(candidate - current) <= epsilon && nonbasis[j] < nonbasis[column]) { column = j }
                    }
                    if abs(value(artificialRow, column)) > epsilon { pivot(artificialRow, column) }
                }
            }
        }
        guard simplex(2) else { return Result(status: .unbounded, solution: nil, objective: 0) }
        var solution = Array(repeating: 0.0, count: n)
        for i in 0..<m where basis[i] >= 0 && basis[i] < n { solution[basis[i]] = value(i, n + 1) }
        return Result(status: .optimal, solution: solution, objective: value(m, n + 1))
    }
}
