import Foundation

/// A folder or file on a server, reached with the user's own ssh setup.
/// Written `host:/path` like scp; tabs store it as `ssh://host/path`.
public struct RemoteLocation: Hashable, Codable, Sendable {
    /// ssh host alias as typed, possibly `user@alias`.
    public let host: String
    /// Absolute (`/…`), or `~` / `~/…` until the first listing resolves it.
    public let path: String

    public init(host: String, path: String) {
        self.host = host
        self.path = path
    }

    /// `host:/path`, `host:~/path`, `host:` (home) or an `ssh://` URL.
    public static func parse(_ text: String) -> RemoteLocation? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("ssh://"), let url = URL(string: s) { return RemoteLocation(url: url) }
        guard let colon = s.firstIndex(of: ":") else { return nil }
        let host = String(s[..<colon])
        let rest = String(s[s.index(after: colon)...])
        guard isValidHost(host) else { return nil }
        guard let path = normalize(rest.isEmpty ? "~" : rest) else { return nil }
        return RemoteLocation(host: host, path: path)
    }

    public static func isValidHost(_ host: String) -> Bool {
        guard host.count >= 2 else { return false }   // "C:" is a drive letter, not a server
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-@")
        return host.unicodeScalars.allSatisfy(allowed.contains) && !host.hasPrefix("-") && !host.hasPrefix("@")
    }

    /// Standardized path, or nil when it's neither absolute nor under `~`.
    static func normalize(_ raw: String) -> String? {
        if raw == "~" || raw == "~/" { return "~" }
        if raw.hasPrefix("~/") {
            let rest = lexicalPath("/" + raw.dropFirst(2))
            return rest == "/" ? "~" : "~" + rest
        }
        guard raw.hasPrefix("/") else { return nil }
        return lexicalPath(raw)
    }

    /// Resolves `.`, `..` and doubled slashes by text only. (NSString.standardizingPath
    /// looks at this Mac's disk, e.g. drops "/private", which is wrong for a server.)
    static func lexicalPath(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." { _ = parts.popLast(); continue }
            parts.append(part)
        }
        return "/" + parts.joined(separator: "/")
    }

    public init?(url: URL) {
        guard url.scheme == "ssh", let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let h = comps.host, !h.isEmpty else { return nil }
        let host = comps.user.map { "\($0)@\(h)" } ?? h
        guard RemoteLocation.isValidHost(host) else { return nil }   // e.g. "-oProxyCommand=…" from a pasted link
        var path = comps.path
        if path.isEmpty { path = "/" }
        if path == "/~" || path.hasPrefix("/~/") { path.removeFirst() }
        guard let normalized = RemoteLocation.normalize(path) else { return nil }
        self.init(host: host, path: normalized)
    }

    public var url: URL {
        var comps = URLComponents()
        comps.scheme = "ssh"
        if let at = host.lastIndex(of: "@") {
            comps.user = String(host[..<at])
            comps.host = String(host[host.index(after: at)...])
        } else {
            comps.host = host
        }
        comps.path = path.hasPrefix("~") ? "/" + path : path
        return comps.url!
    }

    public var display: String { "\(host):\(path)" }

    public var name: String {
        if path == "/" { return host }
        return (path as NSString).lastPathComponent
    }

    public var parent: RemoteLocation? {
        guard path != "/" && path != "~" else { return nil }
        let up = (path as NSString).deletingLastPathComponent
        return RemoteLocation(host: host, path: up.isEmpty ? "/" : up)
    }

    public func appending(_ name: String) -> RemoteLocation {
        RemoteLocation(host: host, path: path == "/" ? "/" + name : path + "/" + name)
    }
}

public extension URL {
    /// A server location (`ssh://`), not a local file.
    var isRemote: Bool { scheme == "ssh" }
}

/// Quotes `s` for a POSIX shell: single quotes, `'` written as `'\''`.
public func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
