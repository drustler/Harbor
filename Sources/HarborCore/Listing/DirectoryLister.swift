import Foundation

public enum ListingError: Error, Equatable, Sendable {
    case notFound, permissionDenied, notADirectory
    case other(String)
}

/// Reads folder contents off the main thread with all metadata prefetched.
public struct DirectoryLister: Sendable {
    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey,
        .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey, .nameKey,
    ]

    public init() {}

    public func list(_ url: URL, showHidden: Bool) async throws(ListingError) -> [FileItem] {
        let result: Result<[FileItem], ListingError> = await Task.detached(priority: .userInitiated) {
            Self.listSync(url, showHidden: showHidden)
        }.value
        return try result.get()
    }

    static func listSync(_ url: URL, showHidden: Bool) -> Result<[FileItem], ListingError> {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return .failure(.notFound) }
        guard isDir.boolValue else { return .failure(.notADirectory) }
        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                              options: showHidden ? [] : [.skipsHiddenFiles])
        } catch let error as NSError {
            switch (error.domain, error.code) {
            case (NSCocoaErrorDomain, NSFileReadNoPermissionError): return .failure(.permissionDenied)
            case (NSCocoaErrorDomain, NSFileReadNoSuchFileError): return .failure(.notFound)
            case (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)): return .failure(.permissionDenied)
            default:
                if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
                   underlying.domain == NSPOSIXErrorDomain,
                   underlying.code == Int(EACCES) || underlying.code == Int(EPERM) {
                    return .failure(.permissionDenied)
                }
                return .failure(.other(error.localizedDescription))
            }
        }
        return .success(urls.map(makeItem))
    }

    static func makeItem(_ url: URL) -> FileItem {
        let v = try? url.resourceValues(forKeys: Set(keys))
        let isSymlink = v?.isSymbolicLink ?? false
        var isDirectory = v?.isDirectory ?? false
        var isPackage = v?.isPackage ?? false
        var broken = false
        if isSymlink {
            let target = url.resolvingSymlinksInPath()
            var targetIsDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: target.path, isDirectory: &targetIsDir) {
                isDirectory = targetIsDir.boolValue
                isPackage = (try? target.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            } else {
                broken = true
            }
        }
        let name = v?.name ?? url.lastPathComponent
        return FileItem(url: url, name: name, isDirectory: isDirectory, isPackage: isPackage,
                        isHidden: v?.isHidden ?? name.hasPrefix("."), isSymlink: isSymlink, isBrokenSymlink: broken,
                        size: isDirectory && !isPackage ? nil : (v?.fileSize).map(Int64.init),
                        modified: v?.contentModificationDate, kind: v?.localizedTypeDescription ?? "Document",
                        tags: readTags(url))
    }
}

/// Sorts like Finder: natural name order; folders count as smallest by size; ties by name.
public func sortItems(_ items: [FileItem], by order: SortOrder) -> [FileItem] {
    func byName(_ a: FileItem, _ b: FileItem) -> ComparisonResult {
        a.name.localizedStandardCompare(b.name)
    }
    return items.sorted { a, b in
        let primary: ComparisonResult
        switch order.key {
        case .name:
            primary = byName(a, b)
        case .modified:
            let x = a.modified ?? .distantPast, y = b.modified ?? .distantPast
            primary = x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case .size:
            let x = a.size ?? -1, y = b.size ?? -1
            primary = x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case .kind:
            primary = a.kind.localizedStandardCompare(b.kind)
        }
        if primary == .orderedSame { return byName(a, b) == .orderedAscending }
        return order.ascending ? primary == .orderedAscending : primary == .orderedDescending
    }
}
