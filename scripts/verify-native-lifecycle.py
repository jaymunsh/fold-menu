#!/usr/bin/env python3
"""Live regression: add/remove an unrelated status item across discovery ticks.
Run with Fold Menu already folded. Does not operate any user's menu commands.
"""
import json
import pathlib
import subprocess
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
JOURNAL = pathlib.Path.home() / 'Library/Application Support/dev.leneu.foldmenu/visibility-session.json'

with tempfile.TemporaryDirectory(prefix='foldmenu-lifecycle-') as directory:
    temp = pathlib.Path(directory)
    inspector = temp / 'inspect'
    helper = temp / 'helper'
    source = temp / 'main.swift'
    source.write_text('''import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let item = NSStatusBar.system.statusItem(withLength: 28)
item.button?.title = "T"
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { app.terminate(nil) }
app.run()
''')
    subprocess.run(['swiftc', str(source), '-o', str(helper)], check=True)
    subprocess.run(['swiftc', str(ROOT / 'scripts/inspect-hosted-menu.swift'), '-o', str(inspector)], check=True)
    original = json.loads(JOURNAL.read_text())
    targets = list(original['originals'])
    def snapshot():
        return subprocess.check_output([str(inspector)], text=True)
    baseline = snapshot()
    folders = baseline.count('owner=dev.leneu.foldmenu ')
    portmanager = baseline.count('owner=com.leneu.portmanager ')
    assert folders > 0, baseline
    anonymous = sum('role=AXGroup owner=none ' in line for line in baseline.splitlines())
    def check(label, helper_present=False):
        result = snapshot()
        observed_helpers = sum('role=AXGroup owner=none ' in line for line in result.splitlines())
        assert observed_helpers == anonymous + (folders if helper_present else 0), 'Probe icon not in expected state: ' + result
        assert all('owner=' + bundle + ' ' not in result for bundle in targets), result
        assert result.count('owner=dev.leneu.foldmenu ') == folders, result
        assert result.count('owner=com.leneu.portmanager ') == portmanager, result
        assert json.loads(JOURNAL.read_text())['owner'] == original['owner'], 'Session was restored/recreated'
        print(f'PASS: {label}; {len(targets)} hidden, {folders} folders, PortManager retained, same journal', flush=True)
    check('baseline')
    for cycle in range(3):
        process = subprocess.Popen([str(helper)])
        try:
            time.sleep(7)  # exceeds the existing five-second validation interval
            check(f'cycle {cycle + 1}: unrelated icon added', helper_present=True)
        finally:
            process.terminate()
            process.wait()
        time.sleep(7)
        check(f'cycle {cycle + 1}: unrelated icon removed')
