import Foundation

/// A user-selected file grant is narrower than Full Disk Access. The bookmark
/// is used by both the app and its recovery helper; no unrelated file is used.
enum MenuBarVisibilityAccess {
    private static let key = "menuBarSettingsFileBookmark.v1"
    static var expectedURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
    }
    static var hasSavedSelection: Bool { UserDefaults.standard.data(forKey: key) != nil }

    static func activateSavedBookmark() {
        guard let data = UserDefaults.standard.data(forKey: key) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              url.standardizedFileURL == expectedURL.standardizedFileURL else { return }
        _ = url.startAccessingSecurityScopedResource()
        if stale, let replacement = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(replacement, forKey: key)
        }
    }

    static func saveSelection(_ url: URL) throws {
        guard url.standardizedFileURL == expectedURL.standardizedFileURL else { throw MenuBarVisibilityPreferences.Failure.invalidFormat }
        _ = url.startAccessingSecurityScopedResource()
        let data = try Data(contentsOf: url)
        _ = try MenuBarVisibilityPreferences.states(data)
        let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: key)
        UserDefaults.standard.synchronize()
    }
}
