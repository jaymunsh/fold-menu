# Native hiding lifecycle repair — 2026-10-28

## Reproduced cause

Normal LaunchServices app on macOS 27.2 (26B123), two displays, four selected applications.
Before the fix, restarting Fold Menu hid all four. Adding a temporary unrelated
NSStatusItem caused all four to reappear within seven seconds. The previous
`validate()` compared all live PID/slot counts against the initial folding snapshot,
then called `restoreLayout(editing: false, refold: false)` for any difference.
Ordinary app launches/exits therefore permanently unfolded the folder.

A second confirmed code path restored switches immediately when AX was unavailable,
and wake/display handling restored first, waited only four seconds for visible
items, then failed open permanently. The historical error matches this path;
the exact OS event that produced the user's overnight failure remains unknown.

## Fix

- Separate initial write verification from ongoing maintenance.
- Unknown/empty/menu-bar-transition samples wait without touching settings.
- Unrelated apps and display-count changes do not undo hiding.
- Visible managed apps trigger reapplication of the same hiding session.
- Resolve managed PIDs from running bundle identifiers rather than stale AX objects.
- Capture the current unrelated-item baseline for a new menu interaction.
- Wake/display callbacks validate without first restoring every switch.
- Explicit editing and quitting still restore the saved settings.

## Evidence

- Regression assertion failed before the policy change: `Launching another menu-bar app must not unfold selected apps`.
- `bash scripts/test.sh`: all 19 groups passed, including launch/exit, missing AX,
  empty snapshots, screen-count changes and changed managed PIDs in policy tests.
- `bash scripts/build.sh`: release build and strict signature verification passed.
  Existing `CGWindowListCreateImage` deprecation warning remains in the older capture path.
- `python3 scripts/verify-native-lifecycle.py`: unrelated native status icon added
  and removed three times across five-second validation ticks; four targets stayed
  hidden on both menu bars, both folders and PortManager stayed present, and the
  original recovery journal owner remained unchanged. The probe itself is verified
  as present/absent so an invisible probe cannot produce a false pass.
- `scripts/verify-native-visibility.swift` passed actual popup open/dismiss/re-hide
  for donts3p (3289), Telegram (3291), 카카오톡 (3293), Kiro CLI (3295).
- Temporarily set only the managed donts3p `isAllowed` switch to true; observed its
  real menu-bar slot, then automatic false/slot disappearance without a new journal.
  Cleanup was scoped to that same switch.
- Screenshot `native-lifecycle-2026-10-28.png` shows the normal folder adjacent to
  HoldImg and Stats without a system overflow arrow or reserved blank region.

## Limits

Actual lock/unlock, overnight sleep, and physical display reconnection were not
performed in this session. Missing AX and changing display counts are covered by
policy tests, not presented as physical-device verification. This fixes the
reproduced lifecycle bug; it is not proof of every macOS 27 transition.
