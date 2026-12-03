import Foundation

public enum ViewMode: String, Codable, Sendable { case list, icons }
public enum SortKey: String, Codable, Sendable { case name, modified, size, kind }

public struct SortOrder: Codable, Equatable, Sendable {
    public var key: SortKey = .name
    public var ascending = true
    public init(key: SortKey = .name, ascending: Bool = true) {
        self.key = key
        self.ascending = ascending
    }
}

/// One tab: the folder it shows plus its own back/forward history.
public struct TabState: Codable, Identifiable, Equatable, Sendable {
    static let historyLimit = 50

    public let id: UUID
    public private(set) var url: URL
    public private(set) var back: [URL] = []
    public private(set) var forward: [URL] = []
    public var viewMode: ViewMode
    public var sort = SortOrder()
    public var iconSize: Double = 96

    public init(url: URL, viewMode: ViewMode = .list) {
        self.id = UUID()
        self.url = url
        self.viewMode = viewMode
    }

    public var canGoBack: Bool { !back.isEmpty }
    public var canGoForward: Bool { !forward.isEmpty }

    public mutating func navigate(to newURL: URL) {
        guard newURL.standardizedFileURL != url.standardizedFileURL else { return }
        back.append(url)
        if back.count > Self.historyLimit { back.removeFirst(back.count - Self.historyLimit) }
        forward.removeAll()
        url = newURL
    }

    /// Same place under its real name (a server's `~` once resolved): no history entry.
    public mutating func replaceURL(_ newURL: URL) {
        url = newURL
    }

    public mutating func goBack() -> Bool {
        guard let previous = back.popLast() else { return false }
        forward.append(url)
        url = previous
        return true
    }

    public mutating func goForward() -> Bool {
        guard let next = forward.popLast() else { return false }
        back.append(url)
        url = next
        return true
    }

    /// If this tab's folder is gone, move to the closest folder above it that exists.
    public mutating func repairIfMissing(fileManager: FileManager = .default) {
        guard !url.isRemote, !url.isVirtualPane else { return }   // a server can't be checked offline; Recents, tags and Photos are no folders
        let nearest = nearestExistingAncestor(of: url, fileManager: fileManager)
        if nearest.standardizedFileURL.path != url.standardizedFileURL.path {
            url = nearest
        }
    }
}
