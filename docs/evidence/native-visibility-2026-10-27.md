# macOS 27 — native visibility repair

## Result

The macOS 27 backend no longer grows the folder into a spacer or draws an overlay on the system overflow arrow. It changes the existing per-app menu-bar switches for the selected apps and keeps a native, normal-sized folder. The actual menu bar has no forced `«` or large reserved blank region.

Verified on macOS 27.2 (26B123), Apple silicon, built-in display 1800×1169 and external display 1920×1080 at Quartz origin (-197,-1080). Other OS versions and arbitrary display arrangements are not established by these checks. macOS 26's original backend remains; its automated checks pass, but no macOS 26 device was available for a new physical regression.

![Built-in menu bar](native-visibility-main-2026-10-27.png)

![External menu bar](native-visibility-secondary-2026-10-27.png)

## Access and setting ownership

The app uses the user's selected `group.com.apple.controlcenter.plist` file through NSOpenPanel and a security-scoped bookmark. No Full Disk Access grant was made by the agent. After the user selected the file, normal LaunchServices launches, app relaunches, and the recovery helper could apply and restore the selected switches. This is a verified file-selection path in this session; it does not establish behavior on every macOS update.

Only `trackedApplications` is written through the preferences daemon. Only known, uniquely identified target bundle rows are changed; other rows and metadata remain. The implementation does not import a whole preferences domain, change item ordering, or restart MenuBarAgent automatically. A stale agent was restarted once during an isolated investigation before integration; normal operation and all later tests required no restart.

Original values are journaled before mutation. Operations verify the resulting switch values and actual MenuBarAgent slots. A normal folder slot must exist on each observed menu bar, the selected apps must disappear, and all unselected slots must remain. Ambiguous/missing evidence causes restoration and an error. Closed selected apps retain their stored IDs without preventing currently available items from being used. Native hosted accessibility elements supplement apps whose AXExtrasMenuBar temporarily omits an item.

A separate parent-exit helper uses the same selected-file bookmark. An owner token and file lock prevent an old helper from restoring a new app session. Recovery changes only the recorded switches, retaining unrelated preferences changed concurrently. A failed/ignored write must not clear the journal.

## Physical and native-menu checks

- Real physical folder click opened the panel containing Kiro CLI, 카카오톡, Telegram and donts3p.
- `scripts/verify-native-visibility.swift` observed actual popup windows, waited for the app's independent menu observation, sent Escape to the popup's owning process, and verified that the target disappeared from the menu bar again.
- donts3p: popup 2853; Telegram: 2863; 카카오톡: 2865; Kiro CLI: 2867. All four dismissed and hid again under a normal LaunchServices app run.
- The first automated dismissal was too fast for the app's 200ms menu observer; that attempt failed open and is not counted as successful. The live verifier now keeps the observed menu open for 600ms before dismissal.
- PortManager and the other unselected slots remained on both displays while the four selected apps were hidden.
- A physical click on the clock increased Notification Center's onscreen window count from 2 to 3; a second click returned it to 2. This differs from the rejected assessment-mode restriction.
- Editing restored the items, and finishing editing captured the actual left-of-folder order on one corresponding menu-bar row. It included the existing four plus HoldImg, which was also left of the folder. Normal quit restored those five settings. The test restored the original four-item app selection before relaunch.
- SIGKILL of the main app caused its exit helper to restore all four switches and remove the journal; the four apps' slots returned on both displays. A normal relaunch hid the same four again with a normal folder width.
- Normal quit cleared the recovery journal after restoring the settings.

## Automated checks and limits

`bash scripts/test.sh` covers the existing policies plus native slot preservation/normal folder width, two-display slot counts, strict preference transforms, unknown and duplicate targets, preservation of unrelated settings, journal-before-write, ignored-write rejection, recovery ownership, and restoration. `bash scripts/build.sh` and strict code-signature verification pass. The old CGWindowListCreateImage deprecation warning remains in the macOS 26 capture path.

Not established: repeated sleep/lock cycles, hot display removal during every menu phase, every third-party app, and source-menu focus/position on every secondary-display interaction. Multiple distinct status items owned by one app are rejected rather than guessing. The system preference schema is not a public menu-bar management API and must be revalidated when macOS changes.

The requested independent reviewer could not run because its service reported a usage limit. The author performed a separate code review and the checks above; this is not an independent approval.

## Investigation references

The per-app switch schema was investigated using [Tuck's implementation at 49bbe23](https://github.com/beaugunderson/tuck/blob/49bbe23ce9ce22217c7709b6f8293468387c9826/Sources/AllowList.swift). The repair uses its own strict codec, transaction/recovery lifecycle, and native folder integration. The earlier width-reservation and assessment-mode attempts were rejected and are retained only as historical records in `docs/verification.md`.

Apple documents user-selected file access through NSOpenPanel in [What's new in privacy](https://developer.apple.com/videos/play/wwdc2023/10053/).
