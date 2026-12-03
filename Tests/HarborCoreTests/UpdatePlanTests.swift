import Foundation
import Testing
@testable import HarborCore

@Test func parsesItemizeOutput() {
    let out = ">f+++++++++ new.txt\n>f.st...... logs/run.log\ncd+++++++++ plots/\n.d..t...... ./\ncL+++++++++ latest -> ckpt.pt\n.f          same.txt\n>f+++++++++ two\\#012lines \\#134x\n"
    #expect(parseItemize(out) == [RsyncChange(path: "new.txt", isNew: true),
                                  RsyncChange(path: "logs/run.log", isNew: false),
                                  RsyncChange(path: "latest", isNew: true),
                                  RsyncChange(path: "same.txt", isNew: false, isSame: true),
                                  RsyncChange(path: "two\nlines \\x", isNew: true)])
}

@Test func classifiesChanges() {
    let rec = DownloadRecord(id: UUID(), source: RemoteLocation(host: "h1", path: "/s"),
                             files: ["a": FileStamp(size: 1, mtime: 10), "b": FileStamp(size: 1, mtime: 10)])
    let p = classify(changes: [.init(path: "a", isNew: false), .init(path: "b", isNew: false),
                               .init(path: "c", isNew: true), .init(path: "d", isNew: false)],
                     local: ["a": FileStamp(size: 1, mtime: 10), "b": FileStamp(size: 5, mtime: 99), "d": FileStamp(size: 1, mtime: 1)],
                     record: rec, recentOnServer: ["c", "zzz"])
    #expect(p == UpdatePreview(new: ["c"], changed: ["a"], editedHere: ["b", "d"], stillChanging: ["c"]))
    #expect(!p.isEmpty)
    #expect(UpdatePreview(new: [], changed: [], editedHere: [], stillChanging: []).isEmpty)
}

@Test func serverCopyName() {
    #expect(serverCopyPath("logs/run.log") == "logs/run (server).log")
    #expect(serverCopyPath("README") == "README (server)")
    #expect(serverCopyPath(".env") == ".env (server)")
    let taken: Set = ["logs/run (server).log", "logs/run (server 2).log"]
    #expect(serverCopyPath("logs/run.log", exists: { taken.contains($0) }) == "logs/run (server 3).log")
}

@Test func summaryText() {
    #expect(UpdateSummary(new: 12, updated: 3, keptLocally: 1, stillChanging: 0, errors: []).text == "12 new, 3 updated, 1 kept locally, 0 errors")
    #expect(UpdateSummary(new: 1, updated: 0, keptLocally: 0, stillChanging: 2, errors: ["x"]).text ==
            "1 new, 0 updated, 0 kept locally, 1 errors. 2 may still be changing, update again later.")
}

// MARK: end to end through the fake ssh

private func setMTime(_ url: URL, ago seconds: TimeInterval) throws {
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-seconds)], ofItemAtPath: url.path)
}

private struct Fixture {
    let server: URL, folder: URL, client: RemoteClient, record: DownloadRecord
}

/// Server folder `exp42` with a.txt and b.txt (old mtimes), downloaded to a local `exp42`.
private func downloaded() async throws -> Fixture {
    let (root, local) = (try makeTempDir(), try makeTempDir())
    let server = root.appendingPathComponent("exp42")
    try makeTree(at: server, files: ["a.txt": "1", "b.txt": "1"])
    for n in ["a.txt", "b.txt"] { try setMTime(server.appendingPathComponent(n), ago: 3600) }
    let client = RemoteClient(ssh: try makeFakeSSH(), rsync: await findRsync(), cacheFolder: local)
    let folder = local.appendingPathComponent("exp42")
    let source = RemoteLocation(host: "example-host", path: server.path)
    try await client.download(source, isDirectory: true, to: folder, progress: { _ in })
    let record = DownloadRecord(id: UUID(), source: source, files: DownloadRecords.stamps(in: folder))
    return Fixture(server: server, folder: folder, client: client, record: record)
}

@Test(.enabled(if: rsync3Available)) func updateFetchesNewAndChangedKeepsEditsAndLocalOnly() async throws {
    let f = try await downloaded()
    try "22".write(to: f.server.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "22".write(to: f.server.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    try "3".write(to: f.server.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
    for n in ["a.txt", "b.txt", "c.txt"] { try setMTime(f.server.appendingPathComponent(n), ago: 300) }
    try "mine".write(to: f.folder.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    try "keep".write(to: f.folder.appendingPathComponent("local.txt"), atomically: true, encoding: .utf8)

    let preview = try await f.client.previewUpdate(folder: f.folder, record: f.record)
    #expect(preview == UpdatePreview(new: ["c.txt"], changed: ["a.txt"], editedHere: ["b.txt"], stillChanging: []))

    let (summary, newRecord) = try await f.client.update(folder: f.folder, record: f.record, preview: preview, progress: { _ in })
    func text(_ n: String) throws -> String { try String(contentsOf: f.folder.appendingPathComponent(n), encoding: .utf8) }
    #expect(try text("a.txt") == "22")
    #expect(try text("b.txt") == "mine")
    #expect(try text("b (server).txt") == "22")
    #expect(try text("c.txt") == "3")
    #expect(try text("local.txt") == "keep")
    #expect(summary.text == "1 new, 1 updated, 1 kept locally, 0 errors")
    #expect(newRecord.files["a.txt"] == DownloadRecords.stamps(in: f.folder)["a.txt"])
    #expect(newRecord.files["c.txt"] != nil)

    // Nothing left to do afterwards except the edited file.
    let again = try await f.client.previewUpdate(folder: f.folder, record: newRecord)
    #expect(again.new.isEmpty && again.changed.isEmpty)
}

@Test(.enabled(if: rsync3Available)) func previewCopiesNothing() async throws {
    let f = try await downloaded()
    try "22".write(to: f.server.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "3".write(to: f.server.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
    let before = DownloadRecords.stamps(in: f.folder)
    let preview = try await f.client.previewUpdate(folder: f.folder, record: f.record)
    #expect(DownloadRecords.stamps(in: f.folder) == before)
    #expect(preview.stillChanging == ["a.txt", "c.txt"])   // written just now
}

@Test(.enabled(if: rsync3Available)) func serverDeletionsStayLocal() async throws {
    let f = try await downloaded()
    try FileManager.default.removeItem(at: f.server.appendingPathComponent("a.txt"))
    let preview = try await f.client.previewUpdate(folder: f.folder, record: f.record)
    #expect(preview.isEmpty)
    _ = try await f.client.update(folder: f.folder, record: f.record, preview: preview, progress: { _ in })
    #expect(FileManager.default.fileExists(atPath: f.folder.appendingPathComponent("a.txt").path))
}

@Test(.enabled(if: rsync3Available)) func editsMadeWhileThePreviewIsOpenAreKept() async throws {
    let f = try await downloaded()
    try "22".write(to: f.server.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "3".write(to: f.server.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
    for n in ["a.txt", "c.txt"] { try setMTime(f.server.appendingPathComponent(n), ago: 300) }
    let preview = try await f.client.previewUpdate(folder: f.folder, record: f.record)
    #expect(preview.changed == ["a.txt"] && preview.new == ["c.txt"])
    // The user saves files while the sheet is open.
    try "mine, longer".write(to: f.folder.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "my c".write(to: f.folder.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
    let (summary, _) = try await f.client.update(folder: f.folder, record: f.record, preview: preview, progress: { _ in })
    func text(_ n: String) throws -> String { try String(contentsOf: f.folder.appendingPathComponent(n), encoding: .utf8) }
    #expect(try text("a.txt") == "mine, longer")
    #expect(try text("a (server).txt") == "22")
    #expect(try text("c.txt") == "my c")
    #expect(try text("c (server).txt") == "3")
    #expect(summary.keptLocally == 2 && summary.updated == 0 && summary.new == 0)
}

@Test(.enabled(if: rsync3Available)) func serverCopiesNeverOverwriteLocalFiles() async throws {
    let f = try await downloaded()
    try "mine".write(to: f.folder.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    try "22".write(to: f.server.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    try setMTime(f.server.appendingPathComponent("b.txt"), ago: 300)
    var preview = try await f.client.previewUpdate(folder: f.folder, record: f.record)
    var (_, record) = try await f.client.update(folder: f.folder, record: f.record, preview: preview, progress: { _ in })
    try "merged by me".write(to: f.folder.appendingPathComponent("b (server).txt"), atomically: true, encoding: .utf8)
    try "333".write(to: f.server.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    try setMTime(f.server.appendingPathComponent("b.txt"), ago: 200)
    preview = try await f.client.previewUpdate(folder: f.folder, record: record)
    (_, record) = try await f.client.update(folder: f.folder, record: record, preview: preview, progress: { _ in })
    func text(_ n: String) throws -> String { try String(contentsOf: f.folder.appendingPathComponent(n), encoding: .utf8) }
    #expect(try text("b (server).txt") == "merged by me")
    #expect(try text("b (server 2).txt") == "333")
}

@Test(.enabled(if: rsync3Available)) func mergeRemembersIdenticalFiles() async throws {
    let f = try await downloaded()
    // A folder Harbor has no record of (Merge): identical files get remembered on Update.
    let empty = DownloadRecord(id: UUID(), source: f.record.source, files: [:])
    let preview = try await f.client.previewUpdate(folder: f.folder, record: empty)
    #expect(preview.isEmpty)
    let (_, record) = try await f.client.update(folder: f.folder, record: empty, preview: preview, progress: { _ in })
    #expect(record.files["a.txt"] != nil && record.files["b.txt"] != nil)
    try "22".write(to: f.server.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try setMTime(f.server.appendingPathComponent("a.txt"), ago: 300)
    let next = try await f.client.previewUpdate(folder: f.folder, record: record)
    #expect(next.changed == ["a.txt"] && next.editedHere.isEmpty)
}

@Test(.enabled(if: rsync3Available)) func oneBadFileDoesntStopTheRest() async throws {
    let f = try await downloaded()
    try "3".write(to: f.server.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
    try "nl".write(to: f.server.appendingPathComponent("two\nlines.txt"), atomically: true, encoding: .utf8)
    let locked = f.server.appendingPathComponent("locked.txt")
    try "no".write(to: locked, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
    let preview = try await f.client.previewUpdate(folder: f.folder, record: f.record)
    #expect(Set(preview.new) == ["c.txt", "two\nlines.txt", "locked.txt"])
    let (summary, record) = try await f.client.update(folder: f.folder, record: f.record, preview: preview, progress: { _ in })
    #expect(!summary.errors.isEmpty)
    #expect(record.files["c.txt"] != nil && record.files["two\nlines.txt"] != nil && record.files["locked.txt"] == nil)
}
