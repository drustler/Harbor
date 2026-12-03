import Foundation
import Testing
@testable import HarborCore

/// Moves items into a temp "Trash" folder instead of the real Trash.
struct TestTrasher: Trasher {
    let trash: URL
    func trash(_ url: URL) throws -> URL {
        let target = trash.appendingPathComponent(uniqueName(base: UUID().uuidString, ext: "", in: trash) + "-" + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
}

/// Answers conflicts from a script; nil answers cancel.
final class ScriptedResolver: ConflictResolver, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(ConflictChoice, Bool)?]
    private(set) var calls: [Conflict] = []
    init(_ answers: [(ConflictChoice, Bool)?]) { self.answers = answers }
    func resolve(_ conflict: Conflict) async -> (choice: ConflictChoice, applyToAll: Bool)? {
        lock.withLock {
            calls.append(conflict)
            guard !answers.isEmpty, let a = answers.removeFirst() else { return nil }
            return (a.0, a.1)
        }
    }
    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls.count }
}

struct FileOperationsTests {
    let root: URL, src: URL, dst: URL, trash: URL
    let ops: FileOperations
    let fm = FileManager.default

    init() throws {
        root = try makeTempDir()
        src = root.appendingPathComponent("src"); dst = root.appendingPathComponent("dst"); trash = root.appendingPathComponent("Trash")
        for d in [src, dst, trash] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        ops = FileOperations(trasher: TestTrasher(trash: trash))
    }

    func write(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
    func trashContents() throws -> [String] { try fm.contentsOfDirectory(atPath: trash.path) }
    let noConflicts = ScriptedResolver([])

    @Test func copiesFilesAndFolders() async throws {
        try write("a", src.appendingPathComponent("a.txt"))
        try write("x", src.appendingPathComponent("F/x"))
        let record = try await ops.transfer([src.appendingPathComponent("a.txt"), src.appendingPathComponent("F")],
                                            to: dst, mode: .copy, resolver: noConflicts)
        #expect(try read(dst.appendingPathComponent("a.txt")) == "a")
        #expect(try read(dst.appendingPathComponent("F/x")) == "x")
        #expect(exists(src.appendingPathComponent("a.txt")))
        #expect(record.steps == [.created(dst.appendingPathComponent("a.txt")), .created(dst.appendingPathComponent("F"))])
    }

    @Test func movesFiles() async throws {
        let a = src.appendingPathComponent("a.txt")
        try write("a", a)
        let record = try await ops.transfer([a], to: dst, mode: .move, resolver: noConflicts)
        #expect(!exists(a))
        #expect(exists(dst.appendingPathComponent("a.txt")))
        #expect(record.steps == [.moved(from: a, to: dst.appendingPathComponent("a.txt"))])
        _ = try await ops.undo(record)
        #expect(exists(a))
    }

    @Test func replaceTrashesExistingFirst() async throws {
        try write("new", src.appendingPathComponent("a.txt"))
        try write("old", dst.appendingPathComponent("a.txt"))
        let record = try await ops.transfer([src.appendingPathComponent("a.txt")], to: dst, mode: .copy,
                                            resolver: ScriptedResolver([(.replace, false)]))
        #expect(try read(dst.appendingPathComponent("a.txt")) == "new")
        let trashed = try trashContents()
        #expect(trashed.count == 1)
        #expect(try read(trash.appendingPathComponent(trashed[0])) == "old")
        _ = try await ops.undo(record)
        #expect(try read(dst.appendingPathComponent("a.txt")) == "old")
        #expect(try trashContents().count == 1)   // the new copy went to the Trash
    }

    @Test func keepBothRenames() async throws {
        try write("new", src.appendingPathComponent("a.txt"))
        try write("old", dst.appendingPathComponent("a.txt"))
        _ = try await ops.transfer([src.appendingPathComponent("a.txt")], to: dst, mode: .copy,
                                   resolver: ScriptedResolver([(.keepBoth, false)]))
        #expect(try read(dst.appendingPathComponent("a 2.txt")) == "new")
        #expect(try read(dst.appendingPathComponent("a.txt")) == "old")
    }

    @Test func skipLeavesExisting() async throws {
        try write("new", src.appendingPathComponent("a.txt"))
        try write("old", dst.appendingPathComponent("a.txt"))
        let record = try await ops.transfer([src.appendingPathComponent("a.txt")], to: dst, mode: .move,
                                            resolver: ScriptedResolver([(.skip, false)]))
        #expect(try read(dst.appendingPathComponent("a.txt")) == "old")
        #expect(exists(src.appendingPathComponent("a.txt")))
        #expect(record.isEmpty)
    }

    @Test func applyToAllAsksOnce() async throws {
        for n in ["1", "2", "3"] {
            try write("new", src.appendingPathComponent(n)); try write("old", dst.appendingPathComponent(n))
        }
        let resolver = ScriptedResolver([(.keepBoth, true)])
        _ = try await ops.transfer(["1", "2", "3"].map { src.appendingPathComponent($0) }, to: dst, mode: .copy, resolver: resolver)
        #expect(resolver.callCount == 1)
        #expect(exists(dst.appendingPathComponent("3 2")))
    }

    @Test func mergeFolders() async throws {
        try write("x", src.appendingPathComponent("F/x")); try write("y-new", src.appendingPathComponent("F/y"))
        try write("y-old", dst.appendingPathComponent("F/y")); try write("z", dst.appendingPathComponent("F/z"))
        let resolver = ScriptedResolver([(.merge, false), (.keepBoth, false)])
        _ = try await ops.transfer([src.appendingPathComponent("F")], to: dst, mode: .copy, resolver: resolver)
        #expect(Set(try fm.contentsOfDirectory(atPath: dst.appendingPathComponent("F").path)) == ["x", "y", "y 2", "z"])
        #expect(resolver.calls.first?.bothDirectories == true)
        #expect(resolver.calls.last?.bothDirectories == false)
    }

    @Test func cancelFromResolverStopsAndKeepsPartialRecord() async throws {
        for n in ["1", "2", "3"] { try write("new", src.appendingPathComponent(n)) }
        try write("old", dst.appendingPathComponent("2"))
        let record = try await ops.transfer(["1", "2", "3"].map { src.appendingPathComponent($0) }, to: dst, mode: .copy,
                                            resolver: ScriptedResolver([nil]))
        #expect(record.steps == [.created(dst.appendingPathComponent("1"))])
        #expect(!exists(dst.appendingPathComponent("3")))
        _ = try await ops.undo(record)
        #expect(!exists(dst.appendingPathComponent("1")))
        #expect(try trashContents().count == 1)
    }

    @Test func refusesCopyIntoOwnSubfolder() async throws {
        let a = src.appendingPathComponent("A")
        try write("s", a.appendingPathComponent("sub/s"))
        await #expect(throws: FileOpError.destinationInsideSource) {
            try await ops.transfer([a], to: a.appendingPathComponent("sub"), mode: .copy, resolver: noConflicts)
        }
        await #expect(throws: FileOpError.destinationInsideSource) {
            try await ops.transfer([a], to: a, mode: .move, resolver: noConflicts)
        }
    }

    @Test func copyIntoSameFolderDuplicates() async throws {
        try write("r", src.appendingPathComponent("r.pdf"))
        let resolver = ScriptedResolver([])
        _ = try await ops.transfer([src.appendingPathComponent("r.pdf")], to: src, mode: .copy, resolver: resolver)
        #expect(exists(src.appendingPathComponent("r copy.pdf")))
        #expect(resolver.callCount == 0)
    }

    @Test func moveIntoSameFolderIsNoop() async throws {
        try write("r", src.appendingPathComponent("r.pdf"))
        let record = try await ops.transfer([src.appendingPathComponent("r.pdf")], to: src, mode: .move, resolver: noConflicts)
        #expect(record.isEmpty)
        #expect(exists(src.appendingPathComponent("r.pdf")))
    }

    @Test func copiesSymlinkAsLink() async throws {
        let link = src.appendingPathComponent("link")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "/tmp")
        _ = try await ops.transfer([link], to: dst, mode: .copy, resolver: noConflicts)
        #expect(try fm.destinationOfSymbolicLink(atPath: dst.appendingPathComponent("link").path) == "/tmp")
    }

    @Test func trashAndUndo() async throws {
        let a = src.appendingPathComponent("a.txt")
        try write("a", a)
        let record = try await ops.trash([a])
        #expect(!exists(a)); #expect(try trashContents().count == 1)
        let redo = try await ops.undo(record)
        #expect(exists(a)); #expect(try trashContents().isEmpty)
        _ = try await ops.undo(redo)
        #expect(!exists(a))
    }

    @Test func duplicateAndUndo() async throws {
        let r = src.appendingPathComponent("r.pdf")
        try write("r", r)
        let (urls, record) = try await ops.duplicate([r])
        #expect(urls == [src.appendingPathComponent("r copy.pdf")])
        _ = try await ops.undo(record)
        #expect(!exists(urls[0])); #expect(try trashContents().count == 1)
    }

    @Test func createFolderNames() async throws {
        let (a, _) = try await ops.createFolder(in: dst)
        let (b, _) = try await ops.createFolder(in: dst)
        #expect(a.lastPathComponent == "untitled folder")
        #expect(b.lastPathComponent == "untitled folder 2")
    }

    @Test func renameRules() async throws {
        let a = src.appendingPathComponent("a.txt")
        try write("a", a); try write("b", src.appendingPathComponent("b.txt"))
        await #expect(throws: FileOpError.invalidName(.containsSlash)) { try await ops.rename(a, to: "a/b") }
        await #expect(throws: FileOpError.nameTaken) { try await ops.rename(a, to: "b.txt") }
        let (upper, _) = try await ops.rename(a, to: "A.txt")
        #expect(try fm.contentsOfDirectory(atPath: src.path).contains("A.txt"))
        #expect(upper.lastPathComponent == "A.txt")
    }

    @Test func renameWithUnicodeAndColon() async throws {
        let a = src.appendingPathComponent("a.txt")
        try write("a", a)
        let (renamed, record) = try await ops.rename(a, to: "résumé: v2.txt")
        #expect(exists(renamed))
        #expect(try fm.contentsOfDirectory(atPath: src.path).contains { $0.precomposedStringWithCanonicalMapping == "résumé: v2.txt".precomposedStringWithCanonicalMapping })
        _ = try await ops.undo(record)
        #expect(exists(a))
    }

    // MARK: Review fixes

    func unreadable(_ name: String, in folder: URL, text: String = "secret") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try write(text, url)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        return url
    }

    @Test func failedReplacePutsExistingBack() async throws {
        try write("old", dst.appendingPathComponent("a.txt"))
        let source = try unreadable("a.txt", in: src)
        await #expect(throws: (any Error).self) {
            _ = try await ops.transfer([source], to: dst, mode: .copy, resolver: ScriptedResolver([(.replace, false)]))
        }
        #expect(try read(dst.appendingPathComponent("a.txt")) == "old")
        #expect(try fm.contentsOfDirectory(atPath: dst.path) == ["a.txt"])   // no half-copied leftovers
        #expect(try trashContents().filter { !$0.hasPrefix(".") }.allSatisfy { !$0.hasSuffix("a.txt") })
    }

    @Test func errorMidTransferKeepsWhatWasDone() async throws {
        try write("a", src.appendingPathComponent("a.txt"))
        let bad = try unreadable("b.txt", in: src)
        do {
            _ = try await ops.transfer([src.appendingPathComponent("a.txt"), bad], to: dst, mode: .copy, resolver: noConflicts)
            Issue.record("expected an error")
        } catch let e as PartialOperationError {
            #expect(e.completed.steps == [.created(dst.appendingPathComponent("a.txt"))])
            if case .failed = e.underlying {} else { Issue.record("wrong underlying error \(e.underlying)") }
        }
        #expect(try fm.contentsOfDirectory(atPath: dst.path) == ["a.txt"])
    }

    @Test func replaceRefusesToTrashTheSourcesOwnFolder() async throws {
        let outer = dst.appendingPathComponent("b")
        let inner = outer.appendingPathComponent("b")
        try write("keep", inner.appendingPathComponent("file.txt"))
        await #expect(throws: FileOpError.cannotReplaceSource) {
            _ = try await ops.transfer([inner], to: dst, mode: .move, resolver: ScriptedResolver([(.replace, false)]))
        }
        #expect(try read(inner.appendingPathComponent("file.txt")) == "keep")
        #expect(try trashContents().isEmpty)
    }

    @Test func sameFolderCheckIgnoresCase() async throws {
        let folder = dst.appendingPathComponent("Folder")
        try write("a", folder.appendingPathComponent("a.txt"))
        let otherCase = dst.appendingPathComponent("folder")
        let resolver = ScriptedResolver([])
        _ = try await ops.transfer([folder.appendingPathComponent("a.txt")], to: otherCase, mode: .copy, resolver: resolver)
        #expect(resolver.callCount == 0)
        #expect(Set(try fm.contentsOfDirectory(atPath: folder.path)) == ["a.txt", "a copy.txt"])
    }

    @Test func symlinkToFolderIsNotMerged() async throws {
        let real = root.appendingPathComponent("Work/proj")
        try write("precious", real.appendingPathComponent("x.txt"))
        try fm.createSymbolicLink(at: src.appendingPathComponent("proj"), withDestinationURL: real)
        try fm.createDirectory(at: dst.appendingPathComponent("proj"), withIntermediateDirectories: true)
        let resolver = ScriptedResolver([(.merge, false)])
        _ = try await ops.transfer([src.appendingPathComponent("proj")], to: dst, mode: .move, resolver: resolver)
        #expect(resolver.calls.first?.bothDirectories == false)
        #expect(try read(real.appendingPathComponent("x.txt")) == "precious")         // target untouched
        #expect(!exists(dst.appendingPathComponent("proj/x.txt")))
    }

    @Test func linkCanBeCopiedIntoItsTargetsSubfolder() async throws {
        let real = root.appendingPathComponent("Real")
        try fm.createDirectory(at: real.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: src.appendingPathComponent("link"), withDestinationURL: real)
        _ = try await ops.transfer([src.appendingPathComponent("link")], to: real.appendingPathComponent("sub"),
                                   mode: .copy, resolver: noConflicts)
        #expect((try? fm.destinationOfSymbolicLink(atPath: real.appendingPathComponent("sub/link").path)) != nil)
    }

    @Test func trashKeepsPartialRecordOnError() async throws {
        try write("a", src.appendingPathComponent("a.txt"))
        do {
            _ = try await ops.trash([src.appendingPathComponent("a.txt"), src.appendingPathComponent("missing.txt")])
            Issue.record("expected an error")
        } catch let e as PartialOperationError {
            #expect(e.completed.steps.count == 1)
        }
    }

    @Test func dragModeByVolume() throws {
        #expect(defaultDragMode(sources: [src], destination: dst) == .move)
        #expect(defaultDragMode(sources: [src], destination: URL(fileURLWithPath: "/dev")) == .copy)
    }
}
