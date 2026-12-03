import Foundation

public enum PathFormat {
    case absolute, tilde, shellQuoted
}

/// Paths as text for the clipboard: one per line, never escaped (except `.shellQuoted`).
public func formatPaths(_ urls: [URL], as format: PathFormat, home: URL) -> String {
    let homePath = home.standardizedFileURL.path
    return urls.map { url -> String in
        if let remote = RemoteLocation(url: url) {
            return format == .shellQuoted ? shellQuote(remote.display) : remote.display
        }
        let path = url.standardizedFileURL.path
        switch format {
        case .absolute:
            return path
        case .tilde:
            if path == homePath { return "~" }
            if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
            return path
        case .shellQuoted:
            return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
    }.joined(separator: "\n")
}

public struct Breadcrumb: Equatable {
    public let title: String
    public let url: URL
}

/// `~ › Documents › Projects` under home; `<Volume> › Applications` elsewhere.
public func breadcrumbs(for url: URL, home: URL) -> [Breadcrumb] {
    if url.isPhotoLibrary { return [Breadcrumb(title: PhotoLibraryPane.title, url: url)] }
    if let pane = SpotlightPane(url: url) { return [Breadcrumb(title: pane.breadcrumbTitle, url: url)] }
    if let remote = RemoteLocation(url: url) {
        var loc = remote
        var crumbs: [Breadcrumb] = []
        while true {
            crumbs.insert(Breadcrumb(title: loc.name, url: loc.url), at: 0)
            guard let up = loc.parent else { break }
            loc = up
        }
        return crumbs
    }
    let path = url.standardizedFileURL.path
    let homePath = home.standardizedFileURL.path
    var crumbs: [Breadcrumb] = []
    var current: String
    var rest: [String]
    if path == homePath || path.hasPrefix(homePath + "/") {
        crumbs.append(Breadcrumb(title: "~", url: URL(fileURLWithPath: homePath, isDirectory: true)))
        current = homePath
        rest = path.dropFirst(homePath.count).split(separator: "/").map(String.init)
    } else {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let volumeName = (try? root.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName) ?? "Macintosh HD"
        crumbs.append(Breadcrumb(title: volumeName, url: root))
        current = ""
        rest = path.split(separator: "/").map(String.init)
    }
    for part in rest {
        current += "/" + part
        crumbs.append(Breadcrumb(title: part, url: URL(fileURLWithPath: current, isDirectory: true)))
    }
    return crumbs
}

/// The closest folder at or above `url` that still exists (falls back to `/`).
public func nearestExistingAncestor(of url: URL, fileManager: FileManager = .default) -> URL {
    var current = url.standardizedFileURL
    while current.path != "/" {
        var isDir: ObjCBool = false
        if fileManager.fileExists(atPath: current.path, isDirectory: &isDir), isDir.boolValue {
            return current
        }
        current = current.deletingLastPathComponent()
    }
    return URL(fileURLWithPath: "/", isDirectory: true)
}
