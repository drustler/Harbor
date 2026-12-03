import Foundation

public enum PathResolution: Equatable {
    case directory(URL)
    case file(URL)
    case remote(RemoteLocation)
    case invalid
}

/// Turns what a person types or pastes into the path bar into a location.
public struct PathInput {
    let home: URL
    let fileManager: FileManager

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, fileManager: FileManager = .default) {
        self.home = home
        self.fileManager = fileManager
    }

    /// Cleans up pasted text: whitespace, surrounding quotes, `\ ` escapes, file:// URLs.
    func clean(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2, let first = s.first, let last = s.last,
           (first == "'" && last == "'") || (first == "\"" && last == "\"") {
            s = String(s.dropFirst().dropLast())
        }
        if s.hasPrefix("file://"), let url = URL(string: s), url.isFileURL {
            return url.path
        }
        // Undo shell escaping of spaces and other characters ("My\ Folder").
        var out = ""
        var escaping = false
        for ch in s {
            if escaping { out.append(ch); escaping = false }
            else if ch == "\\" { escaping = true }
            else { out.append(ch) }
        }
        if escaping { out.append("\\") }
        return out
    }

    /// Absolute, standardized path for `text`; `~` means home, relative paths start at `base`.
    func absolutePath(_ text: String, relativeTo base: URL) -> String {
        let s = clean(text)
        let raw: String
        if s == "~" { raw = home.path }
        else if s.hasPrefix("~/") { raw = home.path + "/" + s.dropFirst(2) }
        else if s.hasPrefix("/") { raw = s }
        else { raw = base.path + "/" + s }
        return (raw as NSString).standardizingPath
    }

    public func expand(_ text: String, relativeTo base: URL) -> URL {
        URL(fileURLWithPath: absolutePath(text, relativeTo: base))
    }

    public func resolve(_ text: String, relativeTo base: URL) -> PathResolution {
        guard !clean(text).isEmpty else { return .invalid }
        if let remote = RemoteLocation.parse(clean(text)) { return .remote(remote) }
        let path = absolutePath(text, relativeTo: base)
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDir) else { return .invalid }
        return isDir.boolValue
            ? .directory(URL(fileURLWithPath: path, isDirectory: true))
            : .file(URL(fileURLWithPath: path, isDirectory: false))
    }

    /// Folder names that complete the last component of `text`, returned as full
    /// replacement strings that keep the user's own prefix (e.g. `~/Documents/`).
    public func completions(for text: String, relativeTo base: URL, showHidden: Bool) -> [String] {
        let s = clean(text)
        let prefixText: String
        let partial: String
        if let slash = s.lastIndex(of: "/") {
            prefixText = String(s[...slash])
            partial = String(s[s.index(after: slash)...])
        } else if s == "~" {
            prefixText = "~/"
            partial = ""
        } else {
            prefixText = ""
            partial = s
        }
        let folder = prefixText.isEmpty ? base.path : absolutePath(prefixText, relativeTo: base)
        guard let names = try? fileManager.contentsOfDirectory(atPath: folder) else { return [] }
        return names
            .filter { name in
                if name.hasPrefix(".") && !showHidden { return false }
                guard partial.isEmpty || name.range(of: partial, options: [.caseInsensitive, .anchored]) != nil else { return false }
                var isDir: ObjCBool = false
                return fileManager.fileExists(atPath: folder + "/" + name, isDirectory: &isDir) && isDir.boolValue
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { prefixText + $0 + "/" }
    }
}
