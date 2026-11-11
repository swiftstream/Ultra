#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
final class RenderedForEachBinding {
    let forEach: AnyForEach

    init(_ forEach: AnyForEach) {
        self.forEach = forEach
    }
}

extension DeclarativeProtocolInternal {
    func retainRenderedForEachBinding(_ binding: RenderedForEachBinding) {
        _properties.renderedForEachBindings.append(binding)
    }
}
#endif
#endif
