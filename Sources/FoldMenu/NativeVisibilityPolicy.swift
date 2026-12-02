import CoreGraphics

/// Native hiding is verified by disappearance, not offscreen or overlapping
/// geometry. Every unselected host must remain and the folder stays compact.
enum NativeVisibilityPolicy {
    struct Slot {
        let pid: Int32
        let frame: CGRect
    }
    static func counts(_ slots: [Slot], excluding pids: Set<Int32>) -> [Int32: Int] {
        slots.reduce(into: [:]) { result, slot in
            if !pids.contains(slot.pid) { result[slot.pid, default: 0] += 1 }
        }
    }
    /// One running application with at least one slot on the menu bar.
    struct AppSample {
        let bundle: String
        let pid: Int32
        let extrasCount: Int?
        let hasSingleHost: Bool
    }
    struct Plan {
        var add: Set<String> = []
        var remove: Set<String> = []
        var skipped: [String: String] = [:]
    }
    static let multipleItemsReason = "메뉴바 항목이 여러 개라 따로 숨길 수 없습니다"
    static let switchUnavailableReason = "시스템 설정에서 꺼져 있거나 찾을 수 없습니다"
    static let notAppliedReason = "macOS가 숨김을 적용하지 않았습니다"

    /// The difference between the selection and the managed set. System
    /// switches are per application, so an app is added only when hiding it
    /// hides exactly its one item. `blocked` holds apps macOS would not hide,
    /// by the PID that failed; a relaunch (new PID) is tried again.
    static func plan(selected: Set<String>, managed: Set<String>, visible: [AppSample], blocked: [String: Int32]) -> Plan {
        var plan = Plan(remove: managed.subtracting(selected))
        for app in visible where selected.contains(app.bundle) && !managed.contains(app.bundle) {
            if blocked[app.bundle] == app.pid { plan.skipped[app.bundle] = notAppliedReason }
            else if (app.extrasCount ?? 1) > 1 || !app.hasSingleHost { plan.skipped[app.bundle] = multipleItemsReason }
            else { plan.add.insert(app.bundle) }
        }
        return plan
    }
    enum MaintenanceAction { case wait, keepHidden, rehide }
    // Initial mutation verifies every unrelated slot. Later observations must
    // allow apps/displays to come and go without restoring managed switches.
    static func maintenance(selectedPIDs: Set<Int32>, ownPID: Int32, slots: [Slot]?) -> MaintenanceAction {
        guard let slots else { return .wait }
        let own = slots.filter { $0.pid == ownPID }
        guard !own.isEmpty, own.allSatisfy({ $0.frame.width >= 20 && $0.frame.width <= 80 }) else { return .wait }
        return slots.contains(where: { selectedPIDs.contains($0.pid) }) ? .rehide : .keepHidden
    }
    static func hidden(selectedPIDs: Set<Int32>, ownPID: Int32, expectedOthers: [Int32: Int], slots: [Slot], expectedOwnSlots: Int = 1) -> Bool {
        let own = slots.filter { $0.pid == ownPID }
        guard expectedOwnSlots > 0, own.count == expectedOwnSlots,
              own.allSatisfy({ $0.frame.width >= 20 && $0.frame.width <= 80 }),
              !slots.contains(where: { selectedPIDs.contains($0.pid) }) else { return false }
        // Every unselected app must remain; apps launched or released while
        // verifying may add slots.
        let observed = counts(slots, excluding: [ownPID])
        return expectedOthers.allSatisfy { observed[$0.key, default: 0] >= $0.value }
    }
}
