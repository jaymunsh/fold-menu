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
    /// One selected item as observed before folding.
    struct Candidate {
        let id: String
        let pid: Int32?
        let slotCount: Int
        let extrasCount: Int?
        let hasSingleHost: Bool
    }
    /// System switches are per application: an item is foldable only when
    /// hiding its application hides exactly that one selected item.
    static func foldable(_ candidates: [Candidate]) -> Set<String> {
        let perPID = Dictionary(grouping: candidates.compactMap(\.pid), by: { $0 }).mapValues(\.count)
        return Set(candidates.filter { candidate in
            guard let pid = candidate.pid else { return false }
            return candidate.slotCount > 0 && perPID[pid] == 1
                && (candidate.extrasCount ?? 1) <= 1 && candidate.hasSingleHost
        }.map(\.id))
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
        return counts(slots, excluding: [ownPID]) == expectedOthers
    }
}
