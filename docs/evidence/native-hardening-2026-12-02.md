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

## Partial recovery when a settings row or helper link disappears

The journal now records each hidden bundle's owning settings row (`rowOwners`).
Restoration reads the latest settings once and restores each journaled switch
directly, through its recorded owning row if only the helper link vanished, or
skips it if neither exists. The journal is then removed and the user is told how
many items to re-enable in System Settings. Unreadable settings still fail and keep
the journal. A 0.2.0 journal without `rowOwners` decodes and restores as before.

Unit tests (19 PASS lines): vanished row skipped while the remaining switch and a
concurrent user edit are kept; Docker restored through `com.docker.docker` after its
helper link vanished; all rows vanished → no write, journal removed; legacy journal
decodes. Restoration still reads settings twice (one read is now shared with the write).

Live (single display): the new journal recorded
`com.electron.dockerdesktop → com.docker.docker` and identity owners for the other
three. HoldImg (popup 11577) opened, closed and hid again; lifecycle script 7 PASS;
normal quit restored all 4 and removed the journal. The OS removing a row while
hidden was not reproduced; that path is covered by unit tests only.

## Skipping items that cannot be folded

Folding now judges each selected item. An item is skipped when hiding its
application would not hide exactly that one item (unreadable PID, no menu-bar slot,
two selected items from one app, an app exposing more than one item, or more than
one host per display), or when its system switch is missing or already off. The
rest are hidden. Skipped items stay selected and visible, are dimmed and disabled in
the folder panel, and the fold message gives their count. Switches that were off
are never journaled, so recovery cannot turn them on. If nothing can be folded,
no setting is written and no journal is created.

Unit tests (19 PASS lines): `foldable` cases above; session hides only the switch
that was on, journals only it, rejects revealing a skipped bundle without writing,
leaves the user-disabled switch off after restore, and writes nothing when no
bundle is foldable.

Live (single display): normal fold of the same 4 bundles (`skipped=[]`), Docker
Desktop (popup 11599) opened and hid again, lifecycle 7 PASS, quit restored all 4.

A live skip was attempted with a temporary two-item probe app added to a backed-up
copy of the selection. The menu bar was full: once Fold Menu's icon was added, both
probe items moved into the system overflow and left the accessibility scan. The
existing rule that a running selected app missing from the scan holds the whole
fold (deliberately unchanged in this work) then applied, so the skip path was not
reached live. The selection was restored from the backup (6 IDs) afterwards. The
probe may remain listed under System Settings → Menu Bar.

Remaining limitation: a selected app that is running but absent from the scan,
for example because it overflowed or the user turned its switch off, still stops
the whole fold.

## Measured macOS 27 menu path and idle cost

Instrumentation: under `--trace` every diagnostics stage prints `stage <name> <ms>`;
the macOS 27 menu path records `native.revealed`, `native.resolved`,
`native.rehidden`, `native.verified` around the existing `menu.*` stages, and
saves the same bounded failure report as the macOS 26 path. The five-second
health check traces the MenuBarAgent snapshot time.

Conditions: one built-in display, 4 managed bundles folded; power source not
recorded. 15 runs = Docker Desktop, donts3p, Tailscale × 5, driven by
`scripts/verify-native-visibility.swift` (real popup, Escape). All 15 passed.

| Interval | Median | Min–max |
| --- | --- | --- |
| begin → revealed (settings write + verify) | 166 ms | 97–269 |
| revealed → resolved (fresh AX element) | 24 ms | 6–38 |
| resolved → press requested | 205 ms | 203–209 |
| press → popup observed (200 ms polling) | 217 ms | 206–223 |
| popup → dismissed (tool waits 600 ms, then Escape) | 1,075 ms | 1,044–1,291 |
| dismissed → re-hide written | 224 ms | 163–289 |
| re-hide written → hidden verified (2 consecutive samples) | 937 ms | 922–949 |

- `L_open` (begin → resolved): 190 ms median.
- `defaults export` of the Control Center domain: 6.9 ms median (10 runs, 6.5–8.0).
  Three calls ≈ 21 ms.
- Health-check snapshot: 9 ms median, 13 ms max (19 samples).
- Idle CPU while folded: 0.213% mean over 30 two-second `top` samples (max 1.0%),
  memory 21M.

Decision (rules fixed in the plan before measuring): idle CPU is below 1.0%, so
the five-second check stays. 3 × `defaults` ≈ 21 ms is below both 30% of `L_open`
(57 ms) and 60 ms, so moving settings I/O in-process is not proposed. No
optimization code was changed. The largest visible intervals are the ~205 ms before
the press is requested and the ~0.9 s MenuBarAgent takes to remove the icon after
the menu closes; neither was investigated in this work.

## Final regression

19 PASS lines, signed release build, `git diff --check` clean. Live: 4 bundles hidden
on launch; donts3p and HoldImg opened, closed and hid again; lifecycle 7 PASS; still
hidden after 60 s idle; normal quit restored all 4 and removed the journal; saved
selection unchanged (the same 6 IDs as the baseline).

## Granting the settings file: retry and re-grant while folded

Code: startup's "recover previous session, then scan" is one function, also called
after the user grants the settings file. A session's own journal is not a previous
session. After the final review, the follow-up scan is skipped while folded, because
some apps stop publishing their accessibility items while hidden and a rescan could
drop them from the folder.

Live, with the user operating the file chooser:

- Re-grant while folded: 4 bundles stayed hidden, the journal stayed, no second
  startup scan ran, no error was shown, and Tailscale still opened from the panel and
  hid again. The 4 hidden apps still appeared in an accessibility scan while folded
  on this machine, so the dropped-item failure the guard prevents was not observed.
- Denied recovery: watchdog and app were force-killed (journal kept, 4 hidden), the
  bookmark was deleted and the app relaunched. Settings were still readable without
  the bookmark on this Mac, so startup recovery succeeded at once and folding resumed
  under a new journal owner. The denied-then-granted path was therefore **not
  reproduced**; it is covered by the unit test only. The saved preferences, including
  the bookmark, were restored from a backup afterwards.

## Post-release report: selection with Orca, Claude and ChatGPT (Codex)

User report after 0.2.1: folding did not work. The selection had been changed to
7 items (Orca, Claude and Codex added). `native-visibility-failure.txt` recorded
"macOS가 숨김 설정을 반영하지 않아 항목을 다시 펼쳤습니다." A traced relaunch
sampled every second: 6 items disappeared, Orca stayed visible, and the fold
failed open after the 4 s verification window.

Cause 1: Orca's Control Center row listed a single `menuItemLocations` entry, the
bare `foldmenu-lifecycle-…/helper` binary started by `verify-native-lifecycle.py`
from a terminal running inside Orca. Turning Orca's switch off controls that
location, not Orca's item. Rows of locally built ad-hoc signed apps (PortManager,
Fold Menu, Codex Computer Use) also list only `adhocBinary` locations, but those
point into their own `.app/Contents/MacOS/`. Fix: a row whose locations are all bare
executables outside an app bundle is not the owner's switch, so the owner is skipped
and the rest fold. Unit tests cover both shapes, and on the real settings Orca now
has no switch while PortManager and Fold Menu keep theirs.

Cause 2: Claude's status item opens a transient full-screen window at layer 1000,
not a layer-101 menu. The macOS 27 menu wait now accepts new owner windows up to
layer 1000 (screen-saver level); macOS 26 keeps the 1–101 rule. Codex's panel label
is "ChatGPT" (its AX description); an earlier failed check used the wrong label.

Live after both fixes: 6 folded with `skipped=["com.stablyai.orca:0"]`; Claude,
ChatGPT and Docker Desktop each opened, closed and hid again; the rewritten lifecycle
script passed 7 lines with 6 hidden. Its probe now runs as its own app bundle and
got its own settings row; Orca's existing row still lists the old helper.

Unchanged: a failure to open one app's menu still restores every managed switch
(0.2.0 fail-open design).

Follow-up the same day: Orca's polluted row was repaired by hand (settings backed up
first) to list `{bundle: com.stablyai.orca}`, like other apps' rows. MenuBarAgent kept
using the old location until it was restarted (`killall MenuBarAgent`, with the user's
approval). After that Orca folded, and its menu opened from the panel and hid again.
Claude, Codex and Docker Desktop were found not running during this check; no crash
report or Fold Menu action explains their exit.
