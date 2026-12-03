import Foundation

/// Saves and restores open windows, panes and tabs.
public struct SessionStore: Sendable {
    let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Restored windows; tabs whose folders vanished move to the nearest existing parent.
    public func load() -> [WindowState] {
        guard let data = try? Data(contentsOf: fileURL),
              var windows = try? JSONDecoder().decode([WindowState].self, from: data) else { return [] }
        for w in windows.indices {
            for p in windows[w].panes.indices {
                for t in windows[w].panes[p].tabs.indices {
                    windows[w].panes[p].tabs[t].repairIfMissing()
                }
            }
        }
        return windows
    }

    public func save(_ windows: [WindowState]) throws {
        try JSONEncoder().encode(windows).write(to: fileURL, options: .atomic)
    }
}
