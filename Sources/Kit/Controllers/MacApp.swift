#if os(macOS) || os(iOS) || os(tvOS)
#if !os(macOS) || !ULTRA_TUI_BACKEND
//
//  MacOSApplication.swift
//  UIKit-Plus
//
//  Created by Mihael Isaev on 13.08.2020.
//

#if os(macOS)
import Cocoa
import UltraCore

@MainActor
protocol _MacAppBuilderRootLifetime: AnyObject {
    func _deactivateMacAppBuilderRoot()
}

open class App: NSApplication, NSApplicationDelegate {
    public static override var shared: App { super.shared as! App }
    
    static var currentTheme: Theme {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle")?.lowercased() == "dark" ? .dark : .light
    }
    
    @State public var theme: Theme = App.currentTheme
    
    public override init() {
        super.init()
        let menu = Menu()
        menu.parseMenuBuilder(topMenu.menuBuilderContent)
        mainMenu = menu.menu
        delegate = self
    }
    
    open override func run() {
        NSApp.setActivationPolicy(.regular) // switches app appearance mode
        NSApp.activate(ignoringOtherApps: true)
        super.run()
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    open func applicationWillFinishLaunching(_ notification: Notification) {}
    
    open func applicationDidFinishLaunching(_ aNotification: Notification) {
        parseAppBuilderItem(body.appBuilderContent)
        DistributedNotificationCenter.default.addObserver(
            self,
            selector: #selector(interfaceModeChanged),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
    }
    
    @objc private func interfaceModeChanged() {
        self.theme = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")?.lowercased() == "dark" ? .dark : .light
    }
    
    public enum Theme: CustomStringConvertible {
        case light, dark
        
        public var description: String {
            self == .light ? "light" : "dark"
        }
    }

    private let _appBuilderRootBookkeeping = _MacAppBuilderRootBookkeeping()

    @AppBuilder open var body: AppBuilderContent { Window() }

    private func parseAppBuilderItem(_ item: AppBuilderItem) {
        _appBuilderRootBookkeeping.install(item)
    }
    
    open override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if event.modifierFlags.contains(.command)  && NSEvent.ModifierFlags.deviceIndependentFlagsMask.contains(.command) {
                if event.modifierFlags.contains(.shift) && NSEvent.ModifierFlags.deviceIndependentFlagsMask.contains(.shift) {
                    if event.charactersIgnoringModifiers == "Z" {
                        if NSApp.sendAction(NSSelectorFromString("redo:"), to:nil, from:self) { return }
                    }
                }
                guard let key = event.charactersIgnoringModifiers else { return super.sendEvent(event) }
                switch key {
                case "x":
                    if NSApp.sendAction(#selector(NSText.cut(_:)), to:nil, from:self) { return }
                case "c":
                    if NSApp.sendAction(#selector(NSText.copy(_:)), to:nil, from:self) { return }
                case "v":
                    if NSApp.sendAction(#selector(NSText.paste(_:)), to:nil, from:self) { return }
                case "z":
                    if NSApp.sendAction(NSSelectorFromString("undo:"), to:nil, from:self) { return }
                case "a":
                    if NSApp.sendAction(#selector(NSText.selectAll(_:)), to:nil, from:self) { return }
                default:
                    break
              }
            }
        }
        super.sendEvent(event)
    }
    
    // MARK: Main Menu
    
    @MenuBuilder open var topMenu: MenuBuilderContent { _MenuContent(menuBuilderContent: .none) }
    
    // MARK: Dock Menu
    
    var _dockMenu: Menu?
    
    public var currentDockMenu: Menu {
        get {
            if let menu = _dockMenu {
                return menu
            }
            let menu = Menu()
            menu.parseMenuBuilder(dockMenu.menuBuilderContent)
            return menu
        }
        set { _dockMenu = newValue }
    }
    
    @MenuBuilder open var dockMenu: MenuBuilderContent { _MenuContent(menuBuilderContent: .none) }
    
    public func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        currentDockMenu.menu
    }
}


//public protocol WindowsBuilderContent {
//    var windowsBuilderContent: WindowsBuilderItem { get }
//}
//
//public enum WindowsBuilderItem {
//    case none
//    case windows([Window])
//    case items([WindowsBuilderItem])
//}
//
//struct _Content: WindowsBuilderContent {
//    let windowsBuilderContent: WindowsBuilderItem
//}
//
//@resultBuilder public struct WindowsBuilder {
//    public typealias Block = () -> WindowsBuilderContent
//    
//    public static func buildBlock() -> WindowsBuilderContent {
//        _Content(windowsBuilderContent: .none)
//    }
//    
//    public static func buildBlock(_ attrs: WindowsBuilderContent...) -> WindowsBuilderContent {
//        buildBlock(attrs)
//    }
//    
//    public static func buildBlock(_ attrs: [WindowsBuilderContent]) -> WindowsBuilderContent {
//        _Content(windowsBuilderContent: .items(attrs.map { $0.windowsBuilderContent }))
//    }
//    
//    public static func buildIf(_ content: WindowsBuilderContent?) -> WindowsBuilderContent {
//        guard let content = content else { return _Content(windowsBuilderContent: .none) }
//        return _Content(windowsBuilderContent: .items([content.windowsBuilderContent]))
//    }
//    
//    public static func buildEither(first: WindowsBuilderContent) -> WindowsBuilderContent {
//        _Content(windowsBuilderContent: .items([first.windowsBuilderContent]))
//    }
//
//    public static func buildEither(second: WindowsBuilderContent) -> WindowsBuilderContent {
//        _Content(windowsBuilderContent: .items([second.windowsBuilderContent]))
//    }
//}

@MainActor
public protocol AppBuilderContent {
    var appBuilderContent: AppBuilderItem { get }
}

public enum AppBuilderItem {
    /// An empty app-builder branch.
    case none
    /// Status-item roots retained by the macOS application.
    case statusItems([StatusItem])
    /// Standalone windows retained by the macOS application.
    case windows([Window])
    /// Native window-tab groups activated after application launch.
    case windowTabGroups([AnyWindowTabGroup])
    /// A reactive, identity-preserving collection of application roots.
    case dynamicForEach(_AnyAppBuilderForEach)
    /// Nested app-builder branches.
    case items([AppBuilderItem])
}

@MainActor
struct _AppBuilderForEachEntry {
    let id: AnyHashable
    let root: AppBuilderItem
}

@MainActor
struct _AppBuilderForEachSnapshot {
    let entries: [_AppBuilderForEachEntry]
    let emptyRoot: AppBuilderItem?
}

@MainActor
public protocol _AnyAppBuilderForEach: AnyObject {}

@MainActor
protocol _AppBuilderForEachRuntime: _AnyAppBuilderForEach {
    func start(_ update: @escaping (_AppBuilderForEachSnapshot) -> Void)
    func stop()
}

@MainActor
private final class _AppBuilderForEachCollection<Item: Identable>: _AppBuilderForEachRuntime {
    private let items: State<[Item]>
    private let buildRoot: (Item) -> AppBuilderContent
    private let buildEmptyRoot: () -> AppBuilderContent
    private let stateHolder = TempStatesHolder()
    private var rootsById: [AnyHashable: AppBuilderItem] = [:]
    private var currentIds: [AnyHashable] = []
    private var emptyRoot: AppBuilderItem?
    private var updateHandler: ((_AppBuilderForEachSnapshot) -> Void)?
    private var isStarted = false

    init(
        items: State<[Item]>,
        buildRoot: @escaping (Item) -> AppBuilderContent,
        buildEmptyRoot: @escaping () -> AppBuilderContent
    ) {
        self.items = items
        self.buildRoot = buildRoot
        self.buildEmptyRoot = buildEmptyRoot
    }

    func start(_ update: @escaping (_AppBuilderForEachSnapshot) -> Void) {
        precondition(!isStarted, "AppBuilder ForEach can only be installed once at a time")
        isStarted = true
        updateHandler = update
        items.listen { [weak self] _, newItems in
            guard let self, self.isStarted else { return }
            self.updateHandler?(self.makeSnapshot(for: newItems))
        }.hold(in: stateHolder)
        update(makeSnapshot(for: items.wrappedValue))
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        updateHandler = nil
        stateHolder.invalidateStates()
        rootsById.removeAll(keepingCapacity: false)
        currentIds.removeAll(keepingCapacity: false)
        emptyRoot = nil
    }

    private func makeSnapshot(for items: [Item]) -> _AppBuilderForEachSnapshot {
        let ids = items.map { AnyHashable($0[keyPath: Item.idKey]) }
        precondition(
            Set(ids).count == ids.count,
            "AppBuilder ForEach source items must have unique Identable Ids"
        )
        let nextSet = Set(ids)
        let entries = zip(items, ids).map { pair -> _AppBuilderForEachEntry in
            let (item, id) = pair
            let root = rootsById[id] ?? buildRoot(item).appBuilderContent
            rootsById[id] = root
            return _AppBuilderForEachEntry(id: id, root: root)
        }
        rootsById = rootsById.filter { nextSet.contains($0.key) }
        if ids.isEmpty {
            if currentIds.isEmpty, let emptyRoot {
                self.emptyRoot = emptyRoot
            } else {
                emptyRoot = buildEmptyRoot().appBuilderContent
            }
        } else {
            emptyRoot = nil
        }
        currentIds = ids
        return _AppBuilderForEachSnapshot(entries: entries, emptyRoot: emptyRoot)
    }
}

@MainActor
final class _MacAppBuilderRootLifecycle {
    private var rootsById: [AnyHashable: AppBuilderItem] = [:]
    private var emptyRoot: AppBuilderItem?

    func reconcile(
        snapshot: _AppBuilderForEachSnapshot,
        isCurrent: @escaping () -> Bool,
        install: (AppBuilderItem, @escaping () -> Bool) -> Void,
        retire: (AppBuilderItem) -> Void
    ) {
        guard isCurrent() else { return }
        let nextRoots = Dictionary(uniqueKeysWithValues: snapshot.entries.map { ($0.id, $0.root) })
        if let emptyRoot, !snapshot.entries.isEmpty {
            self.emptyRoot = nil
            retire(emptyRoot)
            guard isCurrent() else { return }
        }

        for (id, root) in Array(rootsById) where nextRoots[id] == nil {
            rootsById.removeValue(forKey: id)
            retire(root)
            guard isCurrent() else { return }
        }

        for entry in snapshot.entries {
            guard isCurrent() else { return }
            guard rootsById[entry.id] == nil else { continue }
            rootsById[entry.id] = entry.root
            install(entry.root, isCurrent)
            guard isCurrent() else { return }
        }

        if snapshot.entries.isEmpty, emptyRoot == nil, let nextEmptyRoot = snapshot.emptyRoot {
            guard isCurrent() else { return }
            emptyRoot = nextEmptyRoot
            install(nextEmptyRoot, isCurrent)
            guard isCurrent() else { return }
        }
    }

    func clear(release: (AppBuilderItem) -> Void) {
        let roots = Array(rootsById.values)
        let emptyRoot = self.emptyRoot
        rootsById.removeAll(keepingCapacity: false)
        self.emptyRoot = nil

        roots.forEach(release)
        if let emptyRoot { release(emptyRoot) }
    }
}

@MainActor
final class _MacAppBuilderRootBookkeeping {
    private final class DynamicAppRoots {
        let collection: any _AppBuilderForEachRuntime
        let lifecycle: _MacAppBuilderRootLifecycle
        let generation: UUID
        var reconciliationRevision: UInt64 = 0
        var isStopped = false

        init(
            collection: any _AppBuilderForEachRuntime,
            lifecycle: _MacAppBuilderRootLifecycle,
            generation: UUID
        ) {
            self.collection = collection
            self.lifecycle = lifecycle
            self.generation = generation
        }
    }

    private var windows: [Window] = []
    private var windowTabGroups: [AnyWindowTabGroup] = []
    private var statusItems: [StatusItem] = []
    private var dynamicAppRoots: [ObjectIdentifier: DynamicAppRoots] = [:]
    private var retiringDynamicRoots: [UUID: AppBuilderItem] = [:]
    private var retiredRootCount = 0

    func install(_ item: AppBuilderItem) {
        install(item, whileOwned: { true })
    }

    private func install(_ item: AppBuilderItem, whileOwned isOwned: () -> Bool) {
        guard isOwned() else { return }
        switch item {
        case .statusItems(let values):
            statusItems.append(contentsOf: values)
        case .windows(let values):
            windows.append(contentsOf: values)
        case .windowTabGroups(let values):
            windowTabGroups.append(contentsOf: values)
            for value in values {
                guard isOwned() else { return }
                value.activate()
                guard isOwned() else { return }
            }
        case .dynamicForEach(let collection):
            installDynamicRoots(collection, whileOwned: isOwned)
        case .items(let items):
            for item in items {
                guard isOwned() else { return }
                install(item, whileOwned: isOwned)
            }
        case .none:
            break
        }
    }

    private func installDynamicRoots(
        _ collection: _AnyAppBuilderForEach,
        whileOwned isOwned: () -> Bool
    ) {
        guard isOwned() else { return }
        guard let collection = collection as? any _AppBuilderForEachRuntime else {
            preconditionFailure("AppBuilder ForEach root collection has no runtime implementation")
        }
        let key = ObjectIdentifier(collection)
        guard dynamicAppRoots[key] == nil else { return }
        let generation = UUID()
        dynamicAppRoots[key] = DynamicAppRoots(
            collection: collection,
            lifecycle: _MacAppBuilderRootLifecycle(),
            generation: generation
        )
        collection.start { [weak self, weak collection] snapshot in
            guard let self, let collection else { return }
            self.reconcileDynamicRoots(
                collection,
                generation: generation,
                snapshot: snapshot
            )
        }
    }

    private func reconcileDynamicRoots(
        _ collection: any _AppBuilderForEachRuntime,
        generation: UUID,
        snapshot: _AppBuilderForEachSnapshot
    ) {
        let key = ObjectIdentifier(collection)
        guard let state = dynamicAppRoots[key],
              state.collection === collection,
              state.generation == generation,
              !state.isStopped else { return }
        precondition(state.reconciliationRevision < .max, "Dynamic root reconciliation revision exhausted")
        state.reconciliationRevision += 1
        let revision = state.reconciliationRevision
        let isCurrent: () -> Bool = { [weak self, weak collection] in
            guard let self,
                  let collection,
                  let current = self.dynamicAppRoots[key] else { return false }
            return current === state
                && current.collection === collection
                && current.generation == generation
                && current.reconciliationRevision == revision
                && !current.isStopped
        }
        state.lifecycle.reconcile(
            snapshot: snapshot,
            isCurrent: isCurrent,
            install: { [weak self] root, isOwned in
                self?.install(root, whileOwned: isOwned)
            },
            retire: retireDynamicRoot
        )
    }

    private func retireDynamicRoot(_ root: AppBuilderItem) {
        retiredRootCount += 1
        let token = UUID()
        retiringDynamicRoots[token] = root
        release(root)
        DispatchQueue.main.async { [weak self] in
            self?.retiringDynamicRoots.removeValue(forKey: token)
        }
    }

    func release(_ item: AppBuilderItem) {
        switch item {
        case .none:
            break
        case .statusItems(let values):
            statusItems.removeAll { value in values.contains(where: { $0 === value }) }
        case .windows(let values):
            windows.removeAll { value in values.contains(where: { $0 === value }) }
            values.forEach { $0._deactivateMacAppBuilderRoot() }
        case .windowTabGroups(let values):
            windowTabGroups.removeAll { value in values.contains(where: { $0 === value }) }
            values.forEach { ($0 as? any _MacAppBuilderRootLifetime)?._deactivateMacAppBuilderRoot() }
        case .dynamicForEach(let value):
            guard let collection = value as? any _AppBuilderForEachRuntime else { break }
            let key = ObjectIdentifier(collection)
            guard let state = dynamicAppRoots[key],
                  state.collection === collection else { break }
            dynamicAppRoots.removeValue(forKey: key)
            state.isStopped = true
            state.collection.stop()
            state.lifecycle.clear(release: retireDynamicRoot)
        case .items(let values):
            values.forEach(release)
        }
    }

    struct _ForTesting {
        let windows: Int
        let windowTabGroups: Int
        let statusItems: Int
        let dynamicCollections: Int
        let retiringRoots: Int
        let retiredRootCount: Int
    }

    var _snapshotForTesting: _ForTesting {
        _ForTesting(
            windows: windows.count,
            windowTabGroups: windowTabGroups.count,
            statusItems: statusItems.count,
            dynamicCollections: dynamicAppRoots.count,
            retiringRoots: retiringDynamicRoots.count,
            retiredRootCount: retiredRootCount
        )
    }

    func _installForTesting(_ item: AppBuilderItem) {
        install(item)
    }

    func _releaseForTesting(_ item: AppBuilderItem) {
        release(item)
    }

    func _dynamicGenerationForTesting(
        for collection: any _AppBuilderForEachRuntime
    ) -> UUID? {
        let key = ObjectIdentifier(collection)
        guard let state = dynamicAppRoots[key],
              state.collection === collection,
              !state.isStopped else { return nil }
        return state.generation
    }
}

struct _AppContent: AppBuilderContent {
    let appBuilderContent: AppBuilderItem
}

@resultBuilder public struct AppBuilder {
    public typealias Block = () -> AppBuilderContent
    
    @MainActor
    public static func buildBlock() -> AppBuilderContent {
        _AppContent(appBuilderContent: .none)
    }

    @MainActor
    public static func buildExpression(_ expression: AppBuilderContent) -> AppBuilderContent {
        expression
    }

    @MainActor
    public static func buildExpression<Item: Identable>(
        _ expression: ForEach<Item>
    ) -> AppBuilderContent {
        guard let collection = expression._appBuilderForEachCollection else {
            preconditionFailure("AppBuilder ForEach requires an AppBuilder root initializer")
        }
        return _AppContent(appBuilderContent: .dynamicForEach(collection))
    }
    
    @MainActor
    public static func buildBlock(_ attrs: AppBuilderContent...) -> AppBuilderContent {
        buildBlock(attrs)
    }
    
    @MainActor
    public static func buildBlock(_ attrs: [AppBuilderContent]) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items(attrs.map { $0.appBuilderContent }))
    }
    
    @MainActor
    public static func buildIf(_ content: AppBuilderContent?) -> AppBuilderContent {
        guard let content = content else { return _AppContent(appBuilderContent: .none) }
        return _AppContent(appBuilderContent: .items([content.appBuilderContent]))
    }
    
    @MainActor
    public static func buildEither(first: AppBuilderContent) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items([first.appBuilderContent]))
    }

    @MainActor
    public static func buildEither(second: AppBuilderContent) -> AppBuilderContent {
        _AppContent(appBuilderContent: .items([second.appBuilderContent]))
    }
}

@MainActor
public extension ForEach where Item: Identable {
    /// Builds identity-preserving desktop roots from a state-backed source.
    ///
    /// Existing roots are retained across reorder and same-Id replacement. A
    /// newly inserted Id builds one root; a removed Id tears down that root.
    /// The `empty` builder supplies the root while the source has no items.
    convenience init(
        _ items: State<[Item]>,
        @AppBuilder content: @escaping (Item) -> AppBuilderContent,
        @AppBuilder empty: @escaping AppBuilder.Block
    ) {
        self.init(items, block: { _, _ in EmptyBodyBuilderItem() })
        _appBuilderForEachCollection = _AppBuilderForEachCollection(
            items: items,
            buildRoot: content,
            buildEmptyRoot: empty
        )
    }
}

extension Window: _MacAppBuilderRootLifetime {
    func _deactivateMacAppBuilderRoot() {
        stateBindingHolder.invalidateStates()
        window.close()
    }
}

#else

#endif
#endif
#endif
