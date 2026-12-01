#if os(iOS) || os(tvOS)
import UIKit
import XCTest
@testable import Ultra

private struct UListNavigationProbeItem: Identable {
    static var idKey: KeyPath<Self, UUID> { \Self.id }

    let id: UUID
    let text: String
}

@MainActor
final class UListNavigationTests: XCTestCase {
    func testPortableNavigationUsesFlattenedRowsAcrossSections() {
        let state = State<[UListNavigationProbeItem]>(wrappedValue: [
            .init(id: UUID(), text: "dynamic-0"),
            .init(id: UUID(), text: "dynamic-1"),
            .init(id: UUID(), text: "dynamic-2")
        ])
        let list = UList {
            UText("single")
            [UText("multiple-0"), UText("multiple-1")]
            UForEach(state) { item in UText(item.text) }
        }
        let window = host(list)

        XCTAssertEqual(list.rowCount, 6)
        XCTAssertTrue(list.isNearTop(tolerance: 0))
        XCTAssertEqual(list.topVisibleRow, 0)

        _ = list.scrollToRow(4, position: .center)
        list.tableView.layoutIfNeeded()

        XCTAssertTrue(
            list.tableView.indexPathsForVisibleRows?.contains(
                IndexPath(row: 1, section: 2)
            ) ?? false
        )
        XCTAssertTrue(list.isRowVisible(4))
        XCTAssertTrue(list.isRowFullyVisible(4))
        XCTAssertFalse(list.isRowVisible(-1))
        XCTAssertFalse(list.isRowVisible(6))
        withExtendedLifetime(window) {}
    }

    func testPortableTopAndBottomCommandsUseVisualEdges() {
        let list = makeLongList()
        let window = host(list)

        _ = list.scrollToBottom()
        list.tableView.layoutIfNeeded()

        XCTAssertTrue(list.isNearBottom(tolerance: 1))
        XCTAssertEqual(list.bottomVisibleRow, list.rowCount - 1)

        _ = list.scrollToTop()
        list.tableView.layoutIfNeeded()

        XCTAssertTrue(list.isNearTop(tolerance: 1))
        XCTAssertEqual(list.topVisibleRow, 0)
        withExtendedLifetime(window) {}
    }

    func testReversedListPreservesVisualTopAndBottomSemantics() {
        let list = makeLongList()
        let window = host(list)

        _ = list.reversed(true)
        list.tableView.layoutIfNeeded()

        _ = list.scrollToBottom()
        list.tableView.layoutIfNeeded()

        XCTAssertTrue(list.isNearBottom(tolerance: 1))
        XCTAssertEqual(list.bottomVisibleRow, 0)

        _ = list.scrollToTop()
        list.tableView.layoutIfNeeded()

        XCTAssertTrue(list.isNearTop(tolerance: 1))
        XCTAssertEqual(list.topVisibleRow, list.rowCount - 1)
        withExtendedLifetime(window) {}
    }

    func testNavigationToleranceClampsAndInvalidRowsAreSafe() {
        let list = makeLongList()
        let window = host(list)

        XCTAssertEqual(
            list.isNearTop(tolerance: -100),
            list.isNearTop(tolerance: 0)
        )

        let before = list.tableView.contentOffset
        XCTAssertTrue(list.scrollToRow(-1) === list)
        XCTAssertTrue(list.scrollToRow(list.rowCount, position: .bottom) === list)
        XCTAssertEqual(list.tableView.contentOffset, before)
        XCTAssertFalse(list.isRowFullyVisible(-1))
        XCTAssertFalse(list.isRowFullyVisible(list.rowCount))
        withExtendedLifetime(window) {}
    }

    private func makeLongList() -> UList {
        let state = State<[UListNavigationProbeItem]>(
            wrappedValue: (0..<20).map { index in
                .init(id: UUID(), text: "row-\(index)")
            }
        )
        return UList {
            UForEach(state) { item in
                UText(item.text)
            }
        }
    }

    private func host(_ list: UList) -> UIWindow {
        let window = UIWindow(
            frame: CGRect(x: 0, y: 0, width: 320, height: 160)
        )
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()

        controller.view.addSubview(list)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
            list.topAnchor.constraint(equalTo: controller.view.topAnchor),
            list.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor)
        ])
        controller.view.layoutIfNeeded()
        list.tableView.layoutIfNeeded()
        return window
    }
}
#endif
