#if os(Linux) && ULTRA_GTK_BACKEND

import Foundation
import UltraGTK

@MainActor
protocol _GTKWindowTabGroupRuntimeBinding: AnyWindowTabGroup {
    var _gtkMaterializedWindowCount: Int { get }
    func _bindGTKRuntime(to application: GTKApplication)
    func _teardownGTKRuntime()
}

@MainActor
protocol _GTKWindowTabCollectionTeardown: AnyWindowTabCollection {
    func _teardownGTKCollection()
}

extension WindowTabForEach: _GTKWindowTabCollectionTeardown {
    func _teardownGTKCollection() { _teardownGTKWindowTabCollection() }
}

@MainActor
struct _GTKWindowTabGroupSnapshot<Id: Hashable> {
    struct Window {
        let id: UUID
        let tabIds: [AnyHashable]
        let selectedTabId: AnyHashable?
    }
    let windows: [Window]
    let activeWindowId: UUID?
    let tabs: [AnyHashable: AnyWindowTab]
}

/// GTK windows and notebooks are a reconciliation projection of one logical layout.
@MainActor
final class _GTKWindowTabGroupRuntime<Id: Hashable> {
    private final class Presentation {
        let windowId: UUID
        let window: GTKWindow
        let notebook: GTKNotebook
        var emptyWindowRoot: BodyBuilderItemable?
        var emptyWindowView: GTKView?
        var didResolveEmptyWindowContent = false
        var isShowingEmptyWindow = false
        var signalConnections: [GTKNotebookSignalConnection] = []
        var tearOutConnection: GTKNotebookTearOutConnection?
        var provisionalToken: UUID?

        init(
            windowId: UUID,
            window: GTKWindow,
            notebook: GTKNotebook,
            emptyWindowRoot: BodyBuilderItemable? = nil,
            emptyWindowView: GTKView? = nil,
            isShowingEmptyWindow: Bool = false,
            provisionalToken: UUID? = nil
        ) {
            self.windowId = windowId
            self.window = window
            self.notebook = notebook
            self.emptyWindowRoot = emptyWindowRoot
            self.emptyWindowView = emptyWindowView
            self.isShowingEmptyWindow = isShowingEmptyWindow
            self.provisionalToken = provisionalToken
        }

        func disconnect() {
            tearOutConnection?.disconnect()
            tearOutConnection = nil
            signalConnections.forEach { $0.disconnect() }
            signalConnections.removeAll(keepingCapacity: false)
        }
    }

    private struct NativeTransfer {
        let token: UInt64
        let runtimeGeneration: UUID
        let pageGeneration: UInt64
        let page: OpaquePointer
        let tabId: AnyHashable
        let sourceWindowId: UUID
        let capturedDesiredGeneration: UInt64
        var removed = false
        var added = false
        var reordered = false
        var selected = false
        var selectionSequence: UInt64?
    }

    private final class PendingTearout {
        let token: UUID
        let runtimeGeneration: UUID
        let reservedWindowId: UUID
        let sourceWindowId: UUID
        let tabId: AnyHashable
        let page: OpaquePointer
        let capturedDesiredGeneration: UInt64
        let pageGeneration: UInt64
        let presentation: Presentation
        var pageAddedObserved = false
        var idle: GTKNativeIdle?

        init(
            token: UUID,
            runtimeGeneration: UUID,
            reservedWindowId: UUID,
            sourceWindowId: UUID,
            tabId: AnyHashable,
            page: OpaquePointer,
            capturedDesiredGeneration: UInt64,
            pageGeneration: UInt64,
            presentation: Presentation
        ) {
            self.token = token
            self.runtimeGeneration = runtimeGeneration
            self.reservedWindowId = reservedWindowId
            self.sourceWindowId = sourceWindowId
            self.tabId = tabId
            self.page = page
            self.capturedDesiredGeneration = capturedDesiredGeneration
            self.pageGeneration = pageGeneration
            self.presentation = presentation
        }
    }

    private weak var owner: WindowTabGroup<Id>?
    private var application: GTKApplication?
    private let notebookGroupName = "Ultra.WindowTabGroup.\(UUID().uuidString)"
    private let runtimeGeneration = UUID()
    private var desiredGeneration: UInt64 = 0
    private var nextTransferToken: UInt64 = 0
    private var nextNativeSelectionSequence: UInt64 = 0
    private var presentationAllocationCount = 0
    private var pageGenerations: [AnyHashable: UInt64] = [:]
    private var presentations: [UUID: Presentation] = [:]
    private var pendingTearouts: [UUID: PendingTearout] = [:]
    private var pendingTearoutByTabId: [AnyHashable: UUID] = [:]
    private var orderedTabIds: [UUID: [AnyHashable]] = [:]
    private var transfers: [AnyHashable: NativeTransfer] = [:]
    private var nativeTransferIdle: GTKNativeIdle?
    private var pendingCloseIdles: [UUID: GTKNativeIdle] = [:]
    private var isReconciling = false
    private var pendingSnapshot: _GTKWindowTabGroupSnapshot<Id>?
    private var nativeMutationDepth = 0
    private var isTerminal = false
    package private(set) var _gtkNativeEventTrace: [String] = []

    var applicationRuntime: GTKMainActorRuntime {
        guard let application else { fatalError("GTK WindowTabGroup runtime is not bound") }
        return application.runtime
    }

    var presentationCount: Int { presentations.count }
    var presentationAllocations: Int { presentationAllocationCount }
    package var _gtkNotebookGroupNameForTesting: String { notebookGroupName }

    init(owner: WindowTabGroup<Id>, application: GTKApplication) {
        self.owner = owner
        self.application = application
    }

    func isBound(to application: GTKApplication) -> Bool { self.application === application }

    func desiredStateDidChange() {
        guard !isTerminal else { return }
        desiredGeneration &+= 1
    }

    func reconcile(snapshot: _GTKWindowTabGroupSnapshot<Id>) {
        guard !isTerminal, application != nil else { return }
        if isReconciling {
            pendingSnapshot = snapshot
            return
        }
        isReconciling = true
        defer {
            if isTerminal { pendingSnapshot = nil }
            isReconciling = false
        }
        var next = snapshot
        while true {
            guard !isTerminal else {
                pendingSnapshot = nil
                break
            }
            pendingSnapshot = nil
            nativeMutationDepth += 1
            do {
                defer { nativeMutationDepth -= 1 }
                reconcileOnce(next)
            }
            guard !isTerminal else {
                pendingSnapshot = nil
                break
            }
            guard let pending = pendingSnapshot else { break }
            next = pending
        }
    }

    func removeTab(id: AnyHashable, tab: AnyWindowTab) {
        guard let gtkTab = tab as? _GTKWindowTab else { return }
        retireTransfer(for: id)
        pageGenerations[id, default: 0] &+= 1
        nativeMutationDepth += 1
        for presentation in presentations.values {
            let index = presentation.notebook.index(of: gtkTab.pageHost)
            if index >= 0 {
                presentation.notebook.removePage(at: index)
                orderedTabIds[presentation.windowId]?.removeAll { $0 == id }
            }
        }
        for pending in pendingTearouts.values {
            let index = pending.presentation.notebook.index(of: gtkTab.pageHost)
            if index >= 0 { pending.presentation.notebook.removePage(at: index) }
        }
        nativeMutationDepth -= 1
        gtkTab._detachGTKRuntime()
    }

    func tabIds(in windowId: UUID) -> [AnyHashable] { orderedTabIds[windowId] ?? [] }

    func selectedTabId(in windowId: UUID) -> AnyHashable? {
        guard let presentation = presentations[windowId] else { return nil }
        let index = Int(presentation.notebook.currentPageIndex)
        let ids = orderedTabIds[windowId] ?? []
        guard ids.indices.contains(index) else { return nil }
        return ids[index]
    }

    func notebook(for windowId: UUID) -> GTKNotebook? { presentations[windowId]?.notebook }
    func window(for windowId: UUID) -> GTKWindow? { presentations[windowId]?.window }
    func isShowingEmptyWindowContent(for windowId: UUID) -> Bool {
        presentations[windowId]?.isShowingEmptyWindow ?? false
    }
    func emptyWindowView(for windowId: UUID) -> GTKView? {
        presentations[windowId]?.emptyWindowView
    }
    func nativePage(for id: AnyHashable) -> GTKBox? {
        (owner?._gtkRegisteredTab(for: id) as? _GTKWindowTab)?.pageHost
    }

    func provisionalWindowId(for id: AnyHashable) -> UUID? {
        guard let token = pendingTearoutByTabId[id] else { return nil }
        return pendingTearouts[token]?.reservedWindowId
    }

    func provisionalNotebook(for id: AnyHashable) -> GTKNotebook? {
        guard let token = pendingTearoutByTabId[id] else { return nil }
        return pendingTearouts[token]?.presentation.notebook
    }

    func requestTearoutForTesting(tabId: AnyHashable) -> UUID? {
        guard let tab = owner?._gtkRegisteredTab(for: tabId) as? _GTKWindowTab,
              let typedId = tabId.base as? Id,
              let windowId = owner?.layoutState.wrappedValue.window(containing: typedId)?.id else { return nil }
        guard requestTearout(page: tab.pageHost.withNativeWidget { $0 }, sourceWindowId: windowId) != nil,
              let token = pendingTearoutByTabId[tabId] else { return nil }
        return pendingTearouts[token]?.reservedWindowId
    }

    func tearoutTokenForTesting(tabId: AnyHashable) -> UUID? {
        pendingTearoutByTabId[tabId]
    }

    func replayTearoutSettlementForTesting(token: UUID) {
        settleTearout(token: token)
    }

    func nativeSignalConnections(for windowId: UUID) -> Int {
        presentations[windowId]?.signalConnections.count ?? 0
    }

    func replaySignalOrderForTesting(tabId: AnyHashable, signals: [String], windowId: UUID) {
        guard let tab = owner?._gtkRegisteredTab(for: tabId) as? _GTKWindowTab else { return }
        retireTransfer(for: tabId)
        let page = tab.pageHost.withNativeWidget { $0 }
        for signal in signals {
            let kind: NativeSignalKind
            switch signal {
            case "page-added": kind = .added
            case "page-removed": kind = .removed
            case "page-reordered": kind = .reordered
            case "switch-page": kind = .selected
            default: continue
            }
            observeNativeSignal(kind, page: page, index: 0, windowId: windowId)
        }
    }

    func teardown() {
        guard !isTerminal else { return }
        isTerminal = true
        pendingSnapshot = nil

        // Retire tokens and callbacks before releasing any native presentation.
        nativeTransferIdle?.cancel()
        nativeTransferIdle = nil
        transfers.removeAll(keepingCapacity: false)
        pendingCloseIdles.values.forEach { $0.cancel() }
        pendingCloseIdles.removeAll(keepingCapacity: false)
        let pending = Array(pendingTearouts.values)
        pendingTearouts.removeAll(keepingCapacity: false)
        pendingTearoutByTabId.removeAll(keepingCapacity: false)
        pending.forEach { $0.idle?.cancel(); $0.presentation.disconnect() }
        presentations.values.forEach { $0.disconnect() }

        // If a live page reached a provisional notebook, return that exact host before
        // destroying the provisional destination. Deleted tabs are simply retired.
        nativeMutationDepth += 1
        for item in pending {
            if let tab = owner?._gtkRegisteredTab(for: item.tabId) as? _GTKWindowTab,
               let typedId = item.tabId.base as? Id,
               let windowId = owner?.layoutState.wrappedValue.window(containing: typedId)?.id,
               let target = presentations[windowId],
               item.presentation.notebook.index(of: tab.pageHost) >= 0 {
                item.presentation.notebook.detachTab(tab.pageHost)
                if target.notebook.index(of: tab.pageHost) < 0 {
                    _ = target.notebook.insertPage(tab.pageHost, label: tab.tabLabel, at: -1)
                }
            } else if item.presentation.notebook.pageCount > 0 {
                item.presentation.notebook.removePage(at: 0)
            }
            detachEmptyWindowView(item.presentation)
            item.presentation.window.setChild(nil)
            item.presentation.window.destroy()
        }

        let registeredTabs = owner?._gtkRegisteredTabs ?? [:]
        for tab in registeredTabs.values {
            guard let gtkTab = tab as? _GTKWindowTab else { continue }
            for presentation in presentations.values {
                let index = presentation.notebook.index(of: gtkTab.pageHost)
                if index >= 0 { presentation.notebook.removePage(at: index) }
            }
            gtkTab._detachGTKRuntime()
        }
        nativeMutationDepth -= 1
        for presentation in presentations.values {
            detachEmptyWindowView(presentation)
            presentation.window.setChild(nil)
            presentation.window.destroy()
        }
        presentations.removeAll(keepingCapacity: false)
        orderedTabIds.removeAll(keepingCapacity: false)
        pageGenerations.removeAll(keepingCapacity: false)
        application = nil
        owner = nil
    }

    private func reconcileOnce(_ snapshot: _GTKWindowTabGroupSnapshot<Id>) {
        guard let application else { return }
        let desiredWindowIds = Set(snapshot.windows.map(\.id))

        // Root every target presentation before moving any stable page host.
        for group in snapshot.windows {
            guard isActive(in: application) else { return }
            guard presentations[group.id] == nil else { continue }
            let presentation = makePresentation(
                windowId: group.id,
                application: application,
                showEmptyWindow: group.tabIds.isEmpty
            )
            guard isActive(in: application) else { return }
            connectCommittedPresentation(presentation)
            owner?._gtkSetMaterializationState(.materializedNative(connection: .connected), for: group.id)
            guard isActive(in: application) else { return }
        }

        guard isActive(in: application) else { return }
        for id in snapshot.tabs.keys where snapshot.windows.contains(where: { $0.tabIds.contains(id) }) {
            guard isActive(in: application) else { return }
            guard let tab = snapshot.tabs[id] as? _GTKWindowTab else {
                preconditionFailure("GTK WindowTabGroup contains a non-GTK tab")
            }
            tab._attachGTKRuntime(application.runtime)
            guard isActive(in: application) else { return }
        }

        for group in snapshot.windows {
            guard isActive(in: application) else { return }
            guard let target = presentations[group.id] else { continue }
            if group.tabIds.isEmpty {
                showEmptyWindowContent(in: target)
            } else {
                showNotebook(in: target)
            }
            guard isActive(in: application) else { return }
            for (desiredIndex, id) in group.tabIds.enumerated() {
                guard isActive(in: application) else { return }
                guard let tab = snapshot.tabs[id] as? _GTKWindowTab else { continue }
                let page = tab.pageHost
                if let source = presentation(containing: page), source.notebook !== target.notebook {
                    let sourceIndex = source.notebook.index(of: page)
                    if sourceIndex >= 0 { source.notebook.removePage(at: sourceIndex) }
                }
                let currentIndex = target.notebook.index(of: page)
                if currentIndex < 0 {
                    let at = Int32(min(max(desiredIndex, 0), Int(target.notebook.pageCount)))
                    precondition(target.notebook.insertPage(page, label: tab.tabLabel, at: at) >= 0,
                                 "GTK WindowTab page could not be inserted into its target notebook")
                } else if currentIndex != Int32(desiredIndex) {
                    target.notebook.reorderPage(page, to: Int32(desiredIndex))
                }
                target.notebook.setTabReorderable(true, for: page)
                target.notebook.setTabDetachable(true, for: page)
            }
            if let selectedTabId = group.selectedTabId,
               let selected = snapshot.tabs[selectedTabId] as? _GTKWindowTab {
                selected.materialize()
                guard isActive(in: application) else { return }
                let index = target.notebook.index(of: selected.pageHost)
                if index >= 0 { target.notebook.currentPageIndex = index }
            }
            orderedTabIds[group.id] = group.tabIds
        }

        guard isActive(in: application) else { return }
        let retiredIds = Set(presentations.keys).subtracting(desiredWindowIds)
        for id in retiredIds {
            guard isActive(in: application) else { return }
            guard let presentation = presentations[id] else { continue }
            precondition(
                presentation.notebook.pageCount == 0,
                "GTK WindowTabGroup cannot destroy retired presentation \(id) with \(presentation.notebook.pageCount) page(s)"
            )
            presentation.disconnect()
            detachEmptyWindowView(presentation)
            presentation.window.setChild(nil)
            presentation.window.destroy()
            presentations.removeValue(forKey: id)
            orderedTabIds.removeValue(forKey: id)
            owner?._gtkWindowDidDiscard(id)
            guard isActive(in: application) else { return }
        }
        for group in snapshot.windows {
            guard isActive(in: application) else { return }
            presentations[group.id]?.window.present()
        }
        guard isActive(in: application) else { return }
        if let activeId = snapshot.activeWindowId {
            presentations[activeId]?.window.present()
        }
    }

    private func makePresentation(
        windowId: UUID,
        application: GTKApplication,
        token: UUID? = nil,
        showEmptyWindow: Bool = false
    ) -> Presentation {
        presentationAllocationCount += 1
        let window = application.makeWindow()
        let notebook = GTKNotebook()
        notebook.groupName = notebookGroupName
        let presentation = Presentation(
            windowId: windowId,
            window: window,
            notebook: notebook,
            provisionalToken: token
        )
        if token == nil {
            // A committed emptyWindow builder can synchronously retire this runtime.
            // Publish ownership first so teardown can destroy this just-created window.
            presentations[windowId] = presentation
            orderedTabIds[windowId] = []
            resolveEmptyWindowContent(for: presentation)
            guard isActive(in: application) else { return presentation }
        }
        let shouldShowEmptyWindow = showEmptyWindow && presentation.emptyWindowView != nil
        presentation.isShowingEmptyWindow = shouldShowEmptyWindow
        if shouldShowEmptyWindow, let emptyWindowView = presentation.emptyWindowView {
            window.setChild(emptyWindowView)
            (emptyWindowView as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
            (emptyWindowView as? _GTKRuntimeAttachable)?._attachGTKRuntime(application.runtime)
        } else {
            window.setChild(notebook)
        }
        return presentation
    }

    private func resolveEmptyWindowContent(for presentation: Presentation) {
        guard !presentation.didResolveEmptyWindowContent,
              presentation.provisionalToken == nil else { return }
        presentation.didResolveEmptyWindowContent = true
        guard let built = owner?._gtkMakeEmptyWindowRoot(for: presentation.windowId) else { return }
        guard !isTerminal else { return }
        let roots = built.bodyBuilderItem._flatten()
        precondition(roots.count <= 1, "Ultra GTK emptyWindow requires at most one effective root view")
        if let root = roots.first {
            guard let view = root as? GTKView else {
                preconditionFailure("Unsupported Ultra GTK emptyWindow root view")
            }
            presentation.emptyWindowRoot = root
            presentation.emptyWindowView = view
        }
    }

    private func isActive(in application: GTKApplication) -> Bool {
        !isTerminal && self.application === application
    }

    private func showEmptyWindowContent(in presentation: Presentation) {
        guard !presentation.isShowingEmptyWindow,
              let emptyWindowView = presentation.emptyWindowView else { return }
        presentation.window.setChild(emptyWindowView)
        (emptyWindowView as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
        (emptyWindowView as? _GTKRuntimeAttachable)?._attachGTKRuntime(applicationRuntime)
        presentation.isShowingEmptyWindow = true
    }

    private func showNotebook(in presentation: Presentation) {
        guard presentation.isShowingEmptyWindow else { return }
        if let emptyWindowView = presentation.emptyWindowView {
            (emptyWindowView as? _GTKRuntimeAttachable)?._detachGTKRuntime()
            (emptyWindowView as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
        }
        presentation.window.setChild(presentation.notebook)
        presentation.isShowingEmptyWindow = false
        connectTearOutIfNeeded(presentation)
    }

    private func detachEmptyWindowView(_ presentation: Presentation) {
        guard presentation.isShowingEmptyWindow else { return }
        if let emptyWindowView = presentation.emptyWindowView {
            (emptyWindowView as? _GTKRuntimeAttachable)?._detachGTKRuntime()
            (emptyWindowView as? any _GTKLayoutConstraintHost)?._layoutNotifyHierarchyChanged()
        }
        presentation.isShowingEmptyWindow = false
    }

    private func presentation(containing page: GTKView) -> Presentation? {
        presentations.values.first { $0.notebook.index(of: page) >= 0 }
            ?? pendingTearouts.values.first { $0.presentation.notebook.index(of: page) >= 0 }?.presentation
    }

    private func connectCommittedPresentation(_ presentation: Presentation) {
        let windowId = presentation.windowId
        let notebook = presentation.notebook
        let runtime = applicationRuntime
        func required(_ connection: GTKNotebookSignalConnection?) -> GTKNotebookSignalConnection {
            guard let connection else { preconditionFailure("GTK notebook signal connection failed") }
            return connection
        }
        presentation.signalConnections = [
            required(.connectPageAdded(to: notebook, runtime: runtime) { [weak self] page, index in
                self?.observeNativeSignal(.added, page: page, index: index, windowId: windowId)
            }),
            required(.connectPageRemoved(to: notebook, runtime: runtime) { [weak self] page, index in
                self?.observeNativeSignal(.removed, page: page, index: index, windowId: windowId)
            }),
            required(.connectPageReordered(to: notebook, runtime: runtime) { [weak self] page, index in
                self?.observeNativeSignal(.reordered, page: page, index: index, windowId: windowId)
            }),
            required(.connectSwitchPage(to: notebook, runtime: runtime) { [weak self] page, index in
                self?.observeNativeSignal(.selected, page: page, index: index, windowId: windowId)
            }),
            required(.connectCloseRequest(to: presentation.window, runtime: runtime) { [weak self] in
                self?.requestNativeWindowClose(windowId: windowId) ?? true
            })
        ]
        _gtkNativeEventTrace.append(
            "committed-signals-connected:\(windowId.uuidString):\(presentation.signalConnections.count)"
        )
        connectTearOutIfNeeded(presentation)
    }

    private func connectTearOutIfNeeded(_ presentation: Presentation) {
        guard presentation.tearOutConnection == nil,
              !presentation.isShowingEmptyWindow else { return }
        let windowId = presentation.windowId
        presentation.tearOutConnection = GTKNotebookTearOutConnection.connect(
            to: presentation.notebook,
            runtime: applicationRuntime
        ) { [weak self] page in self?.requestTearout(page: page, sourceWindowId: windowId) }
        guard presentation.tearOutConnection != nil else {
            preconditionFailure("GTK notebook semantic tear-out connection failed")
        }
        _gtkNativeEventTrace.append("tearout-connected:\(windowId.uuidString)")
    }

    private func connectProvisionalPresentation(_ pending: PendingTearout) {
        let presentation = pending.presentation
        let token = pending.token
        let runtime = applicationRuntime
        guard let added = GTKNotebookSignalConnection.connectPageAdded(
            to: presentation.notebook,
            runtime: runtime,
            callback: { [weak self] page, _ in self?.observeProvisionalPageAdded(page, token: token) }
        ), let close = GTKNotebookSignalConnection.connectCloseRequest(
            to: presentation.window,
            runtime: runtime,
            callback: { [weak self] in
                self?.scheduleTearoutAbort(token: token)
                return true
            }
        ) else { preconditionFailure("GTK provisional notebook signal connection failed") }
        presentation.signalConnections = [added, close]
    }

    private enum NativeSignalKind: String {
        case added = "page-added"
        case removed = "page-removed"
        case reordered = "page-reordered"
        case selected = "switch-page"
    }

    private func observeProvisionalPageAdded(_ page: OpaquePointer, token: UUID) {
        guard !isTerminal, let pending = pendingTearouts[token],
              pending.runtimeGeneration == runtimeGeneration, pending.page == page else { return }
        pending.pageAddedObserved = true
        _gtkNativeEventTrace.append("provisional-page-added:\(token.uuidString)")
    }

    private func observeNativeSignal(_ kind: NativeSignalKind, page: OpaquePointer, index: UInt32, windowId: UUID) {
        guard !isTerminal else { return }
        _gtkNativeEventTrace.append("signal-enter:\(kind.rawValue):\(index)")
        defer { _gtkNativeEventTrace.append("signal-exit:\(kind.rawValue):\(index)") }
        guard nativeMutationDepth == 0, let (tabId, _) = registeredTab(for: page),
              let typedId = tabId.base as? Id,
              owner?.layoutState.wrappedValue.window(containing: typedId)?.id != nil else { return }
        if let pendingToken = pendingTearoutByTabId[tabId],
           let pending = pendingTearouts[pendingToken], pending.page == page {
            _gtkNativeEventTrace.append("signal-observed-during-tearout:\(kind.rawValue):\(windowId.uuidString)")
            return
        }

        var transfer: NativeTransfer
        if var current = transfers[tabId], current.page == page,
           current.runtimeGeneration == runtimeGeneration {
            switch kind {
            case .added: current.added = true
            case .removed: current.removed = true
            case .reordered: current.reordered = true
            case .selected:
                current.selected = true
                nextNativeSelectionSequence &+= 1
                current.selectionSequence = nextNativeSelectionSequence
            }
            transfer = current
        } else {
            retireTransfer(for: tabId)
            guard let sourceId = owner?.layoutState.wrappedValue.window(containing: typedId)?.id else { return }
            nextTransferToken &+= 1
            pageGenerations[tabId, default: 0] &+= 1
            transfer = NativeTransfer(
                token: nextTransferToken,
                runtimeGeneration: runtimeGeneration,
                pageGeneration: pageGenerations[tabId]!,
                page: page,
                tabId: tabId,
                sourceWindowId: sourceId,
                capturedDesiredGeneration: desiredGeneration
            )
            switch kind {
            case .added: transfer.added = true
            case .removed: transfer.removed = true
            case .reordered: transfer.reordered = true
            case .selected:
                transfer.selected = true
                nextNativeSelectionSequence &+= 1
                transfer.selectionSequence = nextNativeSelectionSequence
            }
        }

        transfers[tabId] = transfer
        if nativeTransferIdle == nil {
            guard let idle = applicationRuntime.scheduleNativeIdle({ [weak self] in
                self?.settleNativeTransfers()
            }) else {
                transfers.removeValue(forKey: tabId)
                reconcileCurrentDesiredLayout()
                return
            }
            nativeTransferIdle = idle
        }
        _ = windowId
    }

    private func registeredTab(for page: OpaquePointer) -> (AnyHashable, _GTKWindowTab)? {
        guard let tabs = owner?._gtkRegisteredTabs else { return nil }
        for (id, tab) in tabs {
            guard let gtkTab = tab as? _GTKWindowTab,
                  gtkTab.pageHost.withNativeWidget({ $0 }) == page else { continue }
            return (id, gtkTab)
        }
        return nil
    }

    private func retireTransfer(for tabId: AnyHashable) {
        guard transfers.removeValue(forKey: tabId) != nil else { return }
        pageGenerations[tabId, default: 0] &+= 1
        if transfers.isEmpty {
            nativeTransferIdle?.cancel()
            nativeTransferIdle = nil
        }
    }

    private func settleNativeTransfers() {
        guard !isTerminal else { return }
        nativeTransferIdle = nil
        let pending = transfers.values.sorted { $0.token < $1.token }
        transfers.removeAll(keepingCapacity: true)

        // GTK emits a source-neighbor switch-page while detaching the selected tab.
        // Settle every structural observation in this main-loop batch first so that
        // the incidental selection can reconcile against the committed membership.
        var acceptedStructuralSelectionSequences: [UInt64] = []
        for transfer in pending where transfer.added || transfer.removed || transfer.reordered {
            if let sequence = settleNativeTransfer(transfer) {
                acceptedStructuralSelectionSequences.append(sequence)
            }
        }
        let latestAcceptedStructuralSelection = acceptedStructuralSelectionSequences.max()
        let selectionOnly = pending
            .filter { !($0.added || $0.removed || $0.reordered) }
            .sorted { ($0.selectionSequence ?? 0) < ($1.selectionSequence ?? 0) }
        for transfer in selectionOnly {
            _ = settleNativeTransfer(
                transfer,
                supersededSelectionSequence: latestAcceptedStructuralSelection
            )
        }
    }

    private func settleNativeTransfer(
        _ transfer: NativeTransfer,
        supersededSelectionSequence: UInt64? = nil
    ) -> UInt64? {
        let tabId = transfer.tabId
        guard !isTerminal, transfer.runtimeGeneration == runtimeGeneration,
              pageGenerations[tabId] == transfer.pageGeneration else { return nil }
        _gtkNativeEventTrace.append("native-idle:\(transfer.token)")

        if let pendingToken = pendingTearoutByTabId[tabId],
           let pending = pendingTearouts[pendingToken], pending.page == transfer.page,
           let tab = owner?._gtkRegisteredTab(for: tabId) as? _GTKWindowTab,
           pending.presentation.notebook.index(of: tab.pageHost) >= 0 { return nil }

        guard let owner, let (resolvedId, tab) = registeredTab(for: transfer.page), resolvedId == tabId,
              let typedId = resolvedId.base as? Id,
              desiredGeneration == transfer.capturedDesiredGeneration,
              let destination = committedPresentation(containing: tab.pageHost) else {
            reconcileCurrentDesiredLayout()
            return nil
        }
        let current = owner.layoutState.wrappedValue
        guard current.window(containing: typedId)?.id == transfer.sourceWindowId else {
            reconcileCurrentDesiredLayout()
            return nil
        }
        guard current.windows.contains(where: { $0.id == destination.windowId }) else {
            reconcileCurrentDesiredLayout()
            return nil
        }

        let moved = transfer.sourceWindowId == destination.windowId
            ? current
            : current.moving(typedId, to: destination.windowId, at: Int(destination.notebook.index(of: tab.pageHost)))
        let updated: WindowTabLayout<Id>
        if transfer.added || transfer.removed || transfer.reordered {
            updated = layoutMatchingNativePages(
                moved,
                selectedWindowId: transfer.selected ? destination.windowId : nil
            )
        } else if transfer.selected {
            // Selection-only signals keep their normal effect after any structural
            // changes from this native signal batch have settled. An earlier native
            // selection still updates its group's selection, while a later accepted
            // structural selection owns global activation for this batch.
            if let supersededSelectionSequence,
               let selectionSequence = transfer.selectionSequence,
               selectionSequence < supersededSelectionSequence {
                updated = selectingWithoutActivating(typedId, in: current)
            } else {
                updated = current.selecting(typedId)
            }
        } else {
            updated = current
        }
        let acceptedStructuralSelection = transfer.selected && (transfer.added || transfer.removed || transfer.reordered)
            ? transfer.selectionSequence
            : nil
        guard updated != current else { return acceptedStructuralSelection }
        owner._gtkApplyNativeLayout(updated)
        owner._gtkReorderSources(to: updated.tabIds.map { AnyHashable($0) })
        reconcileCurrentDesiredLayout()
        return acceptedStructuralSelection
    }

    private func selectingWithoutActivating(
        _ tabId: Id,
        in layout: WindowTabLayout<Id>
    ) -> WindowTabLayout<Id> {
        guard let index = layout.windows.firstIndex(where: { $0.tabIds.contains(tabId) }) else {
            return layout
        }
        var windows = layout.windows
        let group = windows[index]
        guard group.selectedTabId != tabId else { return layout }
        windows[index] = .init(id: group.id, tabIds: group.tabIds, selectedTabId: tabId)
        return .init(windows: windows, activeWindowId: layout.activeWindowId)
    }

    private func committedPresentation(containing page: GTKView) -> Presentation? {
        presentations.values.first { $0.notebook.index(of: page) >= 0 }
    }

    private func layoutMatchingNativePages(
        _ layout: WindowTabLayout<Id>,
        selectedWindowId: UUID?
    ) -> WindowTabLayout<Id> {
        var windows: [WindowTabLayout<Id>.Window] = []
        var seen: Set<AnyHashable> = []
        for group in layout.windows {
            guard let presentation = presentations[group.id] else { continue }
            var nativeIds: [Id] = []
            if presentation.notebook.pageCount > 0 {
                for index in 0..<Int(presentation.notebook.pageCount) {
                    guard let pointer = presentation.notebook.page(at: Int32(index)),
                          let (anyId, _) = registeredTab(for: pointer),
                          let id = anyId.base as? Id,
                          group.tabIds.contains(id), seen.insert(anyId).inserted else { continue }
                    nativeIds.append(id)
                }
            }
            for id in group.tabIds where !nativeIds.contains(id) {
                if seen.insert(AnyHashable(id)).inserted { nativeIds.append(id) }
            }
            guard !nativeIds.isEmpty else {
                if group.tabIds.isEmpty {
                    windows.append(.init(id: group.id, tabIds: [], selectedTabId: nil))
                }
                continue
            }
            let currentIndex = Int(presentation.notebook.currentPageIndex)
            let nativeSelection: Id? = (0..<Int(presentation.notebook.pageCount)).contains(currentIndex)
                ? presentation.notebook.page(at: Int32(currentIndex)).flatMap { registeredTab(for: $0)?.0.base as? Id }
                : nil
            let selected = selectedWindowId == group.id
                ? (nativeSelection ?? group.selectedTabId ?? nativeIds[0])
                : (group.selectedTabId.flatMap { nativeIds.contains($0) ? $0 : nil } ?? nativeIds[0])
            windows.append(.init(id: group.id, tabIds: nativeIds, selectedTabId: selected))
        }
        let active = selectedWindowId.flatMap { id in windows.contains(where: { $0.id == id }) ? id : nil }
            ?? layout.activeWindowId.flatMap { id in windows.contains(where: { $0.id == id }) ? id : nil }
            ?? windows.first?.id
        return WindowTabLayout(windows: windows, activeWindowId: active)
    }

    private func reconcileCurrentDesiredLayout() {
        guard let owner else { return }
        reconcile(snapshot: owner._gtkRuntimeSnapshot)
    }

    private func requestTearout(page: OpaquePointer, sourceWindowId: UUID) -> GTKNotebook? {
        guard !isTerminal, let owner, let application,
              let (tabId, _) = registeredTab(for: page),
              let typedId = tabId.base as? Id,
              let source = owner.layoutState.wrappedValue.window(containing: typedId),
              source.id == sourceWindowId, source.tabIds.count > 1 else { return nil }

        if let token = pendingTearoutByTabId[tabId], let existing = pendingTearouts[token],
           existing.page == page, existing.runtimeGeneration == runtimeGeneration,
           existing.capturedDesiredGeneration == desiredGeneration {
            return existing.presentation.notebook
        }
        if let stale = pendingTearoutByTabId[tabId] { abortTearout(token: stale, converge: true) }

        let token = UUID()
        let reservedId = UUID()
        let presentation = makePresentation(windowId: reservedId, application: application, token: token)
        let pending = PendingTearout(
            token: token,
            runtimeGeneration: runtimeGeneration,
            reservedWindowId: reservedId,
            sourceWindowId: sourceWindowId,
            tabId: tabId,
            page: page,
            capturedDesiredGeneration: desiredGeneration,
            pageGeneration: pageGenerations[tabId, default: 0] + 1,
            presentation: presentation
        )
        pageGenerations[tabId] = pending.pageGeneration
        pendingTearouts[token] = pending
        pendingTearoutByTabId[tabId] = token
        connectProvisionalPresentation(pending)
        pending.idle = applicationRuntime.scheduleNativeIdle { [weak self] in self?.settleTearout(token: token) }
        guard pending.idle != nil else {
            abortTearout(token: token, converge: false)
            return nil
        }
        presentation.window.present()
        return presentation.notebook
    }

    private func settleTearout(token: UUID) {
        guard !isTerminal, let pending = pendingTearouts[token],
              pending.runtimeGeneration == runtimeGeneration else { return }
        pending.idle = nil
        guard let owner,
              let tab = owner._gtkRegisteredTab(for: pending.tabId) as? _GTKWindowTab,
              let typedId = pending.tabId.base as? Id,
              pending.pageAddedObserved,
              pending.presentation.notebook.index(of: tab.pageHost) >= 0,
              desiredGeneration == pending.capturedDesiredGeneration,
              pageGenerations[pending.tabId] == pending.pageGeneration,
              let source = owner.layoutState.wrappedValue.window(containing: typedId),
              source.id == pending.sourceWindowId, source.tabIds.count > 1 else {
            abortTearout(token: token, converge: true)
            return
        }
        let next = owner.layoutState.wrappedValue.detaching(typedId, newWindowId: pending.reservedWindowId)
        guard next.windows.contains(where: { $0.id == pending.reservedWindowId && $0.tabIds == [typedId] }) else {
            abortTearout(token: token, converge: true)
            return
        }

        // Promotion follows exact settled page arrival; the same provisional pair is retained.
        pendingTearouts.removeValue(forKey: token)
        pendingTearoutByTabId.removeValue(forKey: pending.tabId)
        pending.presentation.disconnect()
        pending.presentation.provisionalToken = nil
        presentations[pending.reservedWindowId] = pending.presentation
        orderedTabIds[pending.reservedWindowId] = [pending.tabId]
        connectCommittedPresentation(pending.presentation)
        owner._gtkApplyNativeLayout(next)
        guard !isTerminal else { return }
        reconcileCurrentDesiredLayout()
        guard !isTerminal else { return }
        resolveEmptyWindowContent(for: pending.presentation)
        owner._gtkSetMaterializationState(.materializedNative(connection: .connected), for: pending.reservedWindowId)
        guard !isTerminal else { return }
        pending.presentation.window.present()
    }

    private func abortTearout(token: UUID, converge: Bool) {
        guard let pending = pendingTearouts[token] else { return }
        pageGenerations[pending.tabId] = max(pageGenerations[pending.tabId, default: 0], pending.pageGeneration) &+ 1
        pending.idle?.cancel()
        pending.idle = nil
        // Keep the provisional map live during convergence so the exact page can be
        // located and returned to its current committed group before destination teardown.
        if converge, let owner { reconcile(snapshot: owner._gtkRuntimeSnapshot) }
        if let tab = owner?._gtkRegisteredTab(for: pending.tabId) as? _GTKWindowTab,
           let typedId = pending.tabId.base as? Id {
            let index = pending.presentation.notebook.index(of: tab.pageHost)
            if index >= 0 {
                if converge, owner?.layoutState.wrappedValue.window(containing: typedId) != nil,
                   let owner {
                    reconcile(snapshot: owner._gtkRuntimeSnapshot)
                } else {
                    pending.presentation.notebook.removePage(at: index)
                }
            }
        } else if pending.presentation.notebook.pageCount > 0 {
            pending.presentation.notebook.removePage(at: 0)
        }
        pendingTearouts.removeValue(forKey: token)
        if pendingTearoutByTabId[pending.tabId] == token { pendingTearoutByTabId.removeValue(forKey: pending.tabId) }
        pending.presentation.disconnect()
        pending.presentation.window.setChild(nil)
        pending.presentation.window.destroy()
    }

    private func scheduleTearoutAbort(token: UUID) {
        guard !isTerminal, pendingTearouts[token] != nil else { return }
        _ = applicationRuntime.scheduleNativeIdle { [weak self] in self?.abortTearout(token: token, converge: true) }
    }

    private func requestNativeWindowClose(windowId: UUID) -> Bool {
        guard !isTerminal, let owner,
              let closeToken = owner._gtkPrepareWindowClose(windowId) else { return true }
        let idleId = UUID()
        guard let idle = applicationRuntime.scheduleNativeIdle({ [weak self] in
            guard let self else { return }
            self.pendingCloseIdles.removeValue(forKey: idleId)
            guard !self.isTerminal else { return }
            _ = self.owner?._gtkCommitPreparedWindowClose(closeToken)
        }) else {
            owner._gtkCancelPreparedWindowClose(closeToken)
            return true
        }
        pendingCloseIdles[idleId] = idle
        return true
    }
}

#endif
