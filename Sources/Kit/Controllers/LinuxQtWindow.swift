#if os(Linux) && ULTRA_QT_BACKEND

import Foundation
import UltraQtRuntime

struct _QtRuntimeFailure: Error, CustomStringConvertible {
    let operation: String
    let status: Int32?

    var description: String {
        if let status {
            return "\(operation) failed with UltraQtRuntime status \(status)"
        }
        return operation
    }
}

@MainActor
public final class Window: AppBuilderContent {
    private var desiredTitle: String?
    private var desiredSize: (width: Int32, height: Int32)?
    private var contentFactory: BodyBuilder.SingleView?
    private var nativeHandle: UltraQtWidgetHandle?
    private var hasInstalledQtWindow = false

    public var appBuilderContent: AppBuilderItem { .windows([self]) }

    public init() {}

    /// Creates a Qt window while retaining portable content for a future runtime wave.
    public init(@BodyBuilder content: @escaping BodyBuilder.SingleView) {
        contentFactory = content
    }

    package var _hasRetainedBodyFactoryForTesting: Bool {
        contentFactory != nil
    }

    /// Sets this window's title, applying it immediately if the native window is installed.
    ///
    /// This overwrites the prior scalar title on the same Window instance.
    /// - Parameter value: The UTF-8 title to apply to the native Qt window.
    @discardableResult
    public func title(_ value: String) -> Self {
        desiredTitle = value
        guard nativeHandle != nil else { return self }
        let status = UltraQtRuntimeFoundation.widgetSetWindowTitle(nativeHandle, value)
        precondition(
            status == UltraQtRuntimeStatus.ok,
            "Ultra Qt Window title update failed with UltraQtRuntime status \(status)"
        )
        return self
    }

    /// Sets an equal width and height, applying the size immediately if installed.
    ///
    /// The finite positive point value is rounded to the nearest integer native pixel.
    /// - Parameter value: The requested square window size in points.
    @discardableResult
    public func size(_ value: CGFloat) -> Self {
        let converted = qtPositiveInt32(value)
        return size(converted, converted)
    }

    /// Sets the native window width and height, applying them immediately if installed.
    ///
    /// Each finite positive point value is rounded to the nearest integer native pixel.
    /// - Parameters:
    ///   - width: The requested window width in points.
    ///   - height: The requested window height in points.
    @discardableResult
    public func size(_ width: CGFloat, _ height: CGFloat) -> Self {
        let convertedWidth = qtPositiveInt32(width)
        let convertedHeight = qtPositiveInt32(height)
        return size(convertedWidth, convertedHeight)
    }

    package func _installQtWindow() throws {
        guard !hasInstalledQtWindow, nativeHandle == nil else {
            throw _QtRuntimeFailure(
                operation: "Ultra Qt Window cannot be installed more than once concurrently",
                status: nil
            )
        }

        let result = UltraQtRuntimeFoundation.widgetCreate()
        guard result.status == UltraQtRuntimeStatus.ok, let handle = result.handle else {
            throw _QtRuntimeFailure(
                operation: "Ultra Qt QWidget creation",
                status: result.status
            )
        }
        nativeHandle = handle
        hasInstalledQtWindow = true

        if let desiredTitle {
            try applyTitle(desiredTitle, to: handle)
        }
        if let desiredSize {
            try applySize(desiredSize, to: handle)
        }
    }

    package func _showQtWindow() throws {
        guard let nativeHandle else {
            throw _QtRuntimeFailure(
                operation: "Ultra Qt Window show requested without an installed QWidget",
                status: UltraQtRuntimeStatus.invalidHandle
            )
        }
        let status = UltraQtRuntimeFoundation.widgetShow(nativeHandle)
        guard status == UltraQtRuntimeStatus.ok else {
            throw _QtRuntimeFailure(operation: "Ultra Qt QWidget show", status: status)
        }
    }

    package func _teardownQtWindow() -> Int32 {
        guard nativeHandle != nil else {
            hasInstalledQtWindow = false
            return UltraQtRuntimeStatus.ok
        }

        let status = UltraQtRuntimeFoundation.widgetDestroy(&nativeHandle)
        if status == UltraQtRuntimeStatus.ok {
            hasInstalledQtWindow = false
        }
        return status
    }

    private func size(_ width: Int32, _ height: Int32) -> Self {
        desiredSize = (width, height)
        guard let nativeHandle else { return self }
        let status = UltraQtRuntimeFoundation.widgetResize(
            nativeHandle,
            width: width,
            height: height
        )
        precondition(
            status == UltraQtRuntimeStatus.ok,
            "Ultra Qt Window resize failed with UltraQtRuntime status \(status)"
        )
        return self
    }

    private func applyTitle(_ title: String, to handle: UltraQtWidgetHandle) throws {
        let status = UltraQtRuntimeFoundation.widgetSetWindowTitle(handle, title)
        guard status == UltraQtRuntimeStatus.ok else {
            throw _QtRuntimeFailure(operation: "Ultra Qt QWidget title configuration", status: status)
        }
    }

    private func applySize(
        _ size: (width: Int32, height: Int32),
        to handle: UltraQtWidgetHandle
    ) throws {
        let status = UltraQtRuntimeFoundation.widgetResize(
            handle,
            width: size.width,
            height: size.height
        )
        guard status == UltraQtRuntimeStatus.ok else {
            throw _QtRuntimeFailure(operation: "Ultra Qt QWidget size configuration", status: status)
        }
    }
}

private func qtPositiveInt32(_ value: CGFloat) -> Int32 {
    guard value.isFinite else {
        preconditionFailure("Ultra Qt Window size must be finite and positive")
    }
    let rounded = value.rounded()
    guard rounded >= CGFloat(Int32.min), rounded <= CGFloat(Int32.max) else {
        preconditionFailure("Ultra Qt Window size exceeds the native Int32 range")
    }
    let converted = Int32(rounded)
    guard converted > 0 else {
        preconditionFailure("Ultra Qt Window size must be positive after rounding")
    }
    return converted
}

#endif
