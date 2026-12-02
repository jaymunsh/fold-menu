import Foundation

@main
enum MenuBarVisibilityTests {
    static func domain(_ rows: [Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "trackedApplications": PropertyListSerialization.data(fromPropertyList: rows, format: .binary, options: 0),
            "unrelated": ["keep": 42]
        ], format: .binary, options: 0)
    }
    static func row(_ id: String, _ allowed: Bool) -> [Any] {
        [["bundle": ["_0": id]], ["isAllowed": allowed, "other": "preserve"]]
    }
    static func main() async throws {
        let original = try domain(row("chosen", true) + row("other", false) + [["path": "/unknown"], ["untouched": true]])
        let updated = try MenuBarVisibilityPreferences.updating(original, changes: ["chosen": false])
        let states = try MenuBarVisibilityPreferences.states(updated)
        precondition(states["chosen"] == false)
        precondition(states["other"] == false)
        let before = try PropertyListSerialization.propertyList(from: original, format: nil) as! NSDictionary
        let after = try PropertyListSerialization.propertyList(from: updated, format: nil) as! NSDictionary
        precondition((before["unrelated"] as! NSDictionary) == (after["unrelated"] as! NSDictionary))
        let restored = try MenuBarVisibilityPreferences.updating(updated, changes: ["chosen": true])
        let restoredDomain = try PropertyListSerialization.propertyList(from: restored, format: nil) as! NSDictionary
        let restoredRows = try PropertyListSerialization.propertyList(from: restoredDomain["trackedApplications"] as! Data, format: nil) as! NSArray
        let beforeRows = try PropertyListSerialization.propertyList(from: before["trackedApplications"] as! Data, format: nil) as! NSArray
        precondition(restoredRows == beforeRows)
        do {
            _ = try MenuBarVisibilityPreferences.updating(original, changes: ["unknown": false])
            preconditionFailure("An unknown target must not be created or silently ignored")
        } catch MenuBarVisibilityPreferences.Failure.missingTarget { }
        do {
            _ = try MenuBarVisibilityPreferences.updating(try domain(row("chosen", true) + row("chosen", false)), changes: ["chosen": false])
            preconditionFailure("Ambiguous duplicate targets must be rejected")
        } catch MenuBarVisibilityPreferences.Failure.invalidFormat { }
        do {
            _ = try MenuBarVisibilityPreferences.states(Data("invalid".utf8))
            preconditionFailure("Malformed preferences must fail closed")
        } catch MenuBarVisibilityPreferences.Failure.invalidFormat { }
        let docker = try domain([
            ["bundle": ["_0": "com.docker.docker"]],
            ["isAllowed": true, "menuItemLocations": [["bundle": ["_0": "com.electron.dockerdesktop"]]], "other": "preserve"]
        ])
        let dockerStates = try MenuBarVisibilityPreferences.states(docker)
        precondition(dockerStates["com.electron.dockerdesktop"] == true, "Resolve the visible helper through its owning settings row")
        let dockerHidden = try MenuBarVisibilityPreferences.updating(docker, changes: ["com.electron.dockerdesktop": false])
        let hiddenStates = try MenuBarVisibilityPreferences.states(dockerHidden)
        precondition(hiddenStates["com.docker.docker"] == false && hiddenStates["com.electron.dockerdesktop"] == false)
        let dockerRestored = try MenuBarVisibilityPreferences.updating(dockerHidden, changes: ["com.electron.dockerdesktop": true])
        let recoveredStates = try MenuBarVisibilityPreferences.states(dockerRestored)
        precondition(recoveredStates["com.docker.docker"] == true)
        do {
            _ = try MenuBarVisibilityPreferences.updating(docker, changes: ["com.electron.dockerdesktop": false, "com.docker.docker": true])
            preconditionFailure("Conflicting requests for one switch must be rejected")
        } catch MenuBarVisibilityPreferences.Failure.invalidFormat { }
        print("PASS: native visibility preference edits preserve unrelated settings and reject ambiguity")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = directory.appendingPathComponent("session.json")
        final class Memory { var data: Data; var writes = 0; var reads = 0; var ignoreWrites = false; init(_ data: Data) { self.data = data } }
        let memory = Memory(original)
        let driver = MenuBarVisibilityDriver(read: { memory.reads += 1; return memory.data }, write: { data in
            precondition(FileManager.default.fileExists(atPath: journal.path), "Persist originals before the first preference mutation")
            if !memory.ignoreWrites { memory.data = data }; memory.writes += 1
        })
        let session = MenuBarVisibilitySession(journalURL: journal, driver: driver, startRecovery: { _, _, _ in })
        try await session.hide(["chosen"])
        var current = try MenuBarVisibilityPreferences.states(memory.data)
        precondition(current["chosen"] == false && current["other"] == false)
        let foldedWrites = memory.writes
        let foldedReads = memory.reads
        let savedJournal = try Data(contentsOf: journal)
        try await session.hide(["chosen"])
        precondition(memory.writes == foldedWrites, "Already hidden settings must not be written again")
        precondition(memory.reads - foldedReads == 1, "An unchanged hide needs one fresh read")
        let unchangedJournal = try Data(contentsOf: journal)
        precondition(unchangedJournal == savedJournal, "No-op hiding must preserve recovery ownership")
        let repairReads = memory.reads
        try await session.hide(["chosen"], forceWrite: true)
        precondition(memory.writes == foldedWrites + 1, "Visible-state recovery must reapply even equal settings")
        precondition(memory.reads - repairReads == 2, "Forced recovery still verifies the write")
        try await session.reveal("chosen")
        let revealWrites = memory.writes
        try await session.reveal("chosen")
        precondition(memory.writes == revealWrites + 1, "Explicit opening must notify MenuBarAgent even if preferences already allow it")
        current = try MenuBarVisibilityPreferences.states(memory.data)
        precondition(current["chosen"] == true)
        let rehideReads = memory.reads
        try await session.hide(["chosen"])
        precondition(memory.reads - rehideReads == 2, "Re-hide reads once before writing and once to confirm")
        let externalEdit = try MenuBarVisibilityPreferences.updating(memory.data, changes: ["other": true])
        memory.data = externalEdit
        try await session.restore()
        current = try MenuBarVisibilityPreferences.states(memory.data)
        precondition(current["chosen"] == true && current["other"] == true, "Restore only owned switches; retain concurrent changes")
        precondition(!FileManager.default.fileExists(atPath: journal.path))
        let recoverySession = MenuBarVisibilitySession(journalURL: journal, driver: driver, startRecovery: { _, _, _ in })
        try await recoverySession.hide(["chosen"])
        let oldData = try Data(contentsOf: journal)
        let oldRecord = try JSONDecoder().decode(MenuBarVisibilitySession.Record.self, from: oldData)
        try MenuBarVisibilitySession.recover(journalURL: journal, driver: driver, expectedOwner: "wrong-owner")
        current = try MenuBarVisibilityPreferences.states(memory.data)
        precondition(current["chosen"] == false, "An old helper must not restore another session")
        try MenuBarVisibilitySession.recover(journalURL: journal, driver: driver, expectedOwner: oldRecord.owner)
        current = try MenuBarVisibilityPreferences.states(memory.data)
        precondition(current["chosen"] == true)
        memory.ignoreWrites = true
        let blocked = MenuBarVisibilitySession(journalURL: journal, driver: driver, startRecovery: { _, _, _ in })
        do {
            try await blocked.hide(["chosen"])
            preconditionFailure("An ignored system write must not count as hiding")
        } catch MenuBarVisibilitySession.Failure.notApplied { }
        precondition(FileManager.default.fileExists(atPath: journal.path), "Keep the journal until recovery is confirmed")
        memory.ignoreWrites = false
        let beforeRestoreWrites = memory.writes
        try await blocked.restore()
        precondition(memory.writes == beforeRestoreWrites + 1, "Restoration must notify MenuBarAgent even when preferences already match")
        precondition(!FileManager.default.fileExists(atPath: journal.path))
        let aliasMemory = Memory(docker)
        let aliasJournal = directory.appendingPathComponent("alias.json")
        let aliasDriver = MenuBarVisibilityDriver(read: { aliasMemory.data }, write: { aliasMemory.data = $0 })
        let aliasSession = MenuBarVisibilitySession(journalURL: aliasJournal, driver: aliasDriver, startRecovery: { _, _, _ in })
        try await aliasSession.hide(["com.electron.dockerdesktop"])
        let aliasHidden = try MenuBarVisibilityPreferences.states(aliasMemory.data)
        precondition(aliasHidden["com.docker.docker"] == false)
        try await aliasSession.restore()
        let aliasRestored = try MenuBarVisibilityPreferences.states(aliasMemory.data)
        precondition(aliasRestored["com.docker.docker"] == true && !FileManager.default.fileExists(atPath: aliasJournal.path))
        do {
            try await aliasSession.hide(["unknown"])
            preconditionFailure("Missing settings must not be mislabeled as already disabled")
        } catch MenuBarVisibilityPreferences.Failure.missingTarget { }
        let shared = try domain([
            ["bundle": ["_0": "owner"]],
            ["isAllowed": true, "menuItemLocations": [["bundle": ["_0": "helper.one"]], ["bundle": ["_0": "helper.two"]]]]
        ])
        do {
            _ = try MenuBarVisibilityPreferences.updating(shared, changes: ["helper.one": false])
            preconditionFailure("Do not hide an unselected helper sharing the same switch")
        } catch MenuBarVisibilityPreferences.Failure.missingTarget { }
        // Denied recovery keeps the journal and succeeds in the same process once access is granted.
        let exited = Process()
        exited.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try exited.run(); exited.waitUntilExit()
        final class Gate { var denied = true }
        let gate = Gate()
        let retryMemory = Memory(try MenuBarVisibilityPreferences.updating(original, changes: ["chosen": false]))
        let retryJournal = directory.appendingPathComponent("retry.json")
        let retryDriver = MenuBarVisibilityDriver(read: {
            if gate.denied { throw MenuBarVisibilitySession.Failure.noAccess }
            return retryMemory.data
        }, write: { retryMemory.data = $0 })
        try JSONEncoder().encode(MenuBarVisibilitySession.Record(owner: "previous", pid: exited.processIdentifier,
                                                                 originals: ["chosen": true])).write(to: retryJournal)
        let retrySession = MenuBarVisibilitySession(journalURL: retryJournal, driver: retryDriver, startRecovery: { _, _, _ in })
        do {
            try await retrySession.recoverPreviousSession()
            preconditionFailure("Denied access must not count as recovered")
        } catch MenuBarVisibilitySession.Failure.noAccess { }
        precondition(FileManager.default.fileExists(atPath: retryJournal.path), "Keep the journal while access is denied")
        gate.denied = false
        try await retrySession.recoverPreviousSession()
        let recovered = try MenuBarVisibilityPreferences.states(retryMemory.data)
        precondition(recovered["chosen"] == true)
        precondition(!FileManager.default.fileExists(atPath: retryJournal.path))
        // Our own journal is not a "previous session"; re-granting access while folded leaves it alone.
        try await retrySession.hide(["chosen"])
        try await retrySession.recoverPreviousSession()
        let stillFolded = try MenuBarVisibilityPreferences.states(retryMemory.data)
        precondition(stillFolded["chosen"] == false, "Re-granting access while folded must not unfold")
        precondition(FileManager.default.fileExists(atPath: retryJournal.path))
        try await retrySession.restore()
        let owners = try MenuBarVisibilityPreferences.rowOwners(docker)
        precondition(owners["com.electron.dockerdesktop"] == "com.docker.docker"
                     && owners["com.docker.docker"] == "com.docker.docker")
        func makeSession(_ memory: Memory, _ name: String) -> (MenuBarVisibilitySession, URL) {
            let url = directory.appendingPathComponent(name)
            let driver = MenuBarVisibilityDriver(read: { memory.data }, write: { memory.data = $0; memory.writes += 1 })
            return (MenuBarVisibilitySession(journalURL: url, driver: driver, startRecovery: { _, _, _ in }), url)
        }
        // A row vanished while hidden, and the user changed another app's switch.
        let goneMemory = Memory(try domain(row("kept", true) + row("gone", true) + row("other", false)))
        let (goneSession, goneJournal) = makeSession(goneMemory, "gone.json")
        try await goneSession.hide(["kept", "gone"])
        goneMemory.data = try domain(row("kept", false) + row("other", true))
        let skipped = try await goneSession.restore()
        let goneStates = try MenuBarVisibilityPreferences.states(goneMemory.data)
        precondition(skipped == ["gone"], "Report the row that no longer exists")
        precondition(goneStates["kept"] == true && goneStates["other"] == true, "Restore what remains; keep concurrent edits")
        precondition(!FileManager.default.fileExists(atPath: goneJournal.path), "A vanished row must not block later folds")
        // Only the helper link vanished; the owning row is still hidden.
        let linkMemory = Memory(docker)
        let (linkSession, linkJournal) = makeSession(linkMemory, "link.json")
        try await linkSession.hide(["com.electron.dockerdesktop"])
        linkMemory.data = try domain(row("com.docker.docker", false))
        let linkSkipped = try await linkSession.restore()
        let linkStates = try MenuBarVisibilityPreferences.states(linkMemory.data)
        precondition(linkSkipped.isEmpty)
        precondition(linkStates["com.docker.docker"] == true, "Restore the recorded owning row when the helper link is gone")
        precondition(!FileManager.default.fileExists(atPath: linkJournal.path))
        // Every row vanished: no write, journal cleared.
        let emptyMemory = Memory(try domain(row("only", true)))
        let (emptySession, emptyJournal) = makeSession(emptyMemory, "empty.json")
        try await emptySession.hide(["only"])
        emptyMemory.data = try domain(row("unrelated", true))
        let writesBefore = emptyMemory.writes
        let emptySkipped = try await emptySession.restore()
        precondition(emptySkipped == ["only"] && emptyMemory.writes == writesBefore)
        precondition(!FileManager.default.fileExists(atPath: emptyJournal.path))
        // A 0.2.0 journal has no rowOwners.
        let legacy = try JSONDecoder().decode(MenuBarVisibilitySession.Record.self,
                                              from: Data(#"{"owner":"x","pid":1,"originals":{"chosen":true}}"#.utf8))
        precondition(legacy.rowOwners == nil && legacy.originals == ["chosen": true])
        let mixMemory = Memory(try domain(row("ok", true) + row("off", false)))
        let (mixSession, mixJournal) = makeSession(mixMemory, "mix.json")
        let managed = try await mixSession.hide(["ok", "off", "norow"])
        precondition(managed == ["ok"], "Fold what can be folded")
        let mixRecord = try JSONDecoder().decode(MenuBarVisibilitySession.Record.self, from: Data(contentsOf: mixJournal))
        precondition(Set(mixRecord.originals.keys) == ["ok"], "Never journal a switch we did not change")
        try await mixSession.hide(managed)
        do {
            try await mixSession.hide(["ok", "off", "norow"])
            preconditionFailure("Later calls must name exactly the managed set")
        } catch MenuBarVisibilitySession.Failure.notManaged { }
        let mixWrites = mixMemory.writes
        do {
            try await mixSession.reveal("off")
            preconditionFailure("A skipped item is not ours to reveal")
        } catch MenuBarVisibilitySession.Failure.notManaged { }
        precondition(mixMemory.writes == mixWrites, "Rejecting a skipped item must not write settings")
        try await mixSession.restore()
        let mixStates = try MenuBarVisibilityPreferences.states(mixMemory.data)
        precondition(mixStates["ok"] == true && mixStates["off"] == false, "Never enable a switch the user disabled")
        // Nothing foldable: no write, no journal.
        let noneWrites = mixMemory.writes
        do {
            try await mixSession.hide(["off", "norow"])
            preconditionFailure("Nothing foldable must fail")
        } catch MenuBarVisibilitySession.Failure.alreadyDisabled { }
        precondition(mixMemory.writes == noneWrites && !FileManager.default.fileExists(atPath: mixJournal.path))
        // A row whose only menu-item location is an ad-hoc binary does not control the
        // owner's own item (observed: Orca stayed visible and the whole fold failed).
        let adhoc = try domain(row("ok", true) + [
            ["bundle": ["_0": "orca"]],
            ["isAllowed": true, "location": ["bundle": ["_0": "orca"]],
             "menuItemLocations": [["adhocBinary": ["_0": ["relative": "file:///private/tmp/helper"]]]]]
        ])
        let adhocStates = try MenuBarVisibilityPreferences.states(adhoc)
        precondition(adhocStates["orca"] == nil && adhocStates["ok"] == true, "A bare helper binary's row is not the owner's switch")
        // Locally built, ad-hoc signed apps (PortManager, Fold Menu) list their own
        // executable inside the .app bundle; that row IS the owner's switch.
        let adhocApp = try domain([
            ["bundle": ["_0": "pm"]],
            ["isAllowed": true, "location": ["bundle": ["_0": "pm"]],
             "menuItemLocations": [["adhocBinary": ["_0": ["relative": "file:///Users/me/PortManager.app/Contents/MacOS/PortManager"]]]]]
        ])
        let adhocAppStates = try MenuBarVisibilityPreferences.states(adhocApp)
        precondition(adhocAppStates["pm"] == true, "An ad-hoc signed app bundle owns its switch")
        let adhocMemory = Memory(adhoc)
        let (adhocSession, _) = makeSession(adhocMemory, "adhoc.json")
        let adhocManaged = try await adhocSession.hide(["orca", "ok"])
        precondition(adhocManaged == ["ok"], "Skip the app whose switch does not control its item; fold the rest")
        try await adhocSession.restore()
        // manage(): change the managed set while folded.
        let manageMemory = Memory(try domain(row("ok", true) + row("b", true) + row("off", false)))
        let manageJournal = directory.appendingPathComponent("manage.json")
        final class Expect { var journaledBeforeWrite: String? }
        let expect = Expect()
        let manageDriver = MenuBarVisibilityDriver(read: { manageMemory.data }, write: { data in
            if let required = expect.journaledBeforeWrite {
                let record = try JSONDecoder().decode(MenuBarVisibilitySession.Record.self, from: Data(contentsOf: manageJournal))
                precondition(record.originals[required] == true, "Journal an added bundle before hiding it")
            }
            manageMemory.data = data; manageMemory.writes += 1
        })
        let manager = MenuBarVisibilitySession(journalURL: manageJournal, driver: manageDriver, startRecovery: { _, _, _ in })
        func journalKeys() throws -> Set<String> {
            Set(try JSONDecoder().decode(MenuBarVisibilitySession.Record.self, from: Data(contentsOf: manageJournal)).originals.keys)
        }
        func switches() throws -> [String: Bool] { try MenuBarVisibilityPreferences.states(manageMemory.data) }
        let firstSet = try await manager.manage(["ok", "off"])
        let firstKeys = try journalKeys()
        precondition(firstSet == ["ok"] && firstKeys == ["ok"], "Start managing only switches that are on")
        expect.journaledBeforeWrite = "b"
        let grown = try await manager.manage(["ok", "b"])
        expect.journaledBeforeWrite = nil
        let grownStates = try switches()
        let grownKeys = try journalKeys()
        precondition(grown == ["ok", "b"] && grownStates["ok"] == false && grownStates["b"] == false && grownKeys == ["ok", "b"])
        let shrunk = try await manager.manage(["b", "off"])
        let shrunkStates = try switches()
        precondition(shrunk == ["b"] && shrunkStates["ok"] == true && shrunkStates["b"] == false, "Removing a bundle restores only it")
        let shrunkKeys = try journalKeys()
        precondition(shrunkStates["off"] == false && shrunkKeys == ["b"], "Never enable a user-disabled switch")
        let emptied = try await manager.manage([])
        let emptiedStates = try switches()
        precondition(emptied.isEmpty && emptiedStates["b"] == true && emptiedStates["ok"] == true && emptiedStates["off"] == false)
        precondition(!FileManager.default.fileExists(atPath: manageJournal.path), "An empty managed set ends the session")
        // Nothing switchable to start with is not an error: no write, no journal.
        let idleWrites = manageMemory.writes
        let idle = try await manager.manage(["off", "missing"])
        precondition(idle.isEmpty && manageMemory.writes == idleWrites && !FileManager.default.fileExists(atPath: manageJournal.path),
                     "An app without a usable switch must not fail the fold")
        // A held row rewritten to list only a bare executable must still be restored.
        let heldMemory = Memory(try domain(row("orca", true)))
        let (heldSession, heldJournal) = makeSession(heldMemory, "held.json")
        try await heldSession.hide(["orca"])
        heldMemory.data = try domain([
            ["bundle": ["_0": "orca"]],
            ["isAllowed": false, "menuItemLocations": [["adhocBinary": ["_0": ["relative": "file:///private/tmp/helper"]]]]]
        ])
        let heldSkipped = try await heldSession.restore()
        let heldRows = try PropertyListSerialization.propertyList(
            from: (try PropertyListSerialization.propertyList(from: heldMemory.data, format: nil) as! [String: Any])["trackedApplications"] as! Data,
            format: nil) as! [Any]
        precondition(heldSkipped.isEmpty && (heldRows[1] as! [String: Any])["isAllowed"] as? Bool == true,
                     "Recovery restores a switch we changed even if its row became unhideable")
        precondition(!FileManager.default.fileExists(atPath: heldJournal.path))
        let other = MenuBarVisibilitySession(journalURL: manageJournal, driver: manageDriver, startRecovery: { _, _, _ in })
        try await other.manage(["ok"])
        do {
            try await manager.manage(["ok", "b"])
            preconditionFailure("Another session's journal must not be changed")
        } catch MenuBarVisibilitySession.Failure.activeSession { }
        try await other.restore()
        print("PASS: native visibility journals before mutation, verifies writes, restores owned settings, and isolates recovery owners")
    }
}
