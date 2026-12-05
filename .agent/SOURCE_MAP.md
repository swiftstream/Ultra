# Source Map

Living source ownership/navigation map for humans and LLM agents.

This document is source navigation guidance. It is not architecture authority, task log, or governance authority.

## Ultra Identity

The canonical project/framework identity is `Ultra`, while the canonical public Swift module/product is `Ultra`. Active source uses the final `Ultra*` module/runtime/backend identities. Historical/frozen evidence retains historical spellings where required; final backend/module naming is owned by `architecture/NATIVE_BACKENDS.md`.

Keep this map aligned with physical source as each migration slice lands. Historical frozen evidence keeps its historical spelling and must not be mechanically rewritten.

## Update Rule

MUST update this file when:
- a source file is added, deleted, moved, or renamed;
- ownership/responsibility of a source file changes;
- after future Swift 6 migration if source boundaries change.

Do not add transient commit logs here. Keep this map focused on stable source ownership and navigation.

## Entry Points

- `Package.swift` — SwiftPM package manifest. The package/repository name remains
  `Ultra`, while the primary public library/module is `Ultra`. Internal
  runtime targets are `UltraCore`, `UltraQtRuntime`, and `UltraWinRuntime`.
  Explicit root-owned backend products are `UltraQt` and `UltraWin`. On Linux,
  trait `UltraGTK` conditionally attaches the external sibling package/product
  `UltraGTK` to target `Ultra`; trait `UltraQt` conditionally attaches
  `UltraQtRuntime`. Local development uses `../UltraGTK` only when the
  commit-forbidden switch `isLocalDevelopment` is manually set to `true`;
  canonical committed state is `false` and resolves exact
  `swiftstream/UltraGTK@3.0.0-alpha.17`. Windows attaches `UltraWinRuntime`
  conditionally. Qt and Windows now have accepted native runtime/bridge
  foundations, but still lack broad production UI control implementations at
  this milestone. These are not broad non-Apple support claims.
  [NB1][NB4][NB6][NB7][NB11][NB12]

## Source Layout

### Sources/Core/**

M1 portable runtime nucleus. The target currently contains exactly:

- `ExpressableState.swift`
- `OrderedRegistrations.swift`
- `State.swift`
- `StateListener.swift`
- `StatesHolder.swift`

These files are toolkit-independent and directly import only Foundation.
The physical SwiftPM target/module is `UltraCore`; the shorter `Core`
directory name is only source-layout organization, not a public module name.
`UltraCore` is not a new conceptual architecture layer.
[NB4]

### External sibling: ../UltraGTK/Sources/**

The H3 Wave C cutover moved the GTK native foundation out of Ultra.
There are no live Ultra-owned files under `Sources/GTK/**`,
`Sources/GTKCore/**`, `Sources/CUltraGTK/**`, or `Sources/GTKBridge/**`.
Those paths are historical provenance only.

The independent sibling repository `../UltraGTK` now owns the accepted GTK
native foundation:

- `Sources/UltraGTK/GTKLayout.swift` — GTK layout primitives.
- `Sources/UltraGTK/GTKNativeHierarchy.swift` — native view hierarchy foundation.
- `Sources/UltraGTK/GTKObject.swift` — GTK object ownership wrapper.
- `Sources/UltraGTK/Generated/M2NativeCalls.swift` — deterministic generated C-call surface.
- `Sources/UltraGTK/Generated/M2NativeHandles.swift` — deterministic generated handle types.
- `Sources/UltraGTK/Generated/M2NativeTypes.swift` — deterministic generated native type surface.
- `Sources/UltraGTK/Runtime/GTKMainActorRuntime.swift` — main-actor runtime coordination.
- `Sources/UltraGTK/Runtime/GTKOwnedOperation.swift` — owned native operation helpers.
- `Sources/UltraGTK/Runtime/GTKRuntimeGeneration.swift` — generated/runtime glue.
- `Sources/UltraGTK/Runtime/GTKSignalConnection.swift` — native signal lifecycle.
- `Sources/UltraCGTK/**` — GTK system-library/module-map boundary.
- `Sources/UltraGTKBridge/**` — owned C bridge sources and public headers.

The dependency direction is:

`GTK/GObject -> UltraGTK -> Ultra -> application`

There is no production `UltraGTK -> Ultra` reverse dependency and no
production `UltraGTKRuntime` / `UltraGTKCore` split. [NB3][NB4][NB5][NB6]

### Sources/Kit/Views/Linux/**

- `LinuxPrimitives.swift` — public Linux GTK primitive façade, including the
  audited parameterless `UVStack`/`UHStack` `centerInSuperview()` native
  equivalence slice (same GtkBox `halign=center` + `valign=center`). Not a
  broad constraint-family or Linux support claim. [NB2][NB9][NB12]

### Sources/QtRuntime/**, Sources/QtRuntimeBridge/**, and Sources/Qt/**

- `Sources/QtRuntime/BackendMarker.swift` — Qt runtime compile marker for `UltraQtRuntime`.
- `Sources/QtRuntime/QtRuntimeFoundation.swift` — Swift façade over the owned Qt C ABI for application/event-loop/widget lifecycle, queued quit, window show/title/size, and frozen status values including `invalidArgument = 9`.
- `Sources/QtRuntime/QtWindowTabsRuntime.swift` — thin Swift façade over the owned native Qt tab bridge: opaque root/window/tab handles, immutable callback snapshots, lifecycle/status operations, stable native instance probes, programmatic tab operations, close interception/cancel/retire operations, and callback-depth fencing.
- `Sources/QtRuntimeBridge/Bridge/include/QtRuntimeBridge.h` — owned narrow C ABI for Qt application/event-loop/widget lifetime plus the append-only native tab root/window/tab handle and callback/event contract; existing status values 0...9 remain frozen and `callbackActive = 10` is appended.
- `Sources/QtRuntimeBridge/Bridge/QtRuntimeBridge.cpp` — owned Qt 6 Widgets implementation of that ABI, including process-entry-thread checks, any-thread queued quit, one QApplication/N parentless QWidget ownership, deterministic lifecycle/runtime markers, stable QTabWidget/QTabBar window and QWidget page ownership, programmatic callback suppression, callback-depth fencing, external QCloseEvent hold/dedup/cancel, and explicit non-recursive internal retirement.
- `Sources/QtRuntimeBridge/Qt6WidgetsSystem/**` — SwiftPM system-library boundary for Qt6Widgets.
- `Sources/Qt/BackendOverlayMarker.swift` — explicit `UltraQt` overlay boundary.
- `Sources/Kit/Controllers/LinuxQtApp.swift` — Qt-selected Linux `App` root: evaluates shared AppBuilder state, materializes zero/one/N scalar windows and dynamic `WindowTabGroup` roots, owns the Qt event loop/empty fallback, and tears native roots down before QApplication.
- `Sources/Kit/Controllers/LinuxQtWindow.swift` — Qt-selected scalar `Window` shell owning one native top-level QWidget with title/size/show/teardown and a lazy portable BodyBuilder factory.
- `Sources/Kit/Controllers/LinuxQt+WindowTab.swift` — Qt portable/logical `WindowTab` surface with stable `Id`, title/close metadata, lazy BodyBuilder materialization, and stable native page reconciliation.
- `Sources/Kit/Controllers/LinuxQt+WindowTabForEach.swift` — Qt ordinary builder-context `ForEach` lowering for stable `Identable.Id` tab ownership, source reorder/removal and retained tab identity.
- `Sources/Kit/Controllers/LinuxQt+WindowTabGroup.swift` — accepted Qt `WindowTabGroup` desired/native reconciliation: root-local ownership, `WindowTabLayout` normalization, stable QWidget/QTabWidget/page identity, native reorder/same-root move, queued close policy, singleton rejoin retirement and logical detach reconciliation.
- `Sources/Kit/Structs/LinuxAppBuilder.swift` — common Linux AppBuilder collection contract shared by mutually-exclusive UltraGTK and UltraQt traits, including portable `WindowTabGroup` and dynamic-root `ForEach` representation.

The Qt native App/Window foundation and WindowTabGroup QWT-01 through QWT-06
are accepted on Linux; the final QWT implementation lands in
`2c6a8306e35e2e374074b359f53fc89649ddf169`
(`🪟 Add Qt window tab group`). The Qt Widgets path now owns opaque root/window/tab
lifetime, stable QTabWidget/QWidget page identity, Swift desired/native
reconciliation, native reorder and compatible same-root transfer, queued close
policy, logical detach, physical rejoin, cross-root/content rejection and
dynamic-root teardown. Real GNOME/Mutter Wayland physical acceptance passes with
one explicit capability limit: generic Qt 6.4 `QDrag` outside release/Escape
fails closed and snaps back because cancel vs outside release is not safely
distinguishable; application-owned logical detach remains supported and full
native physical detachable drag is deferred to a separate future Wayland
capability. QWT-06 independent Sol audit is CLEAN with zero blocking findings.
Broad Qt/KF6 body/content, controls, layout materialization, generator breadth,
and public support certification remain future work. [NB4][NB10][NB12]

### Sources/WinRuntime/**, Sources/WinRuntimeBridge/**, Sources/Win/**, and Tools/Win/**

- `Sources/WinRuntime/BackendMarker.swift` — Windows runtime compile marker for `UltraWinRuntime`.
- `Sources/WinRuntimeBridge/UltraWinBridge.h` — owned ABI-v1 C surface and status/handle contract for the Windows native bridge.
- `Sources/WinRuntimeBridge/UltraWinBridge.cpp` — owned C++/WinRT bridge foundation over Windows App SDK / WinUI metadata bootstrap and canary identity inspection.
- `Sources/Win/BackendOverlayMarker.swift` — explicit `UltraWin` overlay boundary.
- `Tools/Win/UltraWinBridge.vcxproj` — pinned Release|ARM64 MSBuild project for the bridge and native canary.
- `Tools/Win/UltraWinCanary.cpp` — direct native ABI/WinUI metadata canary.
- `Tools/Win/packages.config` — pinned native Windows package inputs.
- `Tools/Win/ultra-win.ps1` — package-owned Windows validation/build orchestration with explicit scratch cleanup and consumer integration gates.

The Windows bridge foundation is committed at `d1503ffe3b4bfa780784823a959c0bf2116d2918`
and the R7-M4 W633 integrated matrix accepted ARM64 build, ABI v1, exact four
exports, and external `import Ultra` consumer integration. This is still not a
broad WinUI control implementation or interactive-rendering support claim.
The legacy Ultra-owned `Sources/WinUI/**` path is absent from the active
physical source tree; `WinUI` remains only the name of Microsoft's native
WinUI 3 technology. [NB4][NB11][NB12]

### Sources/Kit/Exports/**

- `BackendSelection.swift` — public-facade backend selection boundary.
  Linux requires explicit `UltraGTK` or `UltraQt` trait selection and emits
  deliberate diagnostics for both/neither; Windows imports the internal
  `UltraWinRuntime` dependency while ordinary consumers continue to use only
  `import Ultra`. [NB1][NB7]

### Legacy Apple ownership

The existing UIKit/AppKit implementation now lives under `Sources/Kit/**` and
remains the current production UI implementation. M1 made Apple source scoping explicit where
required; for example `Sources/Kit/Views/Universal/BaseView.swift` compiles only on
macOS/iOS/tvOS. GTK/Qt/WinUI must not reuse those aliases as a fake universal
widget hierarchy. [PA6][NB2][NB4]

`Classes/**` was the legacy pre-M1 physical source root. It has now been retired
in favor of `Sources/Kit/**`. The shorter `Kit` directory name is an internal
physical-layout choice; the public Swift module/target is `Ultra`.
CocoaPods distribution itself is no longer a supported Ultra installation
surface; the former root `UIKit-Plus.podspec` has been removed and Swift Package
Manager is the maintained package-distribution path.

### Sources/Kit/Controllers/**

- `Menu.swift` — macOS `NSMenu` wrapper; Ultra-created menus use private
  `_NSMenu` storage to retain declarative `MenuItem` action owners for the
  native AppKit menu lifetime. [RT7][PA1][PA3]
- `ViewController.swift` — cross-platform controller wrapper; macOS window
  notification callbacks register by native notification name, filter delivery
  against the controller's current `view.window`, preserve additive listener
  semantics, and remove selector observers during teardown. [PA1][PA3][FC5][MU3]
- `Window.swift` — macOS `NSWindow` fluent wrapper; `toolbar(_:)` preserves
  native optional semantics while `toolbar()` creates a native toolbar;
  `title`, `acceptsMouseMovedEvents`, and the opt-in best-effort
  `titlebarBackground(_:)` expose owner-scoped state bindings. The titlebar
  bridge follows dynamic `UColor` theme updates under `App`, safely falling
  back to the light value outside that host, and is not a stable AppKit
  hierarchy contract. [PA1][PA3][FC1][FC6][FC11][FC12][ST8]
- `WindowTabLayout.swift` — common cross-backend logical window/tab layout,
  portable close/move/detach/merge vocabulary, empty-window semantics, and typed
  materialization/event/retry contracts shared by Apple and GTK and owned for future
  Qt/WinUI lowering. `Window.id` is Ultra logical identity, not native window/scene
  identity. [PA1][FC1][FC11][WT-001][WT-003][WG2][WG8]
- `MacOS+WindowTabRuntime.swift` — type-erased tab runtime protocols and
  result-builder support. [PA1][FC1][FC2][WT-001][WT-004]
- `MacOS+WindowTab.swift` — lazy `WindowTab` native window wrapper and the
  complete `NSWindowTab` metadata surface with concrete state overloads.
  [PA1][FC1][FC11][FC12][ST8][WT-002][WT-006]
- `MacOS+WindowTabForEach.swift` — backend-internal identity-preserving dynamic-tab
  collection lowering used by the public builder-context `ForEach` API, with explicit
  move reporting and configure/update lifecycle. [PA1][FC1][FC5][FC11][FC12][ST8][RT5][MU2][WT-004][WG4]
- `MacOS+WindowTabGroup.swift` — AppKit-authoritative native tabbed-window activation,
  empty logical-window presentation, detach/reattach/reorder, common window-aware
  select/move/detach/merge/close API, typed native materialization projection/retry,
  additive portable close policy plus preserved `onLastTabClose`, delegate forwarding,
  native group access, and overview controls. [PA1][FC1][FC2][FC5][FC11][FC12][ST8][WT-001][WT-005][WT-006]
- `BaseApp/BaseApp+WindowTabScenes.swift` — iOS/iPadOS WindowTabGroup scene-routing
  state machine: logical windowId/session mapping, activation fencing, bootstrap,
  restoration, disconnect/reconnect, orphan handling, permanent discard, and bounded
  retry while keeping WindowTabLayout as desired-state authority.
- `iOS+App.swift` — iOS/tvOS `App` compatibility facade over `BaseApp`, enabling the
  same logical `@main ...: App` declaration used on macOS without a synthetic shared
  native application superclass.
- `iOS+WindowTab.swift` — UIKit logical tab wrapper with stable identity, lazy
  controller materialization, portable title/close metadata, and source compatibility
  with the common WindowTab vocabulary.
- `iOS+WindowTabGroup.swift` — UIKit WindowTabGroup runtime and common operations;
  maps one logical `WindowTabLayout.Window` to one scene presentation,
  exposes typed materialization/retry state, preserves the historical
  `Ultra.WindowTabGroup.groupID` restoration wire key while accepting the
  transitional `windowId` key, and reconciles source/layout/native lifecycle.
- `iOS+WindowTabHost.swift` — Ultra-owned UIKit tab-host controller for one logical
  window/scene; native UIKit hierarchy remains presentation authority.
- `MacOS+OpenPanel.swift` — declarative `NSOpenPanel` wrapper with concrete
  and state-bound configuration plus modal URL results. [PA1][FC11][FC12][ST8][WT-007]
- `MacOS+Alert.swift` — declarative `NSAlert` wrapper with concrete and
  state-bound message configuration plus modal responses. [PA1][FC11][FC12][ST8][WT-007]
- `StatusItem.swift` — macOS status item controller with state binding support.
- `MenuItem.swift` — macOS menu item with state bindings, closure actions, and
  cycle-free helper ownership. [RT7][PA1][PA3]
- `LinuxApp.swift` — public Linux application façade owned by the M2 GTK slice.
- `LinuxWindow.swift` — public Linux window façade owned by the M2 GTK slice.
- `Linux+WindowTabGroup.swift` — GTK WindowTabGroup root, root-local dynamic-tab
  ownership, source-authoritative layout normalization, close/source reconciliation,
  and runtime binding for logical `WindowTabLayout.Window` presentation.
- `Linux+WindowTabGroupRuntime.swift` — GTKWindow + GtkNotebook/empty-window
  presentation reconciliation, native selection/reorder/move/tear-out, provisional
  tear-out commit/abort, private notebook transfer-domain grouping, and lifecycle.

### Sources/Kit/Views/Universal/**

Cross-platform views shared between UIKit and AppKit:

- `StackView.swift` — `UStackView` universal stack.
- `HScrollStack.swift` — horizontal scroll stack.
- `VScrollStack.swift` — vertical scroll stack.
- `ListNavigation.swift` — portable `UListScrollPosition`
  (`nearest/top/center/bottom`) shared by the Apple `UList` implementations
  and reserved as the semantic contract for deferred native backend parity.
- `ActivityIndicator.swift` — `UActivityView` (UIKit/tvOS) and `UActivityIndicator` (macOS).
- `BarButtonItemView.swift` — `UBarButtonItem` with owner scaffolding.

### Sources/Kit/Views/Not-MacOS/**

UIKit-only views (guarded by `#if !os(macOS)`):

- `Button.swift` — `UButton` UIKit scalar state bindings.
- `ImageView.swift` — `UImage` state bindings and URL loader.
- `DatePickerView.swift` — `UDatePicker` scalar state bindings.
- `SliderView.swift` — `USlider` scalar state bindings.
- `Toggle.swift` — `UToggle` scalar state bindings.
- `PickerView.swift` — `UPickerView` textColor binding.
- `SegmentedControl.swift` — `USegmentedControl` select binding.
- `RefreshControl.swift` — `URefreshControl` tint binding with owner scaffolding.
- `TextField.swift` — `UTextField` typing-state listener.
- `TextView.swift` — `UTextView` typing-state listener.
- `Collection.swift` — `UCollection` reversed-state binding.
- `List.swift` — native `UITableView` `UList`, reversed-state binding,
  flattened portable row navigation/visibility/near-edge queries, visual
  top/bottom semantics under reversed presentation, and targeted same-Id
  modification reloads without mandatory fade.

### Sources/Kit/Views/MacOS/**

macOS-only views (guarded by `#if os(macOS)`):

- `MacOS+Button.swift` — `UButton` macOS type state binding, hover bridge, setup listener.
- `MacOS+ImageView.swift` — `UImage` macOS `NSImage` and URL state bindings.
- `MacOS+TextField.swift` — `UTextField` macOS typing-state and attributed-string listener.
- `MacOS+Text.swift` — `UText` macOS `NSTextField` label; line configuration
  synchronizes `maximumNumberOfLines`, `usesSingleLineMode`,
  `NSTextFieldCell.wraps`, and `NSTextFieldCell.isScrollable`. Multiline sizing
  remains native and constraint-driven; callers can use the existing public
  compression-resistance modifier when text should wrap inside constrained
  horizontal space. Text-style mutations invalidate intrinsic sizing.
  [PA1][PA3][RT1][FC5]
- `MacOS+TextView.swift` — macOS `UTextView` owned `NSTextView` inside `NSScrollView` with declarative text/state/editing/command API, auto-growing height, and maximum-height scrolling.
- `MacOS+List.swift` — macOS `UList` backed by `UScrollView` and one-column
  view-based `NSTableView`; owns ordered sections, maps scoped `ForEach` diffs
  to targeted native row operations, and delegates width propagation, cell
  reuse, automatic heights, scrolling, and live resize to AppKit. Portable list
  navigation adds row count/visible-row queries, near-top/bottom queries,
  partial/full row visibility, top/bottom commands, and
  `scrollToRow(_:position:)` without adding a parallel scroll/layout engine.
  Full contract:
  `architecture/MACOS_ULIST_NSTABLEVIEW.md`. [PA4][PA5][VC5][RT8][UL1]
- `MacOS+GlassEffectView.swift` — macOS 26+ native `UGlassEffectView: NSGlassEffectView` declarative Glass host.
- `MacOS+VisualEffectView.swift` — macOS native `UVisualEffectView: NSVisualEffectView` legacy effect host.

### Sources/Kit/Layout/**

Primary-owned Unified Layout semantic substrate shared by all selected backends:

- `LayoutConstraintSemantics.swift` — toolkit-neutral relation, attribute, region,
  and strength values for the maximal portable constraint graph. It is semantic
  data, not a cross-toolkit GUI solver. [LY7][LY10][NB9]
- `LayoutConstraintIntent.swift` — semantic constraint declaration, constraint
  kind, stable target identity/token representation, replacement key, and
  pending/materialized/deapplied/removed lifecycle. Object-target identity is
  weak-target plus immutable strong token; removal is terminal while deapply
  preserves the declaration for explicit rematerialization. [LY7][LY10][LY11]
- `AppleLayoutConstraintMapping.swift` — Apple-only conversion between neutral
  layout values and `NSLayoutConstraint`, including canonical weak-key /
  strong-token object identity. Wave 01 preserves native Auto Layout lowering,
  stores requested strength without applying it during initial materialization,
  and keeps the accepted safe-content anchor/fallback multiplier behavior.
  Baseline native attributes are outside the current portable/public constraint
  vocabulary and fail closed rather than being silently mapped. [LY7][LY10][LY11]
- `PortablePreConstraintViewable.swift` — non-Apple public `PreConstraintViewable`
  spelling; `Int` represents tag targets and internal conversion maps nil/Int/host
  to the accepted semantic target identity. [LY3][LY9]
- `PortableLayoutConstraintHost.swift` — internal MainActor host seam: stable
  identity token, semantic store, contextual parent, scoped tag lookup,
  attempt/dispose materialization hooks, and retry entrypoints. Not a public
  layout-host protocol. [LY2][LY9]
- `PortableLayoutConstraintStore.swift` — non-Apple semantic declaration/lifecycle
  store only: ordered intent records, accepted `replacementKey` replacement,
  terminal `removeAll` vs retained `deapplyAll`, explicit-deapply rebind and
  pending retry, contextual super/relative deapply without automatic rebind,
  solo survival across parent change. Holds no geometry and no native backend
  objects. [LY1][LY2][LY9][LY10]
- `PortableDeclarativeConstraints.swift` — non-Apple public constraint emitter
  surface over the portable graph (exactly 87 methods; 47 portable / 40 mixed).
  Injects accepted strength defaults (State/aspectRatio 750; width/heightToSuperview
  1000) and preserves ConstraintValue relation/multiplier/strength. Ordinary
  `import Foundation` only; no Foundation re-export and no native materializer.
  [LY6][LY7][LY11]
- `GTKLayoutConstraintMaterializer.swift` — Ultra-owned GTK lowering policy
  from the portable semantic/store graph into the published `UltraGTK`
  constraint/free-view primitives. It owns hierarchy-context retry,
  relation/strength/margin/direction projection, rematerialization, and explicit
  unsupported-region/structure conflicts; native GtkConstraintLayout wrappers
  and constraint ownership remain in `UltraGTK`. The published dependency is
  exact `UltraGTK@3.0.0-alpha.17`. The original materializer foundation had
  already passed Swift 6.3.3/6.4 validation; alpha.17 additionally carries the
  accepted GTK WindowTabGroup work. [NB9][NB12]

Qt/Win/Android/TUI backend-native layout lowering is not owned by this directory
at the current milestone and is not implied by the portable graph implementation.
GTK lowering is the explicit materializer above the native `UltraGTK` foundation,
not a shared cross-toolkit solver. [NB9][NB12]

### Sources/Kit/Extensions/**

Extension-driven feature composition (the `DeclarativeProtocol+Feature.swift` pattern):

- `DeclarativeProtocol+*.swift` — declarative view-owned state bindings (Tint, Corners, Hidden, Alpha, Opacity, UserInteraction, Borders, Shadow).
- `DeclarativeProtocol+HuggingPriority.swift` — owns the canonical native content-hugging fluent modifier for UIKit/AppKit, preserving native priority and axis/orientation semantics. [FC1][FC2][FC3][FC6][EX1][EX4][EX5][PA1][PA3][PA5]
- `DeclarativeProtocol+CompressionResistance.swift` — owns the canonical native content-compression-resistance fluent modifier for UIKit/AppKit, preserving native priority and axis/orientation semantics. [FC1][FC2][FC3][FC6][EX1][EX4][EX5][PA1][PA3][PA5]
- `UIGlassEffect+Declarative.swift` — iOS/iPadOS/tvOS 26+ fluent modifiers for the native `UIGlassEffect` object.
- `UIGlassContainerEffect+Declarative.swift` — iOS/iPadOS/tvOS 26+ fluent spacing modifier for the native `UIGlassContainerEffect` object.
- `DeclarativeProtocol+CornerConfiguration.swift` — generic iOS/tvOS 26+ declarative `UIView.cornerConfiguration` modifier.
- `UIColor+Dynamic.swift` — macOS dynamic-color theme listener; safely skips
  theme wiring and returns the light variant when `NSApplication` is not a
  `Ultra.App`.
- `AttrStr+Joined.swift` — attributed string joined composition.
- `Array+Diff.swift` — collision-safe identity and duplicate matching diff helpers.

### Sources/Kit/Protocols/**

Protocol-oriented abstractions:

- `StateBindingOwner.swift` — `_StateBindingOwner` protocol and `holdInStateBindingOwnerIfAvailable(_:)` internal bridge for protocol-extension listener ownership.
- `DeclarativeProtocol.swift` — core protocol for fluent chain API.
- `Colorable.swift`, `Tintable.swift`, `BackgroundColorable.swift` — color protocol state routing.
- `Textable.swift`, `Titleable.swift`, `Messageable.swift`, `Placeholderable.swift` — text protocol state routing.
- `Hiddenable.swift`, `BulletsEchoable.swift` — strong-capture capability bindings.
- `ControlStateable.swift`, `BezelStyleable.swift` — stored capability bindings.
- `Hiddenable.swift` — hidden state listener.

### Sources/Kit/Structs/**

Apple-side and public-facade-adjacent data structures that remain outside the
portable `UltraCore` target. The State engine itself moved to `Sources/Core/**` in
M1 and must not be routed back through this section.

State-adjacent files that still live here include:

- `InnerState.swift` — parent projection listener.
- `CodableState.swift` — projected value forwarding.
- `StateStringBuilder.swift` — State-aware string builder support.
- `StateValuable.swift` — Ultra-side State value protocol/extensions that
  remain part of the public source-compatibility surface.
- `LinuxAppBuilder.swift` — public Linux application builder façade for the M2 GTK slice.
- `LinuxBodyBuilder.swift` — public Linux body-builder façade for the M2 GTK slice.

### External sibling: ../UltraGTK/Tools/GTKGenerator/**

The deterministic GIR generator, M2 configuration/provenance corpora, CLI, and
generator tests moved with GTK ownership into the external `UltraGTK` sibling.
Ultra no longer has a live `Tools/GTKGenerator/**` tree.

Generated output remains deterministic, source-controlled, and backend-private;
hand-authored corrections belong in the external generator/configuration inputs,
not by patching installed generated source. Historical Ultra-local frozen
generator artifacts remain historical evidence and must not be rewritten.
[NB3][NB5][NB12]

### Sources/Kit/Objects/**

- `AttributedString.swift` — attributed string with color state listener and `AnyString.onUpdate`.
- `PreConstraint.swift` — legacy Apple deferred native constraint materialization boundary; owns the existing self-owned `StateListener` and exactly one portable `_LayoutConstraintIntent` declaration whose lifecycle follows materialization/deapply/removal. [LY7][LY10][LY11]
- `ForEach.swift` — `ForEach` scoped subscriptions.

### Tests/UltraTests/**

- `MenuItemLifecycleTests.swift` — verifies cycle-free menu item teardown,
  native-menu ownership of closure targets after wrapper release, submenu
  action lifetime, and external `NSMenu` identity preservation. [RT7][PA1][PA3]
- `MacOSListDeclarativeTests.swift` — verifies native macOS `UList` structure,
  chronological rows, targeted ForEach mutations, native row-root hosting,
  width propagation, automatic heights, portable row/edge navigation,
  visibility semantics, scrolling, and scoped listener
  ownership. [VC5][RT8][PA4][UL1][UL2][UL9]
- `UListNavigationTests.swift` — iOS/tvOS native `UITableView` coverage for
  flattened multi-section row navigation, ordinary/reversed visual
  top/bottom behavior, visibility, invalid rows, and explicit tolerance policy.
- `MacOSTextDeclarativeTests.swift` — verifies native single-line and multiline
  AppKit cell flags exposed by `UText.lines(_:)` and `UText.multiline()`.
  [PA1][PA3][RT1][FC1]
- `MacOSWindowDeclarativeTests.swift` — verifies toolbar creation, fluent
  identity, preservation of native `toolbar(nil)` clearing semantics, and
  owner-scoped titlebar background bindings. [PA1][PA3][FC1][FC6][FC11][FC12][ST8]
- `MacOSWindowTabsDeclarativeTests.swift` — verifies native-tab layout
  invariants, lazy materialization, live tab state bindings, identity-preserving
  source replacement/moves, delegate forwarding, native group/overview access,
  programmatic close-policy chaining, native identity across detach/move/merge,
  and common native materialization projection/retry. [WT-001][WT-006][ST8]
- `AppleWindowTabLayoutTests.swift` — common Apple layout/source-identity compatibility
  coverage for window-aware operations, empty logical windows, singleton/duplicate-Id
  detach no-ops, stable dynamic-tab identity, and portable title/lazy content behavior.
- `iOSWindowTabSceneTests.swift` — focused typed iOS scene materialization lifecycle,
  retry/failure/unsupported, restoration/bootstrap/orphan, disconnect/reconnect, and
  permanent-discard reconciliation coverage.
- `UniversalAppRootCompileTests.swift` — compile/source-shape guard for the universal
  Apple `App` root, ordinary builder-context `ForEach`, application-owned
  `UState<WindowTabLayout<...>>`, `emptyWindow`, and portable WindowTabGroup vocabulary.
- `MacOSWindowTabNativeIsolationTests.swift` — AppKit regressions for
  root-private tabbing identifiers, fail-closed cross-root native membership,
  duplicate tab Id values across independent roots, and stable logical-window
  identity when native tear-out coexists with a retained empty logical window.
- `GTKWindowTabLayoutTests.swift` — GTK/common logical-layout, dynamic-tab
  ownership, source identity, and root-local duplicate-Id contract coverage.
- `GTKWindowTabNativeIntegrationTests.swift` — real GTK runtime coverage for
  empty-window presentation, native selection/reorder/move/tear-out/close,
  root isolation, direct-layout/source authority, and flat/nested dynamic
  AppBuilder root lifecycle.
- `MacOSViewControllerWindowNotificationTests.swift` — verifies notification
  filtering by the attached window, pre-attachment registration, payload
  delivery, and additive callback registration. [PA1][PA3][FC5][MU3]
- `MacOSControlContentInsetsTests.swift` — focused native construction,
  geometry, fluent mapping, State ownership, and supplied-cell compatibility
  coverage for macOS controls. [LC1][LC3][PA1][PA3][PA5][FC1][FC2][FC5][FC6][FC11][FC12][ST6][ST8]
- `LayoutConstraintSemanticTests.swift` — toolkit-neutral semantic coverage
  for portable relation/attribute/region/strength values, replacement identity,
  weak target identity, lifecycle, and State-backed constant ownership.
  [LY7][LY10][LY11]
- `UnifiedLayoutAppleCompatibilityTests.swift` — focused Apple lowering and
  lifecycle compatibility coverage, including canonical token reuse/non-retention,
  distinct inverted intent, safe-content handled/fallback behavior, requested-
  priority non-application in Wave 01, and deapply/rematerialization/removal.
  [LY7][LY10][LY11][PA1]
- `UnifiedLayoutSourceCompatibilityTests.swift` — compile-focused coverage for
  the existing public constraint DSL spellings and overload resolution after
  portable semantic extraction. [FC1][FC2][FC3][LY7]
- `PortableLayoutConstraintStoreTests.swift` — non-Apple store lifecycle
  coverage: weak identity, Int tag mapping, declaration before parent,
  unresolved-tag retry, replacementKey replacement, terminal removal, explicit
  deapply/rebind, ordinary super reparent behavior, solo survival, State
  identity/payload, and deterministic record order. [LY1][LY2][LY9][LY10]
- `PortableLayoutSourceCompatibilityTests.swift` — non-Apple public emitter
  source-compatibility coverage for reduced mixed overloads, State/ConstraintValue
  defaults (750/1000), safe-area region, and mixed-center axis semantics.
  [LY7][LY11][FC1]
- `GTKPublicPrimitiveTests.swift` / `GTKPublicPrimitiveIntegrationTests.swift` —
  retained Ultra public-facade GTK primitive coverage. Native-foundation
  runtime/layout/signal tests now belong to the external `UltraGTKTests`
  target in the sibling repository.

The retained Ultra GTK tests validate the `Ultra` public façade against
the external native foundation. Full native-foundation ownership/testing is no
longer duplicated in this repository. This remains not a broad Linux support
certification. [NB12]

### Glass Effect Ownership and Validation

- `MacOSVisualEffectsDeclarativeTests.swift` — macOS native and legacy visual-effect coverage; macOS 26-only Glass tests skip on older macOS hosts.
- `UIKitGlassEffectsDeclarativeTests.swift` — shared seven-test iOS/tvOS Glass and corner-configuration contract suite.
- UIKit Glass effect extensions are shared by iOS/iPadOS/tvOS 26+; `UVisualEffectView` remains the UIKit native host. Installed effect identity is not guaranteed after native installation; installed type and public configuration are the supported assertions. [PA1][PA2][PA3][FC1][FC2][FC3][EX1][EX4]
- Focused iOS 26.2 runtime probes passed on `UIKitPlus-iPhone-26-2` (iPhone 17 Pro-equivalent) and `UIKitPlus-iPad-26-2` (iPad Pro 11-inch-equivalent) simulators.
- Focused tvOS 26.2 runtime probe passed on an available Apple TV simulator. The complete tvOS package build remains blocked by unrelated pre-existing unavailable UIKit APIs in `PushNotificationOption.swift` and other paths; it is not a tvOS-clean baseline.
- Catalyst follows the iOS source branch but was not validated because the current macabi compiler path failed before loading UIKit.

## Key Ownership Notes

- `Sources/Core/State.swift`, `Sources/Core/StateListener.swift`, and
  `Sources/Core/StatesHolder.swift` own the portable core State engine;
  `Sources/Kit/Protocols/StateBindingOwner.swift` remains the Ultra-side
  listener-ownership bridge.
- `PreConstraint.swift` — self-owned `StateListener` pattern (completed in milestone 6) plus the Wave 01 bridge from legacy Apple deferred constraints to one portable semantic intent; native lowering remains Apple-owned.
- `Identable.swift` — identity conformance for diff.
- `Array+Diff.swift` — collision-safe identity and duplicate matching (completed in milestone 7).
- `Menu.swift` owns native `_NSMenu` declarative-item storage; `MenuItem.swift` remains cycle-free; native AppKit ownership, not reverse wrapper cycles, keeps closure actions alive. [RT7][PA1][PA3]
- `List.swift` — reversed-state binding.
- `ForEach.swift` — scoped subscriptions.
