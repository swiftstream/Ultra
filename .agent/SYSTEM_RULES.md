# System Rules

Non-negotiable operational and engineering rules for Ultra agent work.

1. Architecture is frozen by default. Contract-changing architecture work requires explicit maintainer approval.
2. Use the `PLAN -> IMPLEMENT -> AUDIT` development cycle; commit and push are separate explicit Git gates.
3. Preserve fluent `Self` chain semantics. Every Ultra-owned fluent/configuration method declared as `func ... -> Self` MUST carry `@discardableResult` at every Ultra-owned declaration layer where that signature appears, including protocol requirements, underscored/internal companion protocols, protocol extensions/default implementations, and concrete/conforming implementations.
4. Keep state/listener mutations explicit and auditable.
5. Keep extension behavior domain-scoped and composable.
6. Do not introduce hidden runtime lifecycle side effects.
7. Keep native platform/backend boundaries explicit through compile-time source/package selection and scoped conditionals. Current UIKit/AppKit mappings remain explicit; accepted Linux/Windows backend topology follows `architecture/NATIVE_BACKENDS.md` and must not rely on runtime toolkit guessing.
8. Existing Ultra engineering approaches, fluent API conventions, state/listener patterns, composition rules, and platform mappings are the primary implementation evidence for new work. Inspect and reuse analogous existing classes before designing anything new.
9. New native-backed functionality is implemented in at least two explicit stages when applicable: first, a simple declarative wrapper over the real host-native API/object; second, Ultra-specific conveniences built according to patterns already used by comparable Ultra classes. For GTK/Qt/WinUI work, owned generated/mechanical bindings remain backend-private under `architecture/NATIVE_BACKENDS.md`.
10. A new engineering approach, internal coordination model, lifecycle mechanism, or abstraction pattern may be introduced only after a written proposal is reviewed and explicitly approved by the library author.
11. Hidden workarounds, compensating layout engines, and behavior-specific hacks are forbidden. Edge cases should be handled through clean, optional, composable public declarative APIs when caller customization is the correct boundary.
12. Prefer the real host toolkit's native layout, sizing, scrolling, animation, diffing/model-view, reuse, input, and lifecycle behavior as the implementation substrate. Ultra conveniences extend that substrate rather than replacing it; current Apple behavior uses UIKit/AppKit and accepted GTK/Qt/WinUI work follows `architecture/NATIVE_BACKENDS.md`.
13. Synchronize only affected durable documentation before closing a task; do not touch unrelated docs by checklist habit.
14. Preserve unrelated staged, unstaged, and untracked user work. Follow `COMMIT_RULES.md` for every Git mutation.
15. Ultra push remains locked until the repository's current audit/migration prerequisites are satisfied and the maintainer explicitly authorizes push.
16. Documentation-only tasks must not edit Swift production/test/package/project source unless the maintainer explicitly expands scope.
17. `.artifacts/**` is disposable Git-ignored working memory. It may be created/updated during work but must not be staged or committed.
18. For non-trivial iterative LLM-assisted work, follow `DEVELOPMENT_ORCHESTRATION.md` and `ARTIFACTS_WORKFLOW.md`; large/cognitively dense implementation or correction work is decomposed into numbered surgical tasks rather than one giant executor prompt. **Any local prompt that creates disposable build/temp output — including an otherwise trivial probe — must obey the Mandatory End-of-Prompt Build / Temp Cleanup contract in `ARTIFACTS_WORKFLOW.md` before declaring completion.**
19. Executor reports, green tests, builds, and rendered checks are evidence, not architecture proof. Independently inspect actual source/diff/Git and relevant architecture owners before acceptance.
20. `PUBLIC_CONTENT_IDEAS.md` and its shards are lazy communication context, not normal development context. Open them only after a positive capture check or for explicit public-content work.
