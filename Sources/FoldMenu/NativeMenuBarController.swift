import AppKit
import ApplicationServices

/// macOS 27 keeps a real, square status item. Only the selected applications'
/// system visibility switches change; no spacer or overlay covers the bar.
@MainActor
final class NativeMenuBarController {
    private let store: MenuStore
    private let folder: NSStatusItem
    private let session = MenuBarVisibilitySession()
    private let showError: () -> Void
    private var task: Task<Void, Never>?
    private var selectedPIDs: Set<pid_t> = []
    private var expectedOthers: [pid_t: Int] = [:]
    private var expectedOwnSlots = 0
    private var managedBundles: Set<String> = []
    // A startup-recovery notice survives the first fold, which resets messages.
    private var carriedNotice = ""

    init(store: MenuStore, folder: NSStatusItem, showError: @escaping () -> Void) {
        self.store = store
        self.folder = folder
        self.showError = showError
    }

    /// Returns a notice for the user when some journaled rows no longer exist.
    func recoverBeforeStartup() async throws -> String {
        carriedNotice = Self.skippedNotice(try await session.recoverPreviousSession().count)
        return carriedNotice
    }

    private static func skippedNotice(_ count: Int) -> String {
        count == 0 ? "" : "시스템 설정에서 찾지 못한 항목 \(count)개는 복구하지 못했습니다. 보이지 않으면 시스템 설정 → 메뉴바에서 켜 주세요."
    }

    /// Restores this session's switches. Skipped rows can never reappear, so
    /// they leave the managed set before any visibility check.
    private func restoreSession() async throws -> String {
        let skipped = try await session.restore()
        managedBundles.subtract(skipped)
        return Self.skippedNotice(skipped.count)
    }

    private static func joined(_ message: String, _ notice: String) -> String {
        [message, notice].filter { !$0.isEmpty }.joined(separator: " ")
    }
    func cancel() { task?.cancel() }

    private func bundle(_ item: MenuItem) throws -> String {
        guard let delimiter = item.id.lastIndex(of: ":") else { throw MenuBarVisibilitySession.Failure.notManaged }
        return String(item.id[..<delimiter])
    }

    func collapse() {
        guard task == nil, !store.arranging, !store.layoutEditing, !store.collapsed, !store.selected.isEmpty else { return }
        let liveIDs = Set(store.selected.map(\.id))
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let missingRunningItem = store.folderIDs.subtracting(liveIDs).contains { id in
            guard let delimiter = id.lastIndex(of: ":") else { return true }
            return running.contains(String(id[..<delimiter]))
        }
        guard !missingRunningItem, store.borrowedCount == 0,
              let baseline = HostedMenuSnapshot.read() else {
            store.message = "항목과 메뉴바 배치를 모두 확인하지 못해 접지 않았습니다."
            return
        }
        let counts = NativeVisibilityPolicy.counts(baseline.slots, excluding: [])
        var bundleByID: [String: String] = [:]
        let candidates = store.selected.map { item -> NativeVisibilityPolicy.Candidate in
            var pid: pid_t = 0
            guard AXUIElementGetPid(item.element, &pid) == .success, let owner = try? bundle(item) else {
                return .init(id: item.id, pid: nil, slotCount: 0, extrasCount: nil, hasSingleHost: false)
            }
            bundleByID[item.id] = owner
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.25)
            let extrasCount = attribute(root, kAXExtrasMenuBarAttribute).flatMap { extras -> Int? in
                guard CFGetTypeID(extras) == AXUIElementGetTypeID() else { return nil }
                return (attribute(extras as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement])?.count
            }
            return .init(id: item.id, pid: pid, slotCount: counts[pid] ?? 0, extrasCount: extrasCount,
                         hasSingleHost: baseline.singleItems(for: pid) != nil)
        }
        let foldableIDs = NativeVisibilityPolicy.foldable(candidates)
        guard !foldableIDs.isEmpty else {
            store.message = "접을 수 있는 항목이 없어 펼친 상태를 유지합니다."
            return
        }
        let bundles = Set(foldableIDs.compactMap { bundleByID[$0] })
        let selectedIDs = store.selected.map(\.id)
        expectedOwnSlots = baseline.slots.filter { $0.pid == getpid() }.count
        store.arranging = true
        store.activity = "폴더 접는 중…"
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish() }
            do {
                let managed = try await self.session.hide(bundles)
                self.managedBundles = managed
                self.selectedPIDs = self.liveManagedPIDs
                self.expectedOthers = NativeVisibilityPolicy.counts(baseline.slots, excluding: self.selectedPIDs.union([getpid()]))
                self.store.skippedIDs = Set(selectedIDs.filter { !managed.contains(bundleByID[$0] ?? "") })
                try await self.waitUntilHidden()
                self.store.collapsed = true
                let skipped = self.store.skippedIDs.count
                self.store.message = Self.joined(skipped == 0 ? "" : "접을 수 없는 항목 \(skipped)개는 메뉴바에 그대로 둡니다.",
                                                 self.carriedNotice)
                self.carriedNotice = ""
                trace("native visibility folded bundles=\(managed.sorted()) skipped=\(self.store.skippedIDs.sorted()) length=\(self.folder.length)")
            } catch {
                await self.failOpen(error)
                self.showError()
            }
        }
    }

    private var liveManagedPIDs: Set<pid_t> {
        Set(NSWorkspace.shared.runningApplications.filter {
            managedBundles.contains($0.bundleIdentifier ?? "")
        }.map(\.processIdentifier))
    }

    private func captureCurrentBaseline(_ sample: HostedMenuSnapshot) {
        selectedPIDs = liveManagedPIDs
        expectedOwnSlots = sample.slots.filter { $0.pid == getpid() }.count
        expectedOthers = NativeVisibilityPolicy.counts(sample.slots, excluding: selectedPIDs.union([getpid()]))
    }

    private func waitUntilHidden() async throws {
        var consecutive = 0
        for _ in 0..<40 {
            try Task.checkCancellation()
            if let sample = HostedMenuSnapshot.read(),
               NativeVisibilityPolicy.hidden(selectedPIDs: liveManagedPIDs, ownPID: getpid(),
                                             expectedOthers: expectedOthers, slots: sample.slots, expectedOwnSlots: expectedOwnSlots) {
                consecutive += 1
                if consecutive >= 2 { return }
            } else { consecutive = 0 }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw PlacementError("macOS가 숨김 설정을 반영하지 않아 항목을 다시 펼쳤습니다.")
    }

    private func finish() {
        task = nil
        store.arranging = false
        store.activity = ""
    }

    private func failOpen(_ error: Error) async {
        do {
            let notice = try await restoreSession()
            store.collapsed = false
            store.skippedIDs = []
            store.message = Self.joined(error is CancellationError ? "작업을 취소하고 항목을 펼쳤습니다." : error.localizedDescription, notice)
        } catch {
            store.message = "항목 복구를 마치지 못했습니다. \(error.localizedDescription)"
        }
        trace("native visibility failed: \(store.message)")
        if let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let report = cache.appendingPathComponent("dev.leneu.foldmenu/native-visibility-failure.txt")
            try? FileManager.default.createDirectory(at: report.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "\(Date()) \(store.message)".write(to: report, atomically: true, encoding: .utf8)
        }
    }

    func activate(_ item: MenuItem) {
        if store.collapsed, let owner = try? bundle(item), !managedBundles.contains(owner) {
            store.message = "\(item.name)은(는) 접을 수 없어 메뉴바에서 직접 사용해 주세요."
            showError()
            return
        }
        guard task == nil, store.collapsed, !store.arranging,
              let baseline = HostedMenuSnapshot.read(),
              NativeVisibilityPolicy.maintenance(selectedPIDs: liveManagedPIDs, ownPID: getpid(), slots: baseline.slots) != .wait else { return }
        captureCurrentBaseline(baseline)
        store.arranging = true
        store.activity = "\(item.name) 여는 중…"
        menuOperationDiagnostics.begin(itemID: item.id)
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish(); menuOperationDiagnostics.finish() }
            do {
                let owner = try self.bundle(item)
                try await self.session.reveal(owner)
                menuOperationDiagnostics.record("native.revealed")
                let fresh = try await self.resolve(item, bundleID: owner)
                menuOperationDiagnostics.record("native.resolved")
                try await MenuSession.pressAndWait(fresh) { self.store.activity = "\(item.name) 메뉴 사용 중" }
                try await self.session.hide(self.managedBundles)
                menuOperationDiagnostics.record("native.rehidden")
                try await self.waitUntilHidden()
                menuOperationDiagnostics.record("native.verified")
                self.store.message = ""
                trace("native visibility menu returned \(item.id)")
            } catch {
                if let failureFile = menuFailureFile { try? menuOperationDiagnostics.saveFailure(error, to: failureFile) }
                await self.failOpen(error)
                self.showError()
            }
        }
    }

    /// Rejoining the bar can replace the AX object. Read a fresh element and
    /// match it to the one live host for the selected application before press.
    private func resolve(_ item: MenuItem, bundleID: String) async throws -> MenuItem {
        guard let delimiter = item.id.lastIndex(of: ":"), let index = Int(item.id[item.id.index(after: delimiter)...]) else {
            throw MenuBarVisibilitySession.Failure.notManaged
        }
        for _ in 0..<40 {
            try Task.checkCancellation()
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
                throw PlacementError("\(item.name)이 종료되어 메뉴를 열지 않았습니다.")
            }
            if let sample = HostedMenuSnapshot.read() {
                let matches = sample.slots.filter { $0.pid == app.processIdentifier }
                if !matches.isEmpty {
                    let root = AXUIElementCreateApplication(app.processIdentifier)
                    AXUIElementSetMessagingTimeout(root, 0.25)
                    if let bar = attribute(root, kAXExtrasMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
                       let elements = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
                       elements.count == 1, elements.indices.contains(index),
                       let frame = menuElementFrame(elements[index]), isInMenuBarStrip(frame),
                       matches.filter({ $0.frame.intersects(frame) }).count == 1 {
                        return MenuItem(id: item.id, name: item.name, icon: item.icon, element: elements[index], frame: frame)
                    }
                    if index == 0, let hosts = sample.singleItems(for: app.processIdentifier) {
                        let pointer = CGEvent(source: nil)?.location ?? .zero
                        let bounds = activeDisplayBounds().first { $0.contains(pointer) }
                        let onDisplay = hosts.filter { bounds?.intersects($0.frame) ?? false }
                        if onDisplay.count == 1, let host = onDisplay.first, isInMenuBarStrip(host.frame) {
                            return MenuItem(id: item.id, name: item.name, icon: item.icon, element: host.element, frame: host.frame)
                        }
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw PlacementError("\(item.name)의 아이콘이 다시 나타나지 않아 메뉴를 열지 않았습니다.")
    }

    func beginEditing() {
        restoreLayout(editing: true)
    }

    func recoverAfterWake() {
        // Wake/display notifications can arrive before AX is available. Keep
        // the current switches; the existing discovery timer retries validation.
        validate()
    }

    private func restoreLayout(editing: Bool) {
        guard task == nil, !store.arranging else { return }
        store.arranging = true
        store.activity = "항목 펼치는 중…"
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let notice = try await self.restoreSession()
                self.store.collapsed = false
                self.store.skippedIDs = []
                var visible = false
                for _ in 0..<40 {
                    let running = self.liveManagedPIDs
                    if let snapshot = HostedMenuSnapshot.read(), running.allSatisfy({ pid in snapshot.slots.contains { $0.pid == pid } }) { visible = true; break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard visible else { throw PlacementError("메뉴바 항목이 다시 나타나는 것을 확인하지 못했습니다.") }
                self.store.layoutEditing = editing
                self.store.message = Self.joined(editing ? "⌘ 키를 누른 채 폴더 왼쪽으로 옮긴 뒤 편집을 완료하세요." : "", notice)
                self.finish()
                self.store.refresh()
            } catch {
                await self.failOpen(error)
                self.finish()
            }
        }
    }

    /// One light check at the existing discovery interval; never continuously
    /// scan hidden app AX trees or overwrite the cached folder with an empty list.
    func validate() {
        guard task == nil, store.collapsed, !store.arranging else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let sample = HostedMenuSnapshot.read()
        trace("validate snapshot \(Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))ms")
        switch NativeVisibilityPolicy.maintenance(selectedPIDs: liveManagedPIDs, ownPID: getpid(), slots: sample?.slots) {
        case .wait, .keepHidden:
            return
        case .rehide:
            guard let sample else { return }
            captureCurrentBaseline(sample)
            store.arranging = true
            store.activity = "폴더 숨김 복구 중…"
            task = Task { [weak self] in
                guard let self else { return }
                defer { self.finish() }
                do {
                    try await self.session.hide(self.managedBundles, forceWrite: true)
                    try await self.waitUntilHidden()
                    self.store.message = ""
                    trace("native visibility reconciled after menu-bar change")
                } catch {
                    await self.failOpen(error)
                    self.showError()
                }
            }
        }
    }

    func restoreForQuit() async throws {
        let pending = task
        pending?.cancel()
        await pending?.value
        let notice = try await restoreSession()
        if !notice.isEmpty { trace(notice) }
        store.collapsed = false
        store.skippedIDs = []
    }
}
