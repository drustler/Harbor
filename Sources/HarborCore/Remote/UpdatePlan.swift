import Foundation

/// One file rsync would transfer, from a dry run with `--out-format=%i %n`.
struct RsyncChange: Equatable, Sendable {
    let path: String
    let isNew: Bool
    var isSame = false
}

/// Files and symlinks only; folders and attribute-only lines are dropped. Unchanged
/// files (`.f`, printed with `-ii`) come back with `isSame`. rsync writes odd bytes
/// in names as `\#ooo` (octal); they are decoded back.
func parseItemize(_ output: String) -> [RsyncChange] {
    output.split(whereSeparator: \.isNewline).compactMap { line in
        guard line.count > 12 else { return nil }
        let code = line.prefix(11)
        var path = decodeRsyncEscapes(String(line.dropFirst(12)))
        let isFile = code.hasPrefix(">f")
        let isLink = code.hasPrefix("cL")
        let isSame = code.hasPrefix(".f") && code.dropFirst(2).allSatisfy { $0 == " " }
        guard isFile || isLink || isSame else { return nil }
        if isLink, let arrow = path.range(of: " -> ") { path = String(path[..<arrow.lowerBound]) }
        return RsyncChange(path: path, isNew: !isSame && code.dropFirst(2).allSatisfy { $0 == "+" }, isSame: isSame)
    }
}

/// `two\#012lines` → "two\nlines".
func decodeRsyncEscapes(_ s: String) -> String {
    guard s.contains("\\#") else { return s }
    var bytes: [UInt8] = []
    let u = Array(s.utf8)
    var i = 0
    while i < u.count {
        if u[i] == UInt8(ascii: "\\"), i + 4 < u.count, u[i + 1] == UInt8(ascii: "#"),
           let v = UInt8(String(decoding: u[(i + 2)...(i + 4)], as: UTF8.self), radix: 8) {
            bytes.append(v); i += 5
        } else {
            bytes.append(u[i]); i += 1
        }
    }
    return String(decoding: bytes, as: UTF8.self)
}

/// What Update from Server would do, shown before anything is copied.
public struct UpdatePreview: Equatable, Sendable {
    /// On the server, not here.
    public var new: [String]
    /// Changed on the server; the local copy is untouched since download, so it gets overwritten.
    public var changed: [String]
    /// Changed on the server and edited here: kept, the server version saved as `name (server)`.
    public var editedHere: [String]
    /// Modified on the server within the last minute.
    public var stillChanging: Set<String>
    /// Same here and on the server but missing from the record (e.g. after a Merge):
    /// Update remembers them so later changes count as "changed", not "edited here".
    public var unchanged: [String]

    public init(new: [String], changed: [String], editedHere: [String], stillChanging: Set<String>, unchanged: [String] = []) {
        self.new = new
        self.changed = changed
        self.editedHere = editedHere
        self.stillChanging = stillChanging
        self.unchanged = unchanged
    }

    public var isEmpty: Bool { new.isEmpty && changed.isEmpty && editedHere.isEmpty }
}

func classify(changes: [RsyncChange], local: [String: FileStamp], record: DownloadRecord?,
              recentOnServer: Set<String>) -> UpdatePreview {
    var p = UpdatePreview(new: [], changed: [], editedHere: [], stillChanging: [])
    for change in changes {
        if change.isSame {
            if record?.files[change.path] == nil, local[change.path] != nil { p.unchanged.append(change.path) }
            continue
        }
        if let stamp = local[change.path] {
            if let original = record?.files[change.path], original == stamp {
                p.changed.append(change.path)
            } else {
                p.editedHere.append(change.path)
            }
        } else {
            p.new.append(change.path)
        }
    }
    p.stillChanging = recentOnServer.intersection(p.new + p.changed + p.editedHere)
    return p
}

/// `dir/name (server).ext` next to `path`; `(server 2)`, `(server 3)`… when taken.
func serverCopyPath(_ path: String, exists: (String) -> Bool = { _ in false }) -> String {
    let dir = (path as NSString).deletingLastPathComponent
    let (base, ext) = splitName((path as NSString).lastPathComponent, isDirectory: false)
    var n = 1
    while true {
        let name = base + (n == 1 ? " (server)" : " (server \(n))") + (ext.isEmpty ? "" : "." + ext)
        let candidate = dir.isEmpty ? name : dir + "/" + name
        if !exists(candidate) { return candidate }
        n += 1
    }
}

public struct UpdateSummary: Equatable, Sendable {
    public var new: Int
    public var updated: Int
    public var keptLocally: Int
    public var stillChanging: Int
    public var errors: [String]
    /// Stopped with Cancel. What arrived before is kept and remembered.
    public var cancelled: Bool

    public init(new: Int, updated: Int, keptLocally: Int, stillChanging: Int, errors: [String], cancelled: Bool = false) {
        self.new = new
        self.updated = updated
        self.keptLocally = keptLocally
        self.stillChanging = stillChanging
        self.errors = errors
        self.cancelled = cancelled
    }

    public var text: String {
        var s = "\(new) new, \(updated) updated, \(keptLocally) kept locally, \(errors.count) errors"
        if stillChanging > 0 { s += ". \(stillChanging) may still be changing, update again later." }
        return s
    }
}

extension RemoteClient {
    /// Dry run: what Update would fetch. Copies nothing and changes nothing on either side.
    public func previewUpdate(folder: URL, record: DownloadRecord) async throws(RemoteError) -> UpdatePreview {
        let (rsync, base) = try await rsyncBaseArgs(host: record.source.host)
        let src = record.source.host + ":" + rsyncRemotePath(record.source.path) + "/"
        let dry = try await runProcess(rsync, base + ["-n", "-ii", "--out-format=%i %n", "--", src, folder.path + "/"])
        guard dry.status == 0 else { throw classifyRsyncFailure(status: dry.status, stderr: dry.stderr) }
        let changes = parseItemize(String(decoding: dry.stdout, as: UTF8.self))

        let script = remoteCD(record.source.path) + " && find . -type f -mmin -1 -print0"
        let recent = try await runProcess(ssh, await sshCommand(record.source.host, script))
        let recentPaths = recent.status == 0
            ? Set(recent.stdout.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
                .map { $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 })
            : []
        return classify(changes: changes, local: DownloadRecords.stamps(in: folder), record: record,
                        recentOnServer: recentPaths)
    }

    /// Fetches the previewed new and changed files, saves server versions of files edited
    /// here as `name (server)`, never deletes anything. Files edited after the preview are
    /// treated as edited here. A failed or cancelled run still returns a record of what arrived.
    public func update(folder: URL, record: DownloadRecord, preview: UpdatePreview,
                       progress: @escaping @Sendable (RsyncProgress) -> Void) async throws(RemoteError) -> (UpdateSummary, DownloadRecord) {
        let (rsync, base) = try await rsyncBaseArgs(host: record.source.host)
        // Look again: the user may have saved files while the preview was open.
        let before = DownloadRecords.stamps(in: folder)
        var fetchNew: [String] = [], fetchChanged: [String] = [], edited = preview.editedHere
        for path in preview.new { if before[path] == nil { fetchNew.append(path) } else { edited.append(path) } }
        for path in preview.changed { if before[path] == record.files[path] { fetchChanged.append(path) } else { edited.append(path) } }
        var summary = UpdateSummary(new: fetchNew.count, updated: fetchChanged.count, keptLocally: edited.count,
                                    stillChanging: preview.stillChanging.count, errors: [])
        let fetch = fetchNew + fetchChanged
        if !fetch.isEmpty {
            let list = FileManager.default.temporaryDirectory.appendingPathComponent("harbor-files-\(UUID().uuidString)")
            do { try Data(fetch.joined(separator: "\0").utf8).write(to: list) } catch {
                throw .failed(error.localizedDescription)
            }
            defer { try? FileManager.default.removeItem(at: list) }
            let src = record.source.host + ":" + rsyncRemotePath(record.source.path) + "/"
            let state = ProgressState(progress)
            do {
                let result = try await runProcess(rsync, base + ["--no-h", "--info=progress2,name1", "--from0",
                                                                "--files-from=\(list.path)", "--", src, folder.path + "/"],
                                                  onLine: { state.line($0) })
                if result.status == 24 {
                    summary.errors.append("Some files disappeared from the server while updating.")
                } else if result.status != 0 {
                    summary.errors.append(classifyRsyncFailure(status: result.status, stderr: result.stderr).message)
                }
            } catch .cancelled {
                summary.cancelled = true
            } catch {
                summary.errors.append(error.message)
            }
        }
        if !summary.cancelled {
            for path in edited {
                let target = serverCopyPath(path) { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
                do {
                    try await download(record.source.appending(path), isDirectory: false,
                                       to: folder.appendingPathComponent(target), progress: progress)
                } catch .cancelled {
                    summary.cancelled = true
                    break
                } catch {
                    summary.errors.append("\(path): \(error.message)")
                }
            }
        }
        // Remember what rsync wrote, and identical files the record didn't know yet.
        var newRecord = record
        let after = DownloadRecords.stamps(in: folder)
        for path in fetch where after[path] != nil && after[path] != before[path] { newRecord.files[path] = after[path] }
        for path in preview.unchanged where newRecord.files[path] == nil { newRecord.files[path] = after[path] }
        return (summary, newRecord)
    }
}
