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

### MACOS-TABS-001 — Native window tabs with declarative topology

- Status: IMPLEMENTED — source, focused tests, and architecture synchronization
  complete; native rendered-app acceptance belongs to the consuming Vortegy
  task
- Scope: `MacOS+WindowTabTopology.swift`,
  `MacOS+WindowTabRuntime.swift`, `MacOS+WindowTab.swift`,
  `MacOS+WindowTabForEach.swift`, `MacOS+WindowTabGroup.swift`,
  `MacOS+OpenPanel.swift`, `MacOS+Alert.swift`, `Window.swift`, `MacApp.swift`,
  and focused tests/docs
- Contract: `architecture/MACOS_WINDOW_TABS.md` (`WT-001`–`WT-007`)
- Guardrails: use native `NSWindowTabGroup` behavior, keep tab content lazy,
  preserve source/topology state invariants, keep `ConfigureHandler` one-shot
  and same-ID metadata changes in the explicit `UpdateHandler`, forward all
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

- Status: COMPLETE / FINAL INDEPENDENT AUDIT CLEAN AFTER CORRECTION 01 — the full identity migration is closed. The original final source/evidence/root audit found one stable-doc blocker (`IRFA-001-STABLE-NB4-PUBLIC-MODULE-IDENTITY-STALE`); PRIMARY corrected only the two stale NB4 public-module facts and the focused independent Correction 01 re-audit returned CLEAN with `IRFA-001: CLOSED`, `A11: PASS`, and `A18: PASS`. Active source/filesystem/package/Xcode/template/test/generator identity is accepted under the `UIKitUltra` brand + `Ultra*` Swift module scheme. Historical/frozen evidence and real historical/external URLs retain old spellings where explicitly required.
- Accepted identity: project/repository/framework brand `UIKitUltra`; canonical public Swift module/product `Ultra`; `U` prefix means `Ultra`; Windows backend public naming is `Win`, not `WinUI`
- Public common module target: `Ultra`; current root-owned internal runtime
  targets include `UltraCore`, `UltraQtRuntime`, `UltraWinRuntime`; H3 Wave C
  removed the pre-cutover `UltraGTKRuntime` / `UltraGTKCore` production
  closure in favor of external `UltraGTK`
- Explicit/direct backend modules: external `UltraGTK`, plus `UltraQt`, `UltraWin`, `UltraAndroid`, `UltraTUI`
- Stable naming fact: package/repository name remains `UIKitUltra`; all consumer imports/modules use `Ultra` / `Ultra*`; final backend module names are owned by `.agent/architecture/NATIVE_BACKENDS.md`; one-time rename mechanics stay in `.artifacts/migrations/**`
- Guardrails: preserve historical/frozen evidence verbatim; do not mechanically rewrite old artifact paths/commit messages/accepted evidence; retain intentional compatibility IDs and real historical URLs; do not stage, commit, or push without a separate explicit gate

### H3-ULTRAGTK-PRODUCTION-001 — Production UltraGTK extraction / migration

- Status: COMPLETE / PRIMARY FINAL CLOSED — the original Wave C extraction remains accepted, and the later recovery publication/conformance cycle is also closed through published `UltraGTK@3.0.0-alpha.6` plus the audited UIKitUltra exact-pin commit. Historical root SwiftPM planner overbuild remains retained as diagnostic context.
- Accepted direction: sibling repository `UltraGTK`; dependency direction `UltraGTK -> Ultra -> application`; no reverse dependency; same native object; package-only Ultra runtime attachment lifecycle; canonical SwiftStream workspace `/Users/imike/Development/SwiftStream`.
- Current UltraGTK publication: `origin/main` and annotated `3.0.0-alpha.6` both resolve to `c84da5090baef46c4e95ac9dd81bb985aeed077e`. The earlier `3.0.0-alpha.5` root publication at `894f4a545e21cc2f1363a231f4f00f69ba2fdb75` remains historical release provenance.
- Release line: continue the existing ex-UIKitPlus/UIKitUltra `3.0.0-alpha.*` sequence; current published UltraGTK tag is annotated `3.0.0-alpha.6`; the historical disposable `1.0.0` mirror/tag remains evidence-only and is not version-line precedent.
- UIKitUltra `Package.swift` carries the hard local-development switch
  `let isLocalDevelopment = false`; canonical production resolves exact
  `swiftstream/UltraGTK@3.0.0-alpha.6`, while `../UltraGTK` is available only
  for uncommitted local development.
- The published-pin cold matrix passed on Swift 6.3.3 and 6.4, the fresh R5 whole-milestone Sol audit was CLEAN with no findings, and the exact pin is committed as `d12394eb3262b97902cd2711b67d514cd86fe488`.
- No broad Linux support claim follows from GTK milestone acceptance. UIKitUltra push/tag publication remains a separate explicit maintainer gate.

### LEGACY-EXAMPLE-001 — Harvest and retire UIKitPlusExample

- Status: PENDING — inspect and migrate useful material before the maintainer deletes the local legacy folder and archives the old GitHub repository
- Source local path: `/Users/imike/Development/UIKitPlusExample`
- Source GitHub repository: `MihaelIsaev/UIKitPlusExample`
- Goal: identify everything still useful (examples, integration patterns, assets, docs, edge-case demonstrations, test ideas, migration knowledge, or other reusable material), move or rewrite only the useful parts into the correct current SwiftStream repositories/documentation, and leave no active dependency on the legacy example repository
- Destination rule: place each retained item in the current owning project (`UIKitUltra`, `UltraDemoApp`, or another explicit SwiftStream child repository) rather than copying the legacy repository wholesale
- Guardrails: do not delete `/Users/imike/Development/UIKitPlusExample`, archive `MihaelIsaev/UIKitPlusExample`, or mutate its Git history as part of the harvest task; first produce an explicit inventory/disposition and verify all retained material exists in its canonical destination
- Completion gate: after the harvest is reviewed and accepted, tell the maintainer that the local folder is safe to delete manually and the GitHub repository is safe to archive manually

### NATIVE-PARALLEL-001 — Establish parallel backend worktree lanes

- Status: READY FOR EXPLICIT BACKEND PLANNING AUTHORIZATION / EXECUTION NOT AUTHORIZED — the Unified Layout primary portable graph + Apple compatibility wave is implemented, cross-toolchain validated, independently audited CLEAN (80 PASS / 0 FAIL), PRIMARY-accepted, and committed as the frozen shared common-graph base `6bad74a31b566818a4a95faa9b351819329543d1`. Backend planning and production remain separate explicit gates; no backend lane may start from an unfrozen or later incidental local HEAD.
- Stable workflow authority: `.agent/PARALLEL_DEVELOPMENT.md`
- Scope: isolated GTK, Qt, Win, Android, and TUI linked-worktree development with canonical artifacts under the primary checkout `.artifacts/parallel/**`; exact active paths/branches/base SHAs remain transient artifacts
- Guardrails: never bootstrap a lane by copying dirty primary bytes; freeze each lane from the exact accepted committed common-graph base; primary line owns Apple/common DSL/Unified Layout/shared State/canonical integration; backend lanes are subordinate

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

- Current local `master` is `d12394eb3262b97902cd2711b67d514cd86fe488` — `🛠 Pin UltraGTK constraint foundation`; tracked tree is clean apart from the intentionally untracked local `.swift-version`.
- Current fetched `origin/master` is `900d390f9c7b0784379098f0c84ff9721ee7415e`; R4 non-destructively reconciled that remote-only governance commit into local history at merge `3f185067d13b6c665c912e15554d1afabe47710e`. No UIKitUltra push is implied or authorized.
- Current UIKitUltra release tag remains the historical annotated `3.0.0-alpha.5` -> `e71947ab66d49b0186cb3c905a5fe3a04ab24920`; current local development history is newer and unpublished.
- Current canonical GTK dependency is published exact `swiftstream/UltraGTK@3.0.0-alpha.6` -> `c84da5090baef46c4e95ac9dd81bb985aeed077e`. Published-pin cold validation passed on Swift 6.3.3/6.4 plus Apple isolation, and the fresh R5 whole-milestone audit was CLEAN with no findings.
- Qt and Windows candidate work remains preserved, subordinate, and provisional in locked recovery checkpoints/worktrees. Exact lane paths, branch names, and checkpoint SHAs remain transient `.artifacts/parallel/**` state. Neither lane is broad support or integrated-primary PASS.
- TUI P01 remains OPEN and must be corrected/re-accepted before P02. Android remains prerequisite-blocked pending its Droid runtime/JNI pin/publication prerequisites and a fresh WIP review.
- The accepted Unified Layout common-graph commit `6bad74a31b566818a4a95faa9b351819329543d1` remains the frozen historical architecture/backend-planning base; later recovery, pin, and status commits do not redefine it.
- Further UIKitUltra tag/push operations remain separate explicit maintainer gates.
- M1 macOS accepted validation: 420 tests executed, 5 skipped, 0 failures; ordinary build/consumer/iOS generic target PASS; tvOS PASS relative to known historical availability baseline.
- M1 Ubuntu ARM64 accepted validation: Core, GTK-only, Qt-only, both/neither diagnostics, and `import UIKitPlus` consumer contract PASS.
- M1 Windows ARM64 accepted validation: selected closure + external consumer/direct canary PASS; RAW-byte evidence identity defect corrected and focused re-audit CLEAN.
- M2 GTK E1.1 historical evidence remains accepted; the newer GTK constraint-foundation/published-pin recovery supersedes its dependency-version status without broadening the Linux support claim.
- Recovery sequence R2-R5 is complete; this R6 durable sync closes recovery authority. Next is R7: refresh Package.swift Gate v2 against the new canonical primary, then resume Qt before Windows.

## Ongoing Maintenance

1. Keep architecture contracts synchronized with runtime changes.
2. Keep skill routing aligned with architecture evolution.
3. Re-audit context budget/load rules after major module additions.
