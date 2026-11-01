import AppKit
import ApplicationServices

func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, name as CFString, &result)
    return error == .success ? result : nil
}
func children(_ element: AXUIElement, _ name: String = kAXChildrenAttribute) -> [AXUIElement] {
    value(element, name) as? [AXUIElement] ?? []
}
func rect(_ element: AXUIElement) -> CGRect? {
    guard let p = value(element, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
          let s = value(element, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: point, size: size)
}
func pid(_ element: AXUIElement) -> pid_t? {
    var result: pid_t = 0
    return AXUIElementGetPid(element, &result) == .success ? result : nil
}
guard AXIsProcessTrusted() else { fputs("Accessibility permission required\n", stderr); exit(1) }
guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else {
    fputs("MenuBarAgent unavailable\n", stderr); exit(1)
}
let root = AXUIElementCreateApplication(agent.processIdentifier)
AXUIElementSetMessagingTimeout(root, 1)
var windowValue: CFTypeRef?
let status = AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &windowValue)
guard status == .success, let windows = windowValue as? [AXUIElement], !windows.isEmpty else {
    fputs("MenuBarAgent windows unavailable: \(status.rawValue)\n", stderr); exit(1)
}
print("macOS=\(ProcessInfo.processInfo.operatingSystemVersionString) windows=\(windows.count)")
for window in windows {
    print("window=\(String(describing: rect(window)))")
    for slot in children(window) {
        let content = children(slot).first
        let owner = content.flatMap(pid).flatMap(NSRunningApplication.init(processIdentifier:))
        let role = value(slot, kAXRoleAttribute) as? String ?? "?"
        let title = value(slot, kAXTitleAttribute) as? String ?? ""
        print("slot=\(String(describing: rect(slot))) role=\(role) owner=\(owner?.bundleIdentifier ?? "none") title=\(title)")
    }
}
