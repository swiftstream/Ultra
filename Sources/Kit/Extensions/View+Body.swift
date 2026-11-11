#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
protocol StackWrapperView: AnyObject {
    var _stack: _StackView { get }
}

fileprivate final class _RenderedForEachSpanLedger {
    var spans: [[BaseView]] = []
}

fileprivate final class _RenderedForEachContainer: UView {
    let spanLedger = _RenderedForEachSpanLedger()
}

extension BaseView {
    @discardableResult
    @MainActor
    public func body(@BodyBuilder block: BodyBuilder.SingleView) -> Self {
        if let wrapper = self as? StackWrapperView {
            wrapper._stack.add(item: block())
        } else {
            addItem(block())
        }
        return self
    }
    
    func addItem(_ item: BodyBuilderItemable, at index: Int? = nil) {
        addItem(item.bodyBuilderItem, at: index)
    }
    
    func addItem(_ item: BodyBuilderItem, at index: Int? = nil) {
        switch item {
        case .single(let view):
            add(views: [view], at: index)
        case .multiple(let views):
            add(views: views, at: index)
        case .forEach(let fr):
            add(views: [_makeRenderedForEachContainer(fr)], at: index)
            break
        case .nested(let items):
            items.forEach { addItem($0, at: index) }
            break
        case .none:
            break
        }
    }
    
    func add(views: [BaseView], at index: Int?) {
        guard let index = index else {
            addSubview(views)
            return
        }
        let nextViews = subviews.dropFirst(index)
        nextViews.forEach { $0.removeFromSuperview() }
        addSubview(views)
        nextViews.forEach { self.addSubview($0) }
    }

    fileprivate func _materializeDirectViews(_ item: BodyBuilderItem) -> [BaseView] {
        switch item {
        case .single(let view):
            return [view]
        case .multiple(let views):
            return views
        case .nested(let items):
            return items.flatMap { _materializeDirectViews($0.bodyBuilderItem) }
        case .forEach(let fr):
            return [_makeRenderedForEachContainer(fr)]
        case .none:
            return []
        }
    }

    fileprivate func _makeRenderedForEachContainer(_ forEach: AnyForEach) -> _RenderedForEachContainer {
        let container = _RenderedForEachContainer().edgesToSuperview()
        let ledger = container.spanLedger
        let binding = RenderedForEachBinding(forEach)
        container.retainRenderedForEachBinding(binding)

        for item in forEach.allItems() {
            let span = container._materializeDirectViews(item.bodyBuilderItem)
            container.add(views: span, at: nil)
            ledger.spans.append(span)
        }

        forEach.subscribeToChanges({}, { [weak container, weak binding] deletions, insertions, _ in
            guard let container = container, let forEach = binding?.forEach else { return }

            let ledger = container.spanLedger

            for logicalIndex in deletions.sorted(by: >) where ledger.spans.indices.contains(logicalIndex) {
                let span = ledger.spans[logicalIndex]
                span.forEach { $0.removeFromSuperview() }
                ledger.spans.remove(at: logicalIndex)
            }

            for logicalIndex in insertions.sorted() where logicalIndex <= ledger.spans.count {
                let span = container._materializeDirectViews(forEach.items(at: logicalIndex).bodyBuilderItem)
                let offset = ledger.spans.prefix(logicalIndex).reduce(0) { $0 + $1.count }

                container.add(views: span, at: offset)
                ledger.spans.insert(span, at: logicalIndex)
            }
        }) {}

        return container
    }
}
#endif
#endif
