import Foundation
import Testing
@testable import HarborCore

@Test func gitCommandsAreSafeArguments() {
    #expect(GitCommand.switchTo("main").arguments(upstream: nil) == ["switch", "main"])
    #expect(GitCommand.newBranch("feature/x").arguments(upstream: nil) == ["switch", "-c", "feature/x"])
    #expect(GitCommand.fetch.arguments(upstream: nil) == ["fetch", "--prune"])
    #expect(GitCommand.pull.arguments(upstream: "origin/main") == ["pull", "--ff-only"])
    #expect(GitCommand.push.arguments(upstream: "origin/main") == ["push"])
    #expect(GitCommand.push.arguments(upstream: nil) == ["push", "--set-upstream", "origin", "HEAD"])
}

@Test func branchNamesAreChecked() {
    #expect(validBranchName("feature/tags"))
    #expect(!validBranchName("-rf"))
    #expect(!validBranchName("has space"))
    #expect(!validBranchName("a..b"))
    #expect(!validBranchName(""))
    #expect(!validBranchName("end.lock"))
    #expect(!validBranchName("x~1") && !validBranchName("x^") && !validBranchName("x:y"))
}

@Test func gitErrorsInPlainWords() {
    #expect(GitError(stderr: "error: Your local changes to the following files would be overwritten by checkout:\n\ta.txt").message
        .contains("Commit or stash"))
    #expect(GitError(stderr: "fatal: Not possible to fast-forward, aborting.").message.contains("both have new commits"))
    #expect(GitError(stderr: "fatal: could not read Username for 'https://github.com': terminal prompts disabled").message
        .contains("terminal"))
    #expect(GitError(stderr: "git@github.com: Permission denied (publickey).").message.contains("terminal"))
    #expect(GitError(stderr: "fatal: something odd").message == "fatal: something odd")
}

@Test func switchesBranchesPullsAndPushes() async throws {
    guard let git = gitExecutable() else { return }
    let base = try makeTempDir().resolvingSymlinksInPath()
    func run(_ dir: URL, _ args: [String]) async throws {
        let r = try await runProcess(git, ["-C", dir.path] + args)
        #expect(r.status == 0, "\(args): \(r.stderr)")
    }
    let remote = base.appendingPathComponent("remote.git")
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    try await run(remote, ["init", "-q", "--bare", "-b", "main"])
    let a = base.appendingPathComponent("a"), b = base.appendingPathComponent("b")
    for clone in [a, b] {
        try await run(base, ["clone", "-q", remote.path, clone.lastPathComponent])
        try await run(clone, ["config", "user.email", "t@example.com"])
        try await run(clone, ["config", "user.name", "T"])
    }
    // a: first commit, pushed by Harbor (no upstream yet).
    try Data("1".utf8).write(to: a.appendingPathComponent("f.txt"))
    try await run(a, ["add", "."])
    try await run(a, ["commit", "-q", "-m", "one"])
    var snap = try #require(await GitSnapshot.read(for: a))
    try await GitCommand.push.run(in: snap)
    snap = try #require(await GitSnapshot.read(for: a))
    #expect(snap.upstream == "origin/main" && snap.ahead == 0)

    // b: fetch shows it's behind, pull brings it.
    try await GitCommand.fetch.run(in: try #require(await GitSnapshot.read(for: b)))
    try await GitCommand.pull.run(in: try #require(await GitSnapshot.read(for: b)))
    #expect(FileManager.default.fileExists(atPath: b.appendingPathComponent("f.txt").path))

    // New branch, branch list, switch back.
    try await GitCommand.newBranch("topic").run(in: snap)
    #expect(await gitBranches(in: a) == ["main", "topic"])
    #expect(await GitSnapshot.read(for: a)?.branch == "topic")
    try await GitCommand.switchTo("main").run(in: snap)
    #expect(await GitSnapshot.read(for: a)?.branch == "main")

    // Switching over local changes that would be lost is refused by git, in plain words.
    try await GitCommand.switchTo("topic").run(in: snap)
    try Data("2".utf8).write(to: a.appendingPathComponent("f.txt"))
    try await run(a, ["commit", "-q", "-am", "two"])
    try await GitCommand.switchTo("main").run(in: snap)
    try Data("local".utf8).write(to: a.appendingPathComponent("f.txt"))
    await #expect(throws: GitError.self) { try await GitCommand.switchTo("topic").run(in: snap) }
    #expect(try String(contentsOf: a.appendingPathComponent("f.txt"), encoding: .utf8) == "local")
}
