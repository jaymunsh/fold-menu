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
        func candidate(_ id: String, pid: Int32?, slots: Int = 1, extras: Int? = 1, single: Bool = true) -> NativeVisibilityPolicy.Candidate {
            .init(id: id, pid: pid, slotCount: slots, extrasCount: extras, hasSingleHost: single)
        }
        let foldable = NativeVisibilityPolicy.foldable
        precondition(foldable([candidate("a:0", pid: 1), candidate("b:0", pid: 2)]) == ["a:0", "b:0"])
        precondition(foldable([candidate("a:0", pid: 1), candidate("a:1", pid: 1), candidate("b:0", pid: 2)]) == ["b:0"],
                     "Two selected items of one app share one switch; skip both, keep the rest")
        precondition(foldable([candidate("a:0", pid: 1, extras: 2), candidate("b:0", pid: 2)]) == ["b:0"],
                     "Hiding the app would also hide its unselected item")
        precondition(foldable([candidate("a:0", pid: 1, extras: nil)]) == ["a:0"],
                     "Hosted apps may not publish AXExtrasMenuBar")
        precondition(foldable([candidate("a:0", pid: nil), candidate("b:0", pid: 2, slots: 0),
                               candidate("c:0", pid: 3, single: false)]).isEmpty)
        precondition(foldable([]).isEmpty)
        print("PASS: native hiding preserves unselected slots and requires a normal-sized folder")
    }
}
