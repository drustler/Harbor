import Foundation

/// How Git sees a file, worst first where it matters (a folder shows its worst child).
public enum GitFileStatus: Int, Sendable, Comparable {
    case ignored, untracked, added, modified, conflicted

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .ignored: "Ignored by Git"
        case .untracked: "Untracked: new, not yet added to Git"
        case .added: "Added: staged as a new file"
        case .modified: "Modified since the last commit"
        case .conflicted: "Merge conflict"
        }
    }
}

/// One `git status` of a repository: the branch and every changed, new or ignored path.
/// Harbor only reads repositories; it never runs a command that changes one.
public struct GitSnapshot: Equatable, Sendable {
    public let root: URL
    public let branch: String
    public var ahead = 0
    public var behind = 0
    /// The remote branch this one tracks, e.g. `origin/main`.
    public var upstream: String?
    /// Paths relative to `root`, without a trailing slash.
    public let statuses: [String: GitFileStatus]

    public init(root: URL, branch: String, ahead: Int = 0, behind: Int = 0, upstream: String? = nil,
                statuses: [String: GitFileStatus]) {
        self.root = root
        self.upstream = upstream
        self.branch = branch
        self.ahead = ahead
        self.behind = behind
        self.statuses = statuses
    }

    /// Parses `git status --porcelain=v2 --branch -z --ignored=matching`.
    init(porcelain: Data, root: URL) {
        var branch = "", oid = "", ahead = 0, behind = 0
        var upstream: String?
        var statuses: [String: GitFileStatus] = [:]
        let records = porcelain.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var i = 0
        func put(_ path: String, _ status: GitFileStatus) {
            var p = path
            while p.hasSuffix("/") { p.removeLast() }
            if !p.isEmpty { statuses[p] = max(statuses[p] ?? status, status) }
        }
        while i < records.count {
            let r = records[i]
            i += 1
            if r.hasPrefix("# branch.head ") {
                branch = String(r.dropFirst("# branch.head ".count))
            } else if r.hasPrefix("# branch.upstream ") {
                upstream = String(r.dropFirst("# branch.upstream ".count))
            } else if r.hasPrefix("# branch.oid ") {
                oid = String(r.dropFirst("# branch.oid ".count))
            } else if r.hasPrefix("# branch.ab ") {
                let parts = r.split(separator: " ")
                if parts.count == 4 {
                    ahead = Int(parts[2].dropFirst()) ?? 0
                    behind = Int(parts[3].dropFirst()) ?? 0
                }
            } else if r.hasPrefix("1 ") || r.hasPrefix("2 ") {
                // 1 XY sub mH mI mW hH hI path   (2 … adds a score, then the old path as the next record)
                let fields = r.split(separator: " ", maxSplits: r.hasPrefix("1 ") ? 8 : 9, omittingEmptySubsequences: false)
                guard let path = fields.last, fields.count >= 9 else { continue }
                let xy = Array(fields[1])
                let status: GitFileStatus = xy.count == 2 && xy[0] == "A" && xy[1] == "." ? .added : .modified
                put(String(path), status)
                if r.hasPrefix("2 ") { i += 1 }   // skip the original path
            } else if r.hasPrefix("u ") {
                let fields = r.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                if let path = fields.last, fields.count >= 11 { put(String(path), .conflicted) }
            } else if r.hasPrefix("? ") {
                put(String(r.dropFirst(2)), .untracked)
            } else if r.hasPrefix("! ") {
                put(String(r.dropFirst(2)), .ignored)
            }
        }
        if branch == "(detached)" || branch.isEmpty { branch = String(oid.prefix(7)) }
        self.init(root: root, branch: branch, ahead: ahead, behind: behind, upstream: upstream, statuses: statuses)
    }

    /// The status to show for an item: its own, a folder's worst child, or ignored when
    /// it lies inside an ignored folder. Nil when Git has nothing to say (clean).
    public func status(of url: URL, isDirectory: Bool) -> GitFileStatus? {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return nil }
        let rel = String(path.dropFirst(rootPath.count + 1))
        if let own = statuses[rel] { return own }
        // Inside an ignored or untracked folder?
        var parent = rel
        while let slash = parent.lastIndex(of: "/") {
            parent = String(parent[..<slash])
            if let s = statuses[parent], s == .ignored || s == .untracked { return s }
        }
        guard isDirectory else { return nil }
        let prefix = rel + "/"
        return statuses.lazy.filter { $0.key.hasPrefix(prefix) && $0.value != .ignored }.map(\.value).max()
    }

    /// Reads the repository containing `folder`; nil outside a repository or without git.
    public static func read(for folder: URL) async -> GitSnapshot? {
        guard let root = gitRoot(for: folder), let git = gitExecutable() else { return nil }
        let args = ["-C", root.path, "--no-optional-locks", "status", "--porcelain=v2", "--branch", "-z",
                    "--ignored=matching", "--untracked-files=normal"]
        guard let result = try? await runProcess(git, args), result.status == 0 else { return nil }
        return GitSnapshot(porcelain: result.stdout, root: root)
    }
}

/// The repository folder containing `url` (the nearest folder with a `.git` folder or file).
public func gitRoot(for url: URL) -> URL? {
    guard url.isFileURL else { return nil }
    var components = url.standardizedFileURL.pathComponents   // ["/", "Users", …]
    let fm = FileManager.default
    while !components.isEmpty {
        let dir = URL(fileURLWithPath: NSString.path(withComponents: components), isDirectory: true)
        if fm.fileExists(atPath: dir.appendingPathComponent(".git").path) { return dir }
        components.removeLast()
    }
    return nil
}

/// A real git binary. `/usr/bin/git` alone is only a stub that offers to install the
/// developer tools, so it is used only when those are installed.
public func gitExecutable() -> URL? {
    let fm = FileManager.default
    for path in ["/opt/homebrew/bin/git", "/usr/local/bin/git"] where fm.isExecutableFile(atPath: path) {
        return URL(fileURLWithPath: path)
    }
    for tools in ["/Library/Developer/CommandLineTools", "/Applications/Xcode.app/Contents/Developer"]
    where fm.isExecutableFile(atPath: tools + "/usr/bin/git") {
        return URL(fileURLWithPath: tools + "/usr/bin/git")
    }
    return nil
}
