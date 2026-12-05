# Frozen Tasks

Durable cold storage for researched Ultra work that is intentionally **not active**.

This file is a lazy router, not startup context. Do not load it during ordinary
development unless the maintainer explicitly asks about deferred/frozen work or a
current task intentionally reactivates one of the entries below. When a frozen task
is reactivated, load only the linked shard for that task, then revalidate its facts
against current Git/source/stable architecture before planning implementation.

A frozen task records durable research and continuation guidance. It is **not**
implementation authorization, does not reserve roadmap priority, and does not
override current architecture owners.

## FT-001 — Streamed `UForEach` + bounded `UList` source positioning

- **Status:** FROZEN / RESEARCHED / NOT IMPLEMENTATION-AUTHORIZED.
- **Purpose:** preserve the researched design for a developer-facing
  `UForEach(stream: source)` that can feed native virtualized `UList` mounts from
  bounded windows, support independent per-mount deep positioning by stable Id, and
  expose a two-way logical `currentRow` without conflating source seek, viewport
  demand, geometry anchoring, or product follow-tail policy.
- **Key preserved direction:** the streamed descriptor is reusable description, not
  eager collection contents; each `UList` occurrence owns an independent source
  connection/window/navigation state; far seek installs a bounded reset baseline;
  `currentRow` carries a stable logical Id; viewport-local demand remains separate;
  anchor preservation is geometry continuity only.
- **Important unresolved design gates:** exact Swift spelling/type-system proof for
  source-compatible `UForEach(stream:)`; final public placement of `currentRow`;
  whether `.nearest` belongs in two-way current-row semantics; definitive
  target-not-found behavior; final source positioning/control API.
- **Do not:** revive the superseded runtime-`preconditionFailure` descriptor shape,
  treat this entry as permission to implement, or make Ultra depend on
  SwiftStream/Duck.
- **Detailed research and reactivation plan:**
  [`.agent/frozen-tasks/UFOREACH_STREAM.md`](frozen-tasks/UFOREACH_STREAM.md).
