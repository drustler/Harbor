import Foundation
import Testing
@testable import HarborCore

@Test func recordSurvivesRenameAndMove() throws {
    let (root, store) = (try makeTempDir(), try makeTempDir())
    let folder = root.appendingPathComponent("exp42")
    try makeTree(at: folder, files: ["a.txt": "1"])
    let records = DownloadRecords(store: store)
    let rec = DownloadRecord(id: UUID(), source: RemoteLocation(host: "example-host", path: "/srv/exp42"),
                             files: DownloadRecords.stamps(in: folder))
    try records.save(rec, for: folder)
    let moved = root.appendingPathComponent("sub/renamed")
    try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: folder, to: moved)
    #expect(records.record(for: moved) == rec)
    #expect(rec.files["a.txt"] != nil)
}

@Test func savingAgainUpdatesTheSameRecord() throws {
    let (folder, store) = (try makeTempDir(), try makeTempDir())
    let records = DownloadRecords(store: store)
    var rec = DownloadRecord(id: UUID(), source: RemoteLocation(host: "h1", path: "/s"), files: [:])
    try records.save(rec, for: folder)
    rec.files["x"] = FileStamp(size: 1, mtime: 2)
    try records.save(rec, for: folder)
    #expect(records.record(for: folder) == rec)
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.path).count == 1)
}

@Test func stampsSkipPartialFolderAndLinks() throws {
    let folder = try makeTempDir()
    try makeTree(at: folder, files: ["a.txt": "1", "d/b.txt": "22", ".harbor-partial/a.txt": "x"])
    try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("link").path, withDestinationPath: "/etc")
    let stamps = DownloadRecords.stamps(in: folder)
    #expect(Set(stamps.keys) == ["a.txt", "d/b.txt", "link"])
    #expect(stamps["d/b.txt"]?.size == 2)
}

@Test func folderWithoutRecordHasNone() throws {
    #expect(DownloadRecords(store: try makeTempDir()).record(for: try makeTempDir()) == nil)
}
