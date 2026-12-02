import AppKit
import ApplicationServices

if let index = CommandLine.arguments.firstIndex(of: "--visibility-watchdog"),
   CommandLine.arguments.count == index + 4,
   let pid = Int32(CommandLine.arguments[index + 1]) {
    MenuBarVisibilitySession.watchParent(pid: pid, owner: CommandLine.arguments[index + 2],
                                         journal: URL(fileURLWithPath: CommandLine.arguments[index + 3]))
} else if CommandLine.arguments.contains("--scan-diagnose") {
    print("Accessibility: \(AXIsProcessTrusted() ? "granted" : "required")")
    for runningApp in NSWorkspace.shared.runningApplications where runningApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
        let root = AXUIElementCreateApplication(runningApp.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        guard let value = attribute(root, kAXExtrasMenuBarAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
        let children = attribute(value as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []
        for (index, child) in children.enumerated() {
            let frame = menuElementFrame(child).map { NSStringFromRect($0) } ?? "no-frame"
            let title = attribute(child, kAXTitleAttribute) as? String ?? ""
            print("\(runningApp.bundleIdentifier ?? "no-bundle") [\(index)] \(frame) \(title)")
        }
    }
} else if CommandLine.arguments.contains("--diagnose") {
    print("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
    print("Accessibility: \(AXIsProcessTrusted() ? "granted" : "required")")
    print("Menu-bar mode: one folder item; manual horizontal editing only")
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
