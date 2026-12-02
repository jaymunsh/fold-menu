import Foundation
import Darwin

struct MenuBarVisibilityDriver {
    let read: () throws -> Data
    let write: (Data) throws -> Void

    static let system = MenuBarVisibilityDriver(read: {
        let data = try command(["export", domain, "-"])
        if let outer = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           outer["trackedApplications"] is Data { return data }
        // File-picker grants can permit this file without granting broad disk access.
        if MenuBarVisibilityAccess.hasSavedSelection,
           let selected = try? Data(contentsOf: MenuBarVisibilityAccess.expectedURL),
           (try? MenuBarVisibilityPreferences.states(selected)) != nil { return selected }
        throw MenuBarVisibilitySession.Failure.noAccess
    }, write: { data in
        guard let outer = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let tracked = outer["trackedApplications"] as? Data else { throw MenuBarVisibilityPreferences.Failure.invalidFormat }
        // Mutate only this one key; importing an entire preferences domain
        // could overwrite an unrelated setting changed after our read.
        let hex = tracked.map { String(format: "%02x", $0) }.joined()
        _ = try command(["write", domain, "trackedApplications", "-data", hex])
    })

    private static var domain: String {
        NSHomeDirectory() + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter"
    }

    private static func command(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: timeout)
        defer { timeout.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw MenuBarVisibilitySession.Failure.noAccess }
        return data
    }
}

/// Owns only the switches it changed. All operations read the latest domain,
/// retain unrelated values, and are serialized with the exit-recovery helper.
actor MenuBarVisibilitySession {
    struct Record: Codable {
        let owner: String
        let pid: Int32
        let originals: [String: Bool]
        // Owning settings row per bundle at hide time (absent in 0.2.0 journals).
        var rowOwners: [String: String]? = nil
    }
    enum Failure: LocalizedError {
        case noAccess, activeSession, notManaged, alreadyDisabled, notApplied
        var errorDescription: String? {
            switch self {
            case .noAccess: return "메뉴바 설정에 접근하지 못했습니다. 설정에서 ‘메뉴바 설정 파일 허용’을 선택해 주세요."
            case .activeSession: return "다른 Fold Menu가 메뉴바 설정을 사용 중입니다."
            case .notManaged: return "현재 폴더에서 관리하는 항목을 확인하지 못했습니다."
            case .alreadyDisabled: return "시스템 설정에서 이미 숨긴 항목은 폴더에 추가할 수 없습니다."
            case .notApplied: return "macOS가 메뉴바 설정 변경을 반영하지 않았습니다. 복구 정보를 유지했습니다."
            }
        }
    }
    static var journalURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.leneu.foldmenu/visibility-session.json")
    }
    private let owner = UUID().uuidString
    private let journalURL: URL
    private let driver: MenuBarVisibilityDriver
    private let startRecovery: (Int32, String, URL) throws -> Void
    private var watcherStarted = false

    init(journalURL: URL = MenuBarVisibilitySession.journalURL, driver: MenuBarVisibilityDriver = .system,
         startRecovery: @escaping (Int32, String, URL) throws -> Void = MenuBarVisibilitySession.launchRecovery) {
        self.journalURL = journalURL
        self.driver = driver
        self.startRecovery = startRecovery
    }

    /// Hides the requested bundles whose switch is currently on and returns
    /// them. Missing or user-disabled switches are left alone and never
    /// journaled, so recovery cannot turn on what the user turned off.
    @discardableResult
    func hide(_ bundles: Set<String>, forceWrite: Bool = false) throws -> Set<String> {
        try Task.checkCancellation()
        guard !bundles.isEmpty else { return [] }
        return try Self.locked(journalURL) {
            var record = try Self.load(journalURL)
            if let existing = record, existing.owner != owner { throw Failure.activeSession }
            if let existing = record, Set(existing.originals.keys) != bundles { throw Failure.notManaged }
            if record == nil {
                let latest = try driver.read()
                let current = try MenuBarVisibilityPreferences.states(latest)
                let chosen = bundles.filter { current[$0] == true }
                guard !chosen.isEmpty else {
                    if bundles.allSatisfy({ current[$0] == nil }) { throw MenuBarVisibilityPreferences.Failure.missingTarget }
                    throw Failure.alreadyDisabled
                }
                let rows = try MenuBarVisibilityPreferences.rowOwners(latest)
                record = Record(owner: owner, pid: getpid(), originals: Dictionary(uniqueKeysWithValues: chosen.map { ($0, true) }),
                                rowOwners: rows.filter { chosen.contains($0.key) })
                try JSONEncoder().encode(record!).write(to: journalURL, options: .atomic)
            }
            if !watcherStarted {
                try startRecovery(getpid(), owner, journalURL)
                watcherStarted = true
            }
            try Task.checkCancellation()
            let managed = Set(record!.originals.keys)
            try Self.apply(Dictionary(uniqueKeysWithValues: managed.map { ($0, false) }), driver: driver, forceWrite: forceWrite)
            return managed
        }
    }

    /// Moves the managed set to `bundles`. Added bundles must currently be on
    /// and are journaled before their switch changes; removed bundles return to
    /// their recorded value. The journal always covers every changed switch,
    /// and an empty managed set ends the session.
    @discardableResult
    func manage(_ bundles: Set<String>) throws -> Set<String> {
        try Task.checkCancellation()
        return try Self.locked(journalURL) {
            let existing = try Self.load(journalURL)
            if let existing, existing.owner != owner { throw Failure.activeSession }
            let latest = try driver.read()
            let current = try MenuBarVisibilityPreferences.states(latest)
            let old = existing?.originals ?? [:]
            let added = bundles.subtracting(old.keys).filter { current[$0] == true }
            let final = Set(old.keys).intersection(bundles).union(added)
            // Nothing switchable yet: the caller blocks those apps; not an error.
            if old.isEmpty && final.isEmpty { return [] }
            var record = existing ?? Record(owner: owner, pid: getpid(), originals: [:], rowOwners: [:])
            if !added.isEmpty {
                let rows = try MenuBarVisibilityPreferences.rowOwners(latest)
                var originals = record.originals
                var owners = record.rowOwners ?? [:]
                for bundle in added { originals[bundle] = true; owners[bundle] = rows[bundle] }
                record = Record(owner: owner, pid: getpid(), originals: originals, rowOwners: owners)
                try JSONEncoder().encode(record).write(to: journalURL, options: .atomic)
            }
            if !watcherStarted, !final.isEmpty {
                try startRecovery(getpid(), owner, journalURL)
                watcherStarted = true
            }
            try Task.checkCancellation()
            let removed = old.filter { !bundles.contains($0.key) }
            var changes = Self.restoreChanges(removed, rowOwners: record.rowOwners,
                                              current: try MenuBarVisibilityPreferences.states(latest, hideable: false)).changes
            for bundle in final where current[bundle] != nil { changes[bundle] = false }
            if !changes.isEmpty { try Self.apply(changes, driver: driver, latest: latest) }
            if final.isEmpty {
                try FileManager.default.removeItem(at: journalURL)
            } else if !removed.isEmpty {
                let kept = Record(owner: owner, pid: getpid(), originals: record.originals.filter { final.contains($0.key) },
                                  rowOwners: record.rowOwners?.filter { final.contains($0.key) })
                try JSONEncoder().encode(kept).write(to: journalURL, options: .atomic)
            }
            return final
        }
    }

    func reveal(_ bundle: String) throws {
        try Task.checkCancellation()
        try Self.locked(journalURL) {
            guard let record = try Self.load(journalURL), record.owner == owner, record.originals[bundle] == true else { throw Failure.notManaged }
            try Self.apply([bundle: true], driver: driver, forceWrite: true)
        }
    }

    /// Returns bundles whose settings row no longer exists and was skipped.
    @discardableResult
    func restore() throws -> [String] {
        try Self.recover(journalURL: journalURL, driver: driver, expectedOwner: owner)
    }

    /// Startup recovery may claim an old journal only after its process exited.
    @discardableResult
    func recoverPreviousSession() throws -> [String] {
        try Self.locked(journalURL) {
            guard let record = try Self.load(journalURL), record.owner != owner else { return [] }
            guard record.pid != getpid(), kill(record.pid, 0) != 0, errno == ESRCH else { throw Failure.activeSession }
            return try Self.restore(record, at: journalURL, driver: driver)
        }
    }

    @discardableResult
    static func recover(journalURL: URL, driver: MenuBarVisibilityDriver = .system, expectedOwner: String) throws -> [String] {
        try locked(journalURL) {
            guard let record = try load(journalURL), record.owner == expectedOwner else { return [] }
            return try restore(record, at: journalURL, driver: driver)
        }
    }

    /// Restores every journaled switch that still exists, through its recorded
    /// owning row when a helper link vanished. A vanished row has no switch to
    /// restore; keeping the journal for it would block every later fold.
    private static func restore(_ record: Record, at url: URL, driver: MenuBarVisibilityDriver) throws -> [String] {
        let latest = try driver.read()
        let (changes, skipped) = restoreChanges(record.originals, rowOwners: record.rowOwners,
                                                current: try MenuBarVisibilityPreferences.states(latest, hideable: false))
        if !changes.isEmpty { try apply(changes, driver: driver, forceWrite: true, latest: latest) }
        try FileManager.default.removeItem(at: url)
        return skipped
    }

    private static func restoreChanges(_ originals: [String: Bool], rowOwners: [String: String]?,
                                       current: [String: Bool]) -> (changes: [String: Bool], skipped: [String]) {
        var changes: [String: Bool] = [:]
        var skipped: [String] = []
        for (id, value) in originals {
            if current[id] != nil { changes[id] = value }
            else if let row = rowOwners?[id], current[row] != nil { changes[row] = value }
            else { skipped.append(id) }
        }
        return (changes, skipped.sorted())
    }

    private static func apply(_ changes: [String: Bool], driver: MenuBarVisibilityDriver, forceWrite: Bool = false,
                              latest prefetched: Data? = nil) throws {
        let latest = try prefetched ?? driver.read()
        let current = try MenuBarVisibilityPreferences.states(latest, hideable: false)
        // A fresh read is enough to confirm a no-op. Recovery may still need a
        // write to notify MenuBarAgent when its visible state disagrees.
        if !forceWrite, changes.allSatisfy({ current[$0.key] == $0.value }) { return }
        try driver.write(MenuBarVisibilityPreferences.updating(latest, changes: changes))
        for attempt in 0..<20 {
            let actual = try MenuBarVisibilityPreferences.states(driver.read(), hideable: false)
            if changes.allSatisfy({ actual[$0.key] == $0.value }) { return }
            if attempt < 19 { Thread.sleep(forTimeInterval: 0.1) }
        }
        throw Failure.notApplied
    }

    private static func load(_ url: URL) throws -> Record? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
    }

    private static func locked<T>(_ url: URL, _ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = Darwin.open(url.appendingPathExtension("lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw Failure.noAccess }
        defer { Darwin.close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw Failure.noAccess }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    private static func launchRecovery(pid: Int32, owner: String, journal: URL) throws {
        let helper = Process()
        helper.executableURL = Bundle.main.executableURL
        helper.arguments = ["--visibility-watchdog", String(pid), owner, journal.path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }

    static func watchParent(pid: Int32, owner: String, journal: URL) -> Never {
        MenuBarVisibilityAccess.activateSavedBookmark()
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        source.setEventHandler {
            do { try recover(journalURL: journal, expectedOwner: owner) }
            catch { exit(1) } // The durable journal remains for startup recovery.
            exit(0)
        }
        source.resume()
        if kill(pid, 0) != 0, errno == ESRCH {
            _ = try? recover(journalURL: journal, expectedOwner: owner)
            exit(0)
        }
        dispatchMain()
    }
}
