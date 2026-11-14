#if os(Linux)
import QtRuntimeBridge

public typealias UltraQtWidgetHandle = OpaquePointer

public enum UltraQtRuntimeStatus {
    public static let ok: Int32 = Int32(ULTRA_QT_OK)
    public static let alreadyCreated: Int32 = Int32(ULTRA_QT_ALREADY_CREATED)
    public static let foreignApplicationPresent: Int32 = Int32(ULTRA_QT_FOREIGN_APPLICATION_PRESENT)
    public static let alreadyDestroyed: Int32 = Int32(ULTRA_QT_ALREADY_DESTROYED)
    public static let noApplication: Int32 = Int32(ULTRA_QT_NO_APPLICATION)
    public static let widgetsLive: Int32 = Int32(ULTRA_QT_WIDGETS_LIVE)
    public static let wrongThread: Int32 = Int32(ULTRA_QT_WRONG_THREAD)
    public static let invalidHandle: Int32 = Int32(ULTRA_QT_INVALID_HANDLE)
    public static let createFailed: Int32 = Int32(ULTRA_QT_CREATE_FAILED)
}

public enum UltraQtRuntimeFoundation {
    public static func appCreate() -> Int32 {
        ultra_qt_app_create()
    }

    public static func appDestroy() -> Int32 {
        ultra_qt_app_destroy()
    }

    public static func widgetCreate() -> (status: Int32, handle: UltraQtWidgetHandle?) {
        var handle: UltraQtWidgetHandle?
        let status = ultra_qt_widget_create(&handle)
        return (status, handle)
    }

    public static func widgetDestroy(_ handle: inout UltraQtWidgetHandle?) -> Int32 {
        ultra_qt_widget_destroy(&handle)
    }
}
#endif
