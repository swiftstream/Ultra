# Project Memory

This file stores lazy durable current-state memory for Ultra agent work. Do not load it at startup unless the current task needs these facts.

## Repository Identity

- Canonical local workspace root is `/Users/imike/Development/SwiftStream`; canonical local project path is `/Users/imike/Development/SwiftStream/Ultra`.
- Canonical GitHub organization is `swiftstream`; Ultra lives at `https://github.com/swiftstream/Ultra`. New Ultra-family `Ultra*` repositories belong in the same organization unless explicitly decided otherwise.
- Ultra, `UltraGTK`, and `UltraDemoApp` are independent sibling repositories under the SwiftStream workspace, not subdirectories of one shared Git repository.
- `Package.swift` permanently carries `let isLocalDevelopment = false`; `true` is a local-only uncommitted override for relative sibling package paths and is forbidden in any commit/tag/release/push.
- Canonical project/framework identity is **Ultra**; canonical public Swift module/product identity is **Ultra**; `U*` means **Ultra**. Active source uses the final identity scheme; historical rename mechanics and evidence stay in `.artifacts/**`.
- Golden developer-experience rule: `If you know UIKit then you already know everything in Ultra.`
- Apple remains directly UIKit/AppKit-native. Additional backend families and exact public backend/module naming are owned by `architecture/NATIVE_BACKENDS.md`.
- Core contract root remains `DeclarativeProtocol` with reference semantics. Public API growth is extension-driven.

## Current State

- The source baseline underlying the macOS UList/NSTableView governance contract
  is `56b726fbbf9ec6218677a106ff33599a5b1187c3`; framework source was unchanged.
- R7-M4's accepted production-source baseline is `d1503ffe3b4bfa780784823a959c0bf2116d2918` (`🪚 Add Windows native bridge foundation`). R7-M5 is stable docs/governance synchronization only and must not alter that accepted production identity. Fetched `origin/master` remains at `900d390f9c7b0784379098f0c84ff9721ee7415e`; local development history is newer and unpublished. The historical UIKitUltra annotated `3.0.0-alpha.5` release tag remains at `e71947ab66d49b0186cb3c905a5fe3a04ab24920`. The accepted Unified Layout common-graph commit `6bad74a31b566818a4a95faa9b351819329543d1` remains the frozen historical backend-planning base; later integrated foundation commits do not redefine it.
- Further Ultra tag/push operations remain separate explicit maintainer-authorized Git gates; no historical Ultra/UltraGTK publication creates standing Ultra publication authorization.
- Stable development orchestration is model-independent and routed through `DEVELOPMENT_ORCHESTRATION.md` plus `ARTIFACTS_WORKFLOW.md` for non-trivial iterative work.
- `.artifacts/**` is transient, Git-ignored working memory and is reconstructable from stable docs + Git + actual source when missing.
- Parallel linked-worktree work is governed lazily by `.agent/PARALLEL_DEVELOPMENT.md`; concrete lane paths/base SHAs/status remain transient `.artifacts/**` state.
- The standalone maintainer-owned `State` repository (`https://github.com/MihaelIsaev/State`) is the accepted canonical destination for shared State used by Ultra/SwifDroid/compatible frameworks; extraction/migration remains implementation-gated.
- `IDENTITY-ULTRA-001` is historical final-CLEAN after Correction 01. It closed the earlier `UIKitPlus -> UIKitUltra` era and is superseded for current naming by `IDENTITY-ULTRA-002`.
- `IDENTITY-ULTRA-002` is COMPLETE / PRIMARY FINAL CLOSED. Canonical repository/package/framework identity is `Ultra`; the main checkout is `/Users/imike/Development/SwiftStream/Ultra`; canonical origin is `swiftstream/Ultra`; both locked recovery worktrees remain preserved at their historical `UIKitUltra-*` paths. Active package/source/tool/template/stable-doc identity is migrated to Ultra. Host-native validation is accepted: macOS Swift 6.3.3/6.4 focused `Ultra` builds pass and the full-package `QtRuntimeBridge` failure is baseline-equivalent/pre-existing; Ubuntu Swift 6.4 UltraGTK build/tests and UltraQt build pass; Windows ARM64 PowerShell parser/static identity/manifest checks pass. Active old-identity census is zero outside explicit historical/retired/frozen references. Push/tag remain separately unauthorized.
- `INTEGRATION-001` and `AUDIT-001` are complete. The accepted release block is exactly Commit R `c507cc41a3c4cadee4aec715ad4e04398cce9f0b` (287 literal paths) plus Commit G `e71947ab66d49b0186cb3c905a5fe3a04ab24920` (28 literal paths), with a disjoint 315-path union and no `.artifacts/**` committed. The independent committed-history release-block audit returned CLEAN with 50 PASS / 0 FAIL. Annotated `3.0.0-alpha.5` was created on exact HEAD `e71947ab66d49b0186cb3c905a5fe3a04ab24920`; `origin/master` and the exact tag were published non-force and verified. That published commit remains the accepted `3.0.0-alpha.5` publication/history anchor; the later Unified Layout common-graph commit owns the backend-planning base. Stable `.agent/**` documentation remains PRIMARY-owned.
- `NATIVE-ULAYOUT-001` architecture/stable sync and the Correction 01 implementation plan are PRIMARY-final-accepted. Architecture correction re-audit is CLEAN 44/44 (`7637638e3719ae32544c09e623ebd4f793439a7f4079d64c0dc81c47cf26b023`, 305 lines); focused stable-sync audit is CLEAN 32/32 (`cb7d1cf8551f3e528edfbf4d6b6a188d3c1b034dc9fda651a9c83e99d08af1ce`, 321 lines); implementation-plan Correction 01 re-audit is CLEAN 24/24 with no findings (`05378f0e652f06407c88e2935d186ccde2d26ba74633f7be6c35661d92cb7a68`, 398 lines), with PRIMARY plan acceptance at `.artifacts/planning/unified-layout-portable-constraint-graph-implementation-2026-09-23/PRIMARY_IMPLEMENTATION_PLAN_CORRECTION_01_REAUDIT_ACCEPTANCE.md`. The accepted common model is a maximal AutoLayout-style semantic constraint graph carrying target/attribute, relation (`==/<=/>=`), multiplier/expression, constant, portable priority/strength, State-backed values, and deferred/materialized/deapplied lifecycle; it is not a shared GUI solver. Wave 01 additionally freezes Apple compatibility details: initial native materialization retains but does not apply stored requested priority, requested `safeContent` remains distinct from the exact legacy safe-area/fallback materialization matrix, handled safe-area anchor paths keep effective multiplier 1 while ordinary/fallback NSLayoutConstraint paths consume the requested multiplier, and weak object target identity uses immutable canonical tokens with no strong target retention. The five-task primary implementation wave is complete: the frozen 20-path source/test candidate is cross-toolchain validated, the fresh independent implementation audit is CLEAN with A01-A80 = 80 PASS / 0 FAIL and no findings, and PRIMARY implementation acceptance is recorded at `.artifacts/implementation/unified-layout-portable-constraint-graph-primary-wave-2026-09-23/PRIMARY_IMPLEMENTATION_AUDIT_01_ACCEPTANCE.md`. Accepted validation includes macOS Swift 6.3.3 and 6.4 full suites at 442 executed / 5 skipped / 0 failures, focused iOS 26.2 U02 preservation, and selected Linux UltraGTK/UltraQt structural builds plus portable semantic tests without claiming native backend layout runtime support. The Swift 6.4 Apple reverse-mapping exhaustiveness diagnostic for unsupported `.firstBaseline` / `.lastBaseline` is an accepted classified limitation: baseline attributes are outside the current portable/public constraint vocabulary and unsupported native input fails closed rather than being silently mapped. The exact accepted semantic commit `6bad74a31b566818a4a95faa9b351819329543d1` contains the 20 source/test candidate paths plus the required `SOURCE_MAP`/`TASKS`/`PROJECT_MEMORY` synchronization and is frozen as the shared backend-planning common-graph base. Tag/push remain separate explicit maintainer Git gates, and backend planning/execution remain unauthorized until their own explicit gates.
- M1 structural native-backend foundation is implemented/audited and the active package exposes public module/product `Ultra`. H3 Wave C production UltraGTK extraction/migration remains PRIMARY FINAL CLOSED; alpha.6 is historical foundation provenance, while the accepted GTK WindowTabGroup campaign has advanced current publication to annotated `UltraGTK@3.0.0-alpha.17` on exact commit `38fa9fff2d094234da8df16cb218b5835f50df25` (tag object `f67d0329974e0d62eeaa2e7fbf41fd300368e5a5`). GTK native-foundation ownership is external and singular: sibling repository/package/product/module/import `UltraGTK` sits below `Ultra`; Ultra owns the portable graph and `GTKLayoutConstraintMaterializer` lowering policy above it. Linux selection remains explicit through `UltraGTK` / `UltraQt` traits. Canonical Ultra keeps `isLocalDevelopment = false` and now resolves exact `swiftstream/UltraGTK@3.0.0-alpha.17`; uncommitted local development may still use sibling `../UltraGTK`. The alpha.17 GTK WindowTabGroup implementation is accepted through G1/G2/G3 including real Wayland evidence and final independent audit; canonical pin landing is `81abee5555fa80f61ff37fbf84fcc8bb09573471`. No broad non-Apple support claim follows from this closure.
- Native-backend recovery progressed through R7-M4 final integrated acceptance, and Qt has now advanced through the accepted WindowTabGroup campaign. Qt foundation source remains integrated through `Sources/QtRuntime/QtRuntimeFoundation.swift` plus `Sources/QtRuntimeBridge/**`; commits `3f946616b1b4c5cb43e823e1d3735c4fdbf1205f` and `43a599f0c9b81442b2a4af914931e72a48c9c656` remain the first accepted Linux Qt `App + Window` shell. QWT-01 through QWT-06 are PRIMARY accepted with an independent Sol audit CLEAN / 0 blocking findings and final landing `2c6a8306e35e2e374074b359f53fc89649ddf169` (`🪟 Add Qt window tab group`): Qt Widgets now provides stable native tab/window/page identity, desired/native reconciliation, same-window reorder, compatible same-root cross-window move, queued close policy, application-owned logical detach, physical rejoin with singleton-source retirement, cross-root/content rejection and dynamic AppBuilder roots on real Wayland. Generic Qt 6.4 Wayland `QDrag` physical outside tear-out is deliberately fail-closed because cancel vs outside release cannot be distinguished safely; outside release/Escape snap back, while logical detach remains supported and full native detachable drag is deferred. This still does not claim broad Qt body/content, controls/layout, KF6 breadth, macOS Qt support, or broad public Qt certification. Windows foundation source is integrated at `d1503ffe3b4bfa780784823a959c0bf2116d2918` through `Sources/WinRuntimeBridge/**` plus `Tools/Win/**`; accepted W633 proves Release|ARM64 bridge build, ABI v1, exact four exports, WinUI metadata canary, and external `import Ultra` consumer integration. R7-M4 also accepts Apple A633/A640, GTK G633/G640, Linux both/neither expected diagnostics, and static S0. Exact old recovery lane paths/branch checkpoints remain transient `.artifacts/parallel/**` provenance. TUI P01 and P02 are final PRIMARY accepted, and P03 is final PRIMARY closed after CLEAN cross-host acceptance; P04 is the next OPEN rebase/planning gate, P05/P06 remain OPEN, P06 is bound to the accepted P03 width/clip reconciliation, and P07 remains blocked until P01-P06 are all accepted. Android remains prerequisite-blocked pending its Droid runtime/JNI prerequisites and fresh WIP review.
- `UltraCore` currently contains exactly `ExpressableState.swift`,
  `OrderedRegistrations.swift`, `State.swift`, `StateListener.swift`, and
  `StatesHolder.swift`, with Foundation-only direct imports.
- Physical Ultra backend source directories stay explicit: `Sources/Core`,
  `Sources/QtRuntime`, `Sources/QtRuntimeBridge`, `Sources/Qt`,
  `Sources/WinRuntime`, `Sources/WinRuntimeBridge`, and `Sources/Win`.
  GTK native-foundation source/bridge/generator ownership lives in sibling
  `UltraGTK`; Ultra retains its public Linux façade under `Sources/Kit/**`.
  Windows native build/canary orchestration is package-owned under `Tools/Win/**`.
  Legacy UIKitUltra-owned `Sources/WinUI/**` and old GTK ownership roots are
  absent from the active tree; SwiftPM module identity is `Ultra*`.
- The public `Ultra` target lives under `Sources/Kit/**`. `Kit` is intentionally only a concise physical directory name; package/repository identity remains `Ultra`, while consumer Swift code imports `Ultra`.
- CocoaPods distribution is no longer supported by Ultra. The repository's
  legacy `UIKit-Plus.podspec` was removed and public installation guidance now
  uses Swift Package Manager only. The release that first ships this removal
  must include an explicit migration note: CocoaPods installation is no longer
  supported and users should migrate to Swift Package Manager. The rationale
  should accurately describe CocoaPods as being in maintenance mode with
  CocoaPods Trunk moving to permanent read-only for new Podspec publication,
  rather than claiming the entire CocoaPods infrastructure had already gone
  offline before that actually occurs.
- The Windows native bridge foundation is now durable source, not only an M1
  proof: `Sources/WinRuntimeBridge/UltraWinBridge.{h,cpp}` owns ABI v1 over
  Windows App SDK/C++/WinRT, while `Tools/Win/**` owns pinned ARM64
  NuGet/MSBuild/native-canary orchestration. R7-M4 W633 accepted the exact bridge
  build, four exports, WinUI metadata identity canary, and external `import Ultra`
  consumer closure. Broad production WinUI controls and interactive rendering
  remain future implementation/support work.

## Baselines

- `PRIMARY-PEE-001` non-Apple portable public constraint emitters are implementation-accepted. Public non-Apple `DeclarativeProtocol` constraint surface is exactly 87 methods (47 fully portable; 40 mixed with Apple-only `relation`/`priority` labels removed; no new public relation/priority type). State/aspectRatio default strength is 750; width/heightToSuperview is 1000; ConstraintValue paths preserve relation/multiplier/strength from the value. The seam is a portable semantic emitter + internal MainActor host/store over the accepted Unified Layout graph; it is not a geometry engine and claims no native GTK/Qt/Win/Android/TUI materialization. External consumer gate allows ordinary `import Ultra` plus ordinary `import Foundation` for Foundation types such as `CGFloat`; Ultra does not re-export Foundation in this wave. Accepted source unit is the seven-path set under `Sources/Kit/**` Portable* plus `DeclarativeProtocol.swift` and the two focused UltraTests files.
- Accepted NATIVE-ULAYOUT-001 primary-wave macOS baseline: 442 tests executed, 5 skipped, 0 failures under both Xcode 26.6 / Swift 6.3.3 and Xcode 27 / Swift 6.4.
- iOS simulator baseline: 218

- macOS `UTextView` is an AppKit scroll/text wrapper with declarative state, editing, command support, auto-growing height, and maximum-height scrolling.

## macOS Window and Controller Facts

- `Window.toolbar(_:)` preserves native optional semantics: passing `nil` clears
  the toolbar, while `Window.toolbar()` creates a native `NSToolbar`. [PA1][FC1][FC6]
- `Window.titlebarBackground(_:)` is an explicit best-effort bridge for native
  title/tab chrome; it follows dynamic `UColor` theme updates under `App`,
  safely falls back to the light value outside that host, and is not a stable
  AppKit hierarchy contract. [PA1][PA3][FC12][ST8]
- macOS `ViewController` window notifications are additive by notification name;
  delivery checks `notification.object === view.window`, so configuration may
  happen before attachment and remains correct if the view moves between
  windows. Selector observers are removed during controller teardown.
  [PA1][PA3][FC5][MU3]
- macOS native project tabs are implemented by the split
  `MacOS+WindowTabTopology.swift`, `MacOS+WindowTabRuntime.swift`,
  `MacOS+WindowTab.swift`, `MacOS+WindowTabForEach.swift`, and
  `MacOS+WindowTabGroup.swift` sources. Metadata/windows are registered
  eagerly, content controllers materialize on first selection, and a
  reference-backed `WindowTabTopology` reconciles AppKit
  reorder/detach/reattach with the caller's source and topology `UState`
  values. Stable-ID replacement uses an explicit repeatable update handler;
  the delegate proxy forwards all non-owned AppKit selectors, and the group
  exposes the typed `onLastTabClose` decision hook without bypassing native
  close policy. The focused contract is `MACOS_WINDOW_TABS.md`
  (`WT-001`–`WT-007`).
- Apple WindowTab topology is now shared across macOS and iOS/iPadOS. Commits
  `6c84491630b1e8a7c49f36c3810f1bbde6c42c22` and
  `f9dd7bf6ced39dd6db3d81f9831ec546967a3184` add the common logical
  `WindowTabTopology`/typed lifecycle surface plus the universal Apple `App` root and
  UIKit multi-scene runtime. One logical Group maps to one `UISceneSession` on
  iOS/iPadOS; Group.id remains the desired-state identity, while native session/window
  identities are reconciliation only. Bootstrap is deterministic/one-shot,
  restoration carries Group.id, disconnect is non-destructive, reconnect preserves
  identity, permanent discard removes only presentation ownership, and retry is
  explicit/bounded. iOS 12 keeps one-window fallback and marks extra groups
  unsupported. The final independent Sol audit is CLEAN with report SHA-256
  `4a39b7d7cfc20469566f45b27d1f8eab82a595d58eb9e18bdb7d46a8a96fdcb9`.
  GTK `GtkNotebook` WindowTabGroup parity is now accepted and landed. The next
  parity slice is Qt tabs/tear-out; WinUI remains deferred behind its production
  App/Window zero/one/N prerequisite recorded in `.agent/TODO.md`.

## macOS Text Facts

macOS UText synchronizes native line-mode flags immediately and preserves the
native `preferredMaxLayoutWidth` default. Multiline layout is resolved by the
caller's constraint graph and native AppKit intrinsic sizing. When a multiline
text field must wrap within a constrained horizontal space, the caller can use
Ultra's existing public compression-resistance modifier to allow horizontal
compression instead of changing measurement properties during layout. Ultra
does not infer a width from a superview, persist provisional geometry, or run a
parallel measurement lifecycle. Text, font, alignment, line-break, and
line-count mutations invalidate intrinsic size, while `.lines(1)` restores
native single-line flags. [PA1][PA3][RT1][FC5]

## macOS List Facts

- High-level macOS `UList` exists with `UScrollView` plus one-column
  `NSTableView` native backing. [PA4][VC5]
- `UForEach` diffs map to targeted native insert, remove, and reload operations;
  rows use automatic sizing. [VC5][RT8]
- Every top-level declarative row view is pinned to the native row wrapper's
  leading and trailing edges, while the wrapper itself is pinned to the native
  `NSTableCellView` edges. The table document view uses native width autoresizing;
  `NSTableView.columnAutoresizingStyle` and the column autoresizing mask own
  column width changes. `UList` has no live-resize layout override, manual frame
  synchronization, or row-height engine. AppKit owns cell frames, live resize,
  and automatic row-height calculation. [VC5][RT8][PA4][PA5]
- macOS `UList` keeps AppKit-owned width propagation, reuse, automatic heights,
  scrolling, and live resize. Application rows own complete initial content and
  content-specific self-sizing; recycling is never a resize trigger. The full
  contract is `MACOS_ULIST_NSTABLEVIEW.md`. [RT8][UL1][UL4][UL5][UL6]
- Rich TextKit 2 rows keep one persistent text-system graph, complete initial
  layout, width-only reflow, targeted native height invalidation, and a narrow
  partially-clipped viewport refresh. The focused contract is
  `MACOS_ULIST_TEXTKIT2.md`. [UL7][UL8][UTK1][UTK7]
- Chronological append plus explicit `scrollToBottom()` is supported.
- Portable Apple `UList` navigation is landed in commit
  `9452877d1520d99472e111805b3159846c1b9d53`
  (`🪚 Add portable list navigation`). The shared vertical-list contract is
  `UListScrollPosition.nearest/top/center/bottom`, flattened `rowCount`,
  visual `topVisibleRow` / `bottomVisibleRow`,
  `isNearTop(tolerance:)` / `isNearBottom(tolerance:)`,
  `isRowVisible(_:) ` / `isRowFullyVisible(_:) `,
  `scrollToTop()` / `scrollToBottom()`, and
  `scrollToRow(_:position:)`. AppKit remains `NSTableView`-authoritative;
  UIKit remains `UITableView`-authoritative and preserves visual top/bottom
  semantics under the existing reversed presentation. Same-Id UIKit content
  modification stays targeted and uses `.none` rather than mandatory fade;
  insert/delete remain targeted. Final independent GPT-5.6 Sol audit is CLEAN
  with 0 blockers; report SHA-256
  `f58a69f27d9b0d7bb5ad55044aa1b3669dfbe52bd86ec342c9e7192a3a41d93a`.
  Accepted evidence includes macOS navigation 22/22, ForEach regression 16/16,
  macOS build PASS, iOS product build PASS, and exact-source isolated iOS
  runtime 9/9. The complete iOS `UltraTests` target remains separately
  non-green due to unrelated actor-isolation helper debt and is not represented
  as a full-target pass.
- ForEach listeners release with the list, and no AppKit diffable-data-source
  layer was added. [RT8][ST6][PA4]

## macOS Menu Ownership Facts

- Ultra-created macOS menus use private `_NSMenu: NSMenu` storage that
  retains declarative `MenuItem` wrappers for the lifetime of the native menu. [RT7][PA1][PA3]
- This keeps closure-based actions and key equivalents functional when AppKit
  retains only `NSMenu`. [RT7][PA1][PA3]
- The ownership graph contains no Objective-C associated objects, global
  registry, `_MenuItem.root`, or `MenuItemHelper.root`. [RT7][PA1][PA3]
- `Menu.init(_ menu: NSMenu)` preserves the exact external native-menu identity. [RT7][PA1][PA3]

## Glass Effect Facts

- macOS 26+ uses the native AppKit `UGlassEffectView: NSGlassEffectView` view.
- iOS/iPadOS/tvOS 26+ use native UIKit effect objects, with Glass effects hosted by the existing `UVisualEffectView`.
- The generic corner-configuration modifier assigns native `UIView.cornerConfiguration` and preserves declarative view identity.
- Ultra has no synthetic UIKit Glass view or wrapper effect.
- Native `UIVisualEffectView` installation may copy supplied effects. Ultra validates the installed native type and public configuration rather than supplied-object identity.
- `UIKitPlus-iPhone-26-2` (iPhone 17 Pro-equivalent) and `UIKitPlus-iPad-26-2` (iPad Pro 11-inch-equivalent) iOS 26.2 runtime probes passed; native diagnostics observed copied effect identities while configured public values survived installation.
- The focused tvOS 26.2 Glass runtime probe passed. The complete tvOS package build remains blocked by unrelated pre-existing unavailable UIKit APIs and is not claimed tvOS-clean.
- Catalyst follows the iOS source branch, but current macabi validation was not performed successfully because the compiler failed before loading UIKit.
- visionOS and watchOS are excluded from the Glass feature.

## Frozen Architectural Decisions

1. Architecture is frozen by default.
2. Fluent APIs are `Self`-returning in-place mutations.
3. State engine is reference-based (`State`, `InnerState`) with synchronous listener dispatch.
4. Constraint system uses deferred pre-constraint queues plus activation on superview availability.
5. Platform abstraction is explicit and compile-time scoped. GUI backends use real native toolkit objects; TUI owns its retained terminal object/render runtime because no native terminal widget hierarchy exists. GTK/Qt/Win/Android/TUI topology, owned bridge/runtime policy, dependency isolation, native-markup posture, universal-superset semantics, backend escape modules, and support gates are owned by `architecture/NATIVE_BACKENDS.md`.
6. Android production uses owned JNIKit + shared low-level Droid runtime + Android Views with modern Material-first controls; Compose and external Java interop are not Ultra runtime dependencies.
7. Backend-specific direct APIs are opt-in through explicit modules and `.gtk/.qt/.win/.android/.tui` escapes; ordinary `import Ultra` remains the clean universal DSL.
8. Substantial backend implementation may proceed in isolated linked worktrees after the shared architecture gate; shared/common contract authority stays with the primary line.

## Workflow Memory

- Mandatory development cycle: `PLAN -> IMPLEMENT -> AUDIT`; commit and push are separate explicit Git gates.
- Non-trivial iterative work externalizes research/plans/tasks/reports/corrections under disposable `.artifacts/**`; large work uses numbered surgical task files plus a short coordinator prompt.
- Executor reports are evidence, not proof; independent source/diff/Git/architecture review is mandatory.
- When required verification cannot be executed directly, delegate a focused read-only verification task rather than leaving a blind spot.
- Substantial roadmap milestones require a final independent whole-milestone conformance review before milestone completion/commit gate.
- No push until current project-specific prerequisites are accepted and the user explicitly authorizes push.
- Patch review must validate fluent, state, extension, runtime, mutation, and relevant platform contracts.
- Task closure synchronizes only affected durable `.agent` owners.

## Documentation Memory

- `ARCH_INDEX.md` is the technical architecture routing entrypoint.
- Max active architecture docs defaults to `3`; operational orchestration/artifact owners do not consume these slots.
- Skills/templates are secondary context after architecture loading.
- `PUBLIC_CONTENT_IDEAS.md` and its shards are durable but lazy candidate communication material, loaded only after a positive capture check or for explicit public-content work.

## State vNext Memory

- Swift 6 strict concurrency first, State vNext later.
- Global cross-framework debt shared with SwifDroid and SwifWeb.
- External `@State` DX stays simple.
- `.hold(in:)` public lifecycle API.
- S5 removed obsolete `holdIfOwned(by:)`; `Classes`/`Tests` should stay free of it.
- Protocol extensions use internal `holdInStateBindingOwnerIfAvailable(_:)`; concrete owners use `.hold(in: stateBindingHolder)`.
- `removeListeners()` preferred naming.
- S6 accepted Option C first: keep `State<Value>` unconstrained for now and isolate UI binding surfaces only if future diagnostics require it.
- Strict build/test currently pass with zero State-related diagnostics; no immediate `@MainActor State` / `Value: Sendable` implementation is required.
