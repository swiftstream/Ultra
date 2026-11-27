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
   Status: COMPLETE / ACCEPTED / LANDED. The common `WindowTabTopology` lowers to
   GTK4 `GtkNotebook` with native reorder, cross-window move, tear-out, lifecycle
   reconciliation, and real Wayland evidence. `UltraGTK@3.0.0-alpha.17` is published
   and canonical Ultra pins it in commit `81abee5555fa80f61ff37fbf84fcc8bb09573471`.
   Build the GTK `WindowTabGroup` backend on GTK4 `GtkNotebook`. Preserve common tab/group identity and ordering; map each logical group
   to one GTK top-level window containing one notebook; support native tab reorder and
   drag between compatible window groups; use GtkNotebook detachable-tab /
   `create-window` behavior to tear a tab into a new Ultra window; reconcile native
   reorder/move/detach back into the authoritative common topology without creating a
   shadow state model. Closing/destroying a GTK window must reconcile the presentation
   group without deleting unrelated project/domain state. Keep libadwaita `AdwTabView`
   an optional future richer GNOME path rather than a required UltraGTK dependency
   unless separately approved. Acceptance requires real Wayland multi-window +
   reorder/move/detach evidence and cross-backend isolation; no broad GTK control
   parity is implied.

### Qt lane

8. **Qt WindowTabGroup / native tabs and tear-out.**
   Status: NEXT PLANNED PARITY SLICE. Common `WindowTabTopology`, Apple multi-scene
   semantics, the Qt App/Window multi-window shell, and GTK WindowTabGroup parity are
   all accepted.
   Implement the Qt tab backend without changing the common public contract. Use Qt Widgets native tab primitives
   (`QTabWidget`/`QTabBar` or the narrowest equivalent native composition) for
   tab presentation/reordering. Preserve one logical presentation group per top-level
   QWidget window, stable tab identity, deterministic order, and bidirectional
   reconciliation with `WindowTabTopology`. Implement drag between compatible Ultra
   window groups and Ultra-owned tear-out orchestration that creates/reuses a native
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
    Only after task 9 and the common `WindowTabTopology` + Apple multi-scene contract
    are accepted, add WinUI tab presentation while preserving the same common
    identities/order/group semantics used by Apple/GTK/Qt. Choose the narrowest
    Microsoft-native tab surface appropriate for WinUI 3 (for example a backend-owned
    `TabView` composition if it satisfies the accepted semantics) and keep it behind
    the Ultra backend rather than exposing toolkit-specific state into the common
    model. Support reorder, move between compatible Ultra WinUI windows, tear-out into
    a newly created WinUI Window, close/rejoin, and bidirectional reconciliation into
    `WindowTabTopology`. Reuse the production UI-thread/`DispatcherQueue` ownership
    from task 9; do not create one dispatcher per tab or duplicate project state.
    Acceptance requires visible Windows 11 ARM64 native interaction evidence for
    reorder, cross-window move and tear-out, deterministic lifetime/close behavior,
    and dependency isolation. Broad WinUI controls/layout remain separate debt.
