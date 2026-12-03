import Foundation

/// Locations of Harbor's own data under ~/Library/Application Support/Harbor.
public enum AppPaths {
    public static func supportFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let url = home.appendingPathComponent("Library/Application Support/Harbor", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static func templates(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let url = try supportFolder(home: home).appendingPathComponent("Templates", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static func pinsFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        try supportFolder(home: home).appendingPathComponent("pins.json")
    }

    public static func serversFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        try supportFolder(home: home).appendingPathComponent("servers.json")
    }

    public static func sessionFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        try supportFolder(home: home).appendingPathComponent("session.json")
    }

    public static func settingsFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        try supportFolder(home: home).appendingPathComponent("settings.json")
    }

    /// ~/Library/Caches/Harbor: server connection sockets and Quick Look copies.
    public static func caches(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let url = home.appendingPathComponent("Library/Caches/Harbor", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
