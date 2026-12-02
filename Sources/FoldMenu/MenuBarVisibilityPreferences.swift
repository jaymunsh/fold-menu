import Foundation

/// The system's per-app switches, not a global assessment-mode restriction.
/// Unknown fields and non-bundle rows are retained byte-for-byte as values.
enum MenuBarVisibilityPreferences {
    enum Failure: LocalizedError {
        case invalidFormat, missingTarget
        var errorDescription: String? {
            switch self {
            case .invalidFormat: return "현재 macOS의 메뉴바 설정 형식을 확인할 수 없습니다. 항목은 펼친 상태로 유지합니다."
            case .missingTarget: return "시스템 메뉴바 설정에서 선택한 앱을 찾지 못했습니다."
            }
        }
    }

    private static func decode(_ data: Data) throws -> ([String: Any], [Any]) {
        guard let outer = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let encoded = outer["trackedApplications"] as? Data,
              let rows = try? PropertyListSerialization.propertyList(from: encoded, format: nil) as? [Any],
              rows.count.isMultiple(of: 2) else { throw Failure.invalidFormat }
        return (outer, rows)
    }

    private static func identifier(_ key: Any) -> String? {
        ((key as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String
    }

    // Some applications host their menu item in a helper bundle (Docker).
    // Only accept the explicit, unambiguous one-item association supplied by
    // macOS; never infer ownership from a bundle prefix or application name.
    /// `hideable: false` returns every row's identifiers: what we once hid must
    /// stay restorable even if macOS later rewrites the row's locations.
    private static func identifiers(_ key: Any, entry: [String: Any], hideable: Bool = true) -> Set<String> {
        guard let owner = identifier(key) else { return [] }
        // A switch whose listed items are all bare executables outside any app
        // bundle (e.g. a helper run from this app's terminal) controls those
        // items, not the owner's. Ad-hoc signed apps list their own executable
        // inside their .app bundle, and that row remains the owner's switch.
        if hideable, let locations = entry["menuItemLocations"] as? [Any], !locations.isEmpty,
           locations.allSatisfy({ identifier($0) == nil && !isAppBundleExecutable($0) }) { return [] }
        var ids: Set<String> = [owner]
        if let locations = entry["menuItemLocations"] as? [Any], locations.count == 1,
           let helper = identifier(locations[0]) { ids.insert(helper) }
        return ids
    }

    private static func isAppBundleExecutable(_ location: Any) -> Bool {
        let adhoc = ((location as? [String: Any])?["adhocBinary"] as? [String: Any])?["_0"] as? [String: Any]
        return (adhoc?["relative"] as? String)?.contains(".app/Contents/MacOS/") == true
    }

    static func states(_ data: Data, hideable: Bool = true) throws -> [String: Bool] {
        try switches(data, hideable: hideable).mapValues(\.allowed)
    }

    /// Each identifier (helper aliases included) → the bundle ID of the row
    /// that owns its switch. Recovery uses it when a helper link disappears.
    static func rowOwners(_ data: Data) throws -> [String: String] {
        try switches(data).mapValues(\.row)
    }

    private static func switches(_ data: Data, hideable: Bool = true) throws -> [String: (allowed: Bool, row: String)] {
        let (_, rows) = try decode(data)
        var result: [String: (allowed: Bool, row: String)] = [:]
        for offset in stride(from: 0, to: rows.count, by: 2) {
            guard let row = identifier(rows[offset]) else { continue }
            guard let entry = rows[offset + 1] as? [String: Any],
                  let allowed = entry["isAllowed"] as? Bool else { throw Failure.invalidFormat }
            for id in identifiers(rows[offset], entry: entry, hideable: hideable) {
                guard result[id] == nil else { throw Failure.invalidFormat }
                result[id] = (allowed, row)
            }
        }
        return result
    }

    static func updating(_ data: Data, changes: [String: Bool]) throws -> Data {
        let available = try states(data, hideable: false)
        guard changes.keys.allSatisfy({ available[$0] != nil }) else { throw Failure.missingTarget }
        var (outer, rows) = try decode(data)
        for offset in stride(from: 0, to: rows.count, by: 2) {
            guard var entry = rows[offset + 1] as? [String: Any] else { continue }
            let requested = Set(identifiers(rows[offset], entry: entry, hideable: false).compactMap { changes[$0] })
            guard requested.count <= 1 else { throw Failure.invalidFormat }
            guard let allowed = requested.first else { continue }
            entry["isAllowed"] = allowed
            rows[offset + 1] = entry
        }
        outer["trackedApplications"] = try PropertyListSerialization.data(fromPropertyList: rows, format: .binary, options: 0)
        return try PropertyListSerialization.data(fromPropertyList: outer, format: .binary, options: 0)
    }
}
