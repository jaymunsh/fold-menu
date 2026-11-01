import AppKit
import ApplicationServices

/// A fresh MenuBarAgent accessibility sample. No per-item WindowServer IDs
/// exist on macOS 27; a missing or incomplete tree is never a valid sample.
struct HostedMenuSnapshot {
    struct Item {
        let pid: pid_t
        let frame: CGRect
        let element: AXUIElement
        let displayIndex: Int
    }
    let slots: [NativeVisibilityPolicy.Slot]
    let items: [Item]

    func singleItems(for pid: pid_t) -> [Item]? {
        let matches = items.filter { $0.pid == pid }
        guard !matches.isEmpty,
              Dictionary(grouping: matches, by: \.displayIndex).values.allSatisfy({ $0.count == 1 }) else { return nil }
        return matches
    }

    static func read() -> HostedMenuSnapshot? {
        guard AXIsProcessTrusted(),
              let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else { return nil }
        let root = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        func read(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let windows = read(root, kAXWindowsAttribute) as? [AXUIElement], !windows.isEmpty else { return nil }
        var slots: [NativeVisibilityPolicy.Slot] = []
        var items: [Item] = []
        for (displayIndex, window) in windows.enumerated() {
            guard let hostFrame = menuElementFrame(window),
                  let children = read(window, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
            for element in children {
                guard let frame = menuElementFrame(element),
                      let role = read(element, kAXRoleAttribute) as? String else { return nil }
                if role == kAXButtonRole {
                    guard hostFrame.contains(frame) else { return nil }
                    continue
                }
                guard role == kAXGroupRole else { continue }
                guard let children = read(element, kAXChildrenAttribute) as? [AXUIElement],
                      let content = children.first else { return nil }
                var pid: pid_t = 0
                guard AXUIElementGetPid(content, &pid) == .success, pid > 0 else { return nil }
                slots.append(.init(pid: pid, frame: frame))
                items.append(Item(pid: pid, frame: frame, element: content, displayIndex: displayIndex))
            }
        }
        return HostedMenuSnapshot(slots: slots, items: items)
    }
}
