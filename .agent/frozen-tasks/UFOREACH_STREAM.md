# Frozen Research — Streamed `UForEach` and Bounded `UList` Source Positioning

## Status and loading rule

**Status:** FROZEN / RESEARCHED / NOT IMPLEMENTATION-AUTHORIZED.

This document is durable cold storage for a substantially researched future Ultra
feature. It is intentionally outside ordinary architecture loading. Read it only
when the maintainer explicitly asks about this feature, when the feature is being
reactivated, or when source archaeology specifically needs this design history.

Before using any implementation detail from this document, revalidate current
source, Git state, and the then-current architecture owners. This document preserves
the researched semantic direction and known hazards; it does not freeze every final
public spelling.

The active architecture owners that were relevant when this research was frozen
were:

- `.agent/architecture/VIEW_COMPOSITION.md` — primary owner for
  `BodyBuilder` / `ForEach` composition;
- `.agent/architecture/RUNTIME_MODEL.md` — source/list lifecycle and deferred
  realization;
- `.agent/architecture/MUTATION_MODEL.md` — bidirectional state, recursion, and
  re-entrant mutation;
- `.agent/architecture/MACOS_ULIST_NSTABLEVIEW.md` — native AppKit list hosting,
  virtualization, scrolling, and stable row behavior;
- `.agent/architecture/PLATFORM_ABSTRACTION.md` — UIKit/AppKit/native ownership
  boundaries.

Do not mechanically preload all of those files when this task is reactivated.
Follow `CONTEXT_LOADING_RULES.md`: choose the current primary owner and only the
supporting owners actually needed for the decision at hand.

---

## 1. Product goal

The intended developer-facing experience is a reusable streamed row description:

```swift
let rows = UForEach(stream: source) { message in
    MessageRow(message)
}
```

and one or more independently mounted native lists:

```swift
@State var rowA: Message.Id?
@State var rowB: Message.Id?

UList {
    rows.currentRow($rowA, .center)
}

UList {
    rows.currentRow($rowB, .bottom)
}
```

The same `rows` descriptor must be reusable in multiple `UList` occurrences.
Each occurrence must own an independent source connection, bounded represented
window, viewport demand, positioning intent, and native adapter state.

A single shared descriptor therefore means:

```text
                    reusable descriptor
                 source + row renderer only
                           │
             ┌─────────────┴─────────────┐
             │                           │
             ▼                           ▼
        UList mount A               UList mount B
        connection A                connection B
        window A                    window B
        demand A                    demand B
        current A                   current B
        anchor A                    anchor B
```

For example, one mount may represent rows around logical item 5,000 while another
represents rows around logical item 850,000. Neither mount may overwrite or reuse the
other mount's connection/window/navigation state.

---

## 2. Core semantic nucleus that should survive reactivation

The research converged on the following durable principles:

1. **Bounded source windows.** A logical source may contain a very large history;
   Ultra represents only a bounded window needed by the mounted native list.
2. **Stable Id is the logical row identity.** Native row indexes and local snapshot
   offsets are transient.
3. **Independent per-mount connections.** Reusing one descriptor in two lists creates
   two independent connections and two independent windows.
4. **Latest-only/coalescing behavior.** The source/list path is not an event journal;
   stale intermediate state may be coalesced when the newest self-contained state is
   sufficient.
5. **`acceptedTail` is distinct from `adapterCommitted`.** Source state accepted
   by the logical coordinator is not necessarily already represented by the native
   adapter.
6. **Bounded retention.** Large histories must not accumulate unbounded retained
   generations or giant arrays merely because scrolling continues.
7. **Backend-owned native transaction timing.** UIKit/AppKit decide when a structural
   transaction is actually committed and when native row geometry is valid.
8. **Stable anchor identity.** Geometry-preservation logic anchors by stable logical
   row identity, not fragile numeric index.
9. **Offscreen rows are not force-materialized.** Native virtualization/reuse remains
   authoritative.
10. **Ultra does not depend on SwiftStream/Duck.** A downstream/Vortegy-specific
    source may implement the Ultra source protocol using Duck, but Duck is not an
    Ultra dependency.
11. **Deep histories should prefer keyset/cursor-style bounded queries** over giant
    OFFSET-based scans when the backing store supports that model.

---

## 3. Why streamed `UForEach` must not become eager `AnyForEach`

At the time of research, ordinary Ultra `UForEach` was a typealias of `ForEach`,
whose eager list-facing behavior included concepts such as:

```swift
var count: Int { get }

func allItems() -> [BodyBuilder.Result]
func items(at index: Int) -> BodyBuilder.Result
```

That model assumes the entire represented collection is available.

A streamed source can instead look like:

```text
logical source:       1,000,000 rows
represented window:         200 rows
native materialized:          15 rows
```

Making streamed rows conform to an eager `AnyForEach`-style contract would force one
of two incorrect outcomes:

- materialize the whole logical source; or
- pretend the bounded window is the whole logical collection.

Neither is acceptable.

Therefore the intended architecture is:

```text
UForEach(items/state)
        │
        ▼
legacy eager ForEach
        │
        ├── ordinary BodyBuilder item
        └── eager collection capability


UForEach(stream: source)
        │
        ▼
stream descriptor
        │
        ├── NOT eager AnyForEach
        └── NOT a generic BodyBuilder item
```

The developer-facing spelling may belong to one `UForEach` family, but the
underlying capabilities must remain different.

---

## 4. Compile-time container legality, not runtime failure

An exploratory descriptor shape existed during research that conformed to generic
`BodyBuilderItemable` and then failed at runtime when used outside `UList`.
That approach is **superseded**.

The final streamed descriptor should not tell the generic body type system that it is
valid everywhere and later call `preconditionFailure`.

Desired behavior:

```swift
let rows = UForEach(stream: source) { ... }

UList {
    rows                    // valid
}
```

but:

```swift
UStackView {
    rows                    // compile-time rejection
}

UView {
    rows                    // compile-time rejection
}
```

The promising direction is a `UList`-specific result builder/capability boundary
analogous to Ultra's existing container-specific builders. Such a builder can accept:

- ordinary `BodyBuilderItemable` content;
- ordinary eager `UForEach(items/state)`;
- the list-only streamed descriptor.

The generic `BodyBuilder` would continue to reject the streamed descriptor because
that descriptor would not conform to generic `BodyBuilderItemable`.

### Unresolved Swift language proof

One exact spelling question was intentionally left unresolved rather than guessed:

Can current Swift support the existing declaration family around:

```swift
public typealias UForEach = ForEach
```

while also allowing a source-compatible spelling:

```swift
UForEach(stream: source) { ... }
```

whose result type is a different streamed descriptor?

This requires a **small compile probe against the current supported Swift toolchains**
before final API freeze. Do not weaken the architecture merely to preserve a pretty
spelling if the compiler cannot express it safely.

---

## 5. Descriptor identity is not mount identity

Creating the descriptor:

```swift
let rows = UForEach(stream: source) { message in
    MessageRow(message)
}
```

must not itself:

- create a source connection;
- load a snapshot;
- allocate a window;
- attach `currentRow`;
- begin native list work.

The actual mount begins when a particular `UList` consumes the descriptor.

Conceptually:

```text
descriptor occurrence in UList
        │
        ▼
StreamSectionMount
        │
        ├── source connection
        ├── acceptedTail
        ├── adapterCommitted
        ├── demand state
        ├── position/navigation intent revision
        ├── viewport anchor state
        └── cancellation/teardown state
```

Therefore:

```text
descriptor identity != mount identity
source identity     != mount identity
```

This distinction is mandatory for two independent lists using the same descriptor.

---

## 6. Three distinct concepts: initial position, deep reposition, demand

A major conclusion of the research was that one range-only demand object cannot
honestly represent all source/list navigation.

The design needs three separate concepts.

### 6.1 Initial position

If a list should initially open around a stable Id far inside a large history, the
first meaningful source baseline should already be centered around that logical
target.

Avoid:

```text
start at source default
→ load/render
→ discover currentRow target
→ cancel
→ deep seek
→ load/render again
```

Prefer:

```text
mount knows initial target
→ connection starts around target
→ first bounded baseline contains target
```

Example:

```text
requested target: message-850000
source query:     849900 ... 850100
first baseline:   bounded window containing message-850000
```

### 6.2 Deep reposition / seek

If a mounted list currently represents one bounded window and the developer changes
`currentRow` to an Id outside that window, this is a logical reposition operation.

Example:

```text
current window: 849900 ... 850100
new target:     message-125000
```

Expected flow:

```text
new positioning intent
→ cancel/supersede prior pending seek
→ source resolves bounded window around target
→ install a new self-contained baseline/reset
→ native adapter commits it
→ resolve target by stable Id
→ perform native viewport placement
```

### 6.3 Viewport-local demand

Demand describes the active viewport inside an already represented bounded baseline:

```text
represented: 124900 ... 125100
visible:     124982 ... 125004
overscan:    124950 ... 125040
```

The source may then extend or slide the bounded window near an edge.

Demand is **not** a command to locate an arbitrary stable Id outside the current
window.

---

## 7. Source positioning vocabulary

The source should know logical stable Ids, not visual placement.

A minimal conceptual vocabulary is:

```swift
enum UCollectionSourcePosition<Id> {
    case sourceDefault
    case around(Id)
}
```

The exact final API/name is not frozen, but the separation is.

`.sourceDefault` is source-owned policy. One source might interpret it as newest
history; another as oldest records.

`.around(id)` means:

> Produce a bounded representation that contains this stable logical Id, or report
> that the Id cannot be resolved.

The source should **not** receive `.top`, `.center`, `.bottom`, or `.nearest`.
Those are native viewport semantics owned by `UList`/its backend.

Avoid prematurely mixing:

- logical source order;
- native row order;
- visual order;
- reversed presentation;
- viewport placement.

---

## 8. Far seek is a reset baseline, not a giant diff

A far reposition from:

```text
4_900 ... 5_100
```

to:

```text
849_900 ... 850_100
```

must not be represented as a gigantic insertion/deletion sequence spanning the
logical distance.

It is a semantic discontinuity:

```text
G47  window 4_900 ... 5_100

seek

G48 RESET
     window 849_900 ... 850_100
```

The reset is a self-contained bounded baseline. It means the old native
representation is no longer the structural diff base.

Within one connection, generation should remain monotonic across the reset:

```text
G47 -> reset G48 -> G49 -> G50
```

Do not reset generation back to zero merely because logical position changed.

---

## 9. Snapshot generation and navigation intent revision are different axes

Monotonic source generation alone does not solve stale async seek completion.

Race:

```text
seek A: message-100000  ───────────────┐
                                       │ slow
seek B: message-900000  ────┐          │
                            ▼          │
                         B completes    │
                                       ▼
                                  A completes late
```

The mount therefore needs a separate navigation/positioning revision:

```text
seek A -> intentRevision 41
seek B -> intentRevision 42
```

Completion acceptance:

```text
A(revision 41) -> DROP
B(revision 42) -> ACCEPT
```

Use two layers where possible:

1. physically cancel stale async work;
2. logically reject stale completion by revision even if cancellation races or is
   unavailable.

Cancellation is an efficiency mechanism. Revision validation is correctness.

Keep the axes separate:

```text
snapshotGeneration
    = version of source state

positionIntentRevision
    = version of this mount's requested logical position
```

---

## 10. `currentRow` is stable logical position state

The intended binding value is a stable logical Id:

```swift
State<Message.Id?>
```

Never expose transient coordinates such as:

- native row number;
- `IndexPath`;
- local offset in the current bounded snapshot;
- global OFFSET-style numeric position.

After prepend/window shift, the local row number may change while the stable Id
remains the same.

---

## 11. External `currentRow` write

Suppose:

```swift
rowA = message5000
```

The mount should first inspect its **adapter-committed** representation, not merely a
newer speculative/accepted logical tail.

### Target already represented

If committed window contains the Id:

```text
committed window: 4900 ... 5100
target:           5000
```

then no source seek is required:

```text
stable Id
→ resolve committed local/native row
→ native viewport positioning
```

No database query, no reset, no source reposition.

### Target not represented

If committed window does not contain the Id:

```text
committed window: 4900 ... 5100
target:           850000
```

then:

```text
binding write
→ new navigation intent revision
→ source reposition around stable Id
→ bounded reset baseline
→ backend commits new representation
→ resolve stable Id again
→ native scroll to requested viewport placement
```

Receiving a source reset is not enough to scroll immediately. The native adapter must
first commit the representation so row lookup and geometry are valid.

This is why `acceptedTail` and `adapterCommitted` remain distinct.

---

## 12. Two-way `currentRow`

The researched direction favors two-way behavior.

External binding mutation:

```swift
row = target
```

means logical navigation.

Manual viewport movement updates the binding with the stable Id of the row associated
with a chosen viewport reference line.

This turns:

```swift
@State var currentMessage: Message.Id?
```

into useful scroll-position state that can be persisted/restored or driven by search,
jump-to-unread, history navigation, and similar product behavior.

### Reference-line semantics

For `.center`, the current row is the row intersecting/nearest the center reference
line.

For `.top`, it is the row at the top reference line.

For `.bottom`, it is the row at the bottom reference line.

Variable row heights are resolved using native geometry. Do not infer this only from
integer indexes.

---

## 13. `.nearest` is unresolved for two-way current-row semantics

Existing imperative navigation can give `.nearest` a clear meaning:

> If the row is already visible, avoid unnecessary movement; otherwise perform the
> minimum scroll needed to reveal it.

That is a **navigation command** semantic.

For two-way `currentRow`, however, `.nearest` has no stable reference line for
reverse publication.

Therefore one promising public split is:

```swift
.currentRow($row, .top)
.currentRow($row, .center)
.currentRow($row, .bottom)
```

using a dedicated current-row anchor type, while imperative navigation retains:

```swift
scrollToRow(..., position: .nearest)
```

This was not finally frozen. Revisit explicitly before implementation.

---

## 14. Recursion and intent guards

Ultra State listener propagation is synchronous. Two-way scroll state therefore needs
a recursion guard.

Without it:

```text
user scroll
→ Ultra publishes row = 105
→ State listener fires
→ treated as external navigation request
→ scrollTo 105
→ native callback
→ publish row = 105
→ ...
```

The mount must distinguish at least:

- external binding write;
- user viewport movement;
- Ultra-originated binding publication;
- source reset/reposition completion;
- viewport anchor correction;
- explicit programmatic navigation.

A simple local publication guard can suppress immediate self-echo, while
`navigationIntentRevision` owns asynchronous intent ordering.

---

## 15. Programmatic navigation owns the intent until settlement

During a programmatic navigation to target 900, native scroll callbacks may observe
intermediate rows.

Those intermediate callbacks must not overwrite:

```swift
row = 900
```

with transient values such as 200, 300, or 400 and thereby cancel the original
intent.

Programmatic navigation should own the current intent until native positioning has
settled on the target/reference line. Only then should ordinary viewport-driven
two-way publication resume.

This contract is useful even if the first implementation uses non-animated scroll,
because it prevents a later animation implementation from changing semantics.

---

## 16. `nil` behavior

The researched direction is that:

```swift
row = nil
```

does **not** secretly mean:

- scroll to top;
- scroll to bottom;
- return to source default.

Instead it means there is no explicit stable current-row target.

At initial mount:

```text
row == nil
→ use sourceDefault
```

If `nil` is assigned after mount, the promising behavior is:

```text
supersede/cancel pending explicit navigation
do not force viewport movement
keep the binding attached
```

A later user scroll may publish a stable row Id back into the binding.

This detail was not formalized into a final public contract, but the "nil is not a
hidden navigation command" principle should be preserved.

---

## 17. Target-not-found behavior is unresolved

If the developer requests an Id that no longer exists, the source must not silently
choose a neighboring row and pretend the original target was found.

The positioning operation needs a clear outcome conceptually equivalent to:

```text
FOUND
NOT_FOUND
STALE/CANCELLED
```

The exact API is unresolved.

Two possible application-facing policies remain to be decided:

- Ultra clears the binding to `nil` on definitive not-found; or
- Ultra leaves the requested Id intact and exposes/records resolution failure so
  application policy can decide.

Do not invent this behavior during implementation.

---

## 18. Public placement of `currentRow`

Two surfaces were considered.

### List-level modifier

```swift
UList {
    rows
}
.currentRow($rowA, .center)
```

This is visually attractive, but creates two architectural problems.

First, the modifier is applied after `UList.init`. If the connection starts during
initialization, the source may already have loaded `sourceDefault` before the
initial stable target is known.

Second, a list may contain multiple streamed sections, possibly using the same
`Id` type, so the list-level binding can be ambiguous.

### Descriptor/mount-scoped configuration

```swift
UList {
    rows.currentRow($rowA, .center)
}
```

This was the preferred direction when the task was frozen because:

- the initial target is known before connection start;
- the binding is statically associated with the source's exact Id type;
- two independent mounts of the same descriptor can use different bindings;
- multiple streamed sections in one list remain unambiguous;
- mount-specific configuration stays with the mount, not the shared source.

This preference is strong research guidance, but the public API is not formally
frozen. Revalidate it with the final builder design.

---

## 19. Multiple streamed sections and mounted row identity

A single `UList` may eventually contain:

```swift
UList {
    Header()

    messages.currentRow($messageRow, .center)

    Divider()

    events.currentRow($eventRow, .top)
}
```

Even if both sources use the same underlying Id type, each binding remains associated
with one stream mount.

A list can also mount the same descriptor more than once.

Therefore internal row identity must effectively include:

```text
mount identity + stable source row Id
```

not stable source Id alone.

This matters for:

- native row lookup;
- current-row publication;
- viewport anchor preservation;
- multi-section flattening;
- duplicate descriptor mounts.

The exact internal type/name is implementation detail.

---

## 20. Demand remains viewport-local

Demand is still useful and should remain part of the design.

Example:

```text
committed window: 1000 ... 1200
currentRow:       1100
visible:          1088 ... 1110
overscan:         1050 ... 1150
```

As the user approaches the edge, demand may cause the source to extend or slide the
bounded window.

But assigning:

```swift
row = message800000
```

must not be translated by Ultra into a guessed numeric range such as
`799950..<800050`.

Ultra may not know a global numeric index at all. The source owns logical lookup and
ordering.

A Duck-backed downstream source may use UUID stable Id plus an independent ordering
key/cursor.

---

## 21. Demand generation becomes stale after reset/reposition

Demand should be correlated with the represented snapshot generation.

If the source installs a reset baseline for a far seek, demand from the old generation
is no longer meaningful.

Example:

```text
G10 visible 30..<50

far seek

G11 RESET around another stable Id
```

Any `Demand(generation: G10, ...)` arriving after that point should be ignored.
After native commit of G11, the list computes new visible/overscan demand relative to
the new bounded snapshot.

This preserves the useful generation/revision idea from the earlier source-contract
research.

---

## 22. Viewport anchor policy is a different concern

A policy such as:

```swift
.viewportAnchorPolicy(.preserveFirstVisibleItem)
```

is **not**:

- currentRow;
- initial source positioning;
- source seek;
- follow-tail.

Its job is only geometry continuity across structural/native changes.

Example:

```text
before prepend:
100
101
102 ← first visible, y = 81
103

after older rows are prepended:
50
...
99
100
101
102
103
```

The anchor policy preserves stable row 102 near the same visual y when the list
structure/height/window changes.

It does not declare 102 as application navigation state.

---

## 23. New user/programmatic intent wins over old anchor correction

Anchor correction must never drag the viewport back after a newer navigation/user
intent.

A robust model is a mount-level viewport intent revision.

When an anchor is captured, record the current revision. Before applying correction:

```swift
guard capturedRevision == currentRevision else {
    dropAnchorCorrection()
}
```

Any newer:

- user scroll;
- external `currentRow` write;
- explicit programmatic scroll/navigation

invalidates the old anchor correction.

This keeps geometry preservation subordinate to explicit intent.

---

## 24. Follow-tail remains product policy

Chat-style "stay at newest message" behavior is not a source policy.

Application code may decide:

```swift
if shouldFollowTail {
    currentRow = latestMessageId
}
```

Then the ordinary current-row path determines whether the target is already
represented or requires source reposition.

The source should know only:

- bounded data;
- stable Id;
- logical positioning request;
- viewport demand.

It should not know:

- that the UI is a chat;
- whether the user wants to follow the tail;
- whether a newly inserted item should force scrolling.

---

## 25. Initial connection contract must be redesigned when reactivated

An earlier source contract shape centered on a parameterless:

```swift
makeConnection()
```

with an immediately available initial snapshot.

That is insufficient for the final feature because the correct first bounded snapshot
depends on the **mount-specific initial position**.

Two mounts of the same descriptor may need:

```text
mount A -> around message 5_000
mount B -> around message 850_000
```

Therefore the initial logical position must participate before the first meaningful
baseline is established.

The exact API may be an initial position passed to connection creation, an explicit
start operation, or another type-safe equivalent. Do not preserve the old
parameterless shape merely for compatibility with exploratory code.

---

## 26. Source-side streaming semantics

The source contract should remain latest-state oriented rather than event-journal
oriented.

The backing implementation may coalesce rapid source refreshes when a later
self-contained baseline/update supersedes earlier pending work.

For a Duck-backed downstream source, the research relied on the general fact that an
observation can behave as a latest-state async sequence rather than a durable event
log. Ultra itself must express only the source semantics it needs; it must not expose
Duck-specific types or assumptions in public API.

For large histories, the recommended downstream query strategy is bounded
keyset/cursor lookup around stable logical position, not giant OFFSET paging.

---

## 27. Native backend ownership

Do not reopen the already-proven private UIKit/AppKit native-list transaction concept
without concrete new evidence.

The important preserved boundary is:

```text
source logical state
      ↓
mount coordinator
      ↓
acceptedTail
      ↓
backend transaction
      ↓
adapterCommitted
      ↓
native geometry / row lookup / viewport placement
```

UIKit/AppKit own:

- native structural transaction timing;
- recycling/materialization;
- row geometry;
- actual viewport placement;
- commit callbacks/settlement signals.

The common source contract must not pretend those native effects happen synchronously
at the moment a logical update is accepted.

---

## 28. Exploratory P1/P2 lineage is not stable implementation authority

During research, an exploratory P1 source contract/descriptor/test candidate existed
locally and helped prove several useful ideas:

- bounded snapshots;
- stable Id rows;
- connection independence;
- generation-aware demand;
- terminal/idempotent cancellation shape.

The exploratory vocabulary included useful concepts/types such as
`UCollectionSourceRow<Item, Id>`, `UCollectionSourceTotalCount`,
`UCollectionSourceBoundary`, `UCollectionSourceExtent`, bounded
`UCollectionSourceSnapshot`, and generation/revision-aware
`UCollectionSourceDemand`. These names are not promised final API, but the semantic
roles should be re-evaluated rather than accidentally rediscovered or discarded.

However, its public descriptor/container integration was reopened before the next
implementation stage because runtime wrong-container failure and missing positioning
semantics were no longer acceptable.

The previously prepared next implementation stage was explicitly suspended and must
not be revived as implementation authority.

This stable document intentionally preserves the useful semantics while discarding
the obsolete assumption that the exploratory staged plan should simply resume.

On reactivation, treat current source/Git as truth and derive a fresh implementation
plan from this research plus current architecture.

---

## 29. Preferred design snapshot at time of freezing

The strongest researched developer-facing shape was:

```swift
@State var rowA: Message.Id?
@State var rowB: Message.Id?

let rows = UForEach(stream: source) { message in
    MessageRow(message)
}

UList {
    rows.currentRow($rowA, .center)
}

UList {
    rows.currentRow($rowB, .bottom)
}
```

For a mount with no explicit tracking:

```swift
UList {
    rows
}
```

Conceptually:

```text
initial row == nil
    → sourceDefault

initial row != nil
    → around(row)
```

Each builder occurrence creates an independent mount.

This is a preferred research direction, not yet a final public API guarantee.

---

## 30. Questions that must be closed before implementation freeze

Do not launch a new implementation wave until these are resolved against current
source and compiler behavior:

1. **Exact `UForEach(stream:)` spelling.**
   Prove the Swift type-system/name-lookup mechanism with a minimal compile probe.
2. **List-specific builder model.**
   Prove that ordinary list content and streamed descriptors can coexist while
   wrong-container use is rejected at compile time.
3. **Final `currentRow` surface.**
   Re-evaluate descriptor-scoped configuration versus any alternative that still
   preserves initial-position timing and multi-section disambiguation.
4. **Two-way anchor vocabulary.**
   Decide whether current-row anchoring exposes only top/center/bottom and leaves
   `.nearest` imperative-only.
5. **Not-found contract.**
   Decide binding behavior and/or explicit resolution outcome.
6. **Source control API.**
   Freeze connection creation/start position, post-start reposition, cancellation,
   and result correlation semantics.
7. **Reset/generation contract.**
   Confirm monotonic generation, reset meaning, stale demand rejection, and the
   separation from navigation intent revision.
8. **Multiple streamed sections.**
   Freeze mount identity, flattening rules, and stable row identity interaction with
   ordinary static/eager sections.
9. **Lifecycle timing.**
   Confirm exactly when a stream mount starts and tears down relative to `UList`
   initialization, native attachment, and fluent configuration.
10. **Backend settlement signal.**
    Confirm how common mount logic learns that UIKit/AppKit has committed a new
    representation and row geometry may be used.

---

## 31. Reactivation / implementation plan

There was no fully accepted final implementation plan when this feature was frozen.
The public architecture was deliberately reopened. The following is the researched
**reactivation plan**, not permission to execute.

### Stage 0 — Restore and revalidate

- read this frozen shard only after explicit reactivation;
- inspect current Git/status/source and relevant architecture owners;
- inspect current `ForEach`, body builders, `UList`, navigation API, and any source
  contract that may have evolved;
- ignore stale local artifacts/plans as authority;
- preserve unrelated WIP.

### Stage 1 — Tiny Swift compile probes

Before production mutation, prove:

- whether `UForEach(stream:)` can coexist source-compatibly with existing
  `UForEach` spelling;
- whether the proposed `UList` result builder can accept ordinary body items plus
  list-only stream descriptors;
- that stream descriptors fail to compile in generic containers;
- that generic constraints preserve exact `Source.Id` typing for mount-scoped
  current-row configuration.

If the preferred spelling fails, redesign the spelling only; do not collapse the
stream descriptor into eager `AnyForEach`.

### Stage 2 — Freeze the common source-positioning contract

Define and audit:

- initial source position;
- post-start reposition/deep seek;
- reset baseline semantics;
- monotonic source generation;
- navigation intent correlation/cancellation;
- not-found/cancelled outcome;
- viewport demand as a separate channel.

No native adapter integration should start until this contract is coherent.

### Stage 3 — Freeze the streamed descriptor and `UList` builder contract

Implement/review the minimal description layer:

- reusable source + renderer descriptor;
- no connection/window inside the descriptor;
- compile-time `UList`-only legality;
- each builder occurrence creates a new mount;
- ordinary eager `UForEach` remains source-compatible.

### Stage 4 — Implement mount coordinator state

Per mount, establish:

- independent connection;
- bounded accepted source tail;
- adapter-committed representation;
- demand revision/generation;
- navigation intent revision;
- stale async cancellation/rejection;
- teardown/cancellation;
- stable mounted row identity.

Keep retention bounded and avoid event-journal accumulation.

### Stage 5 — Integrate native UIKit/AppKit transaction boundary

Using the already-proven native direction:

- lower bounded baselines/deltas to native list updates;
- keep backend transaction timing backend-owned;
- publish adapter-committed state only after native commit;
- never force offscreen row materialization;
- preserve stable Id lookup across inserts/deletes/content changes.

Do not reopen the underlying native proof without concrete evidence of a contradiction.

### Stage 6 — Implement current-row navigation

After the source/mount/native baseline is stable:

- external binding write resolves committed row or triggers deep reposition;
- native viewport placement occurs only after target representation commits;
- two-way viewport publication uses stable Id and native reference-line geometry;
- recursion/self-echo guards are explicit;
- programmatic navigation owns intent until settlement;
- `nil` and not-found semantics match the frozen public contract.

### Stage 7 — Implement viewport demand and anchor interaction

- compute visible/overscan demand only for the committed generation;
- drop stale demand after reset;
- preserve first-visible (or other approved) stable anchor across structural/height
  changes;
- invalidate pending anchor correction on newer user/programmatic navigation intent;
- keep follow-tail outside the source.

### Stage 8 — Multiple sections and duplicate mounts

Cover:

- multiple streamed sections in one `UList`;
- ordinary static/eager sections mixed with streams;
- same Id type across distinct sources;
- same descriptor mounted twice;
- independent bindings/windows/connections;
- correct flattened native row mapping.

### Stage 9 — Focused validation and independent audit

At minimum, test:

- compile-time wrong-container rejection;
- existing eager `UForEach` source compatibility;
- initial mount around non-default stable Id;
- two independent mounts at distant stable Ids;
- deep seek and reset baseline;
- stale seek cancellation/revision race;
- stale demand after reset;
- represented-target fast path without source seek;
- two-way current-row recursion guard;
- nil behavior;
- target-not-found behavior;
- anchor correction vs newer intent;
- multiple streamed sections;
- bounded retention/no event journal;
- UIKit/AppKit native commit timing;
- offscreen rows remain lazily materialized.

Run the normal plan/audit/implementation workflow only after the design gates above are
accepted.

---

## 32. Non-goals / forbidden shortcuts

When this task is reactivated, do **not**:

- make streamed rows eager to reuse `AnyForEach`;
- claim a bounded snapshot is the entire logical collection;
- make wrong-container use a runtime-only `preconditionFailure`;
- share one connection/window between separate list mounts;
- use numeric row index as logical identity;
- conflate deep seek with viewport range demand;
- pass `.center`/`.bottom` viewport concepts into the source layer;
- model far seek as a giant structural diff;
- rely on cancellation without a logical stale-intent revision check;
- use `acceptedTail` as though native commit were already complete;
- conflate `currentRow` with viewport anchor preservation;
- put follow-tail policy into the source;
- force offscreen row materialization;
- introduce an Ultra dependency on Duck;
- revive old transient implementation prompts without fresh plan/audit;
- implement before the unresolved public/type-system gates are closed.

---

## 33. Compact mental model

```text
UForEach(stream:)
    =
reusable lazy row description
NOT collection contents
NOT connection
NOT mount
NOT eager AnyForEach
NOT generic BodyBuilder item


UList descriptor occurrence
    =
independent stream mount


mount
    =
connection
+ bounded source window
+ acceptedTail
+ adapterCommitted
+ navigation intent
+ viewport demand
+ currentRow
+ viewport anchor


currentRow
    =
stable logical position / navigation state


deep reposition
    =
stable-Id source lookup
+ bounded reset baseline


Demand
    =
viewport-local loading pressure
inside the current committed generation


viewportAnchorPolicy
    =
geometry preservation across mutations


follow-tail
    =
application/product policy
```

That separation is the central result of the research. Preserve it even if the final
public spelling changes when the feature is eventually reactivated.
