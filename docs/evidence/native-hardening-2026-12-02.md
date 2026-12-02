# macOS 27 hardening — 2026-12-02

Branch `improve/macos27-hardening`. Plan:
[2026-12-02-macos-27-hardening](../superpowers/plans/2026-12-02-macos-27-hardening.md).
Each section is limited to the build and conditions it names.

## Baseline on macOS 27.2.1 (26B131)

Build: commit `e7f9fcf` (0.2.0 source plus plan documents), release build with the
local development signing identity. One built-in display, Apple silicon.

- `bash scripts/test.sh`: 19 PASS lines. `bash scripts/build.sh`: release build and
  strict signature verification passed.
- Saved selection: 6 IDs (Docker Desktop, Tailscale, 카카오톡, donts3p, Telegram,
  HoldImg). 카카오톡 and Telegram were not running. No recovery journal before launch.
- Launch with `--trace`: startup scan found 13 items. The trace reported
  `native visibility folded` for the 4 running selected bundles. A MenuBarAgent
  snapshot showed none of the 4, one Fold Menu slot and PortManager retained, and
  the recovery journal existed.
- `scripts/verify-native-visibility.swift`: Docker Desktop (popup 11547) and donts3p
  (popup 11549) each opened a real menu, closed with Escape and hid again.
- `scripts/verify-native-lifecycle.py`: 7 PASS lines across 3 unrelated icon
  add/remove cycles; 4 hidden, 1 folder, PortManager retained, same journal owner.
- Normal quit: process exited, all 4 bundles visible again, journal removed,
  selection still 6 IDs.

The 27.2 behavior recorded in 0.2.0 is unchanged on 27.2.1 for this scope. Sleep,
lock and display reconnection were not exercised.

## main.swift split

`main.swift` (1,582 lines) moved by type into `MenuBarEnvironment.swift`,
`MenuStore.swift`, `FolderViews.swift`, `AppDelegate.swift`; `main.swift` keeps
only command-line dispatch (34 lines). A sorted line diff against the previous file
showed only imports, the six OS checks now reading one `usesNativeVisibility`
constant, and `isInMenuBarStrip` reusing `activeDisplayBounds()`.

19 PASS lines; signed release build passed with the same warnings as before.
Live: 4 bundles hidden on launch, Tailscale (popup 11554) opened, closed with Escape
and hid again; normal quit restored all 4 and removed the journal.
