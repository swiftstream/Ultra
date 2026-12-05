# Window Tabs

Primary cross-backend architecture authority for Ultra tabbed application windows.

Architecture namespace: `WG*`.

Backend-specific native details remain in their own owners, including
`MACOS_WINDOW_TABS.md` for AppKit behavior. This document owns the portable
application model and user-facing vocabulary.

## WG1 — User model is group -> windows -> tabs

A `WindowTabGroup` is one tab-transfer and presentation-isolation domain.

For applications such as an AI harness, a natural mapping is:

```text
profile/account
    -> one WindowTabGroup
        -> zero/one/many logical windows
            -> zero/one/many project tabs
```

Two different profiles should use two different WindowTabGroup roots. Tabs may
move between windows inside the same root when the backend supports that native
interaction. They must not move into a different WindowTabGroup root.

The root name "Group" therefore describes a group of compatible tabbed windows.
It does NOT mean one native window and does NOT correspond to AppKit
`NSWindowTabGroup`.

## WG2 — Public layout vocabulary is window-oriented

The former public `WindowTabTopology` / nested `Group` vocabulary was an
implementation-era name and has been replaced before the Qt tab backend.

The portable user-facing model is:

```swift
WindowTabLayout<TabId>
WindowTabLayout<TabId>.Window
windows
activeWindowId
windowId
tabIds
selectedTabId
```

Do not expose `groupId` for the logical user-visible window. A logical layout
window has a stable `windowId` even though its native lowering differs:

```text
macOS       logical window -> NSWindowTabGroup when non-empty
iOS/iPadOS logical window -> UIWindowScene / UISceneSession
GTK        logical window -> GTKWindow + GtkNotebook
Qt         logical window -> top-level QWidget + native tab host
```

Native handles are reconciliation state and never replace `windowId`.

Qt Wayland currently has one accepted physical capability limit: on the generic
Qt 6.4 `QDrag` path, dragging a tab outside all Ultra windows fails closed and
snaps back because cancellation cannot be distinguished safely from an outside
release. This does not change logical detach semantics: application-owned
`WindowTabLayout` may still place the same stable tab in a new logical/native
window, and a detached Qt tab may physically rejoin a compatible window. Full
browser/GTK-like physical drag-out is a separate future native Wayland capability.

## WG3 — Empty application and empty window are different states

The layout must distinguish:

```swift
WindowTabLayout.empty
// zero logical windows

WindowTabLayout.singleWindow([])
// one visible logical window with zero tabs
```

A logical window may contain zero tabs. In that state its `selectedTabId` is
nil. A non-empty logical window must have a selected tab that belongs to its
`tabIds`.

Removing the final tab does not implicitly erase the logical window. Closing the
window is a separate presentation action that removes the logical window.

Backends whose native tab primitive cannot represent an empty tab group may use
a backend-private empty-window presentation. The logical `windowId` remains
stable; Ultra must not expose that native substitution as application identity.

## WG4 — One ForEach is the dynamic collection API

Applications should not hard-code project tabs into App.body.

A dynamic source is represented by `UState<[Item]>` plus ordinary `ForEach`.
There must not be a separate public `WindowTabForEach` vocabulary.

`ForEach` is lowered by its enclosing builder context:

- inside `BodyBuilder`: a dynamic view collection;
- inside `WindowTabBuilder`: a dynamic tab collection;
- inside `AppBuilder`: a dynamic collection of application presentation roots.

Each item used for identity-preserving dynamic presentation must have stable
`Identable.Id`.

```swift
@State var openProjects: [OpenProject] = []

ForEach($openProjects) { project in
    WindowTab(id: project.id) {
        ProjectView(project)
    }
    .title(project.name)
}
```

The WindowTabBuilder lowering retains one logical `WindowTab` per stable item
Id. Reorder/move/same-Id metadata replacement does not recreate the tab or its
already materialized content.

The historical `WindowTabForEach` implementation may temporarily remain as an
internal lowering helper during migration, but it must not remain part of the
intended user-facing API.

The source array answers "which project tabs are open in this WindowTabGroup".
The layout answers "in which window, in which order, and which one is selected".

A direct write to `WindowTabLayout` is therefore placement/window-layout
intent, not an implicit source-close operation. If a still-registered source
tab is omitted from a direct layout write, normalization places that tab back
into a valid logical window using WG5. Explicit tab-close/native-close paths
may remove the source item first and then reconcile the layout.

Tab identity uniqueness is root-local: within one `WindowTabGroup`, a tab Id
has exactly one registration owner (a direct tab or one exact dynamic
collection). Collisions across different collections in the same root fail
before partial registry/layout/source mutation. Different WindowTabGroup roots
may independently use the same tab Id value.

Domain/project records live elsewhere. Closing a presentation tab may remove an
item from `openProjects`; it must not delete the project, account, provider,
session database, or other unrelated domain state.

## WG5 — Missing dynamic tabs have deterministic placement

When a source item exists but its tab Id is not yet present in the restored
layout, normalization places it in this order:

1. the active logical window, when one exists;
2. otherwise the first logical window;
3. otherwise a newly created logical window.

Normalization must not silently select every newly discovered source item.
A user action that opens a project and wants it selected should update layout
selection explicitly (or use a future convenience that performs the same
layout mutation).

A restored layout remains authoritative for already-known tab Ids.

## WG6 — Persistence is application state, layout is persistable value data

Ultra does not own the application's persistence store.

At runtime, an application's mutable workspace/profile model should retain the
layout in a two-way state object:

```swift
let layout: UState<WindowTabLayout<Project.Id>>
```

and pass that same state object to `WindowTabGroup(layout)`. Native
selection/reorder/move/tear-out/close reconciliation then updates the
application-owned state directly. Passing a plain `WindowTabLayout` value is a
valid static convenience, but it creates group-owned state and is not the
preferred spelling for a workspace that must persist subsequent user changes.

The application persists at least:

```text
profile/account identity
open project-tab identities for that profile
WindowTabLayout:
    windowId
    ordered tabIds
    selectedTabId?
    activeWindowId?
```

`WindowTabLayout` should conditionally support `Codable` when `TabId` is
`Codable`, so applications may persist the layout without inventing a second
shape.

At launch the application restores domain/source data and layout before
constructing the WindowTabGroup. Content remains lazy: restoring twenty open
project tabs must not instantiate twenty expensive project UIs immediately.

## WG7 — Portable WindowTab content is BodyBuilder content

The primary portable spelling is identical on every backend:

```swift
WindowTab(id: project.id) {
    ProjectView(project)
}
.title(project.name)
.canClose(true)
```

The primary `content { ... }` API is likewise `@BodyBuilder`.

Apple-native controller factories may exist behind explicit backend-specific
escape spellings such as `nativeContent`; they are not the portable
abstraction. GTK/Qt native widget handles likewise remain backend internals.

## WG8 — Layout is two-way presentation state

Programmatic layout writes reconcile native presentation.

Native user actions reconcile back into the same layout when supported:

- selecting a tab;
- reordering a tab;
- moving a tab between compatible windows;
- tearing a tab into a new window;
- rejoining/merging windows;
- closing a tab;
- closing a logical window.

The same stable WindowTab and already-materialized content survive
reorder/move/tear-out. No backend may maintain a second desired tab layout.

## WG9 — Multiple profiles are isolated roots

Desktop AppBuilder must support multiple `WindowTabGroup` roots.

Each root receives a distinct backend-native drag/transfer scope. GTK notebook
group names, Qt drag metadata/acceptance, and AppKit reconciliation must never
permit a native transfer across roots.

A different profile is therefore not another logical window inside the same
layout. It is another WindowTabGroup with its own source state and its own
WindowTabLayout.

Dynamic profile/account roots use the same ordinary `ForEach`:

```swift
ForEach($workspaces) { workspace in
    WindowTabGroup(workspace.layout) {
        ForEach(workspace.openProjects) { project in
            WindowTab(id: project.id) {
                ProjectView(workspace: workspace, project: project)
            }
            .title(project.name)
        }
    } emptyWindow: { windowId in
        ProfileHome(workspace: workspace, windowId: windowId)
    }
} empty: {
    Window {
        WelcomeView()
    }
}
```

The AppBuilder lowering of `ForEach` must react to source insertions and
removals. Adding an authenticated workspace materializes only that
WindowTabGroup root; removing it tears down only that root. The `empty`
branch is the dynamic zero-item fallback and is the natural global
welcome/login window when no profile is authorized.

`WindowTabGroup(..., emptyWindow:)` provides presentation content for each
logical window whose `tabIds` is empty. The placeholder is not a synthetic tab
and has no tab Id. When the first real tab arrives, the same logical
`windowId` transitions from empty presentation to native tab presentation.
When the last tab leaves without closing the window, the placeholder returns.

iOS/iPadOS scene restoration must route a native scene back to the correct root
before multiple-root runtime support is claimed. If that routing requires a
stable application-provided root restoration key, design it explicitly rather
than conflating it with `windowId`.

## WG10 — Identifier spelling

All Ultra-owned identity names follow `STYLE_GUIDELINES.md`: `Id`, never
`ID`.

Examples: `TabId`, `Item.Id`, `windowId`, `tabId`, `tabIds`,
`selectedTabId`, `activeWindowId`.

## WG11 — Portable model gate before Qt

The pre-Qt common correction is complete when all of the following are green:

1. `Id` naming for active WindowTab/Identable source;
2. `WindowTabLayout.Window/windowId` public vocabulary;
3. empty logical windows;
4. BodyBuilder as the primary portable WindowTab content spelling;
5. existing Apple and GTK behavior;
6. builder-context ordinary `ForEach` instead of public `WindowTabForEach`;
7. dynamic desktop AppBuilder `ForEach` roots plus zero-item `empty` fallback;
8. `WindowTabGroup(..., emptyWindow:)` placeholder content;
9. portable compile/restoration coverage with application-owned
   `UState<WindowTabLayout<...>>`.

The 2026-11-29 NEW SEPARATE final GTK R01/F08 closure re-audit is CLEAN.
R01/F08, R02/F03 and R03 are closed; the earlier F01/F02/F04/F05/F06/F07
closures and source-vs-layout authority are preserved. No additional common
implementation/recovery/validation loop is required. The common Window Tabs
milestone is canonically committed as `748483db0a55ca7d1662a7d9d3fb672a880a6ef9`
(`🪟 Unify portable window tabs`). Qt QWT-01 is canonically committed as
`2de5d8a81ff16b28ca06d6f5dc5a785b7e7b70b3` (`🪚 Add Qt window tab scaffold`):
`WindowTabLayout`, `Identable`, structural `BodyBuilder`, portable AppBuilder
roots, `WindowTab`, `WindowTabGroup`, and ordinary builder-context `ForEach`
now compile under `ULTRA_QT_BACKEND` without claiming native tab/page rendering.
The next Qt milestone is QWT-02: the owned Qt Widgets native tab bridge substrate
and lifecycle/callback boundary. Qt implementation must continue to preserve
this frozen common public model rather than changing it to fit backend mechanics.
