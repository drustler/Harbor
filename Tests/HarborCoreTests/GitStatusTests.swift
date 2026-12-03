import Foundation
import Testing
@testable import HarborCore

@Test func parsesPorcelainV2() {
    let out = [
        "# branch.oid 1234567890abcdef",
        "# branch.head main",
        "# branch.upstream origin/main",
        "# branch.ab +2 -1",
        "1 .M N... 100644 100644 100644 aaa bbb src/app.swift",
        "1 A. N... 000000 100644 100644 000 ccc src/new.swift",
        "2 R. N... 100644 100644 100644 ddd eee R100 docs/b.md",
        "docs/a.md",
        "u UU N... 100644 100644 100644 100644 f g h conflict.txt",
        "? notes/todo.txt",
        "! build/",
        "",
    ].joined(separator: "\0")
    let snap = GitSnapshot(porcelain: Data(out.utf8), root: URL(fileURLWithPath: "/r"))
    #expect(snap.branch == "main" && snap.ahead == 2 && snap.behind == 1)
    #expect(snap.statuses["src/app.swift"] == .modified)
    #expect(snap.statuses["src/new.swift"] == .added)
    #expect(snap.statuses["docs/b.md"] == .modified)
    #expect(snap.statuses["docs/a.md"] == nil)
    #expect(snap.statuses["conflict.txt"] == .conflicted)
    #expect(snap.statuses["notes/todo.txt"] == .untracked)
    #expect(snap.statuses["build"] == .ignored)
}

@Test func detachedHeadShowsCommit() {
    let out = "# branch.oid 1234567890abcdef\0# branch.head (detached)\0"
    let snap = GitSnapshot(porcelain: Data(out.utf8), root: URL(fileURLWithPath: "/r"))
    #expect(snap.branch == "1234567")
    #expect(snap.ahead == 0 && snap.behind == 0)
}

@Test func foldersShowWhatIsInsideThem() {
    let root = URL(fileURLWithPath: "/r")
    let snap = GitSnapshot(root: root, branch: "main", statuses: [
        "src/app.swift": .modified, "src/deep/x.txt": .untracked, "notes/todo.txt": .untracked,
        "build": .ignored, "c.txt": .conflicted, "src/deep/y": .conflicted,
    ])
    #expect(snap.status(of: root.appendingPathComponent("src"), isDirectory: true) == .conflicted)
    #expect(snap.status(of: root.appendingPathComponent("notes"), isDirectory: true) == .untracked)
    #expect(snap.status(of: root.appendingPathComponent("src/app.swift"), isDirectory: false) == .modified)
    #expect(snap.status(of: root.appendingPathComponent("clean.txt"), isDirectory: false) == nil)
    // Everything inside an ignored folder is ignored.
    #expect(snap.status(of: root.appendingPathComponent("build/out/a.o"), isDirectory: false) == .ignored)
    // Not a prefix match on names: "srcx" is not inside "src".
    #expect(snap.status(of: root.appendingPathComponent("srcx"), isDirectory: true) == nil)
    #expect(snap.status(of: URL(fileURLWithPath: "/elsewhere/a"), isDirectory: false) == nil)
}

@Test func findsTheRepositoryRoot() throws {
    let dir = try makeTempDir().resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("repo/.git"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("repo/a/b"), withIntermediateDirectories: true)
    #expect(gitRoot(for: dir.appendingPathComponent("repo/a/b")) == dir.appendingPathComponent("repo"))
    #expect(gitRoot(for: dir) == nil)
    // A worktree or submodule has a .git file instead of a folder.
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("wt"), withIntermediateDirectories: true)
    try Data("gitdir: /x".utf8).write(to: dir.appendingPathComponent("wt/.git"))
    #expect(gitRoot(for: dir.appendingPathComponent("wt")) == dir.appendingPathComponent("wt"))
}

@Test func readsARealRepository() async throws {
    guard let git = gitExecutable() else { return }   // no git on this Mac: nothing to check
    let dir = try makeTempDir().resolvingSymlinksInPath()
    func run(_ args: [String]) async throws {
        let r = try await runProcess(git, ["-C", dir.path] + args)
        #expect(r.status == 0, "\(args): \(r.stderr)")
    }
    try await run(["init", "-q", "-b", "trunk"])
    try await run(["config", "user.email", "test@example.com"])
    try await run(["config", "user.name", "Test"])
    try Data("a".utf8).write(to: dir.appendingPathComponent("tracked.txt"))
    try Data("build/\n".utf8).write(to: dir.appendingPathComponent(".gitignore"))
    try await run(["add", "."])
    try await run(["commit", "-q", "-m", "first"])
    try Data("b".utf8).write(to: dir.appendingPathComponent("tracked.txt"))
    try Data("n".utf8).write(to: dir.appendingPathComponent("new.txt"))
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("build"), withIntermediateDirectories: true)
    try Data().write(to: dir.appendingPathComponent("build/out.o"))

    let snap = try #require(await GitSnapshot.read(for: dir))
    #expect(snap.root == dir)
    #expect(snap.branch == "trunk")
    #expect(snap.status(of: dir.appendingPathComponent("tracked.txt"), isDirectory: false) == .modified)
    #expect(snap.status(of: dir.appendingPathComponent("new.txt"), isDirectory: false) == .untracked)
    #expect(snap.status(of: dir.appendingPathComponent("build"), isDirectory: true) == .ignored)
    #expect(snap.status(of: dir.appendingPathComponent(".gitignore"), isDirectory: false) == nil)
    #expect(await GitSnapshot.read(for: try makeTempDir()) == nil)
}
