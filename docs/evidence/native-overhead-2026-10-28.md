# Native hiding overhead — 2026-10-28

## Changes and operation counts

The 250 ms anchor timer is now absent on macOS 27 while settings are closed.
It starts for pending/visible settings and stops when they close; macOS 26 retains
its overlay timer. This removes 240 scheduled callbacks per idle minute, not the
five-second native visibility health check.

A repeated hide in an existing session no longer reads settings twice before
writing. An unchanged ordinary hide uses one fresh read and no write. Explicit
menu opening, forced repair and restoration still write even equal values so
MenuBarAgent is notified. Every actual write retains post-write verification.
The first hide still validates and journals originals before changing settings.

| Operation | Previous reads / writes | Current reads / writes |
| --- | --- | --- |
| Existing-session hide, changed value | 3 / 1 | 2 / 1 |
| Existing-session hide, unchanged value | 3 / 1 | 1 / 0 |
| Forced visible-state repair | 3 / 1 | 2 / 1 |
| First hide | 3 / 1 | 3 / 1 |
| Explicit reveal or restoration | 2 / 1 | 2 / 1 |

Counts assume the first verification read succeeds. The retry budget is unchanged.
No CPU percentage, latency percentage or battery-life improvement is claimed.

## Verification

- Before implementation, the regression assertion failed on an unnecessary write
  to already-hidden preferences.
- All 19 groups in `scripts/test.sh` passed, including fresh-read counts, unchanged
  journal ownership, forced repair, explicit restoration, ignored writes and external edits.
- Release build and strict signing verification passed. Existing legacy image
  capture deprecation warning remains.
- Final LaunchServices build with `--trace`: idle startup had no anchor timer start.
  Settings open/close logged start/stop at 05:19:53/55 UTC; reopening and closing
  logged start/stop at 05:19:56/57 UTC. Both windows were operated via AX controls.
- User's current five-item folder selection was preserved (including HoldImg).

Physical sleep/lock testing and macOS 26 hardware validation remain outside this
change's verified scope. No additional permissions or background timers were added.

Final live regression: donts3p (3441), Telegram (3443), 카카오톡 (3445), Kiro CLI
(3447) each opened a real popup, dismissed and hid again. Three unrelated icon
add/remove cycles retained all five managed items hidden, both folders,
PortManager, and the same recovery journal owner.
