#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public protocol AnyForEach {
    #if os(macOS)
    var orientation: NSUserInterfaceLayoutOrientation? { get }
    var alignment: NSLayoutConstraint.Attribute? { get }
    #else
    var axis: NSLayoutConstraint.Axis? { get }
    var alignment: UIStackView.Alignment? { get }
    #endif

    var distribution: _STV.Distribution? { get }
    var spacing: CGFloat? { get }

    var count: Int { get }

    func allItems() -> [BodyBuilder.Result]
    func items(at index: Int) -> BodyBuilder.Result

    func subscribeToChanges(
        _ begin: @escaping () -> Void,
        _ handler: @escaping ([Int], [Int], [Int]) -> Void,
        _ end: @escaping () -> Void
    )
}

public extension AnyForEach {
    #if os(macOS)
    var alignment: NSLayoutConstraint.Attribute? { nil }
    #else
    var alignment: UIStackView.Alignment? { nil }
    #endif

    var distribution: _STV.Distribution? { nil }
    var spacing: CGFloat? { nil }
}

struct _ForEachStructuralDelta {
    let deletions: [Int]
    let insertions: [Int]
    let modifications: [Int]

    var isEmpty: Bool {
        deletions.isEmpty && insertions.isEmpty && modifications.isEmpty
    }
}

struct _ForEachCollectionPresentationSnapshot {
    let count: Int
    private let renderer: (Int) -> BodyBuilder.Result

    init(count: Int, renderer: @escaping (Int) -> BodyBuilder.Result) {
        self.count = count
        self.renderer = renderer
    }

    func item(at index: Int) -> BodyBuilder.Result {
        renderer(index)
    }
}

struct _ForEachCollectionEvent {
    let deletions: [Int]
    let insertions: [Int]
    let modifications: [Int]
    let presentationSnapshot: _ForEachCollectionPresentationSnapshot
}

protocol _ForEachCollectionPresentationSource: AnyObject {
    func _collectionInitialPresentationSnapshot() -> _ForEachCollectionPresentationSnapshot

    func _subscribeToCollectionPresentationChanges(
        _ deliver: @escaping (_ForEachCollectionEvent) -> Void
    )
}

public typealias UForEach = ForEach
public class ForEach<Item>: StatesHolder where Item: Hashable {
    public typealias BuildViewHandler = (Int, Item) -> BodyBuilder.Result
    public typealias BuildViewHandlerValue = (Item) -> BodyBuilder.Result
    public typealias BuildViewHandlerSimple = () -> BodyBuilder.Result

    public let statesValues = StatesHolderValuesBox()

    let items: State<[Item]>
    let block: BuildViewHandler

    #if !os(macOS) || !ULTRA_TUI_BACKEND
    @MainActor var _windowTabBuilderCollection: AnyWindowTabCollection?
    #endif
    #if os(macOS) && !ULTRA_TUI_BACKEND
    @MainActor var _appBuilderForEachCollection: _AnyAppBuilderForEach?
    #endif
    
    #if os(macOS)
    public var orientation: NSUserInterfaceLayoutOrientation? { nil }
    public var alignment: NSLayoutConstraint.Attribute?
    #else
    public var axis: NSLayoutConstraint.Axis? { nil }
    public var alignment: UIStackView.Alignment?
    #endif
    public var distribution: _STV.Distribution?
    public var spacing: CGFloat?
    
    public init (_ items: [Item], @BodyBuilder block: @escaping BuildViewHandler) {
        self.items = State(wrappedValue: items)
        self.block = block
    }
    
    public init (_ items: [Item], @BodyBuilder block: @escaping BuildViewHandlerValue) {
        self.items = State(wrappedValue: items)
        self.block = { _, v in
            block(v)
        }
    }
    
    public init (_ items: [Item], @BodyBuilder block: @escaping BuildViewHandlerSimple) {
        self.items = State(wrappedValue: items)
        self.block = { _,_ in
            block()
        }
    }
    
    public init (_ items: State<[Item]>, @BodyBuilder block: @escaping BuildViewHandler) {
        self.items = items
        self.block = block
    }
    
    public init (_ items: State<[Item]>, @BodyBuilder block: @escaping BuildViewHandlerValue) {
        self.items = items
        self.block = { _, v in
            block(v)
        }
    }
    
    public init (_ items: State<[Item]>, @BodyBuilder block: @escaping BuildViewHandlerSimple) {
        self.items = items
        self.block = { _,_ in
            block()
        }
    }

    // Mask: Alignment

    #if os(macOS)
    @discardableResult
    public func alignment(_ alignment: NSLayoutConstraint.Attribute) -> Self {
        self.alignment = alignment
        return self
    }
    #else
    @discardableResult
    public func alignment(_ alignment: UIStackView.Alignment) -> Self {
        self.alignment = alignment
        return self
    }
    #endif

    // Mask: Distribution

    @discardableResult
    public func distribution(_ distribution: _STV.Distribution) -> Self {
        self.distribution = distribution
        return self
    }

    // Mask: Spacing

    @discardableResult
    public func spacing(_ spacing: CGFloat) -> Self {
        self.spacing = spacing
        return self
    }

    deinit {
        invalidateStates()
    }
}

extension ForEach: AnyForEach {
    public var count: Int { items.wrappedValue.count }
    
    public func allItems() -> [BodyBuilder.Result] {
        items.wrappedValue.enumerated().compactMap { [weak self] in
            self?.block($0.offset, $0.element)
        }
    }
    
    public func items(at index: Int) -> BodyBuilder.Result {
        guard index < items.wrappedValue.count else { return [] }
        return block(index, items.wrappedValue[index])
    }
    
    public func subscribeToChanges(_ begin: @escaping () -> Void, _ handler: @escaping ([Int], [Int], [Int]) -> Void, _ end: @escaping () -> Void) {
        items.beginTrigger(begin).hold(in: self)

        items.listen { old, new in
            let delta = ForEach._structuralDelta(from: old, to: new)

            guard !delta.isEmpty else { return }

            handler(delta.deletions, delta.insertions, delta.modifications)
        }.hold(in: self)

        items.endTrigger(end).hold(in: self)
    }
}

// MARK: - Structural delta computation

private enum _ForEachReorderPairKind {
    case unchangedCommon
    case sameIdModified
}

private struct _ForEachReorderPair {
    let oldIndex: Int
    let newIndex: Int
    let kind: _ForEachReorderPairKind
}

extension ForEach {
    static func _structuralDelta(from old: [Item], to new: [Item]) -> _ForEachStructuralDelta {
        let diff = old.difference(new)
        let baselineDeletions = diff.removed.compactMap { $0.index }
        let baselineInsertions = diff.inserted.compactMap { $0.index }
        let baselineModifications = diff.modified.compactMap { $0.index }

        var oldUsed = [Bool](repeating: false, count: old.count)
        var newUsed = [Bool](repeating: false, count: new.count)
        var pairs: [_ForEachReorderPair] = []

        for oldIndex in old.indices {
            let oldValue = old[oldIndex]

            for newIndex in new.indices where !newUsed[newIndex] {
                guard AnyHashable(oldValue) == AnyHashable(new[newIndex]) else { continue }
                oldUsed[oldIndex] = true
                newUsed[newIndex] = true
                pairs.append(.init(oldIndex: oldIndex, newIndex: newIndex, kind: .unchangedCommon))
                break
            }
        }

        for newIndex in new.indices where !newUsed[newIndex] {
            guard let newIdentable = new[newIndex] as? AnyIdentable else { continue }
            let target = newIdentable.identValue()

            for oldIndex in old.indices where !oldUsed[oldIndex] {
                guard let oldIdentable = old[oldIndex] as? AnyIdentable else { continue }
                guard oldIdentable.identValue() == target else { continue }
                oldUsed[oldIndex] = true
                newUsed[newIndex] = true
                pairs.append(.init(oldIndex: oldIndex, newIndex: newIndex, kind: .sameIdModified))
                break
            }
        }

        let orderedPairs = pairs.sorted { $0.oldIndex < $1.oldIndex }
        let matchedNewIndexes = orderedPairs.map(\.newIndex)

        var hasRelativeReorder = false
        if matchedNewIndexes.count > 1 {
            for index in 1..<matchedNewIndexes.count where matchedNewIndexes[index] < matchedNewIndexes[index - 1] {
                hasRelativeReorder = true
                break
            }
        }

        guard hasRelativeReorder else {
            return _ForEachStructuralDelta(
                deletions: baselineDeletions,
                insertions: baselineInsertions,
                modifications: baselineModifications
            )
        }

        let stableCandidates = orderedPairs.filter { $0.kind == .unchangedCommon }
        let positions = stableCandidates.map(\.newIndex)

        var suffixLen = [Int](repeating: 1, count: stableCandidates.count)
        if !stableCandidates.isEmpty {
            for i in stride(from: stableCandidates.count - 2, through: 0, by: -1) {
                var best = 0
                for j in (i + 1)..<stableCandidates.count where positions[j] > positions[i] {
                    best = max(best, suffixLen[j])
                }
                suffixLen[i] = 1 + best
            }
        }
        let longest = suffixLen.max() ?? 0

        var selectedStable = [Bool](repeating: false, count: stableCandidates.count)
        var previousCandidatePosition = -1
        var previousNewIndex = -1
        var remaining = longest

        while remaining > 0 {
            var chosen = -1
            for i in (previousCandidatePosition + 1)..<stableCandidates.count {
                guard positions[i] > previousNewIndex, suffixLen[i] >= remaining else { continue }
                if chosen < 0 {
                    chosen = i
                } else if positions[i] < positions[chosen]
                            || (positions[i] == positions[chosen] && stableCandidates[i].oldIndex < stableCandidates[chosen].oldIndex) {
                    chosen = i
                }
            }
            guard chosen >= 0 else { break }
            selectedStable[chosen] = true
            previousCandidatePosition = chosen
            previousNewIndex = positions[chosen]
            remaining -= 1
        }

        var replacementOldIndexes: [Int] = []
        var replacementNewIndexes: [Int] = []

        for pair in orderedPairs where pair.kind == .sameIdModified {
            replacementOldIndexes.append(pair.oldIndex)
            replacementNewIndexes.append(pair.newIndex)
        }

        for (position, pair) in stableCandidates.enumerated() where !selectedStable[position] {
            replacementOldIndexes.append(pair.oldIndex)
            replacementNewIndexes.append(pair.newIndex)
        }

        var deletions = Set(baselineDeletions)
        var insertions = Set(baselineInsertions)
        var modifications = Set(baselineModifications)

        for oldIndex in replacementOldIndexes {
            deletions.insert(oldIndex)
        }
        for newIndex in replacementNewIndexes {
            insertions.insert(newIndex)
            modifications.remove(newIndex)
        }

        return _ForEachStructuralDelta(
            deletions: deletions.sorted(),
            insertions: insertions.sorted(),
            modifications: modifications.sorted()
        )
    }

    static func _presentationSnapshot(
        eventItems: [Item],
        provider: @escaping BuildViewHandler
    ) -> _ForEachCollectionPresentationSnapshot {
        _ForEachCollectionPresentationSnapshot(count: eventItems.count) { index in
            guard index >= 0, index < eventItems.count else { return [] }
            return provider(index, eventItems[index])
        }
    }
}

// MARK: - Built-in collection presentation capability

extension ForEach: _ForEachCollectionPresentationSource {
    func _collectionInitialPresentationSnapshot() -> _ForEachCollectionPresentationSnapshot {
        ForEach._presentationSnapshot(eventItems: items.wrappedValue, provider: block)
    }

    func _subscribeToCollectionPresentationChanges(_ deliver: @escaping (_ForEachCollectionEvent) -> Void) {
        let provider = block
        var pendingEvent: _ForEachCollectionEvent?

        items.beginTrigger {
            pendingEvent = nil
        }.hold(in: self)

        items.listen { old, new in
            let delta = ForEach._structuralDelta(from: old, to: new)

            guard !delta.isEmpty else { return }

            pendingEvent = _ForEachCollectionEvent(
                deletions: delta.deletions,
                insertions: delta.insertions,
                modifications: delta.modifications,
                presentationSnapshot: ForEach._presentationSnapshot(eventItems: new, provider: provider)
            )
        }.hold(in: self)

        items.endTrigger {
            let event = pendingEvent
            pendingEvent = nil

            guard let event else { return }

            deliver(event)
        }.hold(in: self)
    }
}

extension ForEach: BodyBuilderItemable {
    public var bodyBuilderItem: BodyBuilderItem {
        .forEach(self)
    }
}

extension ForEach where Item == Int {
    public convenience init (_ items: ClosedRange<Item>, @BodyBuilder block: @escaping BuildViewHandler) {
        self.init(items.map { $0 }, block: block)
    }
    
    public convenience init (_ items: ClosedRange<Item>, @BodyBuilder block: @escaping BuildViewHandlerValue) {
        self.init(items.map { $0 }, block: block)
    }
    
    public convenience init (_ items: ClosedRange<Item>, @BodyBuilder block: @escaping BuildViewHandlerSimple) {
        self.init(items.map { $0 }, block: block)
    }
}

public class VForEach<Item>: ForEach<Item> where Item: Hashable {
    #if os(macOS)
    public override var orientation: NSUserInterfaceLayoutOrientation? { .horizontal }
    #else
    public override var axis: NSLayoutConstraint.Axis? { .vertical }
    #endif
}

public class HForEach<Item>: ForEach<Item> where Item: Hashable {
    #if os(macOS)
    public override var orientation: NSUserInterfaceLayoutOrientation? { .horizontal }
    #else
    public override var axis: NSLayoutConstraint.Axis? { .horizontal }
    #endif
}
#endif
#endif
