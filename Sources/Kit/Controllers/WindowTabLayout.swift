import Foundation

#if os(macOS) || os(iOS) || os(tvOS) || (os(Linux) && (ULTRA_GTK_BACKEND || ULTRA_QT_BACKEND))
#if !os(macOS) || !ULTRA_TUI_BACKEND
/// The desired logical window layout shared by native backends.
public struct WindowTabLayout<TabId: Hashable>: Equatable {
    /// One logical window and its leading-to-trailing tab order.
    public struct Window: Identifiable, Equatable {
        /// Stable Ultra identity, independent of any native window or scene.
        public let id: UUID
        /// Tab identities in leading-to-trailing native tab order.
        public let tabIds: [TabId]
        /// The selected tab, or `nil` when this window has no tabs.
        public let selectedTabId: TabId?

        /// Creates a window and validates its tab selection.
        public init(id: UUID = UUID(), tabIds: [TabId], selectedTabId: TabId?) {
            if tabIds.isEmpty {
                precondition(selectedTabId == nil, "An empty WindowTabLayout window cannot select a tab")
            } else {
                guard let selectedTabId else {
                    preconditionFailure("A non-empty WindowTabLayout window must select a tab")
                }
                precondition(tabIds.contains(selectedTabId), "A WindowTabLayout window selection must belong to the window")
            }
            precondition(
                Set(tabIds).count == tabIds.count,
                "A WindowTabLayout window cannot contain duplicate tab Ids"
            )
            self.id = id
            self.tabIds = tabIds
            self.selectedTabId = selectedTabId
        }
    }

    /// Logical presentation windows in application-managed order.
    public let windows: [Window]
    /// The logical window most recently selected as the application presentation target.
    public let activeWindowId: UUID?

    /// Creates a layout and validates window and tab identity invariants.
    public init(windows: [Window], activeWindowId: UUID? = nil) {
        let windowIds = windows.map(\.id)
        precondition(
            Set(windowIds).count == windowIds.count,
            "A WindowTabLayout cannot contain duplicate window Ids"
        )

        let tabIds = windows.flatMap(\.tabIds)
        precondition(
            Set(tabIds).count == tabIds.count,
            "A WindowTabLayout cannot contain duplicate tab Ids"
        )
        if let activeWindowId {
            precondition(
                windows.contains { $0.id == activeWindowId },
                "The active WindowTabLayout window must exist"
            )
        }

        self.windows = windows
        self.activeWindowId = activeWindowId
    }

    /// An empty layout with no logical windows.
    public static var empty: Self { .init(windows: []) }

    /// Creates exactly one logical window, including when `tabIds` is empty.
    public static func singleWindow(
        _ tabIds: [TabId],
        selectedTabId: TabId? = nil,
        windowId: UUID = UUID()
    ) -> Self {
        let selected = selectedTabId ?? tabIds.first
        return .init(
            windows: [
                .init(
                    id: windowId,
                    tabIds: tabIds,
                    selectedTabId: selected
                )
            ],
            activeWindowId: windowId
        )
    }

    /// Returns all tab Ids in logical window order.
    public var tabIds: [TabId] { windows.flatMap(\.tabIds) }

    /// Returns the window containing a tab Id, if present.
    public func window(containing tabId: TabId) -> Window? {
        windows.first { $0.tabIds.contains(tabId) }
    }

    /// Returns a layout with the specified tab selected.
    public func selecting(_ tabId: TabId) -> Self {
        guard let windowIndex = windows.firstIndex(where: { $0.tabIds.contains(tabId) }) else {
            return self
        }
        var nextWindows = windows
        let window = nextWindows[windowIndex]
        nextWindows[windowIndex] = .init(
            id: window.id,
            tabIds: window.tabIds,
            selectedTabId: tabId
        )
        return .init(windows: nextWindows, activeWindowId: window.id)
    }

    /// Returns a layout with a tab inserted into an existing logical window.
    public func inserting(
        _ tabId: TabId,
        in windowId: UUID,
        at index: Int? = nil,
        selecting: Bool = false
    ) -> Self {
        precondition(!tabIds.contains(tabId), "The tab Id is already in the layout")
        guard let windowIndex = windows.firstIndex(where: { $0.id == windowId }) else {
            return self
        }
        var nextWindows = windows
        let window = nextWindows[windowIndex]
        var nextTabIds = window.tabIds
        let clampedIndex = min(max(index ?? nextTabIds.count, 0), nextTabIds.count)
        nextTabIds.insert(tabId, at: clampedIndex)
        let selectedTabId = selecting || window.selectedTabId == nil
            ? tabId
            : window.selectedTabId
        nextWindows[windowIndex] = .init(
            id: window.id,
            tabIds: nextTabIds,
            selectedTabId: selectedTabId
        )
        return .init(
            windows: nextWindows,
            activeWindowId: selecting ? window.id : activeWindowId
        )
    }

    /// Returns a layout with a tab removed while preserving its logical window.
    public func removing(_ tabId: TabId) -> Self {
        guard let windowIndex = windows.firstIndex(where: { $0.tabIds.contains(tabId) }) else {
            return self
        }
        var nextWindows = windows
        let window = nextWindows[windowIndex]
        let remaining = window.tabIds.filter { $0 != tabId }
        let selected = remaining.isEmpty
            ? nil
            : (window.selectedTabId == tabId ? remaining[0] : window.selectedTabId)
        nextWindows[windowIndex] = .init(id: window.id, tabIds: remaining, selectedTabId: selected)
        return .init(windows: nextWindows, activeWindowId: activeWindowId)
    }

    /// Removes a logical window after its native presentation is actually closed.
    public func removingWindow(_ windowId: UUID) -> Self {
        guard let index = windows.firstIndex(where: { $0.id == windowId }) else { return self }
        var nextWindows = windows
        nextWindows.remove(at: index)
        let nextActiveWindowId: UUID?
        if activeWindowId == windowId {
            nextActiveWindowId = nextWindows.first?.id
        } else if let activeWindowId, nextWindows.contains(where: { $0.id == activeWindowId }) {
            nextActiveWindowId = activeWindowId
        } else {
            nextActiveWindowId = nil
        }
        return .init(windows: nextWindows, activeWindowId: nextActiveWindowId)
    }

    /// Returns a layout with a tab moved within or between logical windows.
    ///
    /// `index` is the destination index after removing the tab from its
    /// source window, matching AppKit's post-drop ordering semantics.
    public func moving(_ tabId: TabId, to windowId: UUID, at index: Int) -> Self {
        guard let sourceWindow = window(containing: tabId),
              let sourceIndex = windows.firstIndex(where: { $0.id == sourceWindow.id }),
              windows.contains(where: { $0.id == windowId }) else {
            return self
        }

        if sourceWindow.id == windowId {
            var nextWindows = windows
            var tabIds = sourceWindow.tabIds
            guard let sourceTabIndex = tabIds.firstIndex(of: tabId) else { return self }
            tabIds.remove(at: sourceTabIndex)
            let destinationIndex = min(max(index, 0), tabIds.count)
            tabIds.insert(tabId, at: destinationIndex)
            nextWindows[sourceIndex] = .init(
                id: sourceWindow.id,
                tabIds: tabIds,
                selectedTabId: sourceWindow.selectedTabId
            )
            return .init(windows: nextWindows, activeWindowId: activeWindowId)
        }

        let removed = removing(tabId)
        let targetCount = removed.windows.first(where: { $0.id == windowId })?.tabIds.count ?? 0
        let adjustedIndex = min(max(index, 0), targetCount)
        return removed.inserting(tabId, in: windowId, at: adjustedIndex, selecting: false)
    }

    /// Returns a layout with a tab detached into a new logical window.
    public func detaching(_ tabId: TabId, newWindowId: UUID = UUID()) -> Self {
        guard let source = window(containing: tabId),
              source.tabIds.count > 1,
              !windows.contains(where: { $0.id == newWindowId }) else {
            return self
        }
        let sourceIndex = windows.firstIndex(where: { $0.id == source.id }) ?? windows.count - 1
        let remaining = removing(tabId)
        var nextWindows = remaining.windows
        let insertionIndex = min(sourceIndex + 1, nextWindows.count)
        nextWindows.insert(
            .init(id: newWindowId, tabIds: [tabId], selectedTabId: tabId),
            at: insertionIndex
        )
        return .init(windows: nextWindows, activeWindowId: newWindowId)
    }

    /// Returns a layout with one logical window appended to another.
    /// The source window is removed after its tabs are moved.
    public func merging(window windowId: UUID, into targetWindowId: UUID) -> Self {
        guard windowId != targetWindowId,
              let source = windows.first(where: { $0.id == windowId }),
              let target = windows.first(where: { $0.id == targetWindowId }) else {
            return self
        }
        let targetIndex = windows.firstIndex(where: { $0.id == targetWindowId }) ?? windows.count
        var nextWindows = windows.filter { $0.id != windowId }
        let mergedTabIds = target.tabIds + source.tabIds
        let merged = Window(
            id: target.id,
            tabIds: mergedTabIds,
            selectedTabId: target.selectedTabId ?? source.selectedTabId
        )
        if let existingTargetIndex = nextWindows.firstIndex(where: { $0.id == targetWindowId }) {
            nextWindows[existingTargetIndex] = merged
        } else {
            nextWindows.insert(merged, at: min(targetIndex, nextWindows.count))
        }
        return .init(windows: nextWindows, activeWindowId: target.id)
    }

    /// Reconciles registered source tabs without changing logical-window identity.
    func normalizingRegisteredTabs(_ registeredTabIds: [TabId]) -> Self {
        precondition(
            Set(registeredTabIds).count == registeredTabIds.count,
            "Registered WindowTab Ids must be unique"
        )
        let registered = Set(registeredTabIds)
        var seen: Set<TabId> = []
        var nextWindows = windows.map { window -> Window in
            let tabIds = window.tabIds.filter { registered.contains($0) && seen.insert($0).inserted }
            let validSelection = window.selectedTabId.flatMap {
                tabIds.contains($0) ? $0 : nil
            } ?? tabIds.first
            return .init(id: window.id, tabIds: tabIds, selectedTabId: validSelection)
        }

        let missing = registeredTabIds.filter { !seen.contains($0) }
        var activeId = activeWindowId
        if !missing.isEmpty {
            if nextWindows.isEmpty {
                let windowId = UUID()
                nextWindows.append(.init(
                    id: windowId,
                    tabIds: missing,
                    selectedTabId: missing.first
                ))
                activeId = windowId
            } else {
                let targetIndex = nextWindows.firstIndex(where: { $0.id == activeId }) ?? 0
                let target = nextWindows[targetIndex]
                let tabIds = target.tabIds + missing
                nextWindows[targetIndex] = .init(
                    id: target.id,
                    tabIds: tabIds,
                    selectedTabId: target.selectedTabId ?? missing.first
                )
            }
        }
        if let activeWindowId = activeId, !nextWindows.contains(where: { $0.id == activeWindowId }) {
            activeId = nextWindows.first?.id
        } else if activeId == nil, !nextWindows.isEmpty {
            activeId = nextWindows.first?.id
        }
        return .init(windows: nextWindows, activeWindowId: activeId)
    }
}

extension WindowTabLayout: Codable where TabId: Codable {
    private enum CodingKeys: String, CodingKey {
        case windows
        case activeWindowId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let windows = try container.decode([Window].self, forKey: .windows)
        let activeWindowId = try container.decodeIfPresent(UUID.self, forKey: .activeWindowId)

        let windowIds = windows.map(\.id)
        guard Set(windowIds).count == windowIds.count else {
            throw DecodingError.dataCorruptedError(
                forKey: .windows,
                in: container,
                debugDescription: "A WindowTabLayout cannot contain duplicate window Ids"
            )
        }

        var seenTabIds: Set<TabId> = []
        for window in windows {
            for tabId in window.tabIds where !seenTabIds.insert(tabId).inserted {
                throw DecodingError.dataCorruptedError(
                    forKey: .windows,
                    in: container,
                    debugDescription: "A WindowTabLayout cannot contain duplicate tab Ids"
                )
            }
        }

        if let activeWindowId, !windowIds.contains(activeWindowId) {
            throw DecodingError.dataCorruptedError(
                forKey: .activeWindowId,
                in: container,
                debugDescription: "The active WindowTabLayout window must exist"
            )
        }

        self.windows = windows
        self.activeWindowId = activeWindowId
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(windows, forKey: .windows)
        try container.encodeIfPresent(activeWindowId, forKey: .activeWindowId)
    }
}

extension WindowTabLayout.Window: Codable where TabId: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case tabIds
        case selectedTabId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let tabIds = try container.decode([TabId].self, forKey: .tabIds)
        let selectedTabId = try container.decodeIfPresent(TabId.self, forKey: .selectedTabId)

        guard Set(tabIds).count == tabIds.count else {
            throw DecodingError.dataCorruptedError(
                forKey: .tabIds,
                in: container,
                debugDescription: "A WindowTabLayout window cannot contain duplicate tab Ids"
            )
        }
        if tabIds.isEmpty, selectedTabId != nil {
            throw DecodingError.dataCorruptedError(
                forKey: .selectedTabId,
                in: container,
                debugDescription: "An empty WindowTabLayout window cannot select a tab"
            )
        }
        if !tabIds.isEmpty, selectedTabId == nil {
            throw DecodingError.dataCorruptedError(
                forKey: .selectedTabId,
                in: container,
                debugDescription: "A non-empty WindowTabLayout window must select a tab"
            )
        }
        if let selectedTabId, !tabIds.contains(selectedTabId) {
            throw DecodingError.dataCorruptedError(
                forKey: .selectedTabId,
                in: container,
                debugDescription: "A WindowTabLayout window selection must belong to the window"
            )
        }

        self.init(id: id, tabIds: tabIds, selectedTabId: selectedTabId)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(tabIds, forKey: .tabIds)
        try container.encodeIfPresent(selectedTabId, forKey: .selectedTabId)
    }
}

/// The application-level disposition for a tab close request.
@MainActor
public enum WindowTabCloseDecision: Equatable {
    /// Continue with the backend's normal close operation.
    case allow
    /// Reject the request.
    case deny
    /// The application handled the request itself.
    case handled
}

/// Connection state of a materialized native presentation group.
public enum WindowTabMaterializationConnectionState: Equatable {
    case connected
    case disconnected
}

/// A typed reason for a failed, unsupported, or orphaned scene operation.
public enum WindowTabMaterializationFailure: Error, Equatable {
    case multipleScenesUnavailable
    case activationFailed(String)
    case restorationMappingFailed(String)
    case windowNoLongerExists(UUID)
    case sceneDestructionFailed(String)
}

/// Backend reconciliation state for one logical window.
public enum WindowTabMaterializationState: Equatable {
    case unrequested
    case pending
    case materialized(sessionIdentifier: String, connection: WindowTabMaterializationConnectionState)
    case materializedSingleWindow(connection: WindowTabMaterializationConnectionState)
    case materializedNative(connection: WindowTabMaterializationConnectionState)
    case failed(reason: WindowTabMaterializationFailure)
    case unsupported(reason: WindowTabMaterializationFailure)
}

/// Typed lifecycle projection that does not expose native UIKit or AppKit types.
public enum WindowTabGroupEvent: Equatable {
    case materializationChanged(windowId: UUID, state: WindowTabMaterializationState)
    case windowDiscarded(windowId: UUID, sessionIdentifier: String?)
    case orphanSession(sessionIdentifier: String, reason: WindowTabMaterializationFailure)
}

/// Outcome of an explicit, bounded native materialization retry.
public enum WindowTabRetryOutcome: Equatable {
    case requested
    case alreadyPending
    case alreadyMaterialized
    case windowNotFound
    case unsupported(reason: WindowTabMaterializationFailure)
}

/// A type-erased application-builder item retained by the native App root.
@MainActor
public protocol AnyWindowTabGroup: AnyObject {
    /// Activates the group's backend-native presentation runtime.
    func activate()
}

/// A concrete source-array move detected before a native layout update.
public struct WindowTabMove: Equatable {
    /// The stable tab identity that changed position.
    public let id: AnyHashable
    /// The zero-based source index before the move.
    public let fromIndex: Int
    /// The zero-based source index after the move.
    public let toIndex: Int

    /// Creates a source-array move description.
    public init(id: AnyHashable, fromIndex: Int, toIndex: Int) {
        self.id = id
        self.fromIndex = fromIndex
        self.toIndex = toIndex
    }
}
#endif
#endif
