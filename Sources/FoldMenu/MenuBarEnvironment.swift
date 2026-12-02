import AppKit
import ApplicationServices
import CoreGraphics

let usesNativeVisibility = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27

@MainActor let menuOperationDiagnostics = MenuOperationDiagnostics()
let menuFailureFile = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
    .appendingPathComponent("dev.leneu.foldmenu/last-menu-failure.json")

func trace(_ message: String) {
    guard CommandLine.arguments.contains("--trace") else { return }
    FileHandle.standardError.write(Data("\(Date()) \(message)\n".utf8))
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

func isInMenuBarStrip(_ frame: CGRect) -> Bool {
    MenuBarGeometry.contains(frame, displays: activeDisplayBounds())
}

func activeDisplayBounds() -> [CGRect] {
    var count: UInt32 = 0
    CGGetActiveDisplayList(0, nil, &count)
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetActiveDisplayList(count, &ids, &count)
    return ids.map(CGDisplayBounds)
}
