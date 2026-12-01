#if os(macOS) || os(iOS) || os(tvOS)
import Foundation
import XCTest
@testable import Ultra

#if os(macOS)
import AppKit

private struct ListProbeItem: Identable {
    static var idKey: KeyPath<Self, UUID> { \Self.id }

    let id: UUID
    let text: String
}

private final class RecordingTableView: NSTableView {
    var reloadDataCount = 0
    var insertedIndexes: [IndexSet] = []
    var removedIndexes: [IndexSet] = []
    var reloadedIndexes: [IndexSet] = []
    var scrolledRows: [Int] = []
    private var isRecordingScroll = false

    override func reloadData() {
        reloadDataCount += 1
        super.reloadData()
    }

    override func insertRows(
        at indexes: IndexSet,
        withAnimation animationOptions: NSTableView.AnimationOptions
    ) {
        insertedIndexes.append(indexes)
        super.insertRows(at: indexes, withAnimation: animationOptions)
    }

    override func removeRows(
        at indexes: IndexSet,
        withAnimation animationOptions: NSTableView.AnimationOptions
    ) {
        removedIndexes.append(indexes)
        super.removeRows(at: indexes, withAnimation: animationOptions)
    }

    override func reloadData(
        forRowIndexes rowIndexes: IndexSet,
        columnIndexes: IndexSet
    ) {
        reloadedIndexes.append(rowIndexes)
        super.reloadData(
            forRowIndexes: rowIndexes,
            columnIndexes: columnIndexes
        )
    }

    override func scrollRowToVisible(_ row: Int) {
        if !isRecordingScroll {
            scrolledRows.append(row)
            isRecordingScroll = true
        }
        defer { isRecordingScroll = false }
        super.scrollRowToVisible(row)
    }

    func resetRecordings() {
        reloadDataCount = 0
        insertedIndexes.removeAll()
        removedIndexes.removeAll()
        reloadedIndexes.removeAll()
        scrolledRows.removeAll()
    }
}

@MainActor
private func ensureUltraApplication() {
    _ = App.shared
}

@MainActor
final class MacOSListDeclarativeTests: XCTestCase {
    func testBothBuilderInitializersPreserveDeclarativeIdentity() {
        ensureUltraApplication()
        let declaredView = UText("declared")
        let declarativeView = UList { declaredView }

        XCTAssertTrue(declarativeView.declarativeView === declarativeView)

        var receivedList: UList?
        let selfAwareView = UText("self-aware")
        let selfAwareList = UList { list in
            receivedList = list
            return selfAwareView
        }

        XCTAssertTrue(receivedList === selfAwareList)
        let cell = selfAwareList.tableView.view(
            atColumn: 0,
            row: 0,
            makeIfNecessary: true
        ) as? NSTableCellView
        let root = cell?.subviews.first as? UStackView
        XCTAssertTrue(root?.arrangedSubviews.first === selfAwareView)
    }

    func testNativeStructureUsesOneHeaderlessAutomaticallySizedTable() {
        ensureUltraApplication()
        let list = UList { UText("row") }
        let table = list.tableView

        XCTAssertTrue(list.documentView === table)
        XCTAssertEqual(table.tableColumns.count, 1)
        XCTAssertNil(table.headerView)
        XCTAssertTrue(table.usesAutomaticRowHeights)
        XCTAssertEqual(table.gridStyleMask, [])
        XCTAssertFalse(table.usesAlternatingRowBackgroundColors)
        XCTAssertEqual(table.selectionHighlightStyle, .none)
        XCTAssertTrue(table.allowsEmptySelection)
        XCTAssertEqual(table.intercellSpacing, .zero)
        XCTAssertFalse(list.hasHorizontalScroller)
        XCTAssertTrue(list.hasVerticalScroller)
        XCTAssertTrue(list.autohidesScrollers)
        XCTAssertFalse(list.drawsBackground)
        XCTAssertEqual(list.backgroundColor, .clear)
        XCTAssertFalse(list.contentView.drawsBackground)
        XCTAssertEqual(list.contentView.backgroundColor, .clear)
        XCTAssertFalse(list.tableView(table, shouldSelectRow: 0))
    }

    func testStaticSingleAndMultipleItemsPreserveOrderedVisibleRowCount() {
        ensureUltraApplication()
        let visibleSingle = UText("single")
        let hiddenSingle = UText("hidden-single")
        hiddenSingle.isHidden = true
        let visibleMultipleFirst = UText("multiple-first")
        let hiddenMultiple = UText("hidden-multiple")
        hiddenMultiple.isHidden = true
        let visibleMultipleLast = UText("multiple-last")

        let list = UList {
            visibleSingle
            hiddenSingle
            [visibleMultipleFirst, hiddenMultiple, visibleMultipleLast]
        }

        XCTAssertEqual(list.tableView.numberOfRows, 3)
        let values = (0..<list.tableView.numberOfRows).compactMap { row -> String? in
            let cell = list.tableView.view(
                atColumn: 0,
                row: row,
                makeIfNecessary: true
            ) as? NSTableCellView
            let root = cell?.subviews.first as? UStackView
            return (root?.arrangedSubviews.first as? UText)?.stringValue
        }
        XCTAssertEqual(values, ["single", "multiple-first", "multiple-last"])
    }

    func testInitialForEachValuesMapToChronologicalNativeRows() {
        ensureUltraApplication()
        let items = [
            ListProbeItem(id: UUID(), text: "oldest"),
            ListProbeItem(id: UUID(), text: "middle"),
            ListProbeItem(id: UUID(), text: "newest")
        ]
        let state = State<[ListProbeItem]>(wrappedValue: items)
        let list = UList {
            UForEach(state) { item in
                UText(item.text)
            }
        }

        let firstCell = list.tableView.view(
            atColumn: 0,
            row: 0,
            makeIfNecessary: true
        ) as? NSTableCellView
        let lastCell = list.tableView.view(
            atColumn: 0,
            row: 2,
            makeIfNecessary: true
        ) as? NSTableCellView
        let firstRoot = firstCell?.subviews.first as? UStackView
        let lastRoot = lastCell?.subviews.first as? UStackView

        XCTAssertEqual((firstRoot?.arrangedSubviews.first as? UText)?.stringValue, "oldest")
        XCTAssertEqual((lastRoot?.arrangedSubviews.first as? UText)?.stringValue, "newest")
    }

    func testAppendingItemPerformsOneNativeInsertionAndPreservesOrder() {
        ensureUltraApplication()
        let initialItems = [
            ListProbeItem(id: UUID(), text: "first"),
            ListProbeItem(id: UUID(), text: "second")
        ]
        let state = State<[ListProbeItem]>(wrappedValue: initialItems)
        let table = RecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            UForEach(state) { item in UText(item.text) }
        }
        table.resetRecordings()

        state.wrappedValue.append(
            ListProbeItem(id: UUID(), text: "third")
        )

        XCTAssertEqual(table.insertedIndexes, [IndexSet(integer: 2)])
        XCTAssertTrue(table.removedIndexes.isEmpty)
        XCTAssertTrue(table.reloadedIndexes.isEmpty)
        XCTAssertEqual(table.reloadDataCount, 0)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(listTextValues(in: list), ["first", "second", "third"])
    }

    func testRemovingItemPerformsOneNativeDeletionAndPreservesOrder() {
        ensureUltraApplication()
        let initialItems = [
            ListProbeItem(id: UUID(), text: "first"),
            ListProbeItem(id: UUID(), text: "removed"),
            ListProbeItem(id: UUID(), text: "last")
        ]
        let state = State<[ListProbeItem]>(wrappedValue: initialItems)
        let table = RecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            UForEach(state) { item in UText(item.text) }
        }
        table.resetRecordings()

        state.wrappedValue.remove(at: 1)

        XCTAssertEqual(table.removedIndexes, [IndexSet(integer: 1)])
        XCTAssertTrue(table.insertedIndexes.isEmpty)
        XCTAssertTrue(table.reloadedIndexes.isEmpty)
        XCTAssertEqual(table.reloadDataCount, 0)
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(listTextValues(in: list), ["first", "last"])
    }

    func testSameIdentableIDWithChangedContentReloadsOnlyTheRow() {
        ensureUltraApplication()
        let id = UUID()
        let state = State<[ListProbeItem]>(wrappedValue: [
            ListProbeItem(id: id, text: "before")
        ])
        let table = RecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            UForEach(state) { item in UText(item.text) }
        }
        table.resetRecordings()

        state.wrappedValue = [ListProbeItem(id: id, text: "after")]

        XCTAssertTrue(table.insertedIndexes.isEmpty)
        XCTAssertTrue(table.removedIndexes.isEmpty)
        XCTAssertEqual(table.reloadedIndexes, [IndexSet(integer: 0)])
        XCTAssertEqual(table.reloadDataCount, 0)
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(listTextValues(in: list), ["after"])
    }

    func testGeneratedRowHostsRealUltraHierarchyWithEdgeConstraints() {
        ensureUltraApplication()
        let declaredChild = UText("child")
        let table = NSTableView(frame: .zero)
        let list = UList(tableView: table) { declaredChild }
        let cell = table.view(
            atColumn: 0,
            row: 0,
            makeIfNecessary: true
        ) as? NSTableCellView
        let root = cell?.subviews.first as? UStackView

        XCTAssertNotNil(cell)
        XCTAssertTrue(root?.arrangedSubviews.first === declaredChild)
        XCTAssertFalse(root?.translatesAutoresizingMaskIntoConstraints ?? true)

        let edgeConstraints = (cell?.constraints ?? []).filter { constraint in
            guard constraint.isActive else { return false }
            let first = constraint.firstItem as AnyObject?
            let second = constraint.secondItem as AnyObject?
            return (first === root && second === cell) ||
                (first === cell && second === root)
        }
        XCTAssertEqual(edgeConstraints.count, 4)
        _ = list
    }

    func testSingleIntrinsicWidthRowChildFillsRootEdges() {
        ensureUltraApplication()
        let child = UText("small")
        let table = NSTableView(frame: .zero)
        let list = UList(tableView: table) { child }
        let cell = table.view(
            atColumn: 0,
            row: 0,
            makeIfNecessary: true
        ) as? NSTableCellView
        let root = cell?.subviews.first as? UStackView
        let directChild = root?.arrangedSubviews.first

        XCTAssertTrue(directChild === child)
        XCTAssertFalse(directChild?.translatesAutoresizingMaskIntoConstraints ?? true)
        XCTAssertTrue(hasActiveRequiredEdgeConstraint(
            from: child,
            to: root,
            attribute: .leading
        ))
        XCTAssertTrue(hasActiveRequiredEdgeConstraint(
            from: child,
            to: root,
            attribute: .trailing
        ))
        _ = list
    }

    func testForEachMultipleTopLevelChildrenFillRootEdges() {
        ensureUltraApplication()
        let state = State<[ListProbeItem]>(wrappedValue: [
            ListProbeItem(id: UUID(), text: "text")
        ])
        let table = NSTableView(frame: .zero)
        let list = UList(tableView: table) {
            UForEach(state) { item in
                UView()
                UText(item.text)
            }
        }
        let cell = table.view(
            atColumn: 0,
            row: 0,
            makeIfNecessary: true
        ) as? NSTableCellView
        let root = cell?.subviews.first as? UStackView
        let directChildren = root?.arrangedSubviews ?? []

        XCTAssertEqual(directChildren.count, 2)
        XCTAssertTrue(directChildren.first is UView)
        XCTAssertTrue(directChildren.last is UText)
        for child in directChildren {
            XCTAssertFalse(child.translatesAutoresizingMaskIntoConstraints)
            XCTAssertTrue(hasActiveRequiredEdgeConstraint(
                from: child,
                to: root,
                attribute: .leading
            ))
            XCTAssertTrue(hasActiveRequiredEdgeConstraint(
                from: child,
                to: root,
                attribute: .trailing
            ))
        }
        _ = list
    }

    func testScrollToBottomIsSafeForEmptyList() {
        ensureUltraApplication()
        let table = RecordingTableView(frame: .zero)
        let list = UList(tableView: table) { }
        table.resetRecordings()

        XCTAssertEqual(list.rowCount, 0)
        XCTAssertTrue(list.isNearTop(tolerance: 0))
        XCTAssertTrue(list.isNearBottom(tolerance: 0))

        let result = list.scrollToBottom()

        XCTAssertTrue(result === list)
        XCTAssertTrue(table.scrolledRows.isEmpty)
    }

    func testNonScrollableListIsNearBothEdges() {
        ensureUltraApplication()
        let host = hostedFixedHeightList(rowCount: 1)

        XCTAssertTrue(host.list.isRowFullyVisible(0))
        XCTAssertTrue(host.list.isNearTop(tolerance: 0))
        XCTAssertTrue(host.list.isNearBottom(tolerance: 0))
        withExtendedLifetime(host.window) {}
    }

    func testRowCountIncludesStaticAndForEachSections() {
        ensureUltraApplication()
        let state = State<[ListProbeItem]>(wrappedValue: [
            ListProbeItem(id: UUID(), text: "dynamic-first"),
            ListProbeItem(id: UUID(), text: "dynamic-second")
        ])
        let list = UList {
            UText("single")
            [UText("multiple-first"), UText("multiple-second")]
            UForEach(state) { item in UText(item.text) }
        }

        XCTAssertEqual(list.rowCount, 5)
    }

    func testScrollToBottomTargetsLastRow() {
        ensureUltraApplication()
        let host = hostedFixedHeightList(rowCount: 8)
        let list = host.list

        let result = list.scrollToBottom()

        XCTAssertTrue(result === list)
        XCTAssertTrue(list.isNearBottom(tolerance: 0))
        XCTAssertEqual(list.bottomVisibleRow, list.rowCount - 1)
        withExtendedLifetime(host.window) {}
    }

    func testListNavigationReportsFlattenedRowCountAndVisualEdges() {
        ensureUltraApplication()
        let host = hostedFixedHeightList(rowCount: 8)
        let list = host.list

        XCTAssertEqual(list.rowCount, 8)
        XCTAssertTrue(list.isNearTop(tolerance: 0))
        XCTAssertFalse(list.isNearBottom(tolerance: 0))
        XCTAssertEqual(list.topVisibleRow, 0)
        XCTAssertNotNil(list.bottomVisibleRow)

        _ = list.scrollToBottom()

        XCTAssertFalse(list.isNearTop(tolerance: 0))
        XCTAssertTrue(list.isNearBottom(tolerance: 0))
        XCTAssertEqual(list.bottomVisibleRow, 7)

        _ = list.scrollToTop()

        XCTAssertTrue(list.isNearTop(tolerance: 0))
        XCTAssertEqual(list.topVisibleRow, 0)
        withExtendedLifetime(host.window) {}
    }

    func testListNavigationClampsNegativeToleranceToZero() {
        ensureUltraApplication()
        let host = hostedFixedHeightList(rowCount: 8)
        let list = host.list

        XCTAssertEqual(
            list.isNearTop(tolerance: -100),
            list.isNearTop(tolerance: 0)
        )
        _ = list.scrollToBottom()
        XCTAssertEqual(
            list.isNearBottom(tolerance: -100),
            list.isNearBottom(tolerance: 0)
        )
        withExtendedLifetime(host.window) {}
    }

    func testNearEdgeToleranceBoundariesAreInclusive() {
        ensureUltraApplication()
        let host = hostedFixedHeightList(rowCount: 12)
        let list = host.list
        let table = host.table
        let viewportHeight = table.visibleRect.height

        list.contentView.scroll(
            to: CGPoint(
                x: list.contentView.bounds.origin.x,
                y: table.bounds.minY + 6
            )
        )
        list.reflectScrolledClipView(list.contentView)
        let topDistance = max(
            0,
            table.visibleRect.minY - table.bounds.minY
        )
        XCTAssertGreaterThan(topDistance, 1)
        XCTAssertTrue(list.isNearTop(tolerance: topDistance))
        XCTAssertFalse(list.isNearTop(tolerance: topDistance - 1))

        list.contentView.scroll(
            to: CGPoint(
                x: list.contentView.bounds.origin.x,
                y: table.bounds.maxY - viewportHeight - 6
            )
        )
        list.reflectScrolledClipView(list.contentView)
        let bottomDistance = max(
            0,
            table.bounds.maxY - table.visibleRect.maxY
        )
        XCTAssertGreaterThan(bottomDistance, 1)
        XCTAssertTrue(list.isNearBottom(tolerance: bottomDistance))
        XCTAssertFalse(list.isNearBottom(tolerance: bottomDistance - 1))
        withExtendedLifetime(host.window) {}
    }

    func testListScrollToRowSupportsNearestTopCenterAndBottom() {
        ensureUltraApplication()
        let host = hostedFixedHeightList(rowCount: 12)
        let list = host.list
        let table = host.table

        table.resetRecordings()
        _ = list.scrollToRow(6)
        XCTAssertEqual(table.scrolledRows, [6])
        XCTAssertTrue(list.isRowVisible(6))

        _ = list.scrollToRow(7, position: .top)
        XCTAssertEqual(
            table.visibleRect.minY,
            table.rect(ofRow: 7).minY,
            accuracy: 1
        )

        _ = list.scrollToRow(5, position: .center)
        XCTAssertEqual(
            table.visibleRect.midY,
            table.rect(ofRow: 5).midY,
            accuracy: 1
        )

        _ = list.scrollToRow(3, position: .bottom)
        XCTAssertEqual(
            table.visibleRect.maxY,
            table.rect(ofRow: 3).maxY,
            accuracy: 1
        )
        XCTAssertTrue(list.isRowFullyVisible(3))
        withExtendedLifetime(host.window) {}
    }

    func testListVisibilityDistinguishesPartialAndFullRows() {
        ensureUltraApplication()
        let host = hostedFixedHeightList(rowCount: 12)
        let list = host.list
        let table = host.table

        let row = 4
        let rowRect = table.rect(ofRow: row)
        list.contentView.scroll(
            to: CGPoint(
                x: list.contentView.bounds.origin.x,
                y: rowRect.minY + rowRect.height / 2
            )
        )
        list.reflectScrolledClipView(list.contentView)

        XCTAssertTrue(list.isRowVisible(row))
        XCTAssertFalse(list.isRowFullyVisible(row))
        withExtendedLifetime(host.window) {}
    }

    func testListNavigationInvalidRowsAreSafeNoOps() {
        ensureUltraApplication()
        let host = hostedFixedHeightList(rowCount: 4)
        let list = host.list
        let before = list.tableView.visibleRect

        XCTAssertFalse(list.isRowVisible(-1))
        XCTAssertFalse(list.isRowFullyVisible(4))
        XCTAssertTrue(list.scrollToRow(-1) === list)
        XCTAssertTrue(list.scrollToRow(4, position: .center) === list)
        XCTAssertEqual(list.tableView.visibleRect, before)
        withExtendedLifetime(host.window) {}
    }

    func testReleasingListReleasesForEachAndListenerOwnership() {
        ensureUltraApplication()
        let sourceState = State<[ListProbeItem]>(wrappedValue: [])
        weak var weakForEach: ForEach<ListProbeItem>?
        weak var weakListener: StateListener?
        var list: UList?

        autoreleasepool {
            let forEach = UForEach(sourceState) { item in UText(item.text) }
            weakForEach = forEach
            list = UList(tableView: NSTableView(frame: .zero)) { forEach }
            weakListener = forEach.statesValues.heldListeners.values.first
            XCTAssertEqual(forEach.statesValues.heldListeners.count, 3)
            XCTAssertNotNil(weakForEach)
            XCTAssertNotNil(weakListener)
        }

        XCTAssertNotNil(weakForEach)
        list = nil
        XCTAssertNil(weakForEach)
        XCTAssertNil(weakListener)
        XCTAssertTrue(sourceState.wrappedValue.isEmpty)
    }

    func testInitializationAndLayoutDoNotDuplicateForEachSubscription() {
        ensureUltraApplication()
        let state = State<[ListProbeItem]>(wrappedValue: [
            ListProbeItem(id: UUID(), text: "row")
        ])
        let forEach = UForEach(state) { item in UText(item.text) }
        let list = UList(tableView: NSTableView(frame: .zero)) { forEach }
        let initialListeners = Array(forEach.statesValues.heldListeners.values)
        let initialIDs = Set(initialListeners.map(\StateListener.id))

        XCTAssertEqual(initialListeners.count, 3)

        for _ in 0..<3 {
            list.layoutSubtreeIfNeeded()
            list.layout()
            _ = list.reloadData()
            _ = list.scrollToRow(0)
            _ = list.scrollToBottom()
        }

        let finalListeners = Array(forEach.statesValues.heldListeners.values)
        XCTAssertEqual(finalListeners.count, 3)
        XCTAssertEqual(Set(finalListeners.map(\StateListener.id)), initialIDs)
    }

    private func hasActiveRequiredEdgeConstraint(
        from child: NSView,
        to root: NSView?,
        attribute: NSLayoutConstraint.Attribute
    ) -> Bool {
        guard let root else { return false }
        return root.constraints.contains { constraint in
            constraint.isActive &&
                constraint.priority == .required &&
                constraint.relation == .equal &&
                constraint.firstAttribute == attribute &&
                constraint.secondAttribute == attribute &&
                (constraint.firstItem as? NSView) === child &&
                (constraint.secondItem as? NSView) === root &&
                constraint.multiplier == 1 &&
                constraint.constant == 0
        }
    }

    private func listTextValues(in list: UList) -> [String] {
        (0..<list.tableView.numberOfRows).compactMap { row in
            let cell = list.tableView.view(
                atColumn: 0,
                row: row,
                makeIfNecessary: true
            ) as? NSTableCellView
            let root = cell?.subviews.first as? UStackView
            return (root?.arrangedSubviews.first as? UText)?.stringValue
        }
    }

    private func hostedFixedHeightList(
        rowCount: Int
    ) -> (
        window: NSWindow,
        list: UList,
        table: RecordingTableView
    ) {
        let state = State<[ListProbeItem]>(
            wrappedValue: (0..<rowCount).map { index in
                ListProbeItem(id: UUID(), text: "row-\(index)")
            }
        )
        let table = RecordingTableView(frame: .zero)
        let list = UList(tableView: table) {
            UForEach(state) { item in UText(item.text) }
        }
        table.usesAutomaticRowHeights = false
        table.rowHeight = 32
        table.intercellSpacing = .zero

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 96),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        guard let contentView = window.contentView else {
            XCTFail("Expected window content view")
            return (window, list, table)
        }

        list.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(list)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            list.topAnchor.constraint(equalTo: contentView.topAnchor),
            list.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        window.makeKeyAndOrderFront(nil)
        contentView.layoutSubtreeIfNeeded()
        table.reloadData()
        list.layoutSubtreeIfNeeded()
        table.layoutSubtreeIfNeeded()
        return (window, list, table)
    }
}
#endif
#endif
