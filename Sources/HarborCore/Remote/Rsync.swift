import Foundation

/// Where to look for rsync 3: Homebrew, /usr/local, then PATH.
/// macOS's own /usr/bin/rsync is openrsync and fails the version check.
public func defaultRsyncCandidates() -> [URL] {
    var paths = ["/opt/homebrew/bin/rsync", "/usr/local/bin/rsync"]
    for dir in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
        let p = "\(dir)/rsync"
        if !paths.contains(p) { paths.append(p) }
    }
    return paths.map { URL(fileURLWithPath: $0) }
}

/// The first candidate whose `--version` says rsync 3.
public func findRsync(candidates: [URL] = defaultRsyncCandidates()) async -> URL? {
    for url in candidates where FileManager.default.isExecutableFile(atPath: url.path) {
        if let r = try? await runProcess(url, ["--version"]),
           String(decoding: r.stdout, as: UTF8.self).contains("version 3.") {
            return url
        }
    }
    return nil
}

public struct RsyncProgress: Sendable, Equatable {
    public var bytes: Int64
    public var percent: Int
    public var currentName: String?

    public init(bytes: Int64, percent: Int, currentName: String?) {
        self.bytes = bytes
        self.percent = percent
        self.currentName = currentName
    }
}

/// Reads an `--info=progress2` line: `  1,234,567  45%   10.00MB/s    0:00:12 (xfr#3, to-chk=5/10)`.
func parseProgressLine(_ line: String) -> RsyncProgress? {
    let parts = line.split(separator: " ", omittingEmptySubsequences: true)
    guard parts.count >= 4, parts[1].hasSuffix("%"),
          let bytes = Int64(parts[0].replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "B", with: "")),
          let percent = Int(parts[1].dropLast()),
          parts[2].hasSuffix("/s") else { return nil }
    return RsyncProgress(bytes: bytes, percent: percent, currentName: nil)
}

/// rsync's `-e` value: words split on spaces, quotes keep spaces (no backslash escapes).
func rsyncShellArgument(_ words: [String]) -> String {
    words.map { $0.contains("'") ? "\"\($0)\"" : "'\($0)'" }.joined(separator: " ")
}

/// A remote path for rsync with `-s`: no shell on the server sees it, and paths that
/// aren't absolute start in the home folder, so `~/x` becomes `x`. rsync on the server
/// still expands `* ? [`, so those (and `\`) are backslash-escaped.
func rsyncRemotePath(_ path: String) -> String {
    if path == "~" { return "." }
    let plain = path.hasPrefix("~/") ? String(path.dropFirst(2)) : path
    var out = ""
    for ch in plain {
        if "\\*?[]".contains(ch) { out.append("\\") }
        out.append(ch)
    }
    return out
}

/// Keeps the latest file name rsync printed so progress can show it.
final class ProgressState: @unchecked Sendable {
    private let lock = NSLock()
    private var name: String?
    let report: @Sendable (RsyncProgress) -> Void
    init(_ report: @escaping @Sendable (RsyncProgress) -> Void) { self.report = report }

    func line(_ text: String) {
        if var p = parseProgressLine(text) {
            p.currentName = lock.withLock { name }
            report(p)
        } else {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed != "./", !trimmed.hasPrefix("created directory "),
                  !trimmed.hasPrefix("sending "), !trimmed.hasPrefix("receiving ") else { return }
            lock.withLock { name = trimmed }
        }
    }
}

/// Maps a failed rsync run to an error to show.
func classifyRsyncFailure(status: Int32, stderr: String) -> RemoteError {
    if status == 20 { return .cancelled }
    if stderr.contains("rsync: command not found") || stderr.contains("rsync: not found")
        || (stderr.contains("rsync") && stderr.contains("No such file or directory") && stderr.contains("exec")) {
        return .noRsyncOnServer
    }
    let ssh = classifySSHFailure(status: 255, stderr: stderr)
    switch ssh {
    case .authRequired, .hostUnknown, .unreachable: return ssh
    default: break
    }
    if stderr.contains("change_dir") || stderr.contains("link_stat") {
        if stderr.contains("No such file or directory") { return .notFound }
        if stderr.contains("Permission denied") { return .permissionDenied }
    }
    if stderr.contains("No space left on device") { return .failed("Your Mac's disk is full.") }
    let last = stderr.split(whereSeparator: \.isNewline).map(String.init)
        .last { !$0.hasPrefix("rsync error:") } ?? ""
    return .failed(last.isEmpty ? "rsync stopped with error \(status)." : last)
}

extension RemoteClient {
    func rsyncBaseArgs(host: String) async throws(RemoteError) -> (URL, [String]) {
        guard let rsync else { throw .noLocalRsync }
        let e = rsyncShellArgument([ssh.path] + (await sshArgs(for: host)))
        return (rsync, ["-a", "-s", "--partial-dir=.harbor-partial", "-e", e])
    }

    /// Copies the server item at `source` to exactly `target` (whose name may differ).
    /// Partial data waits in `.harbor-partial` next to the target, and the next run resumes it.
    public func download(_ source: RemoteLocation, isDirectory: Bool, to target: URL,
                         extraArgs: [String] = [],
                         progress: @escaping @Sendable (RsyncProgress) -> Void) async throws(RemoteError) {
        let (rsync, base) = try await rsyncBaseArgs(host: source.host)
        let slash = isDirectory ? "/" : ""
        let src = source.host + ":" + rsyncRemotePath(source.path) + slash
        let dst = target.path + slash
        let state = ProgressState(progress)
        let args = base + ["--no-h", "--info=progress2,name1"] + extraArgs + ["--", src, dst]
        let result = try await runProcess(rsync, args, onLine: { state.line($0) })
        // 24: some files vanished on the server meanwhile (normal for a running job's folder).
        guard result.status == 0 || result.status == 24 else { throw classifyRsyncFailure(status: result.status, stderr: result.stderr) }
    }

    /// A local copy of a server file for Quick Look or opening, under
    /// `<cache>/files/<host>/<server path>`. Unchanged files aren't fetched again.
    public func cacheCopy(_ file: RemoteLocation, progress: @escaping @Sendable (RsyncProgress) -> Void) async throws(RemoteError) -> URL {
        let relative = file.path.hasPrefix("~") ? "home" + file.path.dropFirst() : file.path
        let target = cacheFolder.appendingPathComponent("files/\(file.host)" + relative)
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw .failed(error.localizedDescription)
        }
        try await download(file, isDirectory: false, to: target, progress: progress)
        return target
    }
}
