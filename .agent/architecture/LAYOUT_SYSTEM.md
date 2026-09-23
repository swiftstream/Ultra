# Layout System

## Metadata
- Layer: Runtime
- Depends On Layers: DSL, Platform
- Primary Runtime Artifacts: `PreConstraint`, `PropertiesInternal` pre-constraint arrays, `activateSolo`, `activateSuper`, `activateRelative`, `movedToSuperview`, `linkStates`

## Purpose

Define the current Apple UIKitUltra constraint DSL runtime: pre-constraint
storage, deferred activation, relative/tag resolution, and state-backed
constant propagation over UIKit/AppKit Auto Layout, plus the accepted durable Unified Layout architecture for one portable constraint graph across Apple, GTK, Qt, Win, Android, and TUI.

## Invariants

### LY1: Pre-Constraint Classes of Ownership

Constraints are tracked in three channels:
- solo
- super
- relative

Each channel has `notApplied` and `applied` collections.

### LY2: Deferred Activation Is First-Class

If superview/context is unavailable, constraints are stored and activated later (typically from `movedToSuperview`).

### LY3: Relative Constraints Support Tag Resolution

Relative constraints can target views by tag via `PreConstraintViewable`; unresolved tags are retried through notification-based reactivation.

### LY4: Constraint Constants Can Be State-Backed

`PreConstraint.value.listen` updates actual constraint constants and triggers layout refresh on superview.

### LY5: Constraint-State Links Exist for Core Attributes

`linkStates` synchronizes internal dimension/position states with constraint value states for tracked attributes.

### LY6: Current Constraint Runtime Is Apple-Scoped

`PreConstraint`, `NSLayoutConstraint`, deferred activation, and the existing constraint-state graph remain the Apple UIKit/AppKit layout runtime. They are not generalized into a cross-toolkit solver.

Unified UIKitUltra layout must map honest shared intent onto each backend's real mechanism while preserving current Apple semantics unchanged: GTK/Qt/Win native layout primitives, Android parent-owned `LayoutParams`/ViewGroup mechanisms, and UIKitUltra-owned TUI cell layout. [NB9][NB13]

### LY7: Portable Constraint Graph, Not Shared GUI Solver

Unified Layout is one portable semantic constraint graph lowered independently by each backend.

The common graph carries, at minimum:

- semantic target + attribute;
- relation (`equal`, `lessThanOrEqual`, `greaterThanOrEqual`);
- other target + attribute where applicable;
- multiplier;
- constant;
- portable priority/strength;
- State-backed value/lifecycle ownership;
- pending/materialized/deapplied/removed state and materialization revision/epoch.

Existing fluent constraint conveniences and the current relation/multiplier/priority expression style are migration targets over that graph.

The graph is semantic truth, not a geometry engine. Apple continues to use native Auto Layout. GTK/Qt/Win/Android use their own native or backend-private constraint/layout mechanisms. TUI owns its integer-cell constraint engine. No single shared cross-toolkit GUI solver is authorized. [NB9][NB14][NB18]

Architecture acceptance does not imply that the portable graph or broad backend materializers are implemented yet. [NB12]

### LY8: Exact-Native Lowering First, Backend-Private Gap Fill When Required

When an accepted graph semantic maps exactly to a simple stock native property, constraint facility, or specialized container primitive, use that mechanism first.

The accepted E1.1 GTK parameterless `centerInSuperview()` remains a narrow example: same GtkBox with native `halign=center` and `valign=center`.

Missing stock support is not permission to weaken the common graph. When an accepted semantic cannot be represented faithfully by stock primitives, the backend may own constraint-capable layout machinery inside its authoritative native lifecycle:

- GTK: native GtkConstraintLayout first; GTK-private layout-manager gap fill if required;
- Qt: QWidget + Qt-private constraint-capable QLayout/geometry engine;
- Win: WinUI native panels first; Win-private constraint-capable Panel/engine;
- Android: ConstraintLayout first/equivalent; Android-private ViewGroup/engine for semantic gaps;
- TUI: UIKitUltra-owned cell constraint engine.

Backend-private engines must not create a shadow GUI hierarchy and must not become one shared cross-toolkit GUI solver. [NB2][NB9][NB13][NB14][NB18]

### LY9: Deferred Declaration Before Parent Is Universal

The portable constraint graph preserves declaration-before-parent as a first-class capability: a constraint may be created before a parent, sibling target, backend runtime, or native materialization exists; it remains semantic state and materializes when compatible context becomes available.

This requirement comes from existing Apple UIKitUltra pre-constraint behavior (LY2) and applies to Apple, GTK, Qt, Win, Android, and TUI.

### LY10: Detach/Reparent Compatibility Is Frozen to U02 Evidence

Executable AppKit and UIKit probes agree exactly:

```text
super automatic reparent: NO
super explicit deapply rebind: YES
solo self constraint survives: YES
relative automatic reparent: NO
relative explicit deapply rebind: YES
```

Initial Unified Layout migration preserves those semantics. `removeAllConstraints()` destroys semantic declarations; `deapplyAllConstraints()` retains declarations while disposing/deactivating current materialization so they may bind again in compatible context.

The portable graph may retain the technical capability for future automatic rematerialization, but changing observable Apple reparent behavior requires a separate compatibility decision and audit.

### LY11: Unified Layout Architecture Gate Is Accepted; Implementation Remains Gated

D01, E0, U02 lifecycle evidence, historical constraint-graph reconciliation, U08/U09 Correction 01, U10 Correction 01, and the focused independent Correction 01 re-audit are accepted for `NATIVE-ULAYOUT-001`.

Broad implementation still requires reviewed implementation planning and exact lane bases. Backend work may then proceed in isolated parallel lanes under `PARALLEL_DEVELOPMENT.md`, while the common graph/API and Apple compatibility remain primary-owned.

Architecture acceptance is not a backend support claim. [NB10][NB12][NB20]

### LY12: Android and TUI Implement the Same Accepted Common Graph

Android and TUI are first-class Unified Layout backends, not reduced follow-ons.

Android requirements include:

- parent-owned `LayoutParams` as contextual materialization, never semantic truth;
- generic `UView` must be a true child-containing, full-common-graph-capable free/content owner;
- ConstraintLayout is the preferred rich stock candidate where faithful;
- Android-private ViewGroup/constraint machinery may fill accepted semantic gaps;
- declaration-before-parent must materialize correctly once the eventual parent/container is known.

TUI requirements include:

- the same common relation, multiplier/expression, constant, priority/strength, State, parent/sibling-target, and deferred lifecycle semantics;
- integer cell/EGC geometry with deterministic quantization;
- intrinsic/min/natural sizing;
- stack/grid/flex-like specialized placement;
- terminal resize, clipping, scrolling, focus and pointer hit-test geometry;
- capability-aware images with deterministic cell bounds.

TUI solves the common graph in its own backend-local engine. GUI backends never route through the TUI solver. [NB17][NB18]


### LY13: Generic UView Is Full-Graph-Capable; Specialized Containers Stay Specialized

Generic `UView` is the free/content relation-capable owner for the accepted common constraint graph. A backend may not select an underpowered generic owner and then remove common semantics to fit it.

Specialized stack, grid, scroll, split, list/collection and similar containers retain their native/backend-specialized layout and virtualization roles. Common child constraints may lower into equivalent specialized participation, an internal free/content owner, backend-private relation machinery, or an explicit structural-conflict diagnostic. Silent no-op behavior is forbidden. [NB13][NB14][NB16]

## Forbidden Patterns

- Treating layout activation as immediate-only.
- Introducing hidden duplicate constraints without explicit replacement/deactivation handling.
- Bypassing pre-constraint lifecycle for features intended to support deferred activation.
- Silent cross-hierarchy tag search semantics changes.
- Reusing the Apple `PreConstraint` / `NSLayoutConstraint` engine as a hidden
  universal GTK/Qt/WinUI layout solver. [NB9]
- Claiming automatic super/relative detach-reparent rematerialization as current Apple behavior. [LY10]
- Claiming the accepted portable constraint graph or broad backend materializers are already implemented before implementation evidence exists. [LY7][LY11]
- Replacing native specialized containers wholesale with one free constraint engine. [LY13]
- Introducing one shared cross-toolkit GUI solver or reusing the TUI solver for GUI backends. [LY7][LY8][LY12]

## Integration Rules

- New layout DSL methods must declare whether behavior is solo/super/relative.
- New relative APIs must define unresolved-target behavior.
- State-backed layout APIs must explicitly document listener and lifecycle impact.
- Shared layout APIs must encode the accepted portable graph and lower it through backend-native/backend-local mechanisms without introducing a cross-toolkit GUI solver.
- Common graph/API and Apple compatibility changes remain primary-owned; backend materializers follow reviewed implementation plans and exact lane bases.
- Architecture acceptance alone must never be reported as backend support.

## Audit Implications

Layout patches must validate:
- deferred activation correctness;
- duplicate constraint replacement behavior;
- tag-based relative resolution consistency;
- State-backed graph update/materialization safety;
- relation, multiplier/expression, constant and priority/strength semantics where touched;
- backend-local materialization without shadow GUI hierarchy;
- specialized-container preservation;
- current U02 reparent compatibility unless a separately reviewed behavior change explicitly supersedes it;
- implementation/support claims against actual backend evidence, never architecture acceptance alone.
