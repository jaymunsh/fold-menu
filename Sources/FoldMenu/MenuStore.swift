import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

func capturedStatusIcon(at point: CGPoint) -> NSImage? {
    guard let host = MenuTransport.host(at: point), host.visible,
          let cgImage = CGWindowListCreateImage(.null, .optionIncludingWindow, host.window,
                                                [.boundsIgnoreFraming, .bestResolution]) else { return nil }
    let image = NSImage(cgImage: cgImage, size: host.frame.size)
    // Menu-bar glyphs are normally monochrome. Mark the captured glyph as a
    // template so it follows the folder panel's light/dark foreground color.
    image.isTemplate = true
    return image
}

struct MenuItem: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
    let element: AXUIElement
    let frame: CGRect
}

@MainActor
final class MenuStore: ObservableObject {
    @Published var items: [MenuItem] = []
    @Published var trusted = AXIsProcessTrusted()
    @Published var message = ""
    // Scan coordination is not UI state. Publishing it invalidated both
    // hosting views at scan start/end even when their content was unchanged.
    var scanning = false
    @Published var arranging = false
    @Published var activity = ""
    @Published var borrowedCount = 0
    @Published var layoutEditing = false
    @Published var collapsed = false
    // Selected items left on the menu bar because they cannot be folded, with the reason.
    @Published var skippedReasons: [String: String] = [:]
    @Published var folderIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "folderIDs.v2") ?? [])
    private var refreshWaiters: [() -> Void] = []
    private var scanApplications: [NSRunningApplication] = []
    private var scanResults: [MenuItem] = []
    private var scanIcons: MenuIconIndex?
    var selected: [MenuItem] {
        items.filter { folderIDs.contains($0.id) }.sorted { $0.frame.minX < $1.frame.minX }
    }

    @discardableResult
    func captureFolderItems(leftOf folderX: CGFloat) -> Bool {
        if usesNativeVisibility {
            guard let snapshot = HostedMenuSnapshot.read(),
                  let own = snapshot.items.first(where: { $0.pid == getpid() }) else {
                message = "메뉴바 순서를 확인하지 못해 기존 선택을 유지합니다."
                return false
            }
            let before = Set(snapshot.items.filter { $0.displayIndex == own.displayIndex && $0.frame.midX < own.frame.midX }.map(\.pid))
            folderIDs = Set(items.filter { item in
                var pid: pid_t = 0
                return AXUIElementGetPid(item.element, &pid) == .success && before.contains(pid)
            }.map(\.id))
            UserDefaults.standard.set(Array(folderIDs), forKey: "folderIDs.v2")
            UserDefaults.standard.set(true, forKey: "layout.v2.completed")
            UserDefaults.standard.synchronize()
            return true
        }
        let displays = activeDisplayBounds()
        let visible = items.filter { MenuBarGeometry.contains($0.frame, displays: displays) }
        folderIDs = Set(visible.filter { $0.frame.midX < folderX }.map(\.id))
        UserDefaults.standard.set(Array(folderIDs), forKey: "folderIDs.v2")
        UserDefaults.standard.set(true, forKey: "layout.v2.completed")
        UserDefaults.standard.synchronize()
        return true
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        trusted = AXIsProcessTrustedWithOptions(options)
        if !trusted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func refresh(completion: (() -> Void)? = nil) {
        let currentTrust = AXIsProcessTrusted()
        if trusted != currentTrust { trusted = currentTrust }
        if let completion { refreshWaiters.append(completion) }
        guard trusted, !arranging else {
            let waiters = refreshWaiters
            refreshWaiters.removeAll()
            waiters.forEach { $0() }
            return
        }
        // A scan can take several seconds because some apps answer AX slowly.
        // Never finish editing against stale results while that scan is running.
        guard !scanning else { return }
        scanning = true
        let systemOwners: Set<String> = [
            "com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.TextInputMenuAgent",
            "com.apple.TextInputSwitcher", "com.apple.menuextra.clock", "com.apple.Spotlight"
        ]
        let applications = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !systemOwners.contains($0.bundleIdentifier ?? "")
                && !($0.bundleURL?.path.hasPrefix("/System/Library/Input Methods/") ?? false)
        }
        scanApplications = applications
        scanResults = []
        scanIcons = MenuIconIndex(items.map { ($0.id, $0.icon) })
        scanNextApplication(at: 0)
    }

    private func scanNextApplication(at index: Int) {
        guard index < scanApplications.count else {
            if usesNativeVisibility,
               let snapshot = HostedMenuSnapshot.read() {
                // Some hosted apps no longer publish AXExtrasMenuBar while
                // overflowed. Retain the real source element from MenuBarAgent.
                for app in scanApplications {
                    guard let owner = app.bundleIdentifier,
                          !scanResults.contains(where: { $0.id.hasPrefix(owner + ":") }),
                          let hosts = snapshot.singleItems(for: app.processIdentifier), let host = hosts.first else { continue }
                    let id = owner + ":0"
                    let icon = scanIcons?.icon(for: id) ?? app.icon ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)!
                    scanResults.append(MenuItem(id: id, name: app.localizedName ?? owner, icon: icon,
                                                element: host.element, frame: host.frame))
                }
            }
            // macOS 27 resolves fresh elements before every use; keep selected
            // items a scan misses (hidden or overflowed) so the folder stays listed.
            let retained = usesNativeVisibility
                ? items.filter { item in folderIDs.contains(item.id) && !scanResults.contains { $0.id == item.id } }
                : []
            items = (scanResults + retained).sorted { $0.frame.minX < $1.frame.minX }
            scanApplications = []
            scanResults = []
            scanIcons = nil
            scanning = false
            let waiters = refreshWaiters
            refreshWaiters.removeAll()
            waiters.forEach { $0() }
            return
        }

        let app = scanApplications[index]
        let appScanStarted = ProcessInfo.processInfo.systemUptime
        defer {
            let elapsed = ProcessInfo.processInfo.systemUptime - appScanStarted
            if elapsed >= 0.1 {
                menuOperationDiagnostics.record("scan.slowApp", detail: "owner=\(app.bundleIdentifier ?? "unknown") seconds=\(elapsed)")
            }
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        if let value = attribute(root, kAXExtrasMenuBarAttribute),
           CFGetTypeID(value) == AXUIElementGetTypeID() {
            let children = attribute(value as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []
            // One synchronous application pass only. Re-read after yielding
            // to the next application, never retain geometry across scans.
            let displays = activeDisplayBounds()
            for (childIndex, child) in children.enumerated() {
                guard let frame = menuElementFrame(child),
                      MenuBarGeometry.isInMenuBarLane(frame, displays: displays) else { continue }
                let owner = app.bundleIdentifier ?? app.executableURL?.path ?? String(app.processIdentifier)
                let id = "\(owner):\(childIndex)"
                let title = (attribute(child, kAXTitleAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (attribute(child, kAXDescriptionAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? app.localizedName ?? "Menu item"
                let icon = scanIcons?.icon(for: id)
                    ?? capturedStatusIcon(at: CGPoint(x: frame.midX, y: frame.midY))
                    ?? app.icon ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)!
                scanResults.append(MenuItem(id: id, name: title, icon: icon, element: child, frame: frame))
            }
        }
        // AX menu extras are reliable on the main thread on macOS 26. Yield
        // between applications so a slow app cannot freeze the settings UI.
        DispatchQueue.main.async { [weak self] in self?.scanNextApplication(at: index + 1) }
    }

    func syncNewParkedItems() {
        guard collapsed else { return }
        let displays = activeDisplayBounds()
        let parked = Set(items.filter {
            MenuBarGeometry.isParkedOffscreen($0.frame, displays: displays)
        }.map(\.id))
        let added = parked.subtracting(folderIDs)
        guard !added.isEmpty else { return }
        folderIDs.formUnion(added)
        UserDefaults.standard.set(Array(folderIDs), forKey: "folderIDs.v2")
        UserDefaults.standard.synchronize()
        message = "새 메뉴바 항목 \(added.count)개를 폴더에 추가했습니다."
    }

    struct AppChoice: Identifiable {
        let id: String
        let name: String
        let icon: NSImage
        let selected: Bool
        let detail: String?
    }

    /// macOS 27 settings rows: scanned menu-bar apps plus selected apps that
    /// are not running, selected first.
    var appChoices: [AppChoice] {
        func bundle(_ id: String) -> String { String(id[..<(id.lastIndex(of: ":") ?? id.endIndex)]) }
        func running(_ id: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundle(id)).isEmpty }
        func detail(_ id: String) -> String? { running(id) ? skippedReasons[id] : "실행 중 아님" }
        // System extras (Control Center, Spotlight) have no per-app switch; item
        // titles can be live values (a port count), so prefer the app's name.
        var rows = items.filter { folderIDs.contains($0.id) || !bundle($0.id).hasPrefix("com.apple.") }.map { item in
            AppChoice(id: item.id,
                      name: NSRunningApplication.runningApplications(withBundleIdentifier: bundle(item.id)).first?.localizedName ?? item.name,
                      icon: item.icon, selected: folderIDs.contains(item.id), detail: detail(item.id))
        }
        for id in folderIDs where !items.contains(where: { $0.id == id }) {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle(id))
            rows.append(AppChoice(id: id,
                                  name: url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundle(id),
                                  icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)!,
                                  selected: true, detail: detail(id)))
        }
        return rows.sorted { ($0.selected ? 0 : 1, $0.name.localizedLowercase) < ($1.selected ? 0 : 1, $1.name.localizedLowercase) }
    }

    func setSelected(_ id: String, _ selected: Bool) {
        if selected { folderIDs.insert(id) } else { folderIDs.remove(id) }
        UserDefaults.standard.set(Array(folderIDs), forKey: "folderIDs.v2")
        UserDefaults.standard.set(true, forKey: "layout.v2.completed")
    }

}
