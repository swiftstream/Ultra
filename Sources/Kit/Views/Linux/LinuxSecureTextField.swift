#if os(Linux) && ULTRA_GTK_BACKEND

import UltraCore
import UltraGTK

/// A Linux/GTK secure text field: the inherited `UTextField` product surface on a natively secure entry.
///
/// `USecureTextField` is the same single authoritative native `GtkEntry` that `UTextField` creates. Each
/// initializer delegates to the matching `UTextField` initializer and then turns the inherited
/// `GTKEntry.isTextVisible` off, so the entry is already in native secure presentation when it returns.
/// Scalar text, `State<String>` binding, runtime attach/detach and layout identity stay inherited: this
/// type adds no stored state, no second native object, no signal and no layout behavior.
@MainActor
open class USecureTextField: UTextField {
    /// Creates an empty secure text field backed by the inherited authoritative native `GtkEntry`.
    public override init() {
        super.init()
        isTextVisible = false
    }

    /// Creates a secure text field whose product text starts as `text`.
    ///
    /// - Parameter text: The initial scalar product text. Must not contain `U+0000`.
    public override init(_ text: String) {
        super.init(text)
        isTextVisible = false
    }

    /// Creates a secure text field whose text is bidirectionally bound to `state`.
    ///
    /// - Parameter state: The text to bind. Its current value must not contain `U+0000`.
    public override init(_ state: State<String>) {
        super.init(state)
        isTextVisible = false
    }
}

#endif
