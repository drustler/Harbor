import Foundation

public enum PinColor: String, Codable, CaseIterable, Sendable {
    case blue, purple, pink, red, orange, yellow, green, gray
}

public enum PinSymbols {
    public static let all = ["folder", "star", "briefcase", "house", "desktopcomputer", "doc",
                             "arrow.down.circle", "photo", "music.note", "film", "hammer", "book",
                             "cloud", "tray"]
}

public struct Pin: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var displayName: String
    public var symbol: String
    public var color: PinColor
    /// Bookmark data so renamed/moved folders are followed. Empty if it couldn't be made.
    public var bookmark: Data
    public var lastKnownPath: String
    /// Set for a server folder: then `bookmark` is empty and `lastKnownPath` is `host:/path`.
    public var remote: RemoteLocation? = nil
}

public struct PinGroup: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var isCollapsed: Bool
    public var pins: [Pin]
}

public enum PinResolution: Equatable, Sendable {
    case available(URL)
    case missing
}
