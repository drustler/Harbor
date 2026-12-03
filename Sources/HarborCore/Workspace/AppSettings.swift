import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var defaultNewFileTemplateID = "plain-text"
    public var showHiddenByDefault = false
    public var openNewWindowsSplit = false
    public var defaultViewMode: ViewMode = .list

    public init() {}

    public static func load(from url: URL) -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return settings
    }

    public func save(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
