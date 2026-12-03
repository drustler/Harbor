import Foundation

/// One entry in a folder listing.
public struct FileItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    /// True for folders and for symlinks that point at folders.
    public let isDirectory: Bool
    /// Bundles such as `.app` that open instead of being browsed into.
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymlink: Bool
    public let isBrokenSymlink: Bool
    /// nil for folders.
    public let size: Int64?
    public let modified: Date?
    public let kind: String
    /// Finder tags (local files only).
    public var tags: [FileTag]

    public init(url: URL, name: String, isDirectory: Bool, isPackage: Bool, isHidden: Bool, isSymlink: Bool,
                isBrokenSymlink: Bool, size: Int64?, modified: Date?, kind: String, tags: [FileTag] = []) {
        self.tags = tags
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymlink = isSymlink
        self.isBrokenSymlink = isBrokenSymlink
        self.size = size
        self.modified = modified
        self.kind = kind
    }

    /// Folders you can browse into (not packages).
    public var isBrowsable: Bool { isDirectory && !isPackage }
}
