import Foundation
import Observation

/// The user's pinned folders, organised into named groups, saved as JSON.
@MainActor @Observable
public final class PinStore {
    public private(set) var groups: [PinGroup]
    let fileURL: URL
    let home: URL

    public init(fileURL: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.fileURL = fileURL
        self.home = home
        self.groups = []
        if let data = try? Data(contentsOf: fileURL) {
            if let decoded = try? JSONDecoder().decode([PinGroup].self, from: data) {
                groups = decoded
                addApplicationsOnce()
                return
            }
            // Never lose a file we can't read: keep it beside the new one.
            let backup = fileURL.deletingLastPathComponent().appendingPathComponent("pins.json.bak")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: fileURL, to: backup)
        }
        groups = [Self.seededFavorites(home: home)]
        markMigrated(Self.applicationsMigration)
    }

    static let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
    static let applicationsMigration = "applications-favorite"
    var migrationsFile: URL { fileURL.deletingLastPathComponent().appendingPathComponent("pins.migrations") }

    func hasMigrated(_ name: String) -> Bool {
        ((try? String(contentsOf: migrationsFile, encoding: .utf8)) ?? "").split(separator: "\n").contains { $0 == name }
    }

    func markMigrated(_ name: String) {
        guard !hasMigrated(name) else { return }
        let done = ((try? String(contentsOf: migrationsFile, encoding: .utf8)) ?? "") + name + "\n"
        try? done.write(to: migrationsFile, atomically: true, encoding: .utf8)
    }

    /// Sidebars from before Applications was a favorite get it once; if the user unpins it, it stays gone.
    func addApplicationsOnce() {
        guard !hasMigrated(Self.applicationsMigration) else { return }
        markMigrated(Self.applicationsMigration)
        let path = Self.applications.standardizedFileURL.path
        guard !groups.lazy.flatMap(\.pins).contains(where: { $0.lastKnownPath == path }) else { return }
        let g = groups.firstIndex { $0.name == "Favorites" } ?? 0
        guard groups.indices.contains(g) else { return }
        groups[g].pins.append(Self.makePin(Self.applications, name: "Applications", symbol: "square.grid.2x2"))
        saveQuietly()
    }

    static func makePin(_ url: URL, name: String? = nil, symbol: String = "folder") -> Pin {
        if let remote = RemoteLocation(url: url) {
            return Pin(id: UUID(), displayName: name ?? remote.name, symbol: "server.rack", color: .blue,
                       bookmark: Data(), lastKnownPath: remote.display, remote: remote)
        }
        let bookmark = (try? url.bookmarkData()) ?? Data()
        return Pin(id: UUID(), displayName: name ?? url.lastPathComponent, symbol: symbol, color: .blue,
                   bookmark: bookmark, lastKnownPath: url.standardizedFileURL.path)
    }

    static func seededFavorites(home: URL) -> PinGroup {
        let pins = [
            makePin(home, name: "Home", symbol: "house"),
            makePin(home.appendingPathComponent("Desktop"), name: "Desktop", symbol: "desktopcomputer"),
            makePin(home.appendingPathComponent("Documents"), name: "Documents", symbol: "doc"),
            makePin(home.appendingPathComponent("Downloads"), name: "Downloads", symbol: "arrow.down.circle"),
            makePin(applications, name: "Applications", symbol: "square.grid.2x2"),
        ]
        return PinGroup(id: UUID(), name: "Favorites", isCollapsed: false, pins: pins)
    }

    public func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(groups).write(to: fileURL, options: .atomic)
    }

    func saveQuietly() { try? save() }

    // MARK: Groups

    @discardableResult
    public func addGroup(name: String) -> UUID {
        let group = PinGroup(id: UUID(), name: name, isCollapsed: false, pins: [])
        groups.append(group)
        saveQuietly()
        return group.id
    }

    public func renameGroup(_ id: UUID, to name: String) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].name = name
        saveQuietly()
    }

    public func removeGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        saveQuietly()
    }

    public func moveGroups(from source: IndexSet, to destination: Int) {
        // Same semantics as SwiftUI's move(fromOffsets:toOffset:).
        let moving = source.map { groups[$0] }
        let before = source.filter { $0 < destination }.count
        for i in source.reversed() { groups.remove(at: i) }
        groups.insert(contentsOf: moving, at: min(destination - before, groups.count))
        saveQuietly()
    }

    public func setCollapsed(_ id: UUID, _ collapsed: Bool) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].isCollapsed = collapsed
        saveQuietly()
    }

    // MARK: Pins

    func location(of pinID: UUID) -> (group: Int, pin: Int)? {
        for (g, group) in groups.enumerated() {
            if let p = group.pins.firstIndex(where: { $0.id == pinID }) { return (g, p) }
        }
        return nil
    }

    @discardableResult
    public func pin(_ url: URL, toGroup groupID: UUID? = nil, at index: Int? = nil) throws -> Pin {
        let path = RemoteLocation(url: url)?.display ?? url.standardizedFileURL.path
        if let existing = groups.lazy.flatMap(\.pins).first(where: { $0.lastKnownPath == path }) {
            return existing
        }
        if groups.isEmpty {
            groups.append(PinGroup(id: UUID(), name: "Favorites", isCollapsed: false, pins: []))
        }
        let g = groupID.flatMap { id in groups.firstIndex { $0.id == id } } ?? 0
        let pin = Self.makePin(url)
        let at = min(index ?? groups[g].pins.count, groups[g].pins.count)
        groups[g].pins.insert(pin, at: at)
        saveQuietly()
        return pin
    }

    public func unpin(_ id: UUID) {
        guard let loc = location(of: id) else { return }
        groups[loc.group].pins.remove(at: loc.pin)
        saveQuietly()
    }

    public func movePin(_ id: UUID, toGroup groupID: UUID, at index: Int) {
        guard let loc = location(of: id) else { return }
        let pin = groups[loc.group].pins.remove(at: loc.pin)
        guard let g = groups.firstIndex(where: { $0.id == groupID }) else {
            groups[loc.group].pins.insert(pin, at: loc.pin)
            return
        }
        groups[g].pins.insert(pin, at: min(max(index, 0), groups[g].pins.count))
        saveQuietly()
    }

    public func updatePin(_ id: UUID, displayName: String?, symbol: String?, color: PinColor?) {
        guard let loc = location(of: id) else { return }
        if let displayName { groups[loc.group].pins[loc.pin].displayName = displayName }
        if let symbol { groups[loc.group].pins[loc.pin].symbol = symbol }
        if let color { groups[loc.group].pins[loc.pin].color = color }
        saveQuietly()
    }

    /// Finds the pinned folder, following renames/moves via its bookmark.
    public func resolve(_ pin: Pin) -> PinResolution {
        if let remote = pin.remote { return .available(remote.url) }   // can't check a server offline
        var resolved: URL?
        var stale = false
        if !pin.bookmark.isEmpty {
            resolved = try? URL(resolvingBookmarkData: pin.bookmark, options: [.withoutUI, .withoutMounting],
                                bookmarkDataIsStale: &stale)
        }
        if resolved == nil, FileManager.default.fileExists(atPath: pin.lastKnownPath) {
            resolved = URL(fileURLWithPath: pin.lastKnownPath)
            stale = true
        }
        guard let url = resolved else { return .missing }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return .missing }
        let path = url.standardizedFileURL.path
        if stale || path != pin.lastKnownPath, let loc = location(of: pin.id) {
            groups[loc.group].pins[loc.pin].lastKnownPath = path
            if let fresh = try? url.bookmarkData() { groups[loc.group].pins[loc.pin].bookmark = fresh }
            saveQuietly()
        }
        return .available(URL(fileURLWithPath: path, isDirectory: true))
    }

    public func relocate(_ id: UUID, to url: URL) throws {
        guard let loc = location(of: id) else { return }
        groups[loc.group].pins[loc.pin].bookmark = try url.bookmarkData()
        groups[loc.group].pins[loc.pin].lastKnownPath = url.standardizedFileURL.path
        saveQuietly()
    }

    /// The first nine pins in sidebar order; they get ⌘1…⌘9.
    public var shortcutPins: [Pin] {
        Array(groups.flatMap(\.pins).prefix(9))
    }
}
