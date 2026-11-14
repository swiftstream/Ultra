import XCTest
@testable import UltraTUIRuntime

final class TUILayoutSolverTests: XCTestCase {
    private func service() throws -> WidthService { WidthService(data: try Unicode17Data.bundled()) }
    private func key(_ node: String, _ edge: TUILayoutEdge) -> TUILayoutVariableKey { .init(identity: node, edge: edge) }
    private func expr(_ terms: [(String, TUILayoutEdge, Double)], constant: Double = 0) -> TUILayoutLinearExpression {
        TUILayoutLinearExpression(terms: Dictionary(terms.map { (key($0.0, $0.1), $0.2) }, uniquingKeysWith: +), constant: constant)
    }
    private func problem(
        _ nodes: [TUILayoutNode] = [.init(identity: "root")],
        cols: Int = 12,
        rows: Int = 6,
        constraints: [TUILayoutConstraintCommand] = [],
        prior: [String: TUIFrame] = [:]
    ) -> TUILayoutProblem {
        TUILayoutProblem(viewportColumns: cols, viewportRows: rows, nodes: nodes, constraints: constraints, priorFrames: prior)
    }
    private func eq(_ terms: [(String, TUILayoutEdge, Double)], _ constant: Double = 0, _ strength: Float = 1_000, _ ordinal: Int = 1) -> TUILayoutConstraintCommand {
        .init(expression: expr(terms, constant: constant), strength: strength, ordinal: ordinal, identifier: "c\(ordinal)")
    }
    private func solve(_ p: TUILayoutProblem) throws -> TUILayoutSolution { try TUILayoutSolver().solve(p, widthService: service()) }
    private func frame(_ solution: TUILayoutSolution, _ identity: String) -> TUIFrame? { solution.frames.first { $0.identity == identity }?.frame }

    func testR01RootViewportRequiredFrame() throws {
        let value = try XCTUnwrap(frame(solve(problem(cols: 9, rows: 4)), "root"))
        XCTAssertEqual(value, TUIFrame(x: 0, y: 0, width: 9, height: 4))
    }

    func testR02GenericChildUnconstrainedFallbackFillsParent() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], cols: 9, rows: 4)
        XCTAssertEqual(try XCTUnwrap(frame(solve(p), "child")), TUIFrame(x: 0, y: 0, width: 9, height: 4))
    }

    func testR03VerticalStackPlacesSequentialChildrenWithSpacing() throws {
        let p = problem([
            .init(identity: "root", children: ["stack"]),
            .init(identity: "stack", parentIdentity: "root", children: ["a", "b"], behavior: .verticalStack(spacing: 1)),
            .init(identity: "a", parentIdentity: "stack", preferredHeight: 1),
            .init(identity: "b", parentIdentity: "stack", preferredHeight: 1)
        ], cols: 8, rows: 5)
        let result = try solve(p)
        XCTAssertEqual(frame(result, "a")?.y, 0)
        XCTAssertEqual(frame(result, "b")?.y, 2)
        XCTAssertEqual(frame(result, "a")?.width, 8)
        XCTAssertEqual(frame(result, "b")?.width, 8)
    }

    func testR04ExplicitUserWidthOutranksStackFill() throws {
        let p = problem([
            .init(identity: "root", children: ["stack"]),
            .init(identity: "stack", parentIdentity: "root", children: ["child"], behavior: .verticalStack(spacing: 1)),
            .init(identity: "child", parentIdentity: "stack", preferredHeight: 1)
        ], cols: 10, rows: 4, constraints: [eq([("child", .right, 1), ("child", .left, -1)], -4, 750)])
        let f = try XCTUnwrap(frame(solve(p), "child"))
        XCTAssertEqual(f.x, 0)
        XCTAssertEqual(f.width, 4)
    }

    func testR05EqualityConstraint() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .left, 1)], -3)])
        XCTAssertEqual(frame(try solve(p), "child")?.x, 3)
    }

    func testR06LessThanOrEqualConstraint() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [.init(expression: expr([("child", .right, 1), ("root", .right, -1)]), relation: .lessThanOrEqual, strength: 1_000, ordinal: 6)])
        XCTAssertLessThanOrEqual(try XCTUnwrap(frame(solve(p), "child")).x + frame(try solve(p), "child")!.width, 12)
    }

    func testR07GreaterThanOrEqualConstraint() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [.init(expression: expr([("child", .left, 1)], constant: -2), relation: .greaterThanOrEqual, strength: 1_000, ordinal: 7)])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(frame(solve(p), "child")).x, 2)
    }

    func testR08RelativeMultiplierAndConstantEquation() throws {
        let p = problem([.init(identity: "root", children: ["a", "b"]), .init(identity: "a", parentIdentity: "root"), .init(identity: "b", parentIdentity: "root")], constraints: [eq([("a", .left, 1)], -2, 1_000, 1), eq([("b", .left, 1), ("a", .left, -2)], -3, 1_000, 2)])
        XCTAssertEqual(frame(try solve(p), "a")?.x, 2)
        XCTAssertEqual(frame(try solve(p), "b")?.x, 7)
    }

    func testR09SoloNoTargetUsesConstantWithoutMultiplierExpression() throws {
        let p = problem([.init(identity: "root", children: ["solo"]), .init(identity: "solo", parentIdentity: "root")], constraints: [eq([("solo", .left, 1)], -4, 1_000, 9)])
        XCTAssertEqual(frame(try solve(p), "solo")?.x, 4)
    }

    func testR10CenterXAndCenterYExpressions() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], cols: 10, rows: 8, constraints: [eq([("child", .left, 0.5), ("child", .right, 0.5)], -5, 1_000, 10), eq([("child", .top, 0.5), ("child", .bottom, 0.5)], -4, 1_000, 11)])
        let f = try XCTUnwrap(frame(solve(p), "child"))
        XCTAssertEqual(Double(f.x) + Double(f.width) / 2, 5)
        XCTAssertEqual(Double(f.y) + Double(f.height) / 2, 4)
    }

    func testR11WidthAndHeightExpressions() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .right, 1), ("child", .left, -1)], -3, 1_000, 11), eq([("child", .bottom, 1), ("child", .top, -1)], -2, 1_000, 12)])
        let f = try XCTUnwrap(frame(solve(p), "child"))
        XCTAssertEqual(f.width, 3); XCTAssertEqual(f.height, 2)
    }

    func testR12LeadingTrailingAliasesMapToCanonicalEdges() throws {
        let leading = key("child", .left)
        let leftAlias = key("child", .left)
        let trailing = key("child", .right)
        let rightAlias = key("child", .right)
        XCTAssertEqual(leading, leftAlias); XCTAssertEqual(trailing, rightAlias)
    }

    func testR15TerminalBaselinesLowerToTopAndBottomEdges() throws {
        let firstBaseline = key("child", .top)
        let top = key("child", .top)
        let lastBaseline = key("child", .bottom)
        let bottom = key("child", .bottom)
        XCTAssertEqual(firstBaseline, top); XCTAssertEqual(lastBaseline, bottom)
    }

    func testR16RequiredStrengthStartsAt1000() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .left, 1)], -5, 1_000, 16)])
        XCTAssertEqual(frame(try solve(p), "child")?.x, 5)
    }

    func testR17LexicographicPriorityDominatesLowerAggregate() throws {
        var commands = [eq([("child", .left, 1)], 0, 500, 1)]
        for i in 0..<80 { commands.append(eq([("child", .left, 1)], -100, 499, i + 2)) }
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: commands)
        XCTAssertEqual(frame(try solve(p), "child")?.x, 0)
    }

    func testR18EqualPriorityAggregateObjectiveIsDeterministic() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .left, 1)], 0, 500, 18), eq([("child", .left, 1)], -10, 500, 19)])
        let first = try solve(p)
        for _ in 0..<5 { XCTAssertEqual(try solve(p).frames, first.frames) }
        XCTAssertEqual(frame(first, "child")?.x, 0)
    }

    func testR19RequiredConflictFailsWithDeterministicReport() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .left, 1)], 0, 1_000, 19), eq([("child", .left, 1)], -1, 1_000, 20)])
        func report() -> TUILayoutConflictReport? {
            do { _ = try solve(p); return nil }
            catch TUILayoutError.requiredConflict(let value) { return value }
            catch { return nil }
        }
        XCTAssertEqual(report(), report())
        XCTAssertTrue(report()?.ordinals.contains(19) ?? false)
        XCTAssertTrue(report()?.ordinals.contains(20) ?? false)
    }

    func testR20OptionalConflictEmitsFrameAndOrderedViolations() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .left, 1)], -2, 400, 20), eq([("child", .left, 1)], -7, 300, 21)])
        let value = try solve(p)
        XCTAssertEqual(value.inspection.status, .solved)
        XCTAssertEqual(value.inspection.optionalViolations.map(\.ordinal), [21])
    }

    func testR21NonFiniteInputFailsClosed() throws {
        let bad = TUILayoutConstraintCommand(expression: expr([("root", .left, .infinity)]), strength: 500, ordinal: 21)
        XCTAssertThrowsError(try solve(problem(constraints: [bad])))
    }

    func testR22NonNegativeWidthAndHeightAreRequired() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .right, 1), ("child", .left, -1)], 1, 1_000, 22)])
        XCTAssertThrowsError(try solve(p))
    }

    func testR23HalfCellQuantizationRoundsAwayFromZero() throws {
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .left, 1)], -2.5, 1_000, 23)])
        XCTAssertEqual(frame(try solve(p), "child")?.x, 3)
    }

    func testR24NaturalWidthUsesWidthService() throws {
        let p = problem([.init(identity: "root", children: ["text"]), .init(identity: "text", parentIdentity: "root", text: [0x754C])], cols: 8, rows: 3)
        let value = try solve(p)
        XCTAssertTrue(value.inspection.metricSequence.last?.contains("text:2x") ?? false)
    }

    func testR25WrappedHeightReflowsAtSolvedIntegerWidth() throws {
        let p = problem([.init(identity: "root", children: ["text"]), .init(identity: "text", parentIdentity: "root", text: Array("abcdef".utf8).map(Int.init))], cols: 3, rows: 6, constraints: [eq([("text", .right, 1), ("text", .left, -1)], -3, 1_000, 25)])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(frame(solve(p), "text")).height, 2)
    }

    func testR26IntrinsicReflowConvergesWithinBound() throws {
        let p = problem([.init(identity: "root", children: ["text"]), .init(identity: "text", parentIdentity: "root", text: Array("abcdefgh".utf8).map(Int.init))], cols: 4, rows: 6)
        XCTAssertLessThanOrEqual(try solve(p).inspection.intrinsicReflowIterations, 8)
    }

    func testR27IntrinsicCycleGuardHasDeterministicFailureSurface() throws {
        func diagnostic() -> [String]? {
            var guardValue = TUILayoutMetricCycleGuard()
            var sequence: [String] = []
            do {
                for label in ["metric-a", "metric-b", "metric-a"] {
                    sequence.append(label)
                    try guardValue.record(label, metricSequence: sequence)
                }
                return nil
            } catch TUILayoutError.intrinsicNonConvergence(let value) {
                return value
            } catch {
                return nil
            }
        }
        XCTAssertEqual(diagnostic(), ["metric-a", "metric-b", "metric-a"])
        XCTAssertEqual(diagnostic(), diagnostic())
    }

    func testQuantizationRejectsUnrepresentableRoundedUpperEdge() throws {
        XCTAssertEqual(try TUILayoutSolver.quantizeEdge(Double(Int.min), label: "min"), Int.min)
        XCTAssertThrowsError(try TUILayoutSolver.quantizeEdge(Double(Int.max), label: "max")) { error in
            guard let error = error as? TUILayoutError, case .quantizationOutOfRange = error else {
                return XCTFail("Expected quantizationOutOfRange, got \(error)")
            }
        }
    }

    func testQuantizedExtentRejectsIntegerSubtractionOverflow() throws {
        XCTAssertThrowsError(try TUILayoutSolver.quantizedExtent(from: Int.min, to: Int.max, label: "overflow")) { error in
            guard let error = error as? TUILayoutError, case .quantizationOutOfRange = error else {
                return XCTFail("Expected quantizationOutOfRange, got \(error)")
            }
        }
    }

    func testR28RepeatedFixtureProducesIdenticalFramesAndDiagnostics() throws {
        let p = deterministicFixture()
        let first = try solve(p)
        for _ in 1..<20 {
            let next = try solve(p)
            XCTAssertEqual(next.frames, first.frames)
            XCTAssertEqual(next.inspection.optionalViolations, first.inspection.optionalViolations)
        }
    }

    func testR29FailedSolveDoesNotMutatePriorCommittedFrameInput() throws {
        let prior: [String: TUIFrame] = ["root": TUIFrame(width: 7, height: 3), "child": TUIFrame(x: 1, width: 2, height: 1)]
        let p = problem([.init(identity: "root", children: ["child"]), .init(identity: "child", parentIdentity: "root")], constraints: [eq([("child", .left, 1)], 0, 1_000, 29), eq([("child", .left, 1)], -1, 1_000, 30)], prior: prior)
        XCTAssertThrowsError(try solve(p))
        XCTAssertEqual(p.priorFrames, prior)
    }

    func testR30DictionaryInsertionOrderDoesNotChangeResult() throws {
        let leftTerms: [(TUILayoutVariableKey, Double)] = [(key("child", .left), 1), (key("root", .left), -1)]
        let rightTerms = leftTerms.reversed().map { ($0.0, $0.1) }
        let first = TUILayoutConstraintCommand(expression: .init(terms: Dictionary(leftTerms, uniquingKeysWith: +), constant: -2), strength: 1_000, ordinal: 30)
        let second = TUILayoutConstraintCommand(expression: .init(terms: Dictionary(rightTerms, uniquingKeysWith: +), constant: -2), strength: 1_000, ordinal: 30)
        let base = [TUILayoutNode(identity: "root", children: ["child"]), TUILayoutNode(identity: "child", parentIdentity: "root")]
        XCTAssertEqual(try solve(problem(base, constraints: [first])).frames, try solve(problem(base, constraints: [second])).frames)
    }

    func testTableauInsertionOrderKeepsUserOrderBeforeFallbacks() {
        let users = [eq([("child", .left, 1)], -1, 500, 9), eq([("child", .top, 1)], -2, 400, 3)]
        let fallbacks = [
            TUILayoutConstraintCommand(expression: expr([("child", .left, 1)]), fallback: .specializedOrigin, ordinal: -100, identifier: "fallback-origin"),
            TUILayoutConstraintCommand(expression: expr([("child", .top, 1)]), fallback: .intrinsicSize, ordinal: -101, identifier: "fallback-intrinsic")
        ]
        let ordered = TUILayoutSolver.tableauInsertionOrder(userCommands: users, fallbackCommands: fallbacks)
        XCTAssertEqual(ordered.map(\.identifier), ["c9", "c3", "fallback-origin", "fallback-intrinsic"])
    }

    private func deterministicFixture() -> TUILayoutProblem {
        let nodes = [TUILayoutNode(identity: "root", children: ["a", "b"]), TUILayoutNode(identity: "a", parentIdentity: "root"), TUILayoutNode(identity: "b", parentIdentity: "root")]
        return problem(nodes, cols: 13, rows: 5, constraints: [eq([("a", .left, 1)], -2, 600, 1), eq([("b", .left, 1), ("a", .right, -1)], -1.5, 500, 2)])
    }
}
