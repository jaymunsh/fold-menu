import AppKit
import ApplicationServices

/// macOS 27 keeps a real, square status item. Only the selected applications'
/// system visibility switches change; no spacer or overlay covers the bar.
/// `reconcile()` is the one path that moves the managed set toward the
/// selection: startup, "다시 접기", checkbox changes and the 5-second check.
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
    // Apps that cannot be folded in this run, by the PID that failed. A
    // relaunch (new PID) or re-checking the app in settings retries it.
    private var blocked: [String: (pid: pid_t, reason: String)] = [:]
    // A selection change arrived while another operation was running.
    private var pendingReconcile = false
    // After a fail-open, automatic checks stop until the user acts again, so
    // a persistent failure cannot unfold and refold the bar every 5 seconds.
    private var autoSuspended = false

    init(store: MenuStore, folder: NSStatusItem, showError: @escaping () -> Void) {
        self.store = store
        self.folder = folder
        self.showError = showError
    }

    /// Returns a notice for the user when some journaled rows no longer exist.
    func recoverBeforeStartup() async throws -> String {
        carriedNotice = skippedNotice(try await session.recoverPreviousSession())
        return carriedNotice
    }

    private func skippedNotice(_ bundles: [String]) -> String {
        bundles.isEmpty ? "" : "시스템 설정에서 찾지 못한 \(names(bundles))은(는) 복구하지 못했습니다. 보이지 않으면 시스템 설정 → 메뉴바에서 켜 주세요."
    }

    /// Restores this session's switches and ends it.
    private func restoreSession() async throws -> String {
        let skipped = try await session.restore()
        managedBundles = []
        return skippedNotice(skipped)
    }

    private static func joined(_ message: String, _ notice: String) -> String {
        [message, notice].filter { !$0.isEmpty }.joined(separator: " ")
    }

    func cancel() { task?.cancel() }

    private func bundle(_ item: MenuItem) throws -> String {
        guard let owner = Self.bundleID(of: item.id) else { throw MenuBarVisibilitySession.Failure.notManaged }
        return owner
    }

    private static func bundleID(of id: String) -> String? {
        guard let delimiter = id.lastIndex(of: ":") else { return nil }
        return String(id[..<delimiter])
    }

    private var selectedBundles: Set<String> { Set(store.folderIDs.compactMap(Self.bundleID(of:))) }

    private func names(_ bundles: [String]) -> String {
        bundles.sorted().map { bundle in
            store.items.first { Self.bundleID(of: $0.id) == bundle }?.name
                ?? NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.localizedName
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map {
                    FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
                }
                ?? bundle
        }.joined(separator: ", ")
    }

    /// Explicit fold request (startup, "다시 접기"): resumes automatic checks.
    func collapse() {
        autoSuspended = false
        reconcile()
    }

    /// The selection was edited in settings. Re-checked apps are retried.
    func selectionChanged(unblocking bundles: Set<String>) {
        for bundle in bundles { blocked[bundle] = nil }
        autoSuspended = false
        reconcile()
    }

    /// The 5-second check.
    func validate() {
        guard !autoSuspended else { return }
        reconcile()
    }

    func recoverAfterWake() {
        // Wake/display notifications can arrive before AX is available. Keep
        // the current switches; the existing discovery timer retries.
        validate()
    }

    private func reconcile() {
        guard task == nil, !store.arranging else { pendingReconcile = true; return }
        guard !store.layoutEditing else { return }
        let started = ProcessInfo.processInfo.systemUptime
        guard let sample = HostedMenuSnapshot.read() else { return }
        trace("validate snapshot \(Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))ms")
        let visible = appSamples(sample)
        // Block by the PID that owns the slot; one bundle can have several processes.
        let slotPIDs = Dictionary(visible.map { ($0.bundle, $0.pid) }, uniquingKeysWith: { first, _ in first })
        let plan = NativeVisibilityPolicy.plan(selected: selectedBundles, managed: managedBundles,
                                               visible: visible, blocked: blocked.mapValues(\.pid))
        var skipped = plan.skipped
        for (bundle, entry) in blocked where skipped[bundle] != nil { skipped[bundle] = entry.reason }
        guard !plan.add.isEmpty || !plan.remove.isEmpty else {
            setSkipped(skipped)
            maintain(sample)
            return
        }
        let target = managedBundles.subtracting(plan.remove).union(plan.add)
        addPanelItems(for: plan.add, from: sample)
        store.arranging = true
        store.activity = plan.add.isEmpty ? "폴더에서 꺼내는 중…" : "폴더 접는 중…"
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish() }
            do {
                let managed = try await self.session.manage(target)
                self.managedBundles = managed
                for bundle in target.subtracting(managed) {
                    self.block(bundle, pid: slotPIDs[bundle] ?? 0, reason: NativeVisibilityPolicy.switchUnavailableReason, skipped: &skipped)
                }
                self.selectedPIDs = self.liveManagedPIDs
                self.expectedOwnSlots = sample.slots.filter { $0.pid == getpid() }.count
                self.expectedOthers = NativeVisibilityPolicy.counts(sample.slots, excluding: self.selectedPIDs.union([getpid()]))
                try await self.waitUntilHiddenIsolating(&skipped)
                self.store.collapsed = !self.managedBundles.isEmpty
                self.setSkipped(skipped)
                let newlySkipped = plan.add.filter { skipped[$0] != nil }
                self.store.message = Self.joined(
                    newlySkipped.isEmpty ? "" : "\(self.names(Array(newlySkipped)))은(는) 접을 수 없어 메뉴바에 둡니다.",
                    self.carriedNotice)
                self.carriedNotice = ""
                trace("native visibility reconciled managed=\(self.managedBundles.sorted()) added=\(plan.add.sorted()) removed=\(plan.remove.sorted()) skipped=\(skipped.keys.sorted())")
            } catch {
                await self.failOpen(error)
                self.showError()
            }
        }
    }

    /// Running, selected, unmanaged applications that occupy a menu-bar slot.
    private func appSamples(_ sample: HostedMenuSnapshot) -> [NativeVisibilityPolicy.AppSample] {
        let wanted = selectedBundles.subtracting(managedBundles)
        guard !wanted.isEmpty else { return [] }
        return NSWorkspace.shared.runningApplications.compactMap { app in
            let pid = app.processIdentifier
            guard let bundle = app.bundleIdentifier, wanted.contains(bundle),
                  sample.slots.contains(where: { $0.pid == pid }) else { return nil }
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.25)
            let extrasCount = attribute(root, kAXExtrasMenuBarAttribute).flatMap { extras -> Int? in
                guard CFGetTypeID(extras) == AXUIElementGetTypeID() else { return nil }
                return (attribute(extras as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement])?.count
            }
            return .init(bundle: bundle, pid: pid, extrasCount: extrasCount, hasSingleHost: sample.singleItems(for: pid) != nil)
        }
    }

    /// Apps launched after the last scan still need a panel entry.
    private func addPanelItems(for bundles: Set<String>, from sample: HostedMenuSnapshot) {
        for bundle in bundles {
            guard let id = store.folderIDs.first(where: { Self.bundleID(of: $0) == bundle }),
                  !store.items.contains(where: { $0.id == id }),
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first,
                  let host = sample.singleItems(for: app.processIdentifier)?.first else { continue }
            let icon = app.icon ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)!
            store.items.append(MenuItem(id: id, name: app.localizedName ?? bundle, icon: icon, element: host.element, frame: host.frame))
        }
    }

    private func block(_ bundle: String, pid: pid_t, reason: String, skipped: inout [String: String]) {
        blocked[bundle] = (pid, reason)
        skipped[bundle] = reason
    }

    private func setSkipped(_ reasons: [String: String]) {
        let byID = Dictionary(uniqueKeysWithValues: store.folderIDs.compactMap { id in
            Self.bundleID(of: id).flatMap { reasons[$0] }.map { (id, $0) }
        })
        if store.skippedReasons != byID { store.skippedReasons = byID }
    }

    /// A managed app that is visible again (for example after a relaunch) is hidden again.
    private func maintain(_ sample: HostedMenuSnapshot) {
        guard store.collapsed,
              NativeVisibilityPolicy.maintenance(selectedPIDs: liveManagedPIDs, ownPID: getpid(), slots: sample.slots) == .rehide else { return }
        captureCurrentBaseline(sample)
        store.arranging = true
        store.activity = "폴더 숨김 복구 중…"
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.finish() }
            do {
                try await self.session.hide(self.managedBundles, forceWrite: true)
                var skipped = self.store.skippedReasons.reduce(into: [String: String]()) { result, entry in
                    if let bundle = Self.bundleID(of: entry.key) { result[bundle] = entry.value }
                }
                try await self.waitUntilHiddenIsolating(&skipped)
                self.store.collapsed = !self.managedBundles.isEmpty
                self.setSkipped(skipped)
                trace("native visibility reconciled after menu-bar change")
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

    /// If some managed apps stay visible (their switch does not control their
    /// item), release only those and verify the rest once more.
    private func waitUntilHiddenIsolating(_ skipped: inout [String: String]) async throws {
        do {
            try await waitUntilHidden()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard let sample = HostedMenuSnapshot.read() else { throw error }
            let stuck = NSWorkspace.shared.runningApplications.compactMap { app -> (bundle: String, pid: pid_t)? in
                guard let bundle = app.bundleIdentifier, managedBundles.contains(bundle),
                      sample.slots.contains(where: { $0.pid == app.processIdentifier }) else { return nil }
                return (bundle, app.processIdentifier)
            }
            guard !stuck.isEmpty else { throw error }
            for app in stuck { block(app.bundle, pid: app.pid, reason: NativeVisibilityPolicy.notAppliedReason, skipped: &skipped) }
            managedBundles = try await session.manage(managedBundles.subtracting(stuck.map(\.bundle)))
            captureCurrentBaseline(sample)
            trace("native visibility released apps macOS did not hide: \(stuck.map(\.bundle).sorted())")
            try await waitUntilHidden()
        }
    }

    private func finish() {
        task = nil
        store.arranging = false
        store.activity = ""
        if pendingReconcile {
            pendingReconcile = false
            DispatchQueue.main.async { [weak self] in self?.reconcile() }
        }
    }

    private func failOpen(_ error: Error) async {
        autoSuspended = true
        do {
            let notice = try await restoreSession()
            store.collapsed = false
            store.skippedReasons = [:]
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
            let reason = store.skippedReasons[item.id].map { " (\($0))" } ?? ""
            store.message = "\(item.name)은(는) 접을 수 없어 메뉴바에서 직접 사용해 주세요.\(reason)"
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
                // A cancelled task cannot write settings; re-hide in a fresh one.
                await Task { await self.rehideAfterMenuFailure(error, item: item) }.value
                self.showError()
            }
        }
    }

    /// One app's menu failing must not unfold the folder. Hide the managed set
    /// again; only if that cannot be verified, fail open as before.
    private func rehideAfterMenuFailure(_ error: Error, item: MenuItem) async {
        do {
            try await session.hide(managedBundles, forceWrite: true)
            try await waitUntilHidden()
            let reason = error is CancellationError ? "\(item.name) 메뉴 대기를 취소했습니다." : error.localizedDescription
            store.message = "\(reason) 다른 항목은 폴더에 그대로 있습니다."
            trace("native visibility kept folded after menu failure: \(item.id)")
        } catch {
            await failOpen(error)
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

    private func restoreLayout(editing: Bool) {
        guard task == nil, !store.arranging else { return }
        store.arranging = true
        store.activity = "항목 펼치는 중…"
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let released = self.liveManagedPIDs
                let notice = try await self.restoreSession()
                self.store.collapsed = false
                self.store.skippedReasons = [:]
                var visible = false
                for _ in 0..<40 {
                    if let snapshot = HostedMenuSnapshot.read(), released.allSatisfy({ pid in snapshot.slots.contains { $0.pid == pid } }) { visible = true; break }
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

    func restoreForQuit() async throws {
        let pending = task
        pending?.cancel()
        await pending?.value
        let notice = try await restoreSession()
        if !notice.isEmpty { trace(notice) }
        store.collapsed = false
        store.skippedReasons = [:]
    }
}
