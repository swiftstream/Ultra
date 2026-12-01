# Technical Debt Register

Stable register of known technical debt and future refactoring candidates.

This file is important project context for humans and LLM agents. Read it when planning refactors, architecture cleanup, or source-ownership work.

This file is not a transient bug log, test-failure log, or changelog. Only record stable debt that is likely to matter beyond the current task.

---

## Update Rule

Update this file when:
- a large file becomes a future refactoring candidate;
- a file mixes multiple stable responsibilities;
- a refactor intentionally leaves a known follow-up;
- ownership boundaries are documented but not compiler-enforced;
- a temporary architecture compromise is accepted for later cleanup.

Do not update this file for:
- transient build/test failures;
- temporary debugging notes;
- one-off implementation mistakes fixed in the same task;
- speculative ideas without clear source ownership impact.

---

## Severity Guide

- `Critical` — blocks safe continuation of the current path or can mislead future agents badly.
- `High` — important source ownership, navigation, validation, or maintainability debt.
- `Medium` — should be addressed when touching the area or during a nearby refactor.
- `Low` — tracked for awareness; not urgent.

---

## Current Debt

### TD-002 — Swift 6 strict concurrency monitoring

- Status: Partially Resolved (S6)
- Severity: High
- Area: Swift 6 / Concurrency
- Files:
  - `.agent/STATE_VNEXT_PLAN.md` (§5)
- Issue:
  - Ultra strict-concurrency diagnostics are currently clean.
  - `swift build -Xswiftc -strict-concurrency=complete` passes.
  - `swift test -Xswiftc -strict-concurrency=complete` passes (286 tests, 0 failures).
  - Zero State-related diagnostics found.
  - No immediate `@MainActor State`, `Value: Sendable`, or `@unchecked Sendable` implementation is required.
- Risk:
  - Low for now. Diagnostics are clean.
  - Revisit only if future Swift versions or API policy require deeper State changes.
- Suggested direction:
  - S6 accepted Option C first: keep `State<Value>` unconstrained.
  - The standalone maintainer-owned `State` repository is now the accepted shared-package destination; S7 should be a conformance/extraction audit + implementation plan, not another destination-choice ADR.
- Non-goals for this docs-closure chat:
  - Not implementing State concurrency changes.
  - Not editing Swift source.

### TD-003 — State vNext deferred/global architecture debt

- Status: Partially Resolved
- Severity: High
- Area: State Architecture
- Files:
  - `.agent/STATE_VNEXT_PLAN.md`
- Issue:
  - Ultra `@State` previously diverged from desired DX and lifecycle conventions.
  - `listenDistinct`, `removeListeners()`, `StateValuable` minimal API, `CombinedState3...7`, `holdIfOwned(by:)` cleanup, and S6 concurrency envelope ADR/probe are resolved (S1-S6).
  - Remaining: audited extraction/conformance of the canonical implementation into `https://github.com/MihaelIsaev/State` (S7) and migration of consuming frameworks.
- Risk:
  - The destination package is decided, but source convergence/migration remains pending and current framework implementations have diverged.
  - Future Swift versions or API policy may still require revisiting the State concurrency envelope, but current S6 diagnostics are clean.
- Suggested direction:
  - Run S7 shared State conformance/extraction audit and implementation plan against the accepted standalone package destination.
  - Optionally run a release/readiness audit for S1-S6 before starting the migration wave.
  - Do not implement `@MainActor State`, `Value: Sendable`, or `@unchecked Sendable` unless a future diagnostic or accepted API policy requires it.
- Non-goals for this docs-closure chat:
  - Not implementing State vNext.
  - Not editing Swift state source.

### TD-004 — .artifacts planning facts must be promoted before artifacts are discarded

- Status: Open
- Severity: Medium
- Area: Documentation / Artifacts
- Files:
  - `.artifacts/planning/PLAN-UI.md`
  - `.agent/TECH_DEBT.md`
- Issue:
  - `.artifacts/planning/PLAN-UI.md` contains exhaustive listener audit inventory (78 call sites).
  - This is transient planning data but the audit inventory is durable project knowledge.
  - `.artifacts/**` is transient and must never be committed.
- Risk:
  - If `.artifacts/` is deleted before promotion, durable audit facts are lost.
- Suggested direction:
  - Promote durable audit findings to `.agent/TECH_DEBT.md` or architecture docs before discarding `.artifacts/`.
  - Do not commit `.artifacts/**`.
- Non-goals for this docs-closure chat:
  - Not promoting artifacts now (separate task).

### TD-005 — 5L2 dynamic hidden-row behavior deferred

- Status: Deferred
- Severity: Low
- Area: List / Collection
- Files:
  - `Sources/Kit/Views/Not-MacOS/List.swift`
  - `Sources/Kit/Views/Not-MacOS/Collection.swift`
- Issue:
  - Dynamic hidden-row behavior was identified as deferred in the listener audit.
  - Currently not runtime-reachable with existing concrete conformers.
- Risk:
  - Low. Dead code path with no current impact.
- Suggested direction:
  - Design dynamic hidden-row behavior separately if it becomes needed. Do not resurrect the removed dead legacy `handleHiddency` path.
- Non-goals for this docs-closure chat:
  - Not editing List/Collection source.

### TD-006 — RISK-32 future MenuItem StateListener routing re-evaluation if tokens are added

- Status: Deferred
- Severity: Low
- Area: MenuItem / Controller
- Files:
  - `Sources/Kit/Controllers/MenuItem.swift`
- Issue:
  - MenuItem lifecycle baseline was completed (milestone 5M).
  - If MenuItem gains additional StateListener tokens in the future, routing must be re-evaluated.
- Risk:
  - Low for current state. Only relevant if MenuItem API surface expands.
- Suggested direction:
  - Monitor MenuItem for new listener registrations.
  - Route any new tokens through `stateBindingHolder`.
- Non-goals for this docs-closure chat:
  - Not modifying MenuItem source.

### TD-007 — RISK-24 AttrStr.Joined child-only recomposition needs targeted tests before repair

- Status: Deferred
- Severity: Low
- Area: AttributedString / Composition
- Files:
  - `Sources/Kit/Extensions/AttrStr+Joined.swift`
- Issue:
  - `AttrStr.Joined` child-only recomposition was identified as needing targeted tests before any repair.
  - Current behavior is documented but not tested.
- Risk:
  - Low for current state. Only relevant if AttributedString composition API changes.
- Suggested direction:
  - Add targeted tests for `AttrStr.Joined` recomposition before modifying behavior.
- Non-goals for this docs-closure chat:
  - Not adding tests or modifying AttributedString source.

### TD-008 — Deferred backend parity must remain explicit

- Status: Open / continuously maintained
- Severity: High
- Area: Cross-platform backend parity / roadmap integrity
- Files:
  - `.agent/TODO.md` (`Backend parity debt`)
  - `.agent/DEVELOPMENT_ORCHESTRATION.md`
  - `.agent/PARALLEL_DEVELOPMENT.md`
- Issue:
  - Ultra intentionally advances some shared capabilities on Apple or one native backend before every backend is ready.
  - Without durable backend-specific follow-up tasks, later sessions can incorrectly treat the absent implementation as intentionally unsupported or lose the exact semantic/native-lifecycle requirements established by the originating feature campaign.
- Risk:
  - Cross-platform semantic drift, silent capability loss, duplicated research, incorrect implementation order, and later backend work weakening the accepted common contract to fit an immature substrate.
- Suggested direction:
  - GLOBAL PRIMARY must maintain detailed per-backend tasks in `.agent/TODO.md` whenever parity is intentionally deferred.
  - Record prerequisite substrate work before the dependent parity task; preserve common semantics, native substrate/ownership, non-scope, and acceptance gates.
  - Update those tasks whenever later common work changes the required contract.
  - Current concrete debt includes GTK/Qt tab topology, WinUI production App/Window + later tab topology, and portable `UList` navigation/streaming parity.
  - The accepted `UList` parity target is one flattened-row vertical-list contract:
    `UListScrollPosition.nearest/top/center/bottom`, `rowCount`,
    visual `topVisibleRow` / `bottomVisibleRow`,
    `isNearTop(tolerance:)` / `isNearBottom(tolerance:)`,
    `isRowVisible(_:) ` / `isRowFullyVisible(_:) `,
    `scrollToTop()` / `scrollToBottom()`, and
    `scrollToRow(_:position:)`, plus stable identity and targeted
    append/delete/same-Id content modification without mandatory fade/flicker
    or full-list rebuild.
  - GTK, Qt, WinUI, Android and TUI must each implement that contract over their
    authoritative native/owned virtualized list substrate before claiming
    `UList` parity. Missing backend list infrastructure is a prerequisite,
    not justification to weaken or remove the common API.
- Non-goals:
  - A TODO/technical-debt entry is not authorization to mutate a backend lane; normal plan/audit/runtime gates still apply.

### TD-009 — iOS UltraTests scalar-binding helpers violate Swift 6 actor isolation

- Status: Open
- Severity: Medium
- Area: Apple test infrastructure / Swift 6 concurrency
- Files:
  - `Tests/UltraTests/PickerAndSegmentedControlScalarBindingRoutingTests.swift`
  - `Tests/UltraTests/ToggleScalarBindingRoutingTests.swift`
- Issue:
  - Under Xcode 26.6 / Swift 6.3.3, the complete iOS `UltraTests` target does
    not compile because helper code in these existing tests reads the
    main-actor-isolated `stateBindingHolder` from nonisolated contexts.
  - `-only-testing` does not bypass this because Xcode compiles the complete
    test target before selected tests execute.
- Evidence:
  - Preserved UList validation log
    `.artifacts/handoff/vortegy-scalable-transcript-ulist-prerequisite-2026-12-01/apple-validation-luna/validation/T04-ios-test-C03.log`.
- Risk:
  - Focused iOS package-test campaigns can be blocked before their selected
    tests run even when production code and the selected tests are unrelated.
- Suggested direction:
  - Repair the helpers with correct MainActor isolation/ownership rather than
    weakening Swift concurrency checking or changing production isolation.
  - Re-run the ordinary full iOS `UltraTests` target after correction.
- Non-goals:
  - This debt is not a defect in the landed UList navigation candidate and must
    not be “fixed” by removing actor isolation from production state holders.
