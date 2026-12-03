import Darwin
import Foundation

/// Finder's tag colors, numbered the way Finder stores them.
public enum TagColor: Int, Sendable, Hashable, CaseIterable {
    case none = 0, gray, green, purple, blue, yellow, red, orange

    /// Finder's menu order; ⌃1…⌃7 follow it.
    public static let menuOrder: [TagColor] = [.red, .orange, .yellow, .green, .blue, .purple, .gray]

    /// The name Finder gives this color's tag (English first; German Finder names are recognized too).
    public var standardName: String { Self.names[self]?.first ?? "" }

    static let names: [TagColor: [String]] = [
        .red: ["Red", "Rot"], .orange: ["Orange"], .yellow: ["Yellow", "Gelb"], .green: ["Green", "Grün"],
        .blue: ["Blue", "Blau"], .purple: ["Purple", "Lila"], .gray: ["Gray", "Grau"],
    ]

    static func standard(named name: String) -> TagColor? {
        names.first { $0.value.contains(name) }?.key
    }
}

/// One Finder tag: a name and an optional color.
public struct FileTag: Hashable, Sendable {
    public let name: String
    public let color: TagColor

    public init(name: String, color: TagColor) {
        self.name = name
        self.color = color
    }

    /// The standard tag for a color, e.g. "Red".
    public init(color: TagColor) {
        self.init(name: color.standardName, color: color)
    }

    /// Finder writes `"Name\nColor"`; tags set by other apps may be just `"Name"`.
    init(finderString s: String) {
        let parts = s.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let name = String(parts[0])
        // Apps that set tags by name store color 0; Finder still shows "Blue" in blue.
        if parts.count == 2, let n = Int(parts[1]), let c = TagColor(rawValue: n), c != .none {
            self.init(name: name, color: c)
        } else {
            self.init(name: name, color: TagColor.standard(named: name) ?? .none)
        }
    }

    var finderString: String { "\(name)\n\(color.rawValue)" }

    /// Is this the standard tag for `color` (in any language Finder uses)?
    public func isStandard(_ color: TagColor) -> Bool {
        color != .none && self.color == color && TagColor.standard(named: name) == color
    }
}

let tagsAttribute = "com.apple.metadata:_kMDItemUserTags"

/// The tags on an item (not following symlinks), as Finder shows them.
public func readTags(_ url: URL) -> [FileTag] {
    let path = url.path
    let size = getxattr(path, tagsAttribute, nil, 0, 0, XATTR_NOFOLLOW)
    guard size > 0 else { return [] }
    var data = Data(count: size)
    let read = data.withUnsafeMutableBytes { getxattr(path, tagsAttribute, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
    guard read > 0,
          let strings = try? PropertyListSerialization.propertyList(from: data.prefix(read), format: nil) as? [String]
    else { return [] }
    return strings.map(FileTag.init(finderString:))
}

public enum TagError: Error, Equatable, Sendable {
    case failed(String)
}

/// Replaces an item's tags. Finder, Spotlight and Harbor all read this storage.
public func writeTags(_ tags: [FileTag], to url: URL) throws(TagError) {
    let path = url.path
    if tags.isEmpty {
        if removexattr(path, tagsAttribute, XATTR_NOFOLLOW) != 0 && errno != ENOATTR {
            throw .failed(String(cString: strerror(errno)))
        }
        return
    }
    let data: Data
    do {
        data = try PropertyListSerialization.data(fromPropertyList: tags.map(\.finderString), format: .binary, options: 0)
    } catch {
        throw .failed(error.localizedDescription)
    }
    let result = data.withUnsafeBytes { setxattr(path, tagsAttribute, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
    if result != 0 { throw .failed(String(cString: strerror(errno))) }
}

/// ⌃1…⌃7 and the color dots in the Tags menu: if every item has the color, remove it
/// from all; otherwise add it to the ones missing it.
public func toggling(_ color: TagColor, in tagSets: [[FileTag]]) -> [[FileTag]] {
    let allHave = tagSets.allSatisfy { $0.contains { $0.isStandard(color) } }
    return tagSets.map { tags in
        if allHave { return tags.filter { !$0.isStandard(color) } }
        return tags.contains { $0.isStandard(color) } ? tags : tags + [FileTag(color: color)]
    }
}

/// The same for a named tag (matched by name).
public func toggling(_ tag: FileTag, in tagSets: [[FileTag]]) -> [[FileTag]] {
    let allHave = tagSets.allSatisfy { $0.contains { $0.name == tag.name } }
    return tagSets.map { tags in
        if allHave { return tags.filter { $0.name != tag.name } }
        return tags.contains { $0.name == tag.name } ? tags : tags + [tag]
    }
}

// MARK: Tag search (sidebar Tags)

/// A pane showing every file with one tag, found with Spotlight.
public struct TagSearch: Hashable, Sendable {
    public let name: String
    public init(name: String) { self.name = name }

    static let scheme = "harbor-tag"

    public init?(url: URL) {
        guard url.scheme == Self.scheme,
              let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "name" })?.value,
              !name.isEmpty else { return nil }
        self.name = name
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = Self.scheme
        c.host = "tag"
        c.queryItems = [URLQueryItem(name: "name", value: name)]
        return c.url!
    }

    var spotlightQuery: String {
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "kMDItemUserTags == \"\(escaped)\""
    }

    /// Every file with this tag that Spotlight knows of.
    public func search() async throws(ListingError) -> [FileItem] {
        try await spotlightItems(spotlightQuery)
    }
}

/// Every item matching a Spotlight query, listed like folder contents.
func spotlightItems(_ query: String) async throws(ListingError) -> [FileItem] {
    let result: ProcessResult
    do {
        result = try await runProcess(URL(fileURLWithPath: "/usr/bin/mdfind"), ["-0", query])
    } catch {
        throw .other(error.message)
    }
    guard result.status == 0 else { throw .other(result.stderr) }
    let paths = result.stdout.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    return await Task.detached(priority: .userInitiated) {
        paths.map { DirectoryLister.makeItem(URL(fileURLWithPath: $0)) }
    }.value
}

/// A pane of Spotlight results instead of a folder: Recents or one tag.
public enum SpotlightPane: Hashable, Sendable {
    case recents
    case tag(TagSearch)

    static let recentsScheme = "harbor-recents"

    public init?(url: URL) {
        if url.scheme == Self.recentsScheme { self = .recents; return }
        guard let tag = TagSearch(url: url) else { return nil }
        self = .tag(tag)
    }

    public var url: URL {
        switch self {
        case .recents: URL(string: "\(Self.recentsScheme)://recents")!
        case .tag(let tag): tag.url
        }
    }

    /// Tab title.
    public var title: String {
        switch self {
        case .recents: "Recents"
        case .tag(let tag): tag.name
        }
    }

    /// Path bar title.
    var breadcrumbTitle: String {
        switch self {
        case .recents: "Recents"
        case .tag(let tag): "Tag “\(tag.name)”"
        }
    }

    /// Recents is Finder's: files opened in the last 30 days, no folders, no apps.
    var query: String {
        switch self {
        case .recents: #"kMDItemLastUsedDate >= $time.today(-30) && kMDItemContentType != "public.folder" && kMDItemContentTypeTree != "com.apple.application""#
        case .tag(let tag): tag.spotlightQuery
        }
    }

    public func search() async throws(ListingError) -> [FileItem] {
        try await spotlightItems(query)
    }
}

public extension URL {
    /// A sidebar tag's search results, not a folder.
    var isTagSearch: Bool { scheme == TagSearch.scheme }
    /// Recents or a tag: Spotlight results, not a folder. Nothing can be created or dropped "here".
    var isSearchResults: Bool { SpotlightPane(url: self) != nil }
}
