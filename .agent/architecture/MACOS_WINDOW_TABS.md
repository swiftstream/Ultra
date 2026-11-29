# macOS Native Window Tabs

AppKit-specific architecture authority for `WindowTab`, dynamic tab collections,
and `WindowTabGroup`. The public dynamic collection spelling is ordinary `ForEach`; `WindowTabForEach` is migration/internal implementation vocabulary only. Portable application semantics, dynamic source behavior,
logical-window vocabulary, persistence, and profile/root isolation are owned by
`WINDOW_TABS.md`. The implementation is split by semantic responsibility:
`WindowTabLayout.swift`, `MacOS+WindowTabRuntime.swift`,
`MacOS+WindowTab.swift`, `MacOS+WindowTabForEach.swift`, and
`MacOS+WindowTabGroup.swift`.

## WT-001 — AppKit group is the presentation primitive

Project tabs are represented by AppKit `NSWindow` tab groups. Ultra owns
the declarative layout and lifecycle bridge, but it does not replace the
native tab bar with a horizontal button list. Native AppKit reorder, drag-out,
reattach, close, plus, and overview behavior remain the interaction surface.

## WT-002 — Metadata is eager; content is lazy

`WindowTab` creates its native `NSWindow` and all `NSWindowTab` metadata when
the source item is registered. Portable content is declared through
`@BodyBuilder`; AppKit-native controller factories are explicit backend escape
API. The content controller is created only when the logical window first
selects that tab. `materialize()` is idempotent and retains the existing
controller, so switching, detaching, and reattaching a tab preserve
its local scroll, draft, selection, and responder state. Removing a source item
is the explicit release boundary for that controller. During materialization
Ultra also preserves the window's existing AppKit frame; installing a
content controller must never resize or recenter a tab that is already
presented or restored from autosave. The wrapper covers every mutable
`NSWindowTab` property: title, attributed title, tooltip, and accessory view.

## WT-003 — Portable layout is the state invariant

`WINDOW_TABS.md` owns the migration from the old Topology/Group vocabulary to
`WindowTabLayout<TabId>` with logical windows. AppKit maps each non-empty
logical window to native NSWindow tab presentation and must provide an
AppKit-private placeholder presentation for a logical window with zero tabs.
Native changes reconcile back into the same caller-owned layout state.

## WT-004 — Source arrays are the two-way collection invariant

The WindowTabBuilder lowering of ordinary `ForEach` accepts an exact `UState<[Item]>` (plus a concrete array convenience initializer), requires stable `Identable` identity, and keeps one logical `WindowTab` instance per item Id. Source additions register metadata without
materializing content; source removals close and release the corresponding
window. Native reorder writes back to the source array. Source changes report
explicit `WindowTabMove` values before layout application, so reorder is
identity-preserving rather than an all-items reload. Duplicate Ids fail fast
with a precondition before reconciliation; this prevents ambiguous native
window ownership. `ConfigureHandler` runs once per stable identity. The
optional `UpdateHandler` runs after initial registration and after every source
assignment, including same-Id replacement, and is reserved for repeatable
scalar metadata updates; state bindings belong in `ConfigureHandler`.

## WT-005 — Native detach and close are policy-preserving

Native drag-out is reconciled as a new logical window while retaining the same
tab/window/controller object. Native close asks `closeAllowed`; a denied close
beeps and leaves layout and source state unchanged. Removing a tab preserves
its logical window identity; when the final tab leaves without closing the
native presentation window, that logical window remains as an empty window and
uses the backend-private placeholder presentation. Explicitly closing the
presentation window is the operation that removes the logical window.
A source-array removal is an explicit force-close and is allowed to release the
tab after the source authoritatively removed it. Tab windows set
`isReleasedWhenClosed = false`, detach their delegate proxy before teardown,
and retain tab/window wrappers
through the current AppKit close callback before releasing them on the next
main-runloop turn; this prevents AppKit from messaging or releasing a dangling
wrapper during `windowWillClose`. The proxy owns only close/plus selectors;
`responds(to:)` and Objective-C fast forwarding preserve every other selector
implemented by the caller's original `NSWindowDelegate`.

`onLastTabClose(_:)` is the public, typed escape hatch for an application that
must replace a sole tab instead of allowing AppKit to close it. The callback is
invoked for the native close button, Command-W, and `requestCloseTab(_:)` when
the tab is the only tab in its logical window. Returning `.allow` continues the
native close, `.deny` rejects it with the normal beep, and `.handled` suppresses
native closing because the application performed its own replacement. The
source-array force-close path never invokes this hook. The group evaluates the
same decision before `requestCloseTab(_:)` calls `performClose`, so keyboard,
mouse, and declarative command paths cannot bypass the close invariant.

## WT-006 — Every bindable fluent setter has an autocomplete-friendly pair

Each new bindable tab/window fluent setter exposes a concrete value overload
and a matching concrete `UState` overload. This is intentional: an Xcode user
must see whether a method accepts `String`, `String?`, `Bool`, `NSView?`, or
another exact native type without opening `Stateable`/`StateValuable` generic
constraints. The state overload must apply its current `wrappedValue`
immediately, listen one-way to future writes, weakly capture the tab/window,
retain the listener through the owner state-binding holder, and document
additive repeat-call behavior and teardown. The scalar overload is free of
`UState` listeners; a dynamic `UColor` scalar may replace one theme callback on
the color object, matching Ultra's existing color modifiers. Frame
persistence follows the same pair: `frameAutosaveName(_:)` accepts
an explicit AppKit autosave key or its exact state, and installing the key
restores the saved frame while continuing to save later user moves/resizes.
Configuration-only AppKit properties (`NSOpenPanel.identifier` and
`directoryURL`) intentionally remain scalar-only because AppKit may overwrite
them while a panel is running. Live panel/alert properties expose the same
direct/state pair and retain listeners in the Ultra wrapper, not the native
object.

`Window.titlebarBackground(_:)` is an explicit opt-in convenience for native
title/tab chrome. When a Ultra `App` owns `NSApplication`, it follows
`UColor` theme updates; outside that host it safely falls back to the color's
light value. The native bridge still uses a best-effort titlebar hierarchy
heuristic rather than a stable public AppKit contract, so supported macOS
releases must be verified by the caller.

## WT-007 — Framework wrappers own native presentation plumbing

`OpenPanel` and `Alert` provide the Ultra-first native folder-picker and
quit-confirmation boundary used by applications. They expose the relevant
AppKit configuration, result, action, and presentation surfaces, with concrete
value/state overloads for mutable live properties and scalar-only
configuration exceptions. Modal/modeless completion APIs return native
responses and selected URLs without introducing an application-specific
controller.

## Validation

`MacOSWindowTabsDeclarativeTests` is the focused contract suite for layout
invariants, lazy materialization, live state bindings, identity-preserving
source replacement/moves, delegate forwarding, native group/overview access,
and modal wrapper state behavior. `MacOSWindowTabNativeIsolationTests` covers
root-private AppKit tabbing identity, fail-closed mixed-root native groups, and
native split reconciliation with retained empty logical windows. Native
rendered-app acceptance remains the application's responsibility.
