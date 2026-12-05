# Tasks

Active governance-tracked work items.

## Current

### GOV-001 — Finalize UIKitPlus agent governance docs

- Status: COMPLETE — governance docs audited and committed locally
- Scope: `AGENTS.md`, `.agent/**`, `.gitignore`
- Non-scope: `Sources/Kit/**`, `Tests/**`, Swift 6 migration, State vNext implementation, push

### ULIST-DOC-001 — Define macOS UList/NSTableView golden runtime contract

- Status: COMPLETE — documentation and independent audit accepted; framework source unchanged
- Scope: `MACOS_ULIST_NSTABLEVIEW.md`, routing, runtime facts, validation, patch review, source map, memory, and operational skill
- Non-scope: `Sources/Kit/**`, `Tests/**`, public API, source behavior, push
- Guardrails: preserve the current native AppKit width/reuse/automatic-height graph; no speculative dual-root, forced-layout, responsive-scrolling, cache, or row-height-engine changes

### ULIST-NAV-001 — Portable native UList navigation and streaming-safe updates

- Status: COMPLETE / FINAL EXTERNAL SOL CLEAN / PRIMARY COMMITTED
- Commit: `9452877d1520d99472e111805b3159846c1b9d53`
  (`🪚 Add portable list navigation`)
- Contract: flattened vertical row coordinates; visual top/bottom;
  `UListScrollPosition.nearest/top/center/bottom`; row count/visible-row,
  near-edge, partial/full visibility, top/bottom, and row-position navigation;
  caller-owned follow policy.
- Native lowering: AppKit remains `NSScrollView + NSTableView`; UIKit/tvOS
  remains `UITableView`, including existing reversed visual semantics.
- Streaming: same-Id UIKit modification remains targeted
  `reloadRows(..., with: .none)`; insert/delete remain targeted; no ordinary
  full-list reload was added.
- Qualification: macOS focused navigation 22/22, ForEach structural regression
  16/16, macOS build PASS, iOS product build PASS, exact-source isolated iOS
  Simulator runtime 9/9. Independent GPT-5.6 Sol implementation/evidence audit
  CLEAN / 0 blockers, report SHA-256
  `f58a69f27d9b0d7bb5ad55044aa1b3669dfbe52bd86ec342c9e7192a3a41d93a`.
- Boundary: the complete iOS `UltraTests` target still has unrelated
  actor-isolation helper compile debt; it is not claimed green by this task.
  GTK/Qt/WinUI/Android/TUI parity remains explicit deferred backend debt.

### MACOS-TABS-001 — Native window tabs with declarative layout

- Status: IMPLEMENTED — source, focused tests, and architecture synchronization
  complete; native rendered-app acceptance belongs to the consuming Vortegy
  task
- Scope: `WindowTabLayout.swift`,
  `MacOS+WindowTabRuntime.swift`, `MacOS+WindowTab.swift`,
  `MacOS+WindowTabForEach.swift`, `MacOS+WindowTabGroup.swift`,
  `MacOS+OpenPanel.swift`, `MacOS+Alert.swift`, `Window.swift`, `MacApp.swift`,
  and focused tests/docs
- Contract: `architecture/MACOS_WINDOW_TABS.md` (`WT-001`–`WT-007`)
- Guardrails: use native `NSWindowTabGroup` behavior, keep tab content lazy,
  preserve source/layout state invariants, keep `ConfigureHandler` one-shot
  and same-Id metadata changes in the explicit `UpdateHandler`, forward all
  non-owned window-delegate selectors, expose concrete autocomplete overloads
  with per-overload DocC, and do not touch `.artifacts` or the Xcode project

### NATIVE-M2-001 — GTK owned generator + primitive native slice

- Status: COMPLETE / ACCEPTED through the D01 live runtime checkpoint — audited M2 GTK generator + real-native primitive/runtime slice through E1.1 CLEAN final re-audit; this is not a broad Linux support certification
- Depends on: M1 structural native-backend foundation commit `9ded8fabc8ba0d2181d4a630ebc295599c27a87b`
- Scope: authoritative GIR/GObject metadata path, UIKitPlus-owned deterministic importer/generator design, backend-private generated binding provenance, Swift/Linux native interop boundary, dependency isolation, and the smallest real-native GTK primitive slice
- Contract: `architecture/NATIVE_BACKENDS.md` (`NB1`–`NB12`), especially `NB3`–`NB7`, `NB10`, and `NB12`
- Evidence: Ubuntu real-Wayland accepted 83/0/0; macOS accepted 420 executed / 5 skipped / 0 failures with native GTK activity 0; D01 real Wayland runtime PASS on Ubuntu GNOME/Mutter with a 400x400 window, centered UVStack, 20 margin, 12 spacing, real pointer sequence `0 -> 1 -> 2 -> 3`, native interaction, clean close, and no GTK/GLib critical; no broad Linux support claim
- Guardrails: normal consumers remain `import UIKitPlus`; no third-party Swift UI wrapper as production substrate; no cross-toolkit renderer/layout/list engine; no Linux support claim before implementation + audit

### NATIVE-M2-D01 — Live D01 Wayland runtime acceptance

- Status: COMPLETE / ACCEPTED — real Wayland runtime checkpoint accepted
- Depends on: `NATIVE-M2-001` audited through E1.1 CLEAN final re-audit; this stable `.agent` sync accepted
- Scope: accepted live D01 Wayland consumer runtime on Ubuntu GNOME/Mutter; exact ordinary consumer fixture remained `import UIKitPlus` only; 400x400 native GTK window rendered with centered UVStack, 20 margin, 12 spacing, real pointer sequence `0 -> 1 -> 2 -> 3`, native hover/press/focus, clean close/process exit, and no GTK/GLib critical
- Non-scope: E0 census, Unified Layout research, broad E1 parity, T08, State vNext, staging/commit/push

### NATIVE-E0-001 — Complete public convenience census

- Status: COMPLETE / ACCEPTED — full Apple/common/GTK public convenience census completed and used by the accepted universal-wrapper/superset architecture discussion
- Depends on: `NATIVE-M2-D01`
- Evidence: `.artifacts/research/native-backend-e0-public-control-convenience-census-2026-09-14/CENSUS_REPORT.md`, SHA-256 `1d10afd96f65202a71f5d3b25199dffa2575b519ea99bc14295823eb08f51e59`
- Non-scope: Unified Layout implementation, broad backend parity implementation

### IDENTITY-ULTRA-001 — Rename UIKitPlus project identity to UIKitUltra and Swift modules to Ultra*

- Status: COMPLETE / HISTORICAL — this first identity migration closed under the then-current `UIKitUltra` repository/framework brand + `Ultra*` Swift module scheme. Its original final source/evidence/root audit found one stable-doc blocker (`IRFA-001-STABLE-NB4-PUBLIC-MODULE-IDENTITY-STALE`); PRIMARY corrected only the two stale NB4 public-module facts and the focused independent Correction 01 re-audit returned CLEAN with `IRFA-001: CLOSED`, `A11: PASS`, and `A18: PASS`. This milestone is superseded for current naming by `IDENTITY-ULTRA-002`; historical/frozen evidence and real historical/external URLs retain old spellings where explicitly required.
- Historical accepted identity at this milestone: project/repository/framework brand `UIKitUltra`; canonical public Swift module/product `Ultra`; `U` prefix means `Ultra`; Windows backend public naming is `Win`, not `WinUI`
- Public common module target: `Ultra`; current root-owned internal runtime
  targets include `UltraCore`, `UltraQtRuntime`, `UltraWinRuntime`; H3 Wave C
  removed the pre-cutover `UltraGTKRuntime` / `UltraGTKCore` production
  closure in favor of external `UltraGTK`
- Explicit/direct backend modules: external `UltraGTK`, plus `UltraQt`, `UltraWin`, `UltraAndroid`, `UltraTUI`
- Historical naming fact for this milestone: package/repository name was `UIKitUltra`; all consumer imports/modules used `Ultra` / `Ultra*`; final backend module names remain owned by `.agent/architecture/NATIVE_BACKENDS.md`; one-time migration mechanics stay in `.artifacts/**`
- Guardrails: preserve historical/frozen evidence verbatim; do not mechanically rewrite old artifact paths/commit messages/accepted evidence; retain intentional compatibility IDs and real historical URLs; do not stage, commit, or push without a separate explicit gate

### IDENTITY-ULTRA-002 — Rename canonical project identity from UIKitUltra to Ultra

- Status: COMPLETE / PRIMARY FINAL CLOSED — canonical repository/package/framework identity is `Ultra`; P03 closure, main-root relocation, semantic rename, three-host native validation, static census, Git/worktree preservation, and local migration commit boundary are accepted. Push/tag remain separately unauthorized.
- Canonical identity: repository/package/framework brand `Ultra`; canonical public Swift module/product `Ultra`; `U` prefix means `Ultra`
- Canonical repository: `swiftstream/Ultra`; canonical local root: `/Users/imike/Development/SwiftStream/Ultra`
- Entry gate: R8 TUI P03 is `PRIMARY_ACCEPTED_PASS` with final independent audit CLEAN; relocation to the new root and `git worktree repair` are PRIMARY-verified PASS
- Preservation: the two locked historical recovery worktrees remain at their original `UIKitUltra-*` paths and are historical Git topology, not active product identity
- Accepted scope: `Package.swift`, active source/tool diagnostics and package-identity checks, tracked Xcode templates, local ignored Xcode project identity, README/AGENTS, stable `.agent/**` identity/docs/skill routing, semantic old-identity census, validation, independent diff audit, and one coherent migration commit
- Historical rule: exact old commit subjects, frozen `.artifacts/**`, historical migration/task referents, and historical external paths remain verbatim where required
- Host-native validation: macOS Swift 6.3.3/6.4 focused `Ultra` builds PASS; full-package `QtRuntimeBridge` failure is baseline-equivalent and not rename-induced; Ubuntu Swift 6.4 UltraGTK build/tests and UltraQt build PASS; Windows ARM64 PowerShell parser/static identity/manifest PASS
- Active old-identity census: zero outside explicitly historical/retired/frozen references
- Git preservation: main HEAD remained `daa13357da4c51a4f161ccdd31cd3eb250e10127` through validation, staging remained empty, and both locked recovery worktrees were preserved
- Push/tag: forbidden without explicit maintainer authorization

### H3-ULTRAGTK-PRODUCTION-001 — Production UltraGTK extraction / migration

- Status: COMPLETE / PRIMARY FINAL CLOSED — the original Wave C extraction and alpha.6 foundation publication remain accepted historical milestones. The current UltraGTK release line has since advanced through the accepted GTK WindowTabGroup campaign to published `UltraGTK@3.0.0-alpha.17`. Historical root SwiftPM planner overbuild remains retained as diagnostic context.
- Accepted direction: sibling repository `UltraGTK`; dependency direction `UltraGTK -> Ultra -> application`; no reverse dependency; same native object; package-only Ultra runtime attachment lifecycle; canonical SwiftStream workspace `/Users/imike/Development/SwiftStream`.
- Current UltraGTK publication: annotated `3.0.0-alpha.17` resolves to `38fa9fff2d094234da8df16cb218b5835f50df25`; tag object `f67d0329974e0d62eeaa2e7fbf41fd300368e5a5` was independently fetched and verified. Alpha.6 at `c84da5090baef46c4e95ac9dd81bb985aeed077e` remains historical foundation provenance.
- Release line: continue the existing ex-UIKitPlus/UIKitUltra `3.0.0-alpha.*` sequence; current published UltraGTK tag is annotated `3.0.0-alpha.17`; the historical disposable `1.0.0` mirror/tag remains evidence-only and is not version-line precedent.
- Ultra `Package.swift` carries the hard local-development switch
  `let isLocalDevelopment = false`; canonical production resolves exact
  `swiftstream/UltraGTK@3.0.0-alpha.17`, while `../UltraGTK` is available only
  for uncommitted local development.
- The original alpha.6 published-pin cold matrix passed on Swift 6.3.3 and 6.4. The alpha.17 WindowTabGroup release is accepted through G1/G2/G3 plus final independent evidence audit, and canonical Ultra pins alpha.17 in `81abee5555fa80f61ff37fbf84fcc8bb09573471`.
- No broad Linux support claim follows from GTK milestone acceptance. Ultra push/tag publication remains a separate explicit maintainer gate.

### LEGACY-EXAMPLE-001 — Harvest and retire UIKitPlusExample

- Status: PENDING — inspect and migrate useful material before the maintainer deletes the local legacy folder and archives the old GitHub repository
- Source local path: `/Users/imike/Development/UIKitPlusExample`
- Source GitHub repository: `MihaelIsaev/UIKitPlusExample`
- Goal: identify everything still useful (examples, integration patterns, assets, docs, edge-case demonstrations, test ideas, migration knowledge, or other reusable material), move or rewrite only the useful parts into the correct current SwiftStream repositories/documentation, and leave no active dependency on the legacy example repository
- Destination rule: place each retained item in the current owning project (`Ultra`, `UltraDemoApp`, or another explicit SwiftStream child repository) rather than copying the legacy repository wholesale
- Guardrails: do not delete `/Users/imike/Development/UIKitPlusExample`, archive `MihaelIsaev/UIKitPlusExample`, or mutate its Git history as part of the harvest task; first produce an explicit inventory/disposition and verify all retained material exists in its canonical destination
- Completion gate: after the harvest is reviewed and accepted, tell the maintainer that the local folder is safe to delete manually and the GitHub repository is safe to archive manually

### NATIVE-PARALLEL-001 — Establish parallel backend worktree lanes

- Status: ESTABLISHED / USED FOR NATIVE FOUNDATION RECOVERY — the Unified Layout common-graph commit `6bad74a31b566818a4a95faa9b351819329543d1` remains the frozen historical backend-planning base, while Qt and Windows foundation work has since been recovered, integrated into primary, and accepted through R7-M4. Parallel lanes remain a workflow mechanism, not a source of canonical authority.
- Stable workflow authority: `.agent/PARALLEL_DEVELOPMENT.md`
- Scope: isolated GTK, Qt, Win, Android, and TUI linked-worktree development with canonical artifacts under the primary checkout `.artifacts/parallel/**`; exact active paths/branches/base SHAs remain transient artifacts
- Guardrails: never bootstrap a lane by copying dirty primary bytes; primary owns Apple/common DSL/Unified Layout/shared State/canonical integration; backend lanes are subordinate and must re-enter primary through reviewed integration gates

### NATIVE-R7-INTEGRATION-001 — Integrate Qt/Windows native foundations and close R7-M4

- Status: COMPLETE / R7-M4 FINAL PRIMARY ACCEPTED — Qt and Windows native foundations are integrated on primary, the final cross-platform matrix is accepted, and R7-M5 synchronizes the durable stable identities without replaying accepted host matrices.
- Qt foundation: `UltraQtRuntime` now owns a Swift façade over the Ultra-owned Qt C ABI under `Sources/QtRuntimeBridge/**`; Linux Q633/Q640 direct + external consumer/runtime rows passed with GTK and Windows actual closure zero. This is not broad Qt/KF6 control parity or a public support certification.
- Windows foundation: commit `d1503ffe3b4bfa780784823a959c0bf2116d2918` adds `Sources/WinRuntimeBridge/UltraWinBridge.{h,cpp}` plus `Tools/Win/**`; W633 accepted Release|ARM64 bridge build, ABI v1, exact four exports, WinUI metadata canary, and external `import Ultra` consumer integration. This is not broad WinUI control parity or interactive-rendering certification.
- Integrated manifest: `Package.swift` keeps `isLocalDevelopment = false`, exact `UltraGTK@3.0.0-alpha.6`, explicit Linux `UltraGTK` / `UltraQt` selection, Windows `UltraWinRuntime`, and no Android/TUI package/target/product/condition activation.
- Matrix closure: A633, A640, G633, Q633, G640, Q640, B640 expected diagnostic, N640 expected diagnostic, W633, and static S0 all PASS / PRIMARY accepted.
- Non-scope: broad Qt/Win UI controls, Android/TUI runtime activation, publication/tag/push.

### QT-APP-WINDOW-MULTIWINDOW-001 — First real Qt App + Window product slice

- Status: COMPLETE / FINAL EXTERNAL SOL CLEAN / PRIMARY COMMITTED — Qt runtime/ABI extension is committed as `3f946616b1b4c5cb43e823e1d3735c4fdbf1205f` (`🧩 Extend Qt runtime window lifecycle`), followed by the consumer-facing App/Window slice as `43a599f0c9b81442b2a4af914931e72a48c9c656` (`🪟 Add Qt app multi-window support`). The final independent GPT-5.6 Sol implementation/evidence audit is CLEAN with 0 findings.
- Accepted semantics: one Ultra-owned `QApplication`; zero/one/N logical `Window` values; one parentless top-level `QWidget` per Window; scalar title/size on the same native handle; real `QApplication::exec()`; queued any-thread quit; deterministic teardown/rollback; zero-window remains valid and enters the real event loop; ABI status `ULTRA_QT_INVALID_ARGUMENT = 9` is appended without changing R7 values 0...8.
- Qualification: Swift 6.3.3 and 6.4 Qt builds/tests PASS; real Wayland one-/three-window runtime PASS with three simultaneous `live_handles=3 / qt_top_levels=3 / qt_visible_top_levels=3`; ordinary downstream `import Ultra` two-Window consumer builds PASS on both toolchains; focused GTK/TUI and backend-conflict/isolation gates PASS.
- Boundaries: this is an honest Qt App/Window shell milestone only. Qt body/content trees, State-bound Window properties, controls/layout materialization, tabs/tear-out, KF6 breadth, macOS Qt support, and broad Qt support certification remain future work. Push/tag/publication remain separate explicit maintainer gates.

### APPLE-WINDOWTABGROUP-MULTISCENE-001 — Universal Apple App root + WindowTabGroup multi-scene

- Status: COMPLETE / FINAL EXTERNAL SOL CLEAN / PRIMARY COMMITTED — common/macOS topology promotion is committed as `6c84491630b1e8a7c49f36c3810f1bbde6c42c22` (`🧩 Share Apple window tab topology`), followed by the iOS/iPadOS universal App + multi-scene implementation as `f9dd7bf6ced39dd6db3d81f9831ec546967a3184` (`🪟 Add Apple multi-scene window tabs`). Final independent GPT-5.6 Sol implementation/evidence audit is CLEAN with 0 findings; report SHA-256 `4a39b7d7cfc20469566f45b27d1f8eab82a595d58eb9e18bdb7d46a8a96fdcb9`.
- Historical Apple milestone semantics are preserved under the current common
  `WindowTabLayout` authority: stable logical window/tab identities; portable
  select/move/detach/merge/close operations; common typed materialization
  state/events/retry; singleton detach remains historical no-op; the same
  logical `@main final class ...: App` source compiles for macOS and iOS
  without consumer platform conditionals.
- macOS preservation: real `NSWindow` / `NSWindowTabGroup` remain native authority; reorder/detach/reattach/cross-group move and controller identity are preserved; portable `onCloseRequest` is additive and does not bypass existing `onLastTabClose`; macOS materialization reports honest `materializedNative` state with no fake scene identifier.
- iOS/iPadOS semantics: one logical layout Window maps to one
  `UISceneSession` / `UIWindowScene`; activation is pending-before-request
  and fenced; deterministic initial bootstrap is one-shot; restoration carries
  windowId; disconnect is non-destructive; reconnect preserves identity;
  permanent discard removes exactly that presentation window/source ownership;
  orphan/late callbacks cannot resurrect removed layout; explicit retry is
  bounded; iOS 12 retains one-window fallback and marks extra windows
  unsupported.
- Qualification: macOS Swift 6.3.3/6.4 focused suites 19/0 each; iOS scene suite 6/0; iOS 12 compile PASS; byte-identical `SharedProbe.swift` compiles on macOS+iOS; real iPad evidence proves two distinct sessions, same-session restoration after relaunch, and settled permanent discard. GP-F01/F02/F03 corrections are independently CLOSED.
- Backend parity status: FINAL CLEAN / COMMON MILESTONE COMMITTED. The NEW
  SEPARATE GTK R01/F08 closure re-audit closed the last remaining blocker;
  R02/F03 and R03 remain closed, F01/F02/F04/F05/F06/F07 plus source-vs-layout
  authority remain preserved, and no additional common implementation/recovery/
  validation loop is required. Final GTK evidence includes two focused terminal
  regressions, 34/34 native integration tests, and one full UltraGTK suite at
  389 tests / 2 unchanged reserved skips / 0 failures on real Wayland with
  explicit Swift 6.3.3. The common portable Window Tabs milestone is committed
  as `748483db0a55ca7d1662a7d9d3fb672a880a6ef9` (`🪟 Unify portable window tabs`).
  Qt WindowTabGroup QWT-01 through QWT-06 are now COMPLETE / PRIMARY ACCEPTED /
  INDEPENDENT SOL CLEAN and the final candidate is landed in
  `2c6a8306e35e2e374074b359f53fc89649ddf169`
  (`🪟 Add Qt window tab group`). The Qt Widgets backend owns stable root/window/tab/page
  identity, Swift desired/native reconciliation, native reorder and compatible
  same-root transfer, queued close policy with non-recursive retirement,
  application-owned logical detach, singleton-source rejoin retirement and
  dynamic AppBuilder roots. Real Wayland acceptance covers reorder, same-root
  transfer, rejoin, cross-root/content rejection, WM-close G-J and dynamic
  `0 -> 1 -> 2 -> 1 -> 0` roots. Generic Qt 6.4 Wayland `QDrag` physical
  outside tear-out is intentionally fail-closed: outside release/Escape snap
  back because cancellation cannot be distinguished safely; logical detach
  remains supported and full native detachable drag is deferred to a separate
  future Wayland capability. QWT-06 independent Sol audit is CLEAN with zero
  blocking findings.
  Detailed Qt/WinUI parity contracts remain in `.agent/TODO.md`; WinUI first
  requires its production App/Window zero/one/N shell. Push/tag/publication
  remain separate explicit maintainer gates.

### GTK-WINDOWTABGROUP-001 — GTK WindowTabGroup native tabs

- Status: COMPLETE / G1+G2+G3 ACCEPTED / PRIMARY LANDED — `UltraGTK@3.0.0-alpha.17` publishes the accepted native `GtkNotebook` substrate and canonical Ultra pins it in `81abee5555fa80f61ff37fbf84fcc8bb09573471`.
- Historical accepted G3 semantics were proven against the then-current common
  topology vocabulary. The active portable API is now `WindowTabLayout`; GTK
  preserves the same accepted native identity,
  reorder, compatible cross-window move, tear-out, selection, close/rejoin and
  lifecycle behavior while reconciling to the new logical-window vocabulary,
  without a shadow GTK desired-state model.
- Qualification: deterministic GTK suite 375 executed / 2 established skips / 0 failures; focused native 23/23; G3 physical evidence 15/15 phases and 282/282 checks. P04/F1 successor-selection correction and P05 oracle correction are accepted; final independent G3 evidence audit is CLEAN.
- Boundaries: no broad GTK control-parity claim, no replay of accepted physical
  evidence, and direct Ubuntu-to-GitHub access is not a product requirement.
  Canonical Ultra-side GTK substrate source is landed at
  `ba57174c4bb9cd2f048018b81d95f54b97cb8a3b`. The current uncommitted common
  API correction adds source-authoritative layout, root-local dynamic-tab
  ownership, empty-to-notebook tear-out connection repair, and exact dynamic
  AppBuilder root teardown without reopening accepted GTK substrate evidence.

### TUI-G3-DOGFOOD-T2 — Canonical TUI layout runtime

- Status: COMPLETE / PRIMARY CANONICAL ACCEPTED — the exact accepted 17-path DOGFOOD-T2 candidate is integrated on `master` as `c7959d9dce89cbb890699b77e73399b5c2275a01` (`📐 Add TUI layout runtime`), directly after `f3d56a0525cec9c8c5750c611d09a86087888c67`; canonical postimages are 17/17 exact and the tracked worktree is clean after landing.
- Accepted scope: `Package.swift` UltraTUI target/test wiring, the six authorized portable source-selection guards, TUI constraint materializer/solver and retained-runtime integration, the bounded Qt runtime compatibility amendment, and focused runtime/integration tests. Common graph bodies, public API semantics, and shared State semantics remain unchanged.
- Qualification: macOS UltraTUI PASS; native Linux UltraTUI PASS; cross-host deterministic observable byte-exact; implementation review `FINDINGS_CLOSED_TARGETED`; exact-byte canonical landing required no qualification, R28, host, or cross-host replay.
- Boundaries: the historical selected broad `UltraTests` blocker remains preserved and is not an acceptance gate; ordinary/default macOS P08 keeps only the accepted M1 legacy guardrail exception; no macOS Qt support claim, no Windows TUI Level-A claim, and `TUI_FULL_CROSS_PLATFORM_ACCEPTED=NO`.
- Git/publication: historical TUI worktrees remain preserved; push, tag, and publication remain separate explicit maintainer gates.

### PRIMARY-PEE-001 — Non-Apple portable public constraint emitters

- Status: COMPLETE / SOURCE ACCEPTED — the non-Apple public `DeclarativeProtocol` constraint surface is implemented as a portable semantic emitter/store seam over the accepted Unified Layout graph. Public surface is exactly 87 methods (47 fully portable, 40 mixed with Apple-only `relation`/`priority` removed); State/aspectRatio strength 750; width/heightToSuperview strength 1000; ConstraintValue paths preserve relation/multiplier/strength. Tasks 01-04 passed: static review, cross-toolchain validation (macOS Swift 6.3.3/6.4 full 442/5skip/0fail; Linux UltraGTK/UltraQt store+source+semantic), corrected external consumer compile (`import Ultra` + `import Foundation`, no production Foundation re-export), and independent implementation audit CLEAN with no findings. Seven-path source is accepted and committed with this unit. No native GTK/Qt/Win/Android/TUI materialization is claimed.
- Scope: non-Apple public constraint emitters, internal host/store seam, portable `PreConstraintViewable`, focused store/source tests. Apple constraint extensions, common-graph files, `Package.swift`, and backend native sources remain outside this unit.
- Non-scope: backend materializers, public relation/priority types, Foundation re-export, Git publication

### NATIVE-ULAYOUT-001 — Unified Layout portable constraint graph primary wave

- Status: COMPLETE / COMMON GRAPH COMMITTED AND FROZEN — Tasks 01-05 are complete. The frozen 20-path candidate passed macOS Swift 6.3.3/6.4 validation, focused iOS 26.2 U02 coverage, and selected Linux UltraGTK/UltraQt structural/semantic validation. The fresh independent implementation audit is CLEAN with A01-A80 = 80 PASS / 0 FAIL and no findings; PRIMARY implementation acceptance is recorded at `.artifacts/implementation/unified-layout-portable-constraint-graph-primary-wave-2026-09-23/PRIMARY_IMPLEMENTATION_AUDIT_01_ACCEPTANCE.md`. The exact accepted 23-path semantic commit is `6bad74a31b566818a4a95faa9b351819329543d1` (`🪚 Add portable Unified Layout constraint graph`) and is frozen as the shared common-graph base. The follow-on non-Apple public emitter surface is tracked as `PRIMARY-PEE-001`. Tag/push and backend planning/execution remain separate explicit maintainer gates.
- Depends on: `NATIVE-E0-001`; final accepted architecture/stable sync; Correction 01 plan acceptance; prerequisite implementation base; clean independent implementation audit; PRIMARY implementation acceptance; exact accepted common-graph commit/base — all satisfied for the completed primary wave. Subsequent backend planning and execution require their own explicit gates.
- Scope: primary-owned portable semantic graph/value/intent substrate plus Apple compatibility adapter closure. Preserve current Apple priority non-application during initial materialization, exact legacy safe-area/fallback/multiplier behavior, weak target canonical-token identity, current listener/replacement/remove/deapply semantics, and exact U02 reparent behavior. Broad backend materializers/solvers are deferred to later lane plans from the committed common-graph base.
- Non-scope: broad GTK/Qt/Win/Android/TUI implementation, State package migration, Git publication
- Note: the primary Tasks 01-05, independent Sol implementation audit, PRIMARY implementation acceptance, required stable-doc synchronization, and exact semantic common-graph commit are complete. The frozen backend planning base is `6bad74a31b566818a4a95faa9b351819329543d1`; later status-only commits do not redefine that base. No tag, push, backend plan, or backend lane execution is implied.

### INTEGRATION-001 — Commit the accepted post-H3 UIKitUltra release block

- Status: COMPLETE / PUBLISHED — exact semantic commits are `c507cc41a3c4cadee4aec715ad4e04398cce9f0b` (`🛠 Finalize UIKitUltra identity and UltraGTK integration`) and `e71947ab66d49b0186cb3c905a5fe3a04ab24920` (`📖 Harden UIKitUltra development governance`). Independent post-integration release-block audit returned CLEAN with 50 PASS / 0 FAIL. PRIMARY final acceptance is complete.
- Exact partition: Commit R 287 literal paths; Commit G 28 literal paths; union 315; overlap 0; no `.artifacts/**` committed.
- Publication: annotated `3.0.0-alpha.5` points to `e71947ab66d49b0186cb3c905a5fe3a04ab24920`; `origin/master` and local `master` are synchronized at that commit. Publication used non-force branch push plus exact-tag push only.
- Historical index-transition and staged-audit mechanics remain in `.artifacts/integration/uikitultra-post-h3-git-integration-2026-09-21/**` and are not active workflow gates.

## Blocked

### AUDIT-001 — Post-integration release-block audit before tag/push

- Status: COMPLETE / CLEAN — independent committed-history audit accepted with 50 PASS / 0 FAIL and no findings; exact base/R/G parent chain, 287+28 path partition, release-safe Package.swift, canonical README/product/backend identity, clean final tree, UltraGTK preservation, and explicit push-gate governance all passed. The audited block was subsequently published as `3.0.0-alpha.5`.
- Evidence: `.artifacts/reviews/uikitultra-post-h3-post-integration-release-block-audit-01-2026-09-22/SOL_POST_INTEGRATION_RELEASE_BLOCK_AUDIT_01_REPORT.md`, SHA-256 `2660689a858d692f465cea71b41662021460825f111fa3d88913cab2f45d9ae5`.

### MIGRATION-001 — Swift 6 strict concurrency migration

- Status: READY / UNBLOCKED BY AUDIT-001 — prerequisite release-block audit is accepted and published. This track is available, but the current native-backend roadmap is proceeding first through `NATIVE-ULAYOUT-001`; no Swift 6 source mutation is implied by readiness.
- Depends on: post-integration release-block audit accepted
- Scope: `Sources/Kit/**` Swift 6 strict concurrency annotations
- Reference: `.agent/STATE_VNEXT_PLAN.md` §5

### STATE-001 — State vNext after Swift 6 baseline

- Status: BLOCKED on MIGRATION-001
- Depends on: Swift 6 migration complete and accepted
- Scope: State vNext implementation
- Reference: `.agent/STATE_VNEXT_PLAN.md`

## Current Known Baseline

- R7-M4's accepted production-source baseline is `d1503ffe3b4bfa780784823a959c0bf2116d2918` — `🪚 Add Windows native bridge foundation`. R7-M5 is docs/governance-only and must not mutate that accepted production identity. The fetched `origin/master` baseline remains `900d390f9c7b0784379098f0c84ff9721ee7415e`; local history is newer and unpublished. The intentionally untracked local `.swift-version` remains outside commit scope.
- The most recent pre-Ultra release tag remains the historical annotated `3.0.0-alpha.5` -> `e71947ab66d49b0186cb3c905a5fe3a04ab24920`; current local development history is newer and unpublished. No Ultra push/tag is implied or authorized by R7 completion.
- Current canonical GTK dependency is published exact `swiftstream/UltraGTK@3.0.0-alpha.17` -> `38fa9fff2d094234da8df16cb218b5835f50df25`, pinned by Ultra commit `81abee5555fa80f61ff37fbf84fcc8bb09573471`. The GTK WindowTabGroup G1/G2/G3 campaign is accepted and closed.
- Qt native runtime foundation is integrated on primary through `Sources/QtRuntime/QtRuntimeFoundation.swift` and `Sources/QtRuntimeBridge/**`; the first real Linux Qt `App + Window` shell is additionally committed as `3f946616b1b4c5cb43e823e1d3735c4fdbf1205f` + `43a599f0c9b81442b2a4af914931e72a48c9c656`, with zero/one/N native top-level QWidget windows, real event-loop lifecycle, scalar title/size, queued quit, and accepted Swift 6.3.3/6.4 Wayland validation. This is not broad Qt/KF6 control/layout parity or a support certification.
- Windows native bridge foundation is integrated on primary at `d1503ffe3b4bfa780784823a959c0bf2116d2918` through `Sources/WinRuntimeBridge/**` and `Tools/Win/**`; accepted R7-M4 W633 proves ARM64 bridge build, ABI v1, exact four exports, native WinUI metadata canary, and external `import Ultra` consumer integration. This is not broad WinUI control parity or interactive-rendering certification.
- R7-M4 final integrated matrix is PRIMARY accepted: A633, A640, G633, Q633, G640, Q640, B640 expected diagnostic, N640 expected diagnostic, W633, and static S0 all PASS. The integrated manifest keeps `isLocalDevelopment = false`, exact `UltraGTK@3.0.0-alpha.6`, explicit Linux backend traits, Windows `UltraWinRuntime`, and no Android/TUI activation.
- TUI canonical state: DOGFOOD-T2 layout runtime is integrated on primary as `c7959d9dce89cbb890699b77e73399b5c2275a01` after accepted macOS UltraTUI and native Linux qualification plus byte-exact cross-host fixture agreement. This does not claim macOS Qt support, Windows TUI Level-A support, or full cross-platform TUI acceptance.
- Android remains prerequisite-blocked pending its Droid runtime/JNI pin/publication prerequisites and a fresh WIP review.
- The accepted Unified Layout common-graph commit `6bad74a31b566818a4a95faa9b351819329543d1` remains the frozen historical architecture/backend-planning base; later integrated foundation commits do not redefine it.
- Further Ultra tag/push operations remain separate explicit maintainer gates.
- M1/M2 historical validation remains provenance; R7-M4 is the current integrated Apple/Linux/Windows topology acceptance and supersedes older provisional Qt/Windows recovery status without broadening public backend support claims.
- R7-M5 is the stable final identity/docs synchronization for this accepted integrated state; it must not replay already accepted host matrices.

## Ongoing Maintenance

1. Keep architecture contracts synchronized with runtime changes.
2. Keep skill routing aligned with architecture evolution.
3. Re-audit context budget/load rules after major module additions.
