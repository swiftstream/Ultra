#if os(macOS) || os(iOS) || os(tvOS)
import XCTest
@testable import Ultra

@MainActor
private final class UniversalProbeApp: App {
    @AppBuilder
    override var body: AppBuilderContent {
        let firstID = UUID()
        let secondID = UUID()
        let items = UState<[UniversalProbeItem]>(wrappedValue: [
            UniversalProbeItem(id: firstID, label: "First"),
            UniversalProbeItem(id: secondID, label: "Second")
        ])
        WindowTabGroup(WindowTabTopology<UUID>.singleGroup(
            [firstID, secondID],
            groupID: UUID()
        )) {
            WindowTabForEach(items) { item, tab in
                tab.content { ViewController() }
                    .title(item.label)
                    .canClose(item.canClose)
            }
        }
    }
}

private struct UniversalProbeItem: Identable {
    static var idKey: KeyPath<UniversalProbeItem, UUID> { \UniversalProbeItem.id }
    let id: UUID
    let label: String
    var canClose = true
}

@MainActor
final class UniversalAppRootCompileTests: XCTestCase {
    func testUniversalAppFacadeAndWindowTabGroupRootCompile() {
        let topology = WindowTabTopology<Int>.singleGroup([1, 2])
        let group = WindowTabGroup(topology) {
            WindowTab(id: 1)
            WindowTab(id: 2)
        }
        _ = group.selectTab(2)
        _ = group.detachTab(2)
    }
}
#endif
