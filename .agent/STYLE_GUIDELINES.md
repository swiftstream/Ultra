# Style Guidelines

## Documentation Style

- Use strict, architecture-oriented English.
- Prefer concrete framework artifacts over abstract language.
- Avoid simulation/game terminology.
- Avoid claiming guarantees the UIKit/AppKit event loop cannot provide.

## Contract Writing Style

- State invariants as testable statements.
- Separate invariant vs recommendation.
- Label forbidden patterns explicitly.
- Keep integration rules explicit when extension rules are not applicable.

## Repository Terminology

Use canonical Ultra terms:
- `DeclarativeProtocol`
- `State` / `InnerState`
- `PreConstraint`
- `ForEach`
- `movedToSuperview`
- `AnyDeclarativeProtocol`

## Identifier Initialism Style

- Ultra-owned Swift identifiers and newly written Ultra terminology MUST spell
  the identity initialism as `Id` / `Ids`, never `ID` / `IDs`.
- This applies everywhere in Ultra-owned API and implementation names: generic parameters,
  associated types, typealiases, properties, parameters, locals, enum labels, test helpers,
  and examples.
- Required examples: `Id`, `Item.Id`, `IdKey`, `tabId`, `tabIds`,
  `groupId`, `windowId`, `selectedTabId`, `activeWindowId`.
- Forbidden examples: `ID`, `Item.ID`, `IDKey`, `tabID`, `tabIDs`,
  `groupID`, `windowID`, `selectedTabID`.
- External SDK/API symbols keep their upstream spelling when Ultra does not own the symbol
  (for example a platform type or method whose declared name contains `ID`).
- Architecture-label phrases such as "architecture IDs" may retain their established
  governance spelling; they are labels, not application/code identity vocabulary.
- Immutable historical evidence may retain its original spelling; do not rewrite frozen
  artifacts merely to modernize style.


## Fluent Self-Returning Methods

- Every Ultra-owned fluent/configuration method whose declared return type is
  `Self` MUST be annotated `@discardableResult`.
- This rule applies consistently at every declaration layer, not only at the
  concrete implementation:
  - public protocol requirements;
  - internal/package companion protocol requirements, including underscored
    protocols;
  - protocol-extension default implementations;
  - conforming-type extensions and concrete overrides/implementations.
- Do not rely on only one layer carrying the attribute. If both a protocol
  requirement and its default implementation declare `func ... -> Self`, both
  declarations carry `@discardableResult`.
- The purpose is part of Ultra's fluent API contract: callers may either chain
  the returned `Self` or intentionally ignore it without receiving an
  unused-result warning.
- Canonical pattern:

  ```swift
  public protocol TextAligmentable {
      @discardableResult
      func alignment(_ alignment: NSTextAlignment) -> Self
  }

  extension TextAligmentable {
      @discardableResult
      public func alignment(_ alignment: NSTextAlignment) -> Self {
          // mutate/configure
          return self
      }
  }
  ```
- A method that does not return `Self` is outside this rule merely because it
  lives in the same protocol (for example an internal `_set...` mutator that
  returns `Void`).

## Change Hygiene

- Keep docs additive and coherent.
- Update indexes when adding/removing docs.
- Keep skills and templates synchronized with architecture contracts.
