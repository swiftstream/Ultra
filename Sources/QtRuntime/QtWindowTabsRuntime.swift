#if os(Linux)
import QtRuntimeBridge

public typealias UltraQtTabRootHandle = OpaquePointer
public typealias UltraQtTabWindowHandle = OpaquePointer
public typealias UltraQtTabHandle = OpaquePointer

public enum UltraQtTabEventKind: Int32, Sendable {
    case currentChanged = 1
    case moved = 2
    case closeRequested = 3
    case windowCloseRequested = 4
    case settlementReady = 5
    case windowTabTransferred = 6
    case tabTornOut = 7
    case windowActivated = 8
}

public struct UltraQtTabEventSnapshot: Sendable {
    public let kindValue: Int32
    public let kind: UltraQtTabEventKind?
    public let eventSequence: UInt64
    public let rootToken: UInt64
    public let runtimeGeneration: UInt64
    public let windowToken: UInt64
    public let windowGeneration: UInt64
    public let tabToken: UInt64
    public let tabGeneration: UInt64
    public let fromIndex: Int32
    public let toIndex: Int32
    public let sourceWindowToken: UInt64
    public let sourceWindowGeneration: UInt64
    public let destinationWindowToken: UInt64
    public let destinationWindowGeneration: UInt64
    public let sourceIndex: Int32
    public let destinationIndex: Int32

    public init(_ event: UltraQtTabEvent) {
        kindValue = event.kind
        kind = UltraQtTabEventKind(rawValue: event.kind)
        eventSequence = event.event_sequence
        rootToken = event.root_token
        runtimeGeneration = event.runtime_generation
        windowToken = event.window_token
        windowGeneration = event.window_generation
        tabToken = event.tab_token
        tabGeneration = event.tab_generation
        fromIndex = event.from_index
        toIndex = event.to_index
        sourceWindowToken = event.source_window_token
        sourceWindowGeneration = event.source_window_generation
        destinationWindowToken = event.destination_window_token
        destinationWindowGeneration = event.destination_window_generation
        sourceIndex = event.source_index
        destinationIndex = event.destination_index
    }

    public init?(copying event: UnsafePointer<UltraQtTabEvent>?) {
        guard let event else {
            return nil
        }
        self.init(event.pointee)
    }
}

extension UltraQtRuntimeStatus {
    public static let callbackActive: Int32 = Int32(ULTRA_QT_CALLBACK_ACTIVE)
}

public enum UltraQtTabRuntime {
    public typealias EventCallback = UltraQtTabEventCallback

    public static let currentChanged = UltraQtTabEventKind.currentChanged
    public static let moved = UltraQtTabEventKind.moved
    public static let closeRequested = UltraQtTabEventKind.closeRequested
    public static let windowCloseRequested = UltraQtTabEventKind.windowCloseRequested
    public static let settlementReady = UltraQtTabEventKind.settlementReady
    public static let windowTabTransferred = UltraQtTabEventKind.windowTabTransferred
    public static let tabTornOut = UltraQtTabEventKind.tabTornOut
    public static let windowActivated = UltraQtTabEventKind.windowActivated

    public static func rootCreate(
        rootToken: UInt64,
        runtimeGeneration: UInt64,
        callbackContextToken: UInt64 = 0,
        callback: EventCallback? = nil
    ) -> (status: Int32, handle: UltraQtTabRootHandle?) {
        var handle: UltraQtTabRootHandle?
        let status = ultra_qt_tab_root_create(
            rootToken,
            runtimeGeneration,
            callbackContextToken,
            callback,
            &handle
        )
        return (status, handle)
    }

    public static func rootBeginTeardown(_ root: UltraQtTabRootHandle?) -> Int32 {
        ultra_qt_tab_root_begin_teardown(root)
    }

    public static func rootDestroy(_ root: inout UltraQtTabRootHandle?) -> Int32 {
        ultra_qt_tab_root_destroy(&root)
    }

    public static func rootQueueSettlement(
        _ root: UltraQtTabRootHandle?,
        eventSequence: UInt64
    ) -> Int32 {
        ultra_qt_tab_root_queue_settlement(root, eventSequence)
    }

    package static func rootFailNextSettlementForTesting(
        _ root: UltraQtTabRootHandle?
    ) -> Int32 {
        ultra_qt_tab_root_fail_next_settlement_for_testing(root)
    }

    public static func windowCreate(
        root: UltraQtTabRootHandle?,
        windowToken: UInt64,
        windowGeneration: UInt64
    ) -> (status: Int32, handle: UltraQtTabWindowHandle?) {
        var handle: UltraQtTabWindowHandle?
        let status = ultra_qt_tab_window_create(
            root,
            windowToken,
            windowGeneration,
            &handle
        )
        return (status, handle)
    }

    public static func windowDestroy(
        _ window: inout UltraQtTabWindowHandle?
    ) -> Int32 {
        ultra_qt_tab_window_destroy(&window)
    }

    public static func windowShow(_ window: UltraQtTabWindowHandle?) -> Int32 {
        ultra_qt_tab_window_show(window)
    }

    public static func windowRequestActivation(
        _ window: UltraQtTabWindowHandle?
    ) -> Int32 {
        ultra_qt_tab_window_request_activation(window)
    }

    public static func windowActivationRequestCountForTesting(
        _ window: UltraQtTabWindowHandle?
    ) -> (status: Int32, count: UInt64) {
        var count: UInt64 = 0
        let status = ultra_qt_tab_window_activation_request_count_for_testing(
            window,
            &count
        )
        return (status, count)
    }

    public static func windowRequestClose(
        _ window: UltraQtTabWindowHandle?
    ) -> Int32 {
        ultra_qt_tab_window_request_close(window)
    }

    public static func windowCancelPendingClose(
        _ window: UltraQtTabWindowHandle?
    ) -> Int32 {
        ultra_qt_tab_window_cancel_pending_close(window)
    }

    public static func windowRetire(_ window: UltraQtTabWindowHandle?) -> Int32 {
        ultra_qt_tab_window_retire(window)
    }

    public static func windowTabCount(
        _ window: UltraQtTabWindowHandle?
    ) -> (status: Int32, count: Int32) {
        var count: Int32 = 0
        let status = ultra_qt_tab_window_tab_count(window, &count)
        return (status, count)
    }

    public static func windowTabIdentity(
        _ window: UltraQtTabWindowHandle?,
        at index: Int32
    ) -> (status: Int32, token: UInt64, generation: UInt64) {
        var token: UInt64 = 0
        var generation: UInt64 = 0
        let status = ultra_qt_tab_window_tab_identity_at(
            window,
            index,
            &token,
            &generation
        )
        return (status, token, generation)
    }

    public static func windowCurrentIndex(
        _ window: UltraQtTabWindowHandle?
    ) -> (status: Int32, index: Int32) {
        var index: Int32 = -1
        let status = ultra_qt_tab_window_current_index(window, &index)
        return (status, index)
    }

    public static func windowIsVisible(
        _ window: UltraQtTabWindowHandle?
    ) -> (status: Int32, isVisible: Bool) {
        var isVisible: Int32 = 0
        let status = ultra_qt_tab_window_is_visible(window, &isVisible)
        return (status, isVisible != 0)
    }

    public static func windowHasPendingClose(
        _ window: UltraQtTabWindowHandle?
    ) -> (status: Int32, hasPendingClose: Bool) {
        var hasPendingClose: Int32 = 0
        let status = ultra_qt_tab_window_has_pending_close(window, &hasPendingClose)
        return (status, hasPendingClose != 0)
    }

    public static func windowNativeInstanceId(
        _ window: UltraQtTabWindowHandle?
    ) -> (status: Int32, id: UInt64) {
        var id: UInt64 = 0
        let status = ultra_qt_tab_window_native_instance_id(window, &id)
        return (status, id)
    }

    public static func tabCreate(
        root: UltraQtTabRootHandle?,
        tabToken: UInt64,
        tabGeneration: UInt64,
        title: String = ""
    ) -> (status: Int32, handle: UltraQtTabHandle?) {
        var handle: UltraQtTabHandle?
        let status = title.withCString { utf8Title in
            ultra_qt_tab_create(
                root,
                tabToken,
                tabGeneration,
                utf8Title,
                &handle
            )
        }
        return (status, handle)
    }

    public static func tabDestroy(_ tab: inout UltraQtTabHandle?) -> Int32 {
        ultra_qt_tab_destroy(&tab)
    }

    public static func tabSetTitle(
        _ tab: UltraQtTabHandle?,
        title: String
    ) -> Int32 {
        title.withCString { utf8Title in
            ultra_qt_tab_set_title(tab, utf8Title)
        }
    }

    public static func windowInsert(
        _ window: UltraQtTabWindowHandle?,
        tab: UltraQtTabHandle?,
        at index: Int32
    ) -> Int32 {
        ultra_qt_tab_window_insert(window, tab, index)
    }

    public static func windowRemove(
        _ window: UltraQtTabWindowHandle?,
        tab: UltraQtTabHandle?
    ) -> Int32 {
        ultra_qt_tab_window_remove(window, tab)
    }

    public static func windowSetCurrentIndex(
        _ window: UltraQtTabWindowHandle?,
        _ index: Int32
    ) -> Int32 {
        ultra_qt_tab_window_set_current_index(window, index)
    }

    public static func windowMove(
        _ window: UltraQtTabWindowHandle?,
        from: Int32,
        to: Int32
    ) -> Int32 {
        ultra_qt_tab_window_move(window, from, to)
    }

    public static func tabIsAttached(
        _ tab: UltraQtTabHandle?
    ) -> (status: Int32, isAttached: Bool) {
        var isAttached: Int32 = 0
        let status = ultra_qt_tab_is_attached(tab, &isAttached)
        return (status, isAttached != 0)
    }

    public static func tabPageInstanceId(
        _ tab: UltraQtTabHandle?
    ) -> (status: Int32, id: UInt64) {
        var id: UInt64 = 0
        let status = ultra_qt_tab_page_instance_id(tab, &id)
        return (status, id)
    }

    public static func rootCallbackDepth(
        _ root: UltraQtTabRootHandle?
    ) -> (status: Int32, depth: UInt32) {
        var depth: UInt32 = 0
        let status = ultra_qt_tab_root_callback_depth(root, &depth)
        return (status, depth)
    }
}
#endif
