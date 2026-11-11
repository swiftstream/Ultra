import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Stable identity assigned to an ordinary Ultra retained object.
package struct TUIIdentity: Hashable, Sendable, CustomStringConvertible {
    package let rawValue: String

    package init(_ rawValue: String = UUID().uuidString.lowercased()) {
        self.rawValue = rawValue
    }

    package var description: String { rawValue }
}

package struct TUIFrame: Sendable, Equatable {
    package var x: Int
    package var y: Int
    package var width: Int
    package var height: Int

    package init(x: Int = 0, y: Int = 0, width: Int = 0, height: Int = 0) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    package var rasterRect: Rect { Rect(x, y, width, height) }
}

/// Package-only seam implemented by Ultra's public U* objects. The runtime
/// never owns shadow view classes or exposes a second product graph.
@MainActor
package protocol TUIRetainedNode: AnyObject {
    var tuiIdentity: TUIIdentity { get }
    var tuiChildren: [any TUIRetainedNode] { get }
    var tuiParent: (any TUIRetainedNode)? { get }
    var tuiFrame: TUIFrame { get set }
    var tuiText: String? { get }
    var tuiIntrinsicHeight: Int { get }
    var tuiFocusable: Bool { get }
    var tuiEnabled: Bool { get }
    var tuiDisposed: Bool { get }
    var retainedRuntime: TUIRuntime? { get set }
    func layout(in frame: TUIFrame)
    func tuiSetRuntime(_ runtime: TUIRuntime?)
    func tuiActivate()
}

package protocol TUITextInputTarget: AnyObject {
    func receive(text: String)
}

package struct HeadlessFrameRecord {
    package let epoch: Int
    package let viewport: Viewport
    package let encodedFullRedrawBytes: [UInt8]
    package let cellSnapshot: [[Cell]]
    package let visibleHitMap: [[String?]]
    package let damage: [Coord]
}

package final class HeadlessFrameSink {
    package private(set) var frames: [HeadlessFrameRecord] = []
    package init() {}
    package func emit(_ frame: HeadlessFrameRecord) { frames.append(frame) }
}

private final class WeakRetainedNode {
    weak var value: (any TUIRetainedNode)?
    init(_ value: any TUIRetainedNode) { self.value = value }
}

private struct PointerCapture {
    let identity: TUIIdentity
    let generation: Int
}

/// Synchronous retained-tree runtime. It serializes event mutation, fences
/// rendering during State callbacks, and commits at most one frame per drain.
@MainActor
package final class TUIRuntime {
    package private(set) var root: (any TUIRetainedNode)?
    package private(set) var viewport: Viewport
    package let frameSink: HeadlessFrameSink
    package private(set) var pendingInvalidation = false
    package private(set) var scheduledFrameRequests = 0
    package private(set) var stateCallbackDepth = 0
    package private(set) var isDisposed = false

    private let widthService: WidthService
    private let surface: RasterSurface
    private weak var focusedNode: (any TUIRetainedNode)?
    private weak var textInputTarget: (any TUITextInputTarget)?
    private var pointerCapture: PointerCapture?
    private var visibleHitMap: [[String?]] = []
    private var hitMapGeneration: Int?
    private var viewportGeneration = 0
    private var nodesByIdentity: [String: WeakRetainedNode] = [:]
    private var pendingFullRedraw = true
    private var isDraining = false
    private var isExecutingMutation = false
    private var mutationQueue: [() -> Void] = []

    package var focusedNodeIdentity: TUIIdentity? { focusedNode?.tuiIdentity }
    package var capturedNodeIdentity: TUIIdentity? { pointerCapture?.identity }

    package init?(root: any TUIRetainedNode, viewport: Viewport) {
        guard root.tuiParent == nil, !root.tuiDisposed, root.retainedRuntime == nil else { return nil }
        guard let unicode = try? Unicode17Data.bundled() else { return nil }
        self.root = root
        self.viewport = viewport
        self.widthService = WidthService(data: unicode)
        self.surface = RasterSurface(viewport: viewport)
        self.frameSink = HeadlessFrameSink()
        let nodes = Self.descendants(of: root)
        let identities = nodes.map { $0.tuiIdentity.rawValue }
        precondition(Set(identities).count == identities.count, "retained identities must be unique within one runtime")
        nodesByIdentity = Dictionary(uniqueKeysWithValues: nodes.map { ($0.tuiIdentity.rawValue, WeakRetainedNode($0)) })
        root.tuiSetRuntime(self)
        root.layout(in: TUIFrame(width: viewport.cols, height: viewport.rows))
        scheduleInvalidation(fullRedraw: true)
    }

    package func send(_ event: Event) {
        enqueueMutation { [weak self] in self?.route(event) }
    }

    package func focus(_ node: (any TUIRetainedNode)?) {
        enqueueMutation { [weak self, weak node] in
            guard let self else { return }
            if let node, !self.isValidFocusTarget(node) { return }
            self.setFocusNow(node)
        }
    }

    package func setTextInputTarget(_ target: (any TUITextInputTarget)?) {
        enqueueMutation { [weak self, weak target] in self?.textInputTarget = target }
    }

    package func resize(to viewport: Viewport) {
        enqueueMutation { [weak self] in
            guard let self, !self.isDisposed else { return }
            self.viewport = viewport
            self.viewportGeneration += 1
            _ = self.surface.resize(to: viewport)
            self.visibleHitMap = []
            self.hitMapGeneration = nil
            self.pointerCapture = nil
            self.root?.layout(in: TUIFrame(width: viewport.cols, height: viewport.rows))
            if let focused = self.focusedNode, !self.isValidFocusTarget(focused) { self.setFocusNow(nil) }
            self.scheduleInvalidation(fullRedraw: true)
        }
    }

    @discardableResult
    package func drain() throws -> HeadlessFrameRecord? {
        guard !isDisposed, stateCallbackDepth == 0, !isDraining,
              pendingInvalidation || pendingFullRedraw,
              let root, !root.tuiDisposed else { return nil }
        isDraining = true
        defer { isDraining = false }
        pendingInvalidation = false
        pendingFullRedraw = false
        root.layout(in: TUIFrame(width: viewport.cols, height: viewport.rows))
        let nodes = Self.descendants(of: root).filter { !$0.tuiDisposed }
        let scene = nodes.compactMap { node -> SceneObject? in
            guard let text = node.tuiText else { return nil }
            return SceneObject(id: node.tuiIdentity.rawValue,
                               rect: node.tuiFrame.rasterRect,
                               style: .plain,
                               text: text.unicodeScalars.map { Int($0.value) })
        }
        let composition = P06Compositor.compose(objects: scene, viewport: viewport, service: widthService)
        let frame = surface.commit(composition)
        do {
            let encoded = try Encoder.encodeFullRedraw(frame)
            let record = HeadlessFrameRecord(epoch: frame.epoch,
                viewport: frame.viewport,
                encodedFullRedrawBytes: encoded.bytes,
                cellSnapshot: frame.cells,
                visibleHitMap: composition.hits,
                damage: frame.damage)
            frameSink.emit(record)
            visibleHitMap = composition.hits
            hitMapGeneration = viewportGeneration
            nodesByIdentity = Dictionary(uniqueKeysWithValues: nodes.map { ($0.tuiIdentity.rawValue, WeakRetainedNode($0)) })
            return record
        } catch {
            pendingInvalidation = true
            pendingFullRedraw = true
            throw error
        }
    }

    package func hitTest(x: Int, y: Int) -> (any TUIRetainedNode)? {
        guard !isDisposed, hitMapGeneration == viewportGeneration,
              y >= 0, y < visibleHitMap.count,
              x >= 0, x < visibleHitMap[y].count,
              let identity = visibleHitMap[y][x],
              let node = nodesByIdentity[identity]?.value, !node.tuiDisposed else { return nil }
        return node
    }

    package func dispose() {
        enqueueMutation { [weak self] in self?.disposeNow() }
    }

    package func viewTreeDidChange() { scheduleInvalidation() }

    package func viewWillDispose(_ node: any TUIRetainedNode) {
        guard !isDisposed else { return }
        if node === root {
            isDisposed = true
            root = nil
            focusedNode = nil
            pointerCapture = nil
            mutationQueue.removeAll()
            pendingInvalidation = false
            pendingFullRedraw = false
            visibleHitMap = []
            hitMapGeneration = nil
            nodesByIdentity.removeAll()
            return
        }
        if Self.contains(node, target: focusedNode) { setFocusNow(nil) }
        if let capture = pointerCapture,
           Self.contains(node, target: nodesByIdentity[capture.identity.rawValue]?.value) {
            pointerCapture = nil
        }
        nodesByIdentity.removeValue(forKey: node.tuiIdentity.rawValue)
        scheduleInvalidation()
    }

    package func buttonAvailabilityDidChange(_ node: any TUIRetainedNode) {
        if !node.tuiEnabled, focusedNode === node { setFocusNow(nil) }
        scheduleInvalidation()
    }

    package func applyStateValueChange(_ update: () -> Void) {
        guard !isDisposed else { return }
        update()
        scheduleInvalidation()
    }

    package func beginSynchronousStateCallback() {
        guard !isDisposed else { return }
        stateCallbackDepth += 1
    }

    package func endSynchronousStateCallback() {
        guard stateCallbackDepth > 0 else { return }
        stateCallbackDepth -= 1
    }

    private func enqueueMutation(_ mutation: @escaping () -> Void) {
        guard !isDisposed else { return }
        mutationQueue.append(mutation)
        guard !isExecutingMutation else { return }
        isExecutingMutation = true
        defer { isExecutingMutation = false }
        while !mutationQueue.isEmpty, !isDisposed { mutationQueue.removeFirst()() }
        if isDisposed { mutationQueue.removeAll() }
    }

    private func route(_ event: Event) {
        guard !isDisposed else { return }
        switch event {
        case .key(.enter, modifiers: let modifiers, phase: .press):
            if modifiers.isEmpty { focusedNode?.tuiActivate() }
        case .key(.tab, modifiers: let modifiers, phase: .press):
            moveFocus(reverse: modifiers.contains(.shift))
        case .text(let value):
            if let textInputTarget { textInputTarget.receive(text: value) }
            else if value == " " { focusedNode?.tuiActivate() }
        case .pointer(let pointer): route(pointer)
        default: break
        }
    }

    private func route(_ pointer: Pointer) {
        guard pointer.button == .left else { return }
        switch pointer.action {
        case .press:
            pointerCapture = nil
            guard let cell = pointer.cell,
                  let node = hitTest(x: cell.x, y: cell.y), isValidFocusTarget(node) else { return }
            setFocusNow(node)
            pointerCapture = PointerCapture(identity: node.tuiIdentity, generation: viewportGeneration)
        case .release:
            defer { pointerCapture = nil }
            guard let capture = pointerCapture, capture.generation == viewportGeneration,
                  hitMapGeneration == viewportGeneration, let cell = pointer.cell,
                  let node = hitTest(x: cell.x, y: cell.y), node.tuiIdentity == capture.identity,
                  isValidFocusTarget(node) else { return }
            node.tuiActivate()
        case .motion, .drag: return
        }
    }

    private func moveFocus(reverse: Bool) {
        guard let root, !root.tuiDisposed else { return }
        let candidates = Self.descendants(of: root).filter(isValidFocusTarget)
        guard !candidates.isEmpty else { setFocusNow(nil); return }
        guard let focusedNode, let index = candidates.firstIndex(where: { $0 === focusedNode }) else {
            setFocusNow(reverse ? candidates.last : candidates.first)
            return
        }
        let next = reverse ? (index == 0 ? candidates.count - 1 : index - 1) : (index + 1) % candidates.count
        setFocusNow(candidates[next])
    }

    private func isValidFocusTarget(_ node: any TUIRetainedNode) -> Bool {
        guard !isDisposed, !node.tuiDisposed, node.tuiFocusable, node.tuiEnabled,
              let root, !root.tuiDisposed else { return false }
        return Self.contains(root, target: node)
    }

    private func setFocusNow(_ node: (any TUIRetainedNode)?) {
        guard focusedNode !== node else { return }
        focusedNode = node
        scheduleInvalidation()
    }

    private func scheduleInvalidation(fullRedraw: Bool = false) {
        guard !isDisposed, let root, !root.tuiDisposed else { return }
        if !pendingInvalidation { pendingInvalidation = true; scheduledFrameRequests += 1 }
        if fullRedraw { pendingFullRedraw = true }
    }

    private func disposeNow() {
        guard !isDisposed else { return }
        isDisposed = true
        pendingInvalidation = false
        pendingFullRedraw = false
        stateCallbackDepth = 0
        focusedNode = nil
        pointerCapture = nil
        visibleHitMap = []
        hitMapGeneration = nil
        nodesByIdentity.removeAll()
        let oldRoot = root
        root = nil
        oldRoot?.tuiSetRuntime(nil)
    }

    private static func descendants(of root: any TUIRetainedNode) -> [any TUIRetainedNode] {
        [root] + root.tuiChildren.flatMap { descendants(of: $0) }
    }

    private static func contains(_ root: any TUIRetainedNode, target: (any TUIRetainedNode)?) -> Bool {
        guard let target else { return false }
        return root === target || root.tuiChildren.contains { contains($0, target: target) }
    }
}

/// Package-only native-terminal adapter using the accepted P04 session and the
/// same ordinary Ultra retained tree. It preserves P07's native wait,
/// resize, suspend/resume, signal, and teardown ordering without a demo graph.
@MainActor
package final class TerminalHost {
    private let root: any TUIRetainedNode
    private let native: POSIXNativeAdapter
    private let session: TerminalSession
    private var runtime: TUIRuntime?
    private let parser = Parser()

    package init(root: any TUIRetainedNode) {
        self.root = root
        self.native = POSIXNativeAdapter()
        self.session = TerminalSession(native: native, epochModePolicy: .keyboardSafe)
    }

    package func run() {
        guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else { return }
        do {
            try session.start()
            guard session.latestColumns > 0, session.latestRows > 0 else {
                _ = session.finalTeardown(reason: .thrownError)
                return
            }
            guard let runtime = TUIRuntime(
                root: root,
                viewport: Viewport(cols: Int(session.latestColumns), rows: Int(session.latestRows))
            ) else {
                _ = session.finalTeardown(reason: .thrownError)
                return
            }
            self.runtime = runtime
            guard let initial = try runtime.drain() else {
                runtime.dispose()
                _ = session.finalTeardown(reason: .thrownError)
                return
            }
            try write(initial.encodedFullRedrawBytes, label: "UltraTUI initial frame")
            try eventLoop(runtime)
        } catch {
            runtime?.dispose()
            if !session.isTerminalState { _ = session.finalTeardown(reason: .thrownError) }
        }
    }

    private func eventLoop(_ runtime: TUIRuntime) throws {
        #if os(Linux)
        var awaitingResume = false
        #endif
        while true {
            switch native.waitForEvent(timeoutMilliseconds: 50) {
            case .terminalInput(let bytes):
                #if os(Linux)
                if awaitingResume {
                    runtime.dispose()
                    _ = session.finalTeardown(reason: .thrownError)
                    return
                }
                #endif
                var offset = 0
                var shouldQuit = false
                while offset < bytes.count && !shouldQuit {
                    let result = parser.feed(Array(bytes[offset...]))
                    offset += result.consumed
                    for event in result.events {
                        if case .text("q") = event { shouldQuit = true; break }
                        if case .text("Q") = event { shouldQuit = true; break }
                        runtime.send(event)
                    }
                    guard result.consumed > 0 || !result.events.isEmpty else {
                        runtime.dispose()
                        _ = session.finalTeardown(reason: .thrownError)
                        return
                    }
                }
                if shouldQuit {
                    runtime.dispose()
                    let result = session.finalTeardown(reason: .ownerClose)
                    guard result.clean else { return }
                    try write(Array("\r\n".utf8), label: "UltraTUI exit")
                    return
                }
                try drainAndWrite(runtime)

            case .timeout:
                #if os(Linux)
                if awaitingResume { continue }
                #endif
                if parser.state == .escPending {
                    parser.expireEscapeAmbiguity()
                    for event in parser.drain() { runtime.send(event) }
                }
                try drainAndWrite(runtime)

            case .interrupted:
                continue

            case .terminalLoss:
                _ = session.handleTerminalLoss()
                runtime.dispose()
                return

            case .notifications(let notifications):
                for notification in notifications {
                    switch session.handleNotification(notification) {
                    case .ignored, .ignoredTerminalState:
                        continue
                    case .sigintClosed:
                        runtime.dispose()
                        return
                    case .resizeInvalidated(_, let columns, let rows, let pending):
                        if pending {
                            try redrawAfterResize(columns: columns, rows: rows, runtime: runtime)
                        }
                    case .suspendRequested:
                        #if os(Linux)
                        guard session.state == .suspended else {
                            runtime.dispose()
                            _ = session.finalTeardown(reason: .thrownError)
                            return
                        }
                        awaitingResume = true
                        #endif
                        continue
                    case .suspendFailed:
                        runtime.dispose()
                        return
                    case .resumeCompleted:
                        #if os(Linux)
                        guard awaitingResume && session.state == .active else {
                            runtime.dispose()
                            _ = session.finalTeardown(reason: .thrownError)
                            return
                        }
                        awaitingResume = false
                        #endif
                        guard session.latestColumns > 0, session.latestRows > 0 else {
                            runtime.dispose()
                            _ = session.finalTeardown(reason: .thrownError)
                            return
                        }
                        runtime.resize(to: Viewport(cols: Int(session.latestColumns), rows: Int(session.latestRows)))
                        session.drainResizeInvalidation()
                        try drainAndWrite(runtime)
                    case .resumeFailed:
                        runtime.dispose()
                        return
                    }
                }
            }
        }
    }

    private func redrawAfterResize(columns: UInt16, rows: UInt16, runtime: TUIRuntime) throws {
        guard columns > 0, rows > 0 else {
            runtime.dispose()
            _ = session.finalTeardown(reason: .thrownError)
            return
        }
        runtime.resize(to: Viewport(cols: Int(columns), rows: Int(rows)))
        session.drainResizeInvalidation()
        try drainAndWrite(runtime)
    }

    private func drainAndWrite(_ runtime: TUIRuntime) throws {
        guard let frame = try runtime.drain() else { return }
        try write(frame.encodedFullRedrawBytes, label: "UltraTUI frame")
    }

    private func write(_ bytes: [UInt8], label: String) throws {
        let receipt = native.writeControlBytes(bytes, label: label)
        guard receipt.succeeded else {
            throw SessionError.nativeOperationFailed(operation: receipt.operation, code: receipt.errorCode)
        }
    }
}
