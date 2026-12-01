# TODO

Governance backlog for documentation quality, safety, and deliberately deferred backend parity.

## General

1. Add architecture-ID references (`FC*`, `ST*`, `RT*`, etc.) into future pull request templates.
2. Add small source-linked examples to each skill doc as the framework evolves.
3. Add explicit observer-teardown guidance where notification-based flows are expanded.
4. Periodically audit extension overload sets for ambiguity across platform conditionals.
5. Re-validate runtime model when `ForEach` modification handling changes.
6. Systematically design standalone PUBLIC Ultra skills for as many meaningful framework aspects as practical, including view composition, State/binding, constraints/layout, gestures, navigation, macOS `UList`, declarative controls, and other mature surfaces. Keep downstream usage skills distinct from LOCAL source-maintainer procedures, and prepare each PUBLIC package for later Swift Stream Skills federation with package-local licensing and self-contained consumer guidance.

## Backend parity debt

These tasks are durable implementation debt, not vague reminders. When GLOBAL PRIMARY
accepts or designs a common/Apple/backend capability but deliberately defers another
backend, it must add or refine that backend's task here before leaving the feature
campaign. Each task must preserve the common semantic contract, name the intended
native substrate, identify prerequisites/non-scope, and state the acceptance boundary.
Implementation order should follow the already-accepted common feature progression
unless PRIMARY explicitly reorders it for a concrete dependency.

### GTK lane

7. **GTK WindowTabGroup / native tab topology.**
   Status: COMPLETE / ACCEPTED / LANDED. The common `WindowTabLayout` lowers to
   GTK4 `GtkNotebook`/empty-window presentation with native reorder,
   cross-window move, tear-out, lifecycle reconciliation, dynamic AppBuilder
   roots, and real Wayland evidence. `UltraGTK@3.0.0-alpha.17` is published
   and canonical Ultra pins it in commit `81abee5555fa80f61ff37fbf84fcc8bb09573471`.
   Preserve common tab/window identity and ordering; map each logical window
   to one GTK top-level window containing one notebook or empty-window content;
   support native tab reorder and drag between compatible windows inside the
   same WindowTabGroup root; use GtkNotebook detachable-tab / `create-window`
   behavior to tear a tab into a new Ultra window; reconcile native
   reorder/move/detach back into the authoritative common layout without
   creating a shadow state model. Closing/destroying a GTK window must
   reconcile the presentation window without deleting unrelated
   project/domain state. Keep libadwaita `AdwTabView`
   an optional future richer GNOME path rather than a required UltraGTK dependency
   unless separately approved. Acceptance requires real Wayland multi-window +
   reorder/move/detach evidence and cross-backend isolation; no broad GTK control
   parity is implied.

### Qt lane

8. **Qt WindowTabGroup / native tabs and tear-out.**
   Status: IN PROGRESS — QWT-01 portable/logical scaffold is LANDED in
   `2de5d8a81ff16b28ca06d6f5dc5a785b7e7b70b3` (`🪚 Add Qt window tab scaffold`).
   QWT-02 native Qt tab bridge is LANDED in
   `deff8c563b6e12873337010fed6d7c29544a5110` (`🪚 Add Qt window tab bridge`).
   The accepted Qt build now exposes the frozen `WindowTabLayout`, `Identable`,
   structural BodyBuilder, portable AppBuilder `WindowTabGroup`/dynamic `ForEach`,
   lazy `Window` content boundary, `WindowTab`, `WindowTabGroup`, and ordinary
   builder-context `ForEach`. The accepted QWT-02 substrate now provides opaque
   root/window/tab lifetime, stable native window/page identity, callbacks,
   generation/reentrancy fencing, programmatic echo suppression and the audited
   external `QCloseEvent` interception/cancel/retire boundary. QWT-03 is next:
   connect that substrate through Swift desired/native reconciliation and
   structural transactions; later waves retain dynamic roots, atomic close/stress
   and physical drag/tear-out evidence. The frozen common contract includes `WindowTabLayout`
   window-oriented vocabulary, empty-window semantics, portable BodyBuilder tab
   content, active `Id` spelling, one public builder-context `ForEach`, reactive
   desktop AppBuilder roots with an `empty:` welcome branch, and
   `WindowTabGroup(..., emptyWindow:)`.
   Implement the Qt tab backend without changing the common public contract. Use Qt Widgets native tab primitives
   (`QTabWidget`/`QTabBar` or the narrowest equivalent native composition) for
   tab presentation/reordering. Preserve one logical `WindowTabLayout.Window`
   per top-level QWidget window, stable tab identity, deterministic order, and
   bidirectional reconciliation with `WindowTabLayout`. Implement drag between
   compatible windows inside the same WindowTabGroup root and Ultra-owned
   tear-out orchestration that creates/reuses a native
   top-level window while retaining the same tab/project identity; do not fake
   detachable tabs with duplicated content/state. Keep content ownership/lifecycle
   compatible with the later Qt body/content implementation rather than inventing
   broad control parity now. Acceptance requires real Wayland reorder, cross-window
   move, tear-out-to-new-window, close/rejoin lifecycle, and zero GTK/TUI/Apple
   closure leakage.

### WinUI lane

9. **WinUI App + Window production shell with zero/one/N multi-window baseline.**
   Before WinUI tabs, promote the accepted Windows native foundation from
   bootstrap/metadata-canary status to a real production window lifecycle. Extend the
   Ultra-owned C ABI/C++/WinRT bridge with opaque application/window handles and
   deterministic status/lifetime rules; wire `UltraWinRuntime` to load/invoke the
   source-built bridge instead of remaining a compile marker; establish the owning
   WinUI UI thread / COM apartment / `DispatcherQueue` lifecycle; create one
   `Microsoft.UI.Xaml.Window` per logical Ultra `Window`; make zero, one, and N
   windows first-class from the first implementation rather than adding multi-window
   later. Add the Windows `App` / `Window` lowering over the common AppBuilder,
   scalar title/size/activate semantics, real message/event-loop lifetime, queued
   cross-thread quit/close as required by WinUI, transactional partial-startup
   rollback, and deterministic close/release/bootstrap shutdown. Reuse the already
   accepted Windows ARM64 research facts for visible Window +
   `DispatcherQueue.HasThreadAccess` but require fresh production evidence.
   Explicit non-scope: `Window { content }`, Panel/layout materialization, controls,
   State-bound Window properties, tabs, Unified Layout W2-W5, broad WinUI
   certification. Acceptance requires Windows 11 ARM64 visible 0/1/3-window runtime,
   exact native-window counts/identities, external ordinary `import Ultra` consumer,
   worker-to-UI-thread lifetime proof, clean shutdown, and Apple/Linux/TUI/Qt
   isolation.

10. **WinUI WindowTabGroup / tab topology and tear-out.**
    Only after task 9 and the common `WindowTabLayout` + Apple multi-scene contract
    are accepted, add WinUI tab presentation while preserving the same common
    identities/order/window semantics used by Apple/GTK/Qt. Choose the narrowest
    Microsoft-native tab surface appropriate for WinUI 3 (for example a backend-owned
    `TabView` composition if it satisfies the accepted semantics) and keep it behind
    the Ultra backend rather than exposing toolkit-specific state into the common
    model. Support reorder, move between compatible Ultra WinUI windows, tear-out into
    a newly created WinUI Window, close/rejoin, and bidirectional reconciliation into
    `WindowTabLayout`. Reuse the production UI-thread/`DispatcherQueue` ownership
    from task 9; do not create one dispatcher per tab or duplicate project state.
    Acceptance requires visible Windows 11 ARM64 native interaction evidence for
    reorder, cross-window move and tear-out, deterministic lifetime/close behavior,
    and dependency isolation. Broad WinUI controls/layout remain separate debt.

### Portable UList parity

11. **GTK UList native virtualization + navigation parity.**
    Prerequisite: expose a real GTK 4 virtualized list in Ultra/UltraGTK using
    the native model/view/factory family (GtkListView-class substrate or the
    narrowest current GTK-native equivalent), never an eager stack pretending
    to be a list. Preserve one flattened Ultra row coordinate across logical
    sections. Implement the common `UListScrollPosition`
    nearest/top/center/bottom contract, `rowCount`, visual
    `topVisibleRow`/`bottomVisibleRow`, near-top/near-bottom queries,
    partial/full row visibility, top/bottom/row scrolling, stable row identity,
    targeted append/delete/same-Id content modification, and no mandatory
    fade/flicker or complete rebuild for ordinary deltas. Consumer follow
    policy remains application-owned. Non-scope: WindowTabGroup, broad controls,
    or cross-toolkit virtualization. Acceptance requires focused model/reuse/
    scrolling tests plus real Wayland runtime evidence and dependency isolation.

12. **Qt UList native model/view + navigation parity.**
    After the active Qt foundation can host the required view/content path,
    implement `UList` over Qt's native virtualized model/view ownership
    (QListView/QAbstractItemModel-class substrate or the narrowest equivalent),
    not a QWidget-per-item eager stack. Preserve the exact common flattened-row
    navigation and streaming contract from task 11, including stable row
    identity, targeted same-Id repaint/content update without mandatory visual
    fade, and no full-list rebuild for ordinary deltas. Keep this independent
    of the current QWT WindowTabGroup campaign. Acceptance requires focused
    Qt tests, real Wayland scroll/reuse evidence, and zero Apple/GTK leakage.

13. **WinUI UList native virtualization + navigation parity.**
    After the production WinUI App/Window shell exists, implement `UList`
    using the native WinUI 3 virtualizing items/list substrate (ListView/Items
    controls or the narrowest accepted equivalent) on the existing UI-thread /
    DispatcherQueue ownership. Preserve the exact common flattened-row
    navigation, visibility, near-edge and targeted-update semantics from task
    11. Do not invent a shadow Swift list renderer or weaken the common API to
    fit an immature Windows substrate. Acceptance requires Windows 11 native
    scrolling/recycling/runtime evidence, same-Id update stability and
    dependency isolation.

14. **Android UList RecyclerView + navigation parity.**
    Under the accepted JNIKit + shared Droid + Android Views/Material
    architecture, implement `UList` on RecyclerView (or the approved native
    successor) with stable adapter identity and targeted item updates. Preserve
    the exact common flattened-row navigation/visibility/near-edge contract and
    same-Id no-flicker content update semantics. Do not use Compose as the Ultra
    list runtime and do not replace RecyclerView virtualization with an eager
    Swift hierarchy. Acceptance requires Android runtime scroll/recycle evidence,
    targeted update proof and ordinary `import Ultra` consumer coverage.

15. **TUI UList retained virtualization + navigation parity.**
    Because terminals provide no native widget hierarchy, implement the same
    common `UList` contract in the Ultra-owned TUI retained runtime with
    bounded visible-row materialization, stable row identity, targeted
    append/delete/same-Id update, visual top/bottom semantics, row
    visibility/navigation and caller-owned follow policy. Distances/tolerance
    lower to terminal cell units while preserving the common semantic meaning.
    Acceptance requires deterministic headless viewport/recycling tests plus
    keyboard/mouse-wheel scrolling behavior where terminal capabilities permit.

16. **Portable scroll-container navigation vocabulary beyond UList.**
    Design and implement a separate common navigation campaign for
    `UCollection`, `UScrollView`, `UHScrollStack` and `UVScrollStack`
    rather than polluting vertical `UList` with fake axes. Evaluate one
    coherent edge vocabulary covering top/bottom plus physical left/right and
    direction-aware leading/trailing where the container honestly supports
    them; add near-edge queries and explicit scroll-to-edge operations.
    `UCollection` should additionally evaluate portable item/section targeting
    and, only for layouts with an honest column concept, row/column positioning.
    Preserve native scrolling/virtualization, RTL semantics, caller-owned follow
    policy and backend parity. Do not mechanically expose every UIKit/AppKit
    scroll enum if an honest common semantic is absent. Acceptance requires a
    separate PRIMARY plan/audit before public API mutation.

## Test infrastructure debt

17. **Repair iOS UltraTests scalar-binding helper actor isolation.**
    Correct
    `PickerAndSegmentedControlScalarBindingRoutingTests.swift` and
    `ToggleScalarBindingRoutingTests.swift` so their helper access to
    `stateBindingHolder` is correctly MainActor-isolated under Swift 6.3.3.
    Preserve the production isolation contract; do not work around the issue by
    weakening concurrency checks. Acceptance requires the ordinary, un-narrowed
    iOS `UltraTests` target to compile and the affected scalar-binding tests to
    execute successfully.
