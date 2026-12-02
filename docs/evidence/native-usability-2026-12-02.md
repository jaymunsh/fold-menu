# macOS 27 usability (0.3.0) — 2026-12-02

Plan: [2026-12-02-macos-27-usability](../superpowers/plans/2026-12-02-macos-27-usability.md).
macOS 27.2.1 (26B131), one built-in display, Apple silicon. The earlier same-day
fixes (Orca settings row, Claude layer-1000 popup) are recorded in
[native-hardening-2026-12-02](native-hardening-2026-12-02.md#post-release-report-selection-with-orca-claude-and-chatgpt-codex).

## Design in one paragraph

`MenuBarVisibilitySession.manage(_:)` moves the managed set to a requested set:
added bundles must currently be on and are journaled before their switch changes;
removed bundles return to their recorded value; an empty set ends the session.
`NativeVisibilityPolicy.plan` computes the difference between the selection and the
managed set from the visible apps. `NativeMenuBarController.reconcile()` applies it
and is called at startup, by "다시 접기", by checklist changes and by the 5-second
check in both folded and unfolded states. Apps macOS does not hide are released one
by one and not retried until they relaunch or are re-checked. After a fail-open the
5-second check pauses until the user acts. A failed menu re-hides the managed set.

## Automated checks

`bash scripts/test.sh`: 19 PASS lines. New assertions cover `manage` (start with
switches that are on, journal before hiding an added bundle, remove only the released
bundle, never enable a user-disabled switch, empty set removes the journal, another
session's journal is refused) and `plan` (add/remove, multiple items, PID-scoped
blocking, managed and unselected apps untouched). The relaxed `hidden()` rule was
shown to fail under the old exact-count rule. `Candidate`/`foldable` were replaced.

## Live checks

A no-op probe app (`dev.leneu.foldmenu.probeone`, one icon, no menu) stood in for a
late app and a failing menu; the user's saved preferences were backed up and restored.

- Startup folded Orca, HoldImg, Tailscale and donts3p (Claude, Codex and Docker were
  not running).
- Probe launched after the fold: visible at +2 s, folded by +11 s, nothing else changed.
- Pressing the probe in the panel: no menu, "kept folded after menu failure", all
  icons stayed hidden; Tailscale's menu then opened and hid again.
- Selection = probe only, started with it not running: no journal; after launching
  it, folded within one check.
- Checklist (settings opened via AX): 7 selected rows plus PortManager; Control
  Center / Spotlight extras filtered; PortManager listed by app name, not its live
  title "11". Unchecking HoldImg showed only HoldImg; checking PortManager hid only
  PortManager (ad-hoc signed bundle); unchecking PortManager then re-checking HoldImg
  in quick succession applied both in order. Unchecking every app removed the journal
  and showed all; re-checking folded again.
- Not-running apps drop out of the list once unchecked (by design; see CHANGELOG).

## Final review fixes

Independent review: Critical 0, Important 4.

1. A first fold where no requested app had a usable switch threw and failed open.
   `manage` now returns an empty set; the controller blocks those apps. Unit test RED
   (`alreadyDisabled`) → GREEN.
2. "대기 취소" during a menu wait unfolded everything: the cancelled task could not
   write settings. Live RED ("작업을 취소하고 항목을 펼쳤습니다", journal removed) →
   GREEN after moving the re-hide into a fresh task ("kept folded after menu failure",
   journal kept, all icons hidden).
3. A held row that macOS rewrites to list only a bare executable was skipped by
   restoration and the journal deleted while the switch stayed off. Restoration and
   write verification now accept every row; only the choice of what to hide uses the
   stricter rule. Unit test RED → GREEN.
4. Blocked apps were recorded by the first process with the bundle ID rather than the
   slot owner; now the slot PID is used (no unit test; needs a multi-process app).

The remaining minor findings are listed in the release notes' limits or left for later.

## Final regression

19 PASS lines; signed release build. With the user's 7-app selection (Claude, Codex
and Docker not running): fold of the 4 running apps; Tailscale, Orca and donts3p
menus opened, closed and hid again; lifecycle script 7 PASS; still hidden after 60 s;
normal quit restored all 4 and removed the journal; no fail-open in the trace.
