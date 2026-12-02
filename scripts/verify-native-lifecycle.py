#!/usr/bin/env python3
"""Live regression: add/remove an unrelated status item across discovery ticks.
Run with Fold Menu already folded. Does not operate any user's menu commands.

The probe icon is a bundled app launched through LaunchServices so macOS files it
under its own menu-bar settings row. A bare helper started from a terminal is
attributed to the terminal app and replaces that app's row location (this once
made Orca's switch stop hiding Orca).
"""
import json
import pathlib
import plistlib
import subprocess
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
JOURNAL = pathlib.Path.home() / 'Library/Application Support/dev.leneu.foldmenu/visibility-session.json'
PROBE_ID = 'dev.leneu.foldmenu.lifecycleprobe'

with tempfile.TemporaryDirectory(prefix='foldmenu-lifecycle-') as directory:
    temp = pathlib.Path(directory)
    inspector = temp / 'inspect'
    bundle = temp / 'Fold Lifecycle Probe.app'
    (bundle / 'Contents/MacOS').mkdir(parents=True)
    executable = bundle / 'Contents/MacOS/probe'
    source = temp / 'main.swift'
    source.write_text('''import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let item = NSStatusBar.system.statusItem(withLength: 28)
item.button?.title = "T"
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { app.terminate(nil) }
app.run()
''')
    (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({
        'CFBundleExecutable': 'probe', 'CFBundleIdentifier': PROBE_ID,
        'CFBundleName': 'Fold Lifecycle Probe', 'CFBundlePackageType': 'APPL', 'LSUIElement': True,
    }))
    subprocess.run(['swiftc', str(source), '-o', str(executable)], check=True)
    subprocess.run(['codesign', '--force', '-s', '-', str(bundle)], check=True, capture_output=True)
    subprocess.run(['swiftc', str(ROOT / 'scripts/inspect-hosted-menu.swift'), '-o', str(inspector)], check=True)
    original = json.loads(JOURNAL.read_text())
    targets = list(original['originals'])
    def snapshot():
        return subprocess.check_output([str(inspector)], text=True)
    baseline = snapshot()
    folders = baseline.count('owner=dev.leneu.foldmenu ')
    portmanager = baseline.count('owner=com.leneu.portmanager ')
    assert folders > 0, baseline
    assert f'owner={PROBE_ID} ' not in baseline, 'Probe already running: ' + baseline
    def check(label, probe_present=False):
        result = snapshot()
        observed = result.count(f'owner={PROBE_ID} ')
        assert observed == (folders if probe_present else 0), 'Probe icon not in expected state: ' + result
        assert all('owner=' + target + ' ' not in result for target in targets), result
        assert result.count('owner=dev.leneu.foldmenu ') == folders, result
        assert result.count('owner=com.leneu.portmanager ') == portmanager, result
        assert json.loads(JOURNAL.read_text())['owner'] == original['owner'], 'Session was restored/recreated'
        print(f'PASS: {label}; {len(targets)} hidden, {folders} folders, PortManager retained, same journal', flush=True)
    check('baseline')
    for cycle in range(3):
        subprocess.run(['open', '-n', str(bundle)], check=True)
        try:
            time.sleep(7)  # exceeds the existing five-second validation interval
            check(f'cycle {cycle + 1}: unrelated icon added', probe_present=True)
        finally:
            subprocess.run(['pkill', '-f', str(executable)])
        time.sleep(7)
        check(f'cycle {cycle + 1}: unrelated icon removed')
