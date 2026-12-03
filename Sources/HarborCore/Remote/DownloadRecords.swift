import Foundation

/// Size and modification time of a file, as it was when Harbor downloaded it.
public struct FileStamp: Codable, Equatable, Sendable {
    public let size: Int64
    public let mtime: Int64
    public init(size: Int64, mtime: Int64) { self.size = size; self.mtime = mtime }
}

/// Where a downloaded folder came from, and what each file looked like after download.
public struct DownloadRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var source: RemoteLocation
    /// Paths relative to the folder, `/`-separated.
    public var files: [String: FileStamp]

    public init(id: UUID, source: RemoteLocation, files: [String: FileStamp]) {
        self.id = id
        self.source = source
        self.files = files
    }
}

/// The folder carries an extended attribute with the record's id (so renaming or moving
/// it keeps the link); the record itself is a JSON file in Harbor's support folder.
public struct DownloadRecords: Sendable {
    static let attribute = "org.harbor.download-id"
    let store: URL

    public init(store: URL) { self.store = store }

    /// `~/Library/Application Support/Harbor/downloads`.
    public static func standard() throws -> DownloadRecords {
        let url = try AppPaths.supportFolder().appendingPathComponent("downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return DownloadRecords(store: url)
    }

    public func record(for folder: URL) -> DownloadRecord? {
        guard let id = Self.readID(folder),
              let data = try? Data(contentsOf: store.appendingPathComponent("\(id.uuidString).json")) else { return nil }
        return try? JSONDecoder().decode(DownloadRecord.self, from: data)
    }

    public func save(_ record: DownloadRecord, for folder: URL) throws {
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(record)
        try data.write(to: store.appendingPathComponent("\(record.id.uuidString).json"), options: .atomic)
        let value = Array(record.id.uuidString.utf8)
        let status = folder.path.withCString { path in
            setxattr(path, Self.attribute, value, value.count, 0, XATTR_NOFOLLOW)
        }
        if status != 0 { throw FileOpError.failed(path: folder.path, reason: String(cString: strerror(errno))) }
    }

    static func readID(_ folder: URL) -> UUID? {
        var buffer = [UInt8](repeating: 0, count: 64)
        let n = folder.path.withCString { getxattr($0, attribute, &buffer, buffer.count, 0, XATTR_NOFOLLOW) }
        guard n > 0 else { return nil }
        return UUID(uuidString: String(decoding: buffer[0..<n], as: UTF8.self))
    }

    /// Stamps of every file below `folder`, not following links, skipping `.harbor-partial`.
    public static func stamps(in folder: URL) -> [String: FileStamp] {
        var result: [String: FileStamp] = [:]
        let root = folder.standardizedFileURL.path
        let fm = FileManager.default
        guard let walker = fm.enumerator(atPath: root) else { return [:] }
        while let rel = walker.nextObject() as? String {
            let name = (rel as NSString).lastPathComponent
            if name == ".harbor-partial" { walker.skipDescendants(); continue }
            guard let attrs = try? fm.attributesOfItem(atPath: root + "/" + rel),
                  let type = attrs[.type] as? FileAttributeType, type != .typeDirectory else { continue }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let mtime = Int64(((attrs[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970.rounded(.down))
            result[rel] = FileStamp(size: size, mtime: mtime)
        }
        return result
    }
}
