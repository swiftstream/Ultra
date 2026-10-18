# Ultra Product Identity

Stable authority for product, package, module, target, trait, and backend naming.

## Canonical Identity

- Repository/package/framework brand: `Ultra`.
- Canonical public Swift library/module imported by application code: `Ultra`.
- The public `U*` API prefix means **Ultra**.
- Do not create or document a separate public Swift module named `UIKitUltra`; that spelling is historical identity only.
- Framework prose uses `Ultra`; Swift import/module examples use `Ultra` / `Ultra*`.

Golden developer-experience rule:

> If you know UIKit then you already know everything in Ultra.

## Repository and Workspace Identity

Canonical GitHub organization:

`https://github.com/swiftstream`

Canonical Ultra repository:

`https://github.com/swiftstream/Ultra`

Canonical local workspace root:

`/Users/imike/Development/SwiftStream`

Canonical local Ultra path:

`/Users/imike/Development/SwiftStream/Ultra`

SwiftStream-owned `Ultra*` sibling repositories live beside Ultra under this workspace when checked out locally. Current local Ultra-family siblings include:

```text
/Users/imike/Development/SwiftStream/Ultra
/Users/imike/Development/SwiftStream/UltraGTK
/Users/imike/Development/SwiftStream/UltraDemoApp
```

Canonical GitHub backend repository identities currently include:

| Repository | Public Swift backend/module identity |
|---|---|
| `swiftstream/UltraGTK` | `UltraGTK` |
| `swiftstream/UltraQt` | `UltraQt` |
| `swiftstream/UltraWinUI` | `UltraWin` |
| `swiftstream/UltraAndroid` | `UltraAndroid` |
| `swiftstream/UltraTUI` | `UltraTUI` |

Repository identity and public Swift module identity are not required to be textually identical. In particular, `UltraWinUI` is the intentional repository name, while Ultra's public backend/module naming remains `UltraWin`. The Android repository identity is `UltraAndroid`.

Do not introduce new active references to the retired workspace root `/Users/imike/Development/UIKitUltra`. Historical/frozen evidence keeps historical paths verbatim.

## SwiftPM Naming

Current common/runtime identity direction:

```text
Ultra
UltraCore
UltraQtRuntime
UltraWinRuntime
```

Accepted GTK production foundation identity is external and singular:

```text
repository/package/product/module/import = UltraGTK
```

Explicit backend public/direct modules:

```text
UltraGTK
UltraQt
UltraWin
UltraAndroid
UltraTUI
```

The pre-H3 `UltraGTKRuntime` / `UltraGTKCore` names are historical
source/evidence identities only. H3 Wave C removed their selected production
closure; active GTK production identity is the external singular `UltraGTK`.

Linux selection traits:

```text
UltraGTK
UltraQt
```

Compile-time defines owned by the package use the `ULTRA_` prefix, for example:

```text
ULTRA_GTK_BACKEND
ULTRA_QT_BACKEND
ULTRA_GTK_TESTS
```

GTK native boundary identities:

```text
CUltraGTK
UltraGTKBridge
ultra_gtk_*
UltraGTK*
ULTRA_GTK_*
```

## Backend Naming

Direct backend wrapper prefixes remain top-level and backend-specific:

```text
GTK*
Qt*
Win*
Android*
TUI*
```

Rare direct backend escapes use:

```text
.gtk
.qt
.win
.android
.tui
```

Windows public Ultra naming uses `Win`, not `WinUI`. The underlying native Windows toolkit remains Microsoft WinUI 3 / Windows App SDK and should be named accurately in implementation documentation and evidence.

## Compatibility and Historical Evidence

- The retired repository/framework brand `UIKitUltra`, legacy `UIKitPlus*`, and intermediate `UIKitUltra*` Swift module spellings are migration history, not final identity.
- Historical/frozen evidence, accepted reports, commit messages, hashes, and provenance snapshots must not be mechanically rewritten.
- Stable compatibility identifiers such as persisted string keys remain unchanged unless a dedicated compatibility migration explicitly authorizes changing them.
- Real historical/external URLs remain unchanged until their destination actually changes.

## Ownership Boundary

This file owns naming identity only. Backend architecture, support claims, inheritance/native authority, dependency isolation, and explicit-overlay behavior remain owned by `architecture/NATIVE_BACKENDS.md`.
