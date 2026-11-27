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
struct _GTKWindowTabGroupSnapshot<ID: Hashable> {
    struct Group {
        let id: UUID
        let tabIDs: [AnyHashable]
        let selectedTabID: AnyHashable
    }
    let groups: [Group]
    let activeGroupID: UUID?
    let tabs: [AnyHashable: AnyWindowTab]
}

/// GTK windows and notebooks are a reconciliation projection of one logical topology.
@MainActor
final class _GTKWindowTabGroupRuntime<ID: Hashable> {
    private final class Presentation {
        let groupID: UUID
        let window: GTKWindow
        let notebook: GTKNotebook
        var signalConnections: [GTKNotebookSignalConnection] = []
        var tearOutConnection: GTKNotebookTearOutConnection?
        var provisionalToken: UUID?

        init(groupID: UUID, window: GTKWindow, notebook: GTKNotebook, provisionalToken: UUID? = nil) {
            self.groupID = groupID
            self.window = window
            self.notebook = notebook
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
        let tabID: AnyHashable
        let sourceGroupID: UUID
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
        let reservedGroupID: UUID
        let sourceGroupID: UUID
        let tabID: AnyHashable
        let page: OpaquePointer
        let capturedDesiredGeneration: UInt64
        let pageGeneration: UInt64
        let presentation: Presentation
        var pageAddedObserved = false
        var idle: GTKNativeIdle?

        init(
            token: UUID,
            runtimeGeneration: UUID,
            reservedGroupID: UUID,
            sourceGroupID: UUID,
            tabID: AnyHashable,
            page: OpaquePointer,
            capturedDesiredGeneration: UInt64,
            pageGeneration: UInt64,
            presentation: Presentation
        ) {
            self.token = token
            self.runtimeGeneration = runtimeGeneration
            self.reservedGroupID = reservedGroupID
            self.sourceGroupID = sourceGroupID
            self.tabID = tabID
            self.page = page
            self.capturedDesiredGeneration = capturedDesiredGeneration
            self.pageGeneration = pageGeneration
            self.presentation = presentation
        }
    }

    private weak var owner: WindowTabGroup<ID>?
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
    private var pendingTearoutByTabID: [AnyHashable: UUID] = [:]
    private var orderedTabIDs: [UUID: [AnyHashable]] = [:]
    private var transfers: [AnyHashable: NativeTransfer] = [:]
    private var nativeTransferIdle: GTKNativeIdle?
    private var pendingCloseIdles: [UUID: GTKNativeIdle] = [:]
    private var isReconciling = false
    private var pendingSnapshot: _GTKWindowTabGroupSnapshot<ID>?
    private var nativeMutationDepth = 0
    private var isTerminal = false
    package private(set) var _gtkNativeEventTrace: [String] = []

    var applicationRuntime: GTKMainActorRuntime {
        guard let application else { fatalError("GTK WindowTabGroup runtime is not bound") }
        return application.runtime
    }

    var presentationCount: Int { presentations.count }
    var presentationAllocations: Int { presentationAllocationCount }

    init(owner: WindowTabGroup<ID>, application: GTKApplication) {
        self.owner = owner
        self.application = application
    }

    func isBound(to application: GTKApplication) -> Bool { self.application === application }

    func desiredStateDidChange() {
        guard !isTerminal else { return }
        desiredGeneration &+= 1
    }

    func reconcile(snapshot: _GTKWindowTabGroupSnapshot<ID>) {
        guard !isTerminal, application != nil else { return }
        if isReconciling {
            pendingSnapshot = snapshot
            return
        }
        isReconciling = true
        var next = snapshot
        repeat {
            pendingSnapshot = nil
            nativeMutationDepth += 1
            reconcileOnce(next)
            nativeMutationDepth -= 1
            guard let pendingSnapshot else { break }
            next = pendingSnapshot
        } while true
        isReconciling = false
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
                orderedTabIDs[presentation.groupID]?.removeAll { $0 == id }
            }
        }
        for pending in pendingTearouts.values {
            let index = pending.presentation.notebook.index(of: gtkTab.pageHost)
            if index >= 0 { pending.presentation.notebook.removePage(at: index) }
        }
        nativeMutationDepth -= 1
        gtkTab._detachGTKRuntime()
    }

    func tabIDs(in groupID: UUID) -> [AnyHashable] { orderedTabIDs[groupID] ?? [] }

    func selectedTabID(in groupID: UUID) -> AnyHashable? {
        guard let presentation = presentations[groupID] else { return nil }
        let index = Int(presentation.notebook.currentPageIndex)
        let ids = orderedTabIDs[groupID] ?? []
        guard ids.indices.contains(index) else { return nil }
        return ids[index]
    }

    func notebook(for groupID: UUID) -> GTKNotebook? { presentations[groupID]?.notebook }
    func window(for groupID: UUID) -> GTKWindow? { presentations[groupID]?.window }
    func nativePage(for id: AnyHashable) -> GTKBox? {
        (owner?._gtkRegisteredTab(for: id) as? _GTKWindowTab)?.pageHost
    }

    func provisionalGroupID(for id: AnyHashable) -> UUID? {
        guard let token = pendingTearoutByTabID[id] else { return nil }
        return pendingTearouts[token]?.reservedGroupID
    }

    func provisionalNotebook(for id: AnyHashable) -> GTKNotebook? {
        guard let token = pendingTearoutByTabID[id] else { return nil }
        return pendingTearouts[token]?.presentation.notebook
    }

    func requestTearoutForTesting(tabID: AnyHashable) -> UUID? {
        guard let tab = owner?._gtkRegisteredTab(for: tabID) as? _GTKWindowTab,
              let typedID = tabID.base as? ID,
              let groupID = owner?.topologyState.wrappedValue.group(containing: typedID)?.id else { return nil }
        guard requestTearout(page: tab.pageHost.withNativeWidget { $0 }, sourceGroupID: groupID) != nil,
              let token = pendingTearoutByTabID[tabID] else { return nil }
        return pendingTearouts[token]?.reservedGroupID
    }

    func tearoutTokenForTesting(tabID: AnyHashable) -> UUID? {
        pendingTearoutByTabID[tabID]
    }

    func replayTearoutSettlementForTesting(token: UUID) {
        settleTearout(token: token)
    }

    func nativeSignalConnections(for groupID: UUID) -> Int {
        presentations[groupID]?.signalConnections.count ?? 0
    }

    func replaySignalOrderForTesting(tabID: AnyHashable, signals: [String], groupID: UUID) {
        guard let tab = owner?._gtkRegisteredTab(for: tabID) as? _GTKWindowTab else { return }
        retireTransfer(for: tabID)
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
            observeNativeSignal(kind, page: page, index: 0, groupID: groupID)
        }
    }

    func teardown() {
        guard !isTerminal else { return }
        isTerminal = true

        // Retire tokens and callbacks before releasing any native presentation.
        nativeTransferIdle?.cancel()
        nativeTransferIdle = nil
        transfers.removeAll(keepingCapacity: false)
        pendingCloseIdles.values.forEach { $0.cancel() }
        pendingCloseIdles.removeAll(keepingCapacity: false)
        let pending = Array(pendingTearouts.values)
        pendingTearouts.removeAll(keepingCapacity: false)
        pendingTearoutByTabID.removeAll(keepingCapacity: false)
        pending.forEach { $0.idle?.cancel(); $0.presentation.disconnect() }
        presentations.values.forEach { $0.disconnect() }

        // If a live page reached a provisional notebook, return that exact host before
        // destroying the provisional destination. Deleted tabs are simply retired.
        nativeMutationDepth += 1
        for item in pending {
            if let tab = owner?._gtkRegisteredTab(for: item.tabID) as? _GTKWindowTab,
               let typedID = item.tabID.base as? ID,
               let groupID = owner?.topologyState.wrappedValue.group(containing: typedID)?.id,
               let target = presentations[groupID],
               item.presentation.notebook.index(of: tab.pageHost) >= 0 {
                item.presentation.notebook.detachTab(tab.pageHost)
                if target.notebook.index(of: tab.pageHost) < 0 {
                    _ = target.notebook.insertPage(tab.pageHost, label: tab.tabLabel, at: -1)
                }
            } else if item.presentation.notebook.pageCount > 0 {
                item.presentation.notebook.removePage(at: 0)
            }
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
            presentation.window.setChild(nil)
            presentation.window.destroy()
        }
        presentations.removeAll(keepingCapacity: false)
        orderedTabIDs.removeAll(keepingCapacity: false)
        pageGenerations.removeAll(keepingCapacity: false)
        application = nil
        owner = nil
    }

    private func reconcileOnce(_ snapshot: _GTKWindowTabGroupSnapshot<ID>) {
        guard let application else { return }
        let desiredGroupIDs = Set(snapshot.groups.map(\.id))

        // Root every target presentation before moving any stable page host.
        for group in snapshot.groups where presentations[group.id] == nil {
            let presentation = makePresentation(groupID: group.id, application: application)
            presentations[group.id] = presentation
            orderedTabIDs[group.id] = []
            connectCommittedPresentation(presentation)
            owner?._gtkSetMaterializationState(.materializedNative(connection: .connected), for: group.id)
        }

        for id in snapshot.tabs.keys where snapshot.groups.contains(where: { $0.tabIDs.contains(id) }) {
            guard let tab = snapshot.tabs[id] as? _GTKWindowTab else {
                preconditionFailure("GTK WindowTabGroup contains a non-GTK tab")
            }
            tab._attachGTKRuntime(application.runtime)
        }

        for group in snapshot.groups {
            guard let target = presentations[group.id] else { continue }
            for (desiredIndex, id) in group.tabIDs.enumerated() {
                guard let tab = snapshot.tabs[id] as? _GTKWindowTab else { continue }
                let page = tab.pageHost
                if let source = presentation(containing: page), source.notebook !== target.notebook {
                    source.notebook.detachTab(page)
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
            if let selected = snapshot.tabs[group.selectedTabID] as? _GTKWindowTab {
                selected.materialize()
                let index = target.notebook.index(of: selected.pageHost)
                if index >= 0 { target.notebook.currentPageIndex = index }
            }
            orderedTabIDs[group.id] = group.tabIDs
        }

        let retiredIDs = Set(presentations.keys).subtracting(desiredGroupIDs)
        for id in retiredIDs {
            guard let presentation = presentations[id] else { continue }
            precondition(presentation.notebook.pageCount == 0,
                         "GTK WindowTabGroup cannot destroy a presentation that still owns desired pages")
            presentation.disconnect()
            presentation.window.setChild(nil)
            presentation.window.destroy()
            presentations.removeValue(forKey: id)
            orderedTabIDs.removeValue(forKey: id)
            owner?._gtkGroupDidDiscard(id)
        }
        for group in snapshot.groups { presentations[group.id]?.window.present() }
        if let activeID = snapshot.activeGroupID { presentations[activeID]?.window.present() }
    }

    private func makePresentation(groupID: UUID, application: GTKApplication, token: UUID? = nil) -> Presentation {
        presentationAllocationCount += 1
        let window = application.makeWindow()
        let notebook = GTKNotebook()
        notebook.groupName = notebookGroupName
        window.setChild(notebook)
        return Presentation(groupID: groupID, window: window, notebook: notebook, provisionalToken: token)
    }

    private func presentation(containing page: GTKView) -> Presentation? {
        presentations.values.first { $0.notebook.index(of: page) >= 0 }
            ?? pendingTearouts.values.first { $0.presentation.notebook.index(of: page) >= 0 }?.presentation
    }

    private func connectCommittedPresentation(_ presentation: Presentation) {
        let groupID = presentation.groupID
        let notebook = presentation.notebook
        let runtime = applicationRuntime
        func required(_ connection: GTKNotebookSignalConnection?) -> GTKNotebookSignalConnection {
            guard let connection else { preconditionFailure("GTK notebook signal connection failed") }
            return connection
        }
        presentation.signalConnections = [
            required(.connectPageAdded(to: notebook, runtime: runtime) { [weak self] page, index in
                self?.observeNativeSignal(.added, page: page, index: index, groupID: groupID)
            }),
            required(.connectPageRemoved(to: notebook, runtime: runtime) { [weak self] page, index in
                self?.observeNativeSignal(.removed, page: page, index: index, groupID: groupID)
            }),
            required(.connectPageReordered(to: notebook, runtime: runtime) { [weak self] page, index in
                self?.observeNativeSignal(.reordered, page: page, index: index, groupID: groupID)
            }),
            required(.connectSwitchPage(to: notebook, runtime: runtime) { [weak self] page, index in
                self?.observeNativeSignal(.selected, page: page, index: index, groupID: groupID)
            }),
            required(.connectCloseRequest(to: presentation.window, runtime: runtime) { [weak self] in
                self?.requestNativeWindowClose(groupID: groupID) ?? true
            })
        ]
        presentation.tearOutConnection = GTKNotebookTearOutConnection.connect(
            to: notebook,
            runtime: runtime
        ) { [weak self] page in self?.requestTearout(page: page, sourceGroupID: groupID) }
        guard presentation.tearOutConnection != nil else {
            preconditionFailure("GTK notebook semantic tear-out connection failed")
        }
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

    private func observeNativeSignal(_ kind: NativeSignalKind, page: OpaquePointer, index: UInt32, groupID: UUID) {
        guard !isTerminal else { return }
        _gtkNativeEventTrace.append("signal-enter:\(kind.rawValue):\(index)")
        defer { _gtkNativeEventTrace.append("signal-exit:\(kind.rawValue):\(index)") }
        guard nativeMutationDepth == 0, let (tabID, _) = registeredTab(for: page),
              let typedID = tabID.base as? ID,
              owner?.topologyState.wrappedValue.group(containing: typedID)?.id != nil else { return }
        if let pendingToken = pendingTearoutByTabID[tabID],
           let pending = pendingTearouts[pendingToken], pending.page == page {
            _gtkNativeEventTrace.append("signal-observed-during-tearout:\(kind.rawValue):\(groupID.uuidString)")
            return
        }

        var transfer: NativeTransfer
        if var current = transfers[tabID], current.page == page,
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
            retireTransfer(for: tabID)
            guard let sourceID = owner?.topologyState.wrappedValue.group(containing: typedID)?.id else { return }
            nextTransferToken &+= 1
            pageGenerations[tabID, default: 0] &+= 1
            transfer = NativeTransfer(
                token: nextTransferToken,
                runtimeGeneration: runtimeGeneration,
                pageGeneration: pageGenerations[tabID]!,
                page: page,
                tabID: tabID,
                sourceGroupID: sourceID,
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

        transfers[tabID] = transfer
        if nativeTransferIdle == nil {
            guard let idle = applicationRuntime.scheduleNativeIdle({ [weak self] in
                self?.settleNativeTransfers()
            }) else {
                transfers.removeValue(forKey: tabID)
                reconcileCurrentDesiredTopology()
                return
            }
            nativeTransferIdle = idle
        }
        _ = groupID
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

    private func retireTransfer(for tabID: AnyHashable) {
        guard transfers.removeValue(forKey: tabID) != nil else { return }
        pageGenerations[tabID, default: 0] &+= 1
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
        let tabID = transfer.tabID
        guard !isTerminal, transfer.runtimeGeneration == runtimeGeneration,
              pageGenerations[tabID] == transfer.pageGeneration else { return nil }
        _gtkNativeEventTrace.append("native-idle:\(transfer.token)")

        if let pendingToken = pendingTearoutByTabID[tabID],
           let pending = pendingTearouts[pendingToken], pending.page == transfer.page,
           let tab = owner?._gtkRegisteredTab(for: tabID) as? _GTKWindowTab,
           pending.presentation.notebook.index(of: tab.pageHost) >= 0 { return nil }

        guard let owner, let (resolvedID, tab) = registeredTab(for: transfer.page), resolvedID == tabID,
              let typedID = resolvedID.base as? ID,
              desiredGeneration == transfer.capturedDesiredGeneration,
              let destination = committedPresentation(containing: tab.pageHost) else {
            reconcileCurrentDesiredTopology()
            return nil
        }
        let current = owner.topologyState.wrappedValue
        guard current.group(containing: typedID)?.id == transfer.sourceGroupID else {
            reconcileCurrentDesiredTopology()
            return nil
        }
        guard current.groups.contains(where: { $0.id == destination.groupID }) else {
            reconcileCurrentDesiredTopology()
            return nil
        }

        let moved = transfer.sourceGroupID == destination.groupID
            ? current
            : current.moving(typedID, to: destination.groupID, at: Int(destination.notebook.index(of: tab.pageHost)))
        let updated: WindowTabTopology<ID>
        if transfer.added || transfer.removed || transfer.reordered {
            updated = topologyMatchingNativePages(
                moved,
                selectedGroupID: transfer.selected ? destination.groupID : nil
            )
        } else if transfer.selected {
            // Selection-only signals keep their normal effect after any structural
            // changes from this native signal batch have settled. An earlier native
            // selection still updates its group's selection, while a later accepted
            // structural selection owns global activation for this batch.
            if let supersededSelectionSequence,
               let selectionSequence = transfer.selectionSequence,
               selectionSequence < supersededSelectionSequence {
                updated = selectingWithoutActivating(typedID, in: current)
            } else {
                updated = current.selecting(typedID)
            }
        } else {
            updated = current
        }
        let acceptedStructuralSelection = transfer.selected && (transfer.added || transfer.removed || transfer.reordered)
            ? transfer.selectionSequence
            : nil
        guard updated != current else { return acceptedStructuralSelection }
        owner._gtkApplyNativeTopology(updated)
        owner._gtkReorderSources(to: updated.tabIDs.map { AnyHashable($0) })
        reconcileCurrentDesiredTopology()
        return acceptedStructuralSelection
    }

    private func selectingWithoutActivating(
        _ tabID: ID,
        in topology: WindowTabTopology<ID>
    ) -> WindowTabTopology<ID> {
        guard let index = topology.groups.firstIndex(where: { $0.tabIDs.contains(tabID) }) else {
            return topology
        }
        var groups = topology.groups
        let group = groups[index]
        guard group.selectedTabID != tabID else { return topology }
        groups[index] = .init(id: group.id, tabIDs: group.tabIDs, selectedTabID: tabID)
        return .init(groups: groups, activeGroupID: topology.activeGroupID)
    }

    private func committedPresentation(containing page: GTKView) -> Presentation? {
        presentations.values.first { $0.notebook.index(of: page) >= 0 }
    }

    private func topologyMatchingNativePages(
        _ topology: WindowTabTopology<ID>,
        selectedGroupID: UUID?
    ) -> WindowTabTopology<ID> {
        var groups: [WindowTabTopology<ID>.Group] = []
        var seen: Set<AnyHashable> = []
        for group in topology.groups {
            guard let presentation = presentations[group.id] else { continue }
            var nativeIDs: [ID] = []
            if presentation.notebook.pageCount > 0 {
                for index in 0..<Int(presentation.notebook.pageCount) {
                    guard let pointer = presentation.notebook.page(at: Int32(index)),
                          let (anyID, _) = registeredTab(for: pointer),
                          let id = anyID.base as? ID,
                          group.tabIDs.contains(id), seen.insert(anyID).inserted else { continue }
                    nativeIDs.append(id)
                }
            }
            for id in group.tabIDs where !nativeIDs.contains(id) {
                if seen.insert(AnyHashable(id)).inserted { nativeIDs.append(id) }
            }
            guard !nativeIDs.isEmpty else { continue }
            let currentIndex = Int(presentation.notebook.currentPageIndex)
            let nativeSelection: ID? = (0..<Int(presentation.notebook.pageCount)).contains(currentIndex)
                ? presentation.notebook.page(at: Int32(currentIndex)).flatMap { registeredTab(for: $0)?.0.base as? ID }
                : nil
            let selected = selectedGroupID == group.id
                ? (nativeSelection ?? group.selectedTabID)
                : (nativeIDs.contains(group.selectedTabID) ? group.selectedTabID : nativeIDs[0])
            groups.append(.init(id: group.id, tabIDs: nativeIDs, selectedTabID: selected))
        }
        let active = selectedGroupID.flatMap { id in groups.contains(where: { $0.id == id }) ? id : nil }
            ?? topology.activeGroupID.flatMap { id in groups.contains(where: { $0.id == id }) ? id : nil }
            ?? groups.first?.id
        return WindowTabTopology(groups: groups, activeGroupID: active)
    }

    private func reconcileCurrentDesiredTopology() {
        guard let owner else { return }
        reconcile(snapshot: owner._gtkRuntimeSnapshot)
    }

    private func requestTearout(page: OpaquePointer, sourceGroupID: UUID) -> GTKNotebook? {
        guard !isTerminal, let owner, let application,
              let (tabID, _) = registeredTab(for: page),
              let typedID = tabID.base as? ID,
              let source = owner.topologyState.wrappedValue.group(containing: typedID),
              source.id == sourceGroupID, source.tabIDs.count > 1 else { return nil }

        if let token = pendingTearoutByTabID[tabID], let existing = pendingTearouts[token],
           existing.page == page, existing.runtimeGeneration == runtimeGeneration,
           existing.capturedDesiredGeneration == desiredGeneration {
            return existing.presentation.notebook
        }
        if let stale = pendingTearoutByTabID[tabID] { abortTearout(token: stale, converge: true) }

        let token = UUID()
        let reservedID = UUID()
        let presentation = makePresentation(groupID: reservedID, application: application, token: token)
        let pending = PendingTearout(
            token: token,
            runtimeGeneration: runtimeGeneration,
            reservedGroupID: reservedID,
            sourceGroupID: sourceGroupID,
            tabID: tabID,
            page: page,
            capturedDesiredGeneration: desiredGeneration,
            pageGeneration: pageGenerations[tabID, default: 0] + 1,
            presentation: presentation
        )
        pageGenerations[tabID] = pending.pageGeneration
        pendingTearouts[token] = pending
        pendingTearoutByTabID[tabID] = token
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
              let tab = owner._gtkRegisteredTab(for: pending.tabID) as? _GTKWindowTab,
              let typedID = pending.tabID.base as? ID,
              pending.pageAddedObserved,
              pending.presentation.notebook.index(of: tab.pageHost) >= 0,
              desiredGeneration == pending.capturedDesiredGeneration,
              pageGenerations[pending.tabID] == pending.pageGeneration,
              let source = owner.topologyState.wrappedValue.group(containing: typedID),
              source.id == pending.sourceGroupID, source.tabIDs.count > 1 else {
            abortTearout(token: token, converge: true)
            return
        }
        let next = owner.topologyState.wrappedValue.detaching(typedID, newGroupID: pending.reservedGroupID)
        guard next.groups.contains(where: { $0.id == pending.reservedGroupID && $0.tabIDs == [typedID] }) else {
            abortTearout(token: token, converge: true)
            return
        }

        // Promotion follows exact settled page arrival; the same provisional pair is retained.
        pendingTearouts.removeValue(forKey: token)
        pendingTearoutByTabID.removeValue(forKey: pending.tabID)
        pending.presentation.disconnect()
        pending.presentation.provisionalToken = nil
        presentations[pending.reservedGroupID] = pending.presentation
        orderedTabIDs[pending.reservedGroupID] = [pending.tabID]
        connectCommittedPresentation(pending.presentation)
        owner._gtkApplyNativeTopology(next)
        reconcileCurrentDesiredTopology()
        owner._gtkSetMaterializationState(.materializedNative(connection: .connected), for: pending.reservedGroupID)
        pending.presentation.window.present()
    }

    private func abortTearout(token: UUID, converge: Bool) {
        guard let pending = pendingTearouts[token] else { return }
        pageGenerations[pending.tabID] = max(pageGenerations[pending.tabID, default: 0], pending.pageGeneration) &+ 1
        pending.idle?.cancel()
        pending.idle = nil
        // Keep the provisional map live during convergence so the exact page can be
        // located and returned to its current committed group before destination teardown.
        if converge, let owner { reconcile(snapshot: owner._gtkRuntimeSnapshot) }
        if let tab = owner?._gtkRegisteredTab(for: pending.tabID) as? _GTKWindowTab,
           let typedID = pending.tabID.base as? ID {
            let index = pending.presentation.notebook.index(of: tab.pageHost)
            if index >= 0 {
                if converge, owner?.topologyState.wrappedValue.group(containing: typedID) != nil,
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
        if pendingTearoutByTabID[pending.tabID] == token { pendingTearoutByTabID.removeValue(forKey: pending.tabID) }
        pending.presentation.disconnect()
        pending.presentation.window.setChild(nil)
        pending.presentation.window.destroy()
    }

    private func scheduleTearoutAbort(token: UUID) {
        guard !isTerminal, pendingTearouts[token] != nil else { return }
        _ = applicationRuntime.scheduleNativeIdle { [weak self] in self?.abortTearout(token: token, converge: true) }
    }

    private func requestNativeWindowClose(groupID: UUID) -> Bool {
        guard !isTerminal, let owner,
              let closeToken = owner._gtkPrepareGroupClose(groupID) else { return true }
        let idleID = UUID()
        guard let idle = applicationRuntime.scheduleNativeIdle({ [weak self] in
            guard let self else { return }
            self.pendingCloseIdles.removeValue(forKey: idleID)
            guard !self.isTerminal else { return }
            _ = self.owner?._gtkCommitPreparedGroupClose(closeToken)
        }) else {
            owner._gtkCancelPreparedGroupClose(closeToken)
            return true
        }
        pendingCloseIdles[idleID] = idle
        return true
    }
}

#endif
