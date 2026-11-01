import AppKit
import ApplicationServices

// Live check: opens one configured folder item, observes its real popup,
// sends Escape to that popup's owning process, and verifies native re-hiding.
// No menu command is selected. Do not run concurrently with manual menu use.
guard CommandLine.arguments.count == 3 else {
    fputs("Usage: swift scripts/verify-native-visibility.swift <panel-label> <bundle-id>\n", stderr); exit(2)
}
let label = CommandLine.arguments[1]
let bundleID = CommandLine.arguments[2]
func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, key as CFString, &value) == .success ? value : nil
}
func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
          let s = attr(e, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var origin = CGPoint.zero; var size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: origin, size: size)
}
func fail(_ reason: String) -> Never { fputs("FAIL: \(reason)\n", stderr); exit(1) }
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.leneu.foldmenu").first,
      let target = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
      let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else { fail("Required process unavailable") }
let root = AXUIElementCreateApplication(app.processIdentifier)
AXUIElementSetMessagingTimeout(root, 0.5)
func find(_ label: String, in e: AXUIElement, depth: Int = 0) -> AXUIElement? {
    guard depth < 15 else { return nil }
    if attr(e, kAXRoleAttribute) as? String == kAXButtonRole,
       attr(e, kAXDescriptionAttribute) as? String == label { return e }
    for child in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        if let match = find(label, in: child, depth: depth + 1) { return match }
    }
    return nil
}
func button() -> AXUIElement? {
    for window in attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
        if let result = find(label, in: window) { return result }
    }
    return nil
}
if button() == nil {
    guard let bar = attr(root, kAXExtrasMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
          let folder = (attr(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement])?.first(where: {
              attr($0, kAXDescriptionAttribute) as? String == "Fold Menu"
          }), let rect = frame(folder) else { fail("Native folder unavailable") }
    let point = CGPoint(x: rect.midX, y: rect.midY)
    let cursor = CGEvent(source: nil)?.location
    CGWarpMouseCursorPosition(point)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
        event?.setIntegerValueField(.mouseEventClickState, value: 1)
        event?.post(tap: .cghidEventTap)
        usleep(50000)
    }
    if let cursor { CGWarpMouseCursorPosition(cursor) }
}
func wait(_ condition: () -> Bool, seconds: Double = 6) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    repeat { if condition() { return true }; usleep(50000) } while Date() < end
    return false
}
guard wait({ button() != nil }), let control = button() else { fail("Folder item unavailable") }
let owners: Set<pid_t> = [target.processIdentifier, agent.processIdentifier]
func popups() -> [CGWindowID: pid_t] {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    var result: [CGWindowID: pid_t] = [:]
    for w in windows {
        guard let pid = w[kCGWindowOwnerPID as String] as? NSNumber, owners.contains(pid.int32Value),
              let layer = w[kCGWindowLayer as String] as? Int, layer > 0, layer != 25, layer <= 101,
              let id = w[kCGWindowNumber as String] as? NSNumber else { continue }
        result[id.uint32Value] = pid.int32Value
    }
    return result
}
let before = Set(popups().keys)
let press = AXUIElementPerformAction(control, kAXPressAction as CFString)
guard press == .success || press == .cannotComplete else { fail("Panel press failed: \(press.rawValue)") }
var opened: [CGWindowID: pid_t] = [:]
guard wait({ opened = popups().filter { !before.contains($0.key) }; return !opened.isEmpty }) else { fail("No real menu observed for \(label)") }
print("PASS: \(label) real menu \(opened.keys.sorted())")
usleep(600000) // Let the app independently observe the open menu before dismissal.
for pid in Set(opened.values) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)
        event?.flags = []
        event?.postToPid(pid)
    }
}
guard wait({ Set(popups().keys).isDisjoint(with: opened.keys) }) else { fail("Targeted Escape did not close the menu") }
let agentRoot = AXUIElementCreateApplication(agent.processIdentifier)
func targetAbsent() -> Bool {
    guard let windows = attr(agentRoot, kAXWindowsAttribute) as? [AXUIElement], !windows.isEmpty else { return false }
    for window in windows {
        guard let slots = attr(window, kAXChildrenAttribute) as? [AXUIElement] else { return false }
        for slot in slots {
            for content in attr(slot, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                var pid: pid_t = 0
                if AXUIElementGetPid(content, &pid) == .success, pid == target.processIdentifier { return false }
            }
        }
    }
    return true
}
guard wait(targetAbsent) else { fail("\(label) remained on the menu bar") }
print("PASS: \(label) menu dismissed and item hidden again")
