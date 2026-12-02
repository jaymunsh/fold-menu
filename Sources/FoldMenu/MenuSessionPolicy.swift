struct MenuSessionPolicy {
    private(set) var appeared = false
    private var emptySamples = 0

    // App windows (0) and persistent status items (25) cannot hold a menu open.
    // macOS 27 also accepts transient overlays up to the screen-saver level
    // (1000): some apps (Claude) open a custom full-screen popup there.
    static func isPopupLayer(_ layer: Int, allowOverlays: Bool = false) -> Bool {
        layer > 0 && layer != 25 && layer <= (allowOverlays ? 1000 : 101)
    }

    mutating func observe(hasPopup: Bool) -> Bool {
        if hasPopup { appeared = true; emptySamples = 0 }
        else if appeared { emptySamples += 1 }
        return emptySamples >= 3
    }
}
