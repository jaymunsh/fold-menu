# macOS 27 native visibility repair

Goal: keep a normal, right-aligned folder status item with no forced overflow or reserved blank width. Preserve macOS 26 behavior and the existing selected IDs.

Evidence: changing the system per-app menu-bar switches hides only the selected four bundles and preserves PortManager. After refreshing a stale MenuBarAgent once, restoring the switches updates the live bar without another restart. This replaces the failed width-reservation design; it does not adjust overlay positions.

Implementation:
- [x] Test a strict trackedApplications codec: change only known target switches; preserve unrelated rows/keys; reject malformed or duplicate target rows.
- [x] Implement a serialized visibility session. Persist originals before hiding, restore latest data on error/quit/startup, and use a parent-exit helper to recover after a crash. Scope recovery to the owning session so a previous helper cannot undo a new session.
- [x] Replace macOS 27's widened status item and overlay with the existing normal folder. Cache selected items while hidden; reveal only the chosen app, reacquire its AX element, open its menu, and hide it after dismissal. Editing and quitting restore original switches first.
- [x] Verify actual bar snapshots before accepting hidden state, including all unselected slots and normal folder width. Fail open if the preferences are inaccessible or changes do not take effect. Do not automatically restart system processes in the shipped app.
- [x] Build and test; inspect a menu-bar-only screenshot for no forced arrow/blank width; use all four menus; verify PortManager and system controls; verify edit, quit, relaunch and parent-exit recovery.

No claim of completion until actual screen and interaction checks pass. Files: MenuBarVisibilityPreferences.swift, MenuBarVisibilitySession.swift, HostedMenuSnapshot.swift, main.swift, tests and verification documentation. Remove the obsolete HostedOverflowPolicy and its overlay path after the replacement passes.

Result and actual scope: `docs/evidence/native-visibility-2026-10-27.md`. Added a user-selected-file bookmark path instead of requiring broad disk access. Verified in normal app launches on the current two-display setup. Independent review unavailable (service usage limit); author review and physical checks recorded in evidence.
