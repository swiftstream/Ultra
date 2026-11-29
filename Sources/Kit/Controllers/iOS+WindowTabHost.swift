#if os(iOS) || os(tvOS)
#if !ULTRA_TUI_BACKEND
import UIKit

/// A UIKit-native tab host scoped to one logical presentation group.
@MainActor
public final class WindowTabHost: UIViewController, UITabBarDelegate {
    public let windowId: UUID
    public var onSelectTab: ((AnyHashable) -> Void)?

    private let contentContainer = UIView()
    private let tabBar = UITabBar()
    private var tabs: [(AnyHashable, AnyWindowTab)] = []
    private var selectedId: AnyHashable?
    private weak var displayedController: UIViewController?
    private let emptyControllerFactory: (() -> UIViewController)?
    private var emptyController: UIViewController?
    private var emptyTabBarHeightConstraint: NSLayoutConstraint?

    var _displayedControllerForTesting: UIViewController? { displayedController }

    public init(windowId: UUID, emptyWindowContent: (() -> UIViewController)? = nil) {
        self.windowId = windowId
        self.emptyControllerFactory = emptyWindowContent
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        tabBar.delegate = self
        tabBar.isHidden = tabs.isEmpty
        view.addSubview(contentContainer)
        view.addSubview(tabBar)
        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: tabBar.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        let zeroHeight = tabBar.heightAnchor.constraint(equalToConstant: 0)
        zeroHeight.isActive = tabs.isEmpty
        emptyTabBarHeightConstraint = zeroHeight
        renderSelection()
    }

    func update(tabs: [(AnyHashable, AnyWindowTab)], selectedId: AnyHashable?) {
        self.tabs = tabs
        self.selectedId = selectedId
        tabBar.items = tabs.enumerated().map { index, pair in
            let item = UITabBarItem(title: pair.1.titleValue, image: nil, tag: index)
            item.accessibilityIdentifier = String(describing: pair.0)
            return item
        }
        if let index = tabs.firstIndex(where: { $0.0 == selectedId }) {
            tabBar.selectedItem = tabBar.items?[index]
        } else {
            tabBar.selectedItem = tabBar.items?.first
        }
        let isEmpty = tabs.isEmpty
        tabBar.isHidden = isEmpty
        emptyTabBarHeightConstraint?.isActive = isEmpty
        renderSelection()
    }

    public func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
        guard tabs.indices.contains(item.tag) else { return }
        onSelectTab?(tabs[item.tag].0)
    }

    private func renderSelection() {
        guard isViewLoaded else { return }
        if tabs.isEmpty {
            guard let emptyControllerFactory else {
                removeDisplayedController()
                return
            }
            if emptyController == nil {
                emptyController = emptyControllerFactory()
            }
            if let emptyController {
                display(emptyController)
            }
            return
        }
        guard let selectedId,
              let tab = tabs.first(where: { $0.0 == selectedId }) ?? tabs.first,
              let controller = tab.1.materialize() else {
            removeDisplayedController()
            return
        }
        display(controller)
    }

    private func display(_ controller: UIViewController) {
        guard displayedController !== controller else { return }
        if let currentHost = controller.parent as? WindowTabHost,
           currentHost !== self {
            currentHost.releaseDisplayedController(controller)
        }
        removeDisplayedController()
        addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            controller.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            controller.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
        ])
        controller.didMove(toParent: self)
        displayedController = controller
    }

    private func removeDisplayedController() {
        guard let controller = displayedController else { return }
        controller.willMove(toParent: nil)
        controller.view.removeFromSuperview()
        controller.removeFromParent()
        displayedController = nil
    }

    private func releaseDisplayedController(_ controller: UIViewController) {
        guard displayedController === controller else { return }
        removeDisplayedController()
    }
}
#endif
#endif
