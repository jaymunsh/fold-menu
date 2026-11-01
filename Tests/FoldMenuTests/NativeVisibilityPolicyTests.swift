import CoreGraphics

enum NativeVisibilityPolicyTests {
    static func run() {
        typealias Slot = NativeVisibilityPolicy.Slot
        let folder = Slot(pid: 99, frame: CGRect(x: 1100, y: 0, width: 38, height: 39))
        let other = Slot(pid: 3, frame: CGRect(x: 1138, y: 0, width: 47, height: 39))
        let shown = Slot(pid: 1, frame: CGRect(x: 1060, y: 0, width: 40, height: 39))
        precondition(NativeVisibilityPolicy.hidden(selectedPIDs: [1, 2], ownPID: 99, expectedOthers: [3: 1], slots: [folder, other]))
        precondition(!NativeVisibilityPolicy.hidden(selectedPIDs: [1, 2], ownPID: 99, expectedOthers: [3: 1], slots: [folder, other, shown]))
        precondition(!NativeVisibilityPolicy.hidden(selectedPIDs: [1, 2], ownPID: 99, expectedOthers: [3: 1], slots: [folder]), "Do not accept disappearance of an unselected app")
        let wide = Slot(pid: 99, frame: CGRect(x: 1000, y: 0, width: 176, height: 39))
        precondition(!NativeVisibilityPolicy.hidden(selectedPIDs: [1, 2], ownPID: 99, expectedOthers: [3: 1], slots: [wide, other]), "The folder must never reserve a wide blank region")
        precondition(!NativeVisibilityPolicy.hidden(selectedPIDs: [1, 2], ownPID: 99, expectedOthers: [3: 1], slots: [other]), "A missing folder cannot prove usable folding")
        let secondFolder = Slot(pid: 99, frame: CGRect(x: 1100, y: -1080, width: 38, height: 39))
        let secondOther = Slot(pid: 3, frame: CGRect(x: 1138, y: -1080, width: 47, height: 39))
        precondition(NativeVisibilityPolicy.hidden(selectedPIDs: [1, 2], ownPID: 99, expectedOthers: [3: 2], slots: [folder, other, secondFolder, secondOther], expectedOwnSlots: 2))
        precondition(!NativeVisibilityPolicy.hidden(selectedPIDs: [1, 2], ownPID: 99, expectedOthers: [3: 2], slots: [folder, other, secondOther], expectedOwnSlots: 2), "Keep the native folder on every observed menu bar")
        // Maintenance must not undo hiding when unrelated applications change.
        let newApp = Slot(pid: 44, frame: CGRect(x: 1000, y: 0, width: 30, height: 39))
        func action(_ slots: [Slot]?, selected: Set<Int32> = [1, 2]) -> NativeVisibilityPolicy.MaintenanceAction {
            NativeVisibilityPolicy.maintenance(selectedPIDs: selected, ownPID: 99, slots: slots)
        }
        precondition(action([folder, other, newApp]) == .keepHidden, "Launching another menu-bar app must not unfold selected apps")
        precondition(action([folder]) == .keepHidden, "Quitting another app must not unfold selected apps")
        precondition(action(nil) == .wait, "Unavailable AX after lock/wake must not restore switches")
        precondition(action([]) == .wait, "An empty transition sample must wait")
        precondition(action([other]) == .wait, "Wait for our menu bar to return")
        precondition(action([folder, secondFolder, other, secondOther]) == .keepHidden, "Display changes must not unfold apps")
        precondition(action([folder, other, shown]) == .rehide, "A visible managed app needs re-hiding")
        precondition(action([folder, other], selected: []) == .keepHidden, "Closed managed apps do not invalidate hiding")
        precondition(action([folder, other, newApp], selected: [44]) == .rehide, "Resolve restarted apps by their current PID")
        print("PASS: native hiding preserves unselected slots and requires a normal-sized folder")
    }
}
