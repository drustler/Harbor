import Foundation
import Testing
@testable import HarborCore

let rsync3Available = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/rsync")
    || FileManager.default.isExecutableFile(atPath: "/usr/local/bin/rsync")

private func client(prefix: String = "", cache: URL) async throws -> RemoteClient {
    RemoteClient(ssh: try makeFakeSSH(prefix: prefix), rsync: await findRsync(), cacheFolder: cache)
}

@Test func findsOnlyRsync3() async throws {
    let dir = try makeTempDir()
    let old = try makeScript(in: dir, name: "old", body: "echo 'openrsync: protocol version 29'; echo 'rsync version 2.6.9 compatible'")
    let new = try makeScript(in: dir, name: "new", body: "echo 'rsync  version 3.4.1  protocol version 32'")
    #expect(await findRsync(candidates: [old, new]) == new)
    #expect(await findRsync(candidates: [old]) == nil)
    #expect(await findRsync(candidates: [dir.appendingPathComponent("missing")]) == nil)
}

@Test func parsesProgress2() {
    #expect(parseProgressLine("      1,234,567  45%   10.00MB/s    0:00:12 (xfr#3, to-chk=5/10)") ==
            RsyncProgress(bytes: 1_234_567, percent: 45, currentName: nil))
    #expect(parseProgressLine("         32,768   0%    0.00kB/s    0:00:00") == RsyncProgress(bytes: 32_768, percent: 0, currentName: nil))
    #expect(parseProgressLine("        3000002B 100% 103448275B/s    0:00:00 (xfr#2, to-chk=0/3)") ==
            RsyncProgress(bytes: 3_000_002, percent: 100, currentName: nil))
    #expect(parseProgressLine("exp42/ckpt_10.pt") == nil)
    #expect(parseProgressLine("12 files 100% done") == nil)
}

@Test func rsyncShellArgumentQuotesSpaces() {
    #expect(rsyncShellArgument(["/usr/bin/ssh", "-o", "ControlPath=/a b/cm-%C"]) == "'/usr/bin/ssh' '-o' 'ControlPath=/a b/cm-%C'")
    #expect(rsyncShellArgument(["/x/it's"]) == "\"/x/it's\"")
}

@Test func noLocalRsyncIsAClearError() async throws {
    let dir = try makeTempDir()
    let c = RemoteClient(ssh: try makeFakeSSH(), rsync: nil, cacheFolder: dir)
    await #expect(throws: RemoteError.noLocalRsync) {
        try await c.download(RemoteLocation(host: "example-host", path: "/tmp"), isDirectory: true,
                             to: dir.appendingPathComponent("x"), progress: { _ in })
    }
}

@Test(.enabled(if: rsync3Available)) func downloadsFolderThroughFakeSSH() async throws {
    let (server, local) = (try makeTempDir(), try makeTempDir())
    try makeTree(at: server.appendingPathComponent("exp42"), files: ["log.txt": "a", "plots/p.png": "b"])
    try FileManager.default.createSymbolicLink(atPath: server.appendingPathComponent("exp42/latest").path, withDestinationPath: "log.txt")
    let c = try await client(cache: local)
    let seen = Counter()
    try await c.download(RemoteLocation(host: "example-host", path: server.path + "/exp42"), isDirectory: true,
                         to: local.appendingPathComponent("exp42"), progress: { _ in seen.bump() })
    #expect(try String(contentsOf: local.appendingPathComponent("exp42/plots/p.png"), encoding: .utf8) == "b")
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: local.appendingPathComponent("exp42/latest").path) == "log.txt")
    #expect(seen.value > 0)
}

@Test(.enabled(if: rsync3Available)) func downloadsOddNames() async throws {
    let (server, local) = (try makeTempDir(), try makeTempDir())
    let names = ["it's", "a b", "-rf", "$HOME", "ü #1"]
    var files: [String: String] = [:]
    for n in names { files["r/" + n] = n }
    try makeTree(at: server, files: files)
    let c = try await client(cache: local)
    try await c.download(RemoteLocation(host: "example-host", path: server.path + "/r"), isDirectory: true,
                         to: local.appendingPathComponent("r"), progress: { _ in })
    for n in names {
        #expect(try String(contentsOf: local.appendingPathComponent("r/" + n), encoding: .utf8) == n)
    }
}

@Test(.enabled(if: rsync3Available)) func downloadIntoDifferentName() async throws {
    let (server, local) = (try makeTempDir(), try makeTempDir())
    try makeTree(at: server, files: ["exp42/a.txt": "1", "single.txt": "s"])
    let c = try await client(cache: local)
    try await c.download(RemoteLocation(host: "example-host", path: server.path + "/exp42"), isDirectory: true,
                         to: local.appendingPathComponent("exp42 2"), progress: { _ in })
    try await c.download(RemoteLocation(host: "example-host", path: server.path + "/single.txt"), isDirectory: false,
                         to: local.appendingPathComponent("single 2.txt"), progress: { _ in })
    #expect(try String(contentsOf: local.appendingPathComponent("exp42 2/a.txt"), encoding: .utf8) == "1")
    #expect(try String(contentsOf: local.appendingPathComponent("single 2.txt"), encoding: .utf8) == "s")
}

@Test(.enabled(if: rsync3Available)) func cancelLeavesNoRealNameAndResumes() async throws {
    let (server, local) = (try makeTempDir(), try makeTempDir())
    let big = server.appendingPathComponent("big.bin")
    let size = 40 * 1024 * 1024
    try Data((0..<size).map { _ in UInt8.random(in: 0...255) }).write(to: big)
    let c = try await client(cache: local)
    let target = local.appendingPathComponent("big.bin")
    let task = Task {
        try await c.download(RemoteLocation(host: "example-host", path: big.path), isDirectory: false,
                             to: target, extraArgs: ["--bwlimit=4000"], progress: { _ in })
    }
    try await Task.sleep(for: .seconds(2))
    task.cancel()
    await #expect(throws: RemoteError.cancelled) { try await task.value }
    try await Task.sleep(for: .milliseconds(500))
    #expect(!FileManager.default.fileExists(atPath: target.path))
    let partial = local.appendingPathComponent(".harbor-partial/big.bin")
    let partialSize = (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int) ?? 0
    #expect(partialSize > 0)
    try await c.download(RemoteLocation(host: "example-host", path: big.path), isDirectory: false, to: target, progress: { _ in })
    #expect(try Data(contentsOf: target) == Data(contentsOf: big))
}

@Test(.enabled(if: rsync3Available)) func reportsMissingServerRsync() async throws {
    let (server, local) = (try makeTempDir(), try makeTempDir())
    try makeTree(at: server, files: ["a.txt": "1"])
    let c = try await client(prefix: "PATH=/nonexistent; export PATH", cache: local)
    await #expect(throws: RemoteError.noRsyncOnServer) {
        try await c.download(RemoteLocation(host: "example-host", path: server.path + "/a.txt"), isDirectory: false,
                             to: local.appendingPathComponent("a.txt"), progress: { _ in })
    }
}


@Test(.enabled(if: rsync3Available)) func cacheCopyMirrorsServerPath() async throws {
    let (server, cache) = (try makeTempDir(), try makeTempDir())
    try makeTree(at: server, files: ["x/a b.txt": "hello"])
    let c = RemoteClient(ssh: try makeFakeSSH(), rsync: await findRsync(), cacheFolder: cache)
    let loc = RemoteLocation(host: "example-host", path: server.path + "/x/a b.txt")
    let local = try await c.cacheCopy(loc, progress: { _ in })
    #expect(local.path == cache.path + "/files/example-host" + server.path + "/x/a b.txt")
    #expect(try String(contentsOf: local, encoding: .utf8) == "hello")
    #expect(try await c.cacheCopy(loc, progress: { _ in }) == local)
}

@Test(.enabled(if: rsync3Available)) func globCharactersFetchExactlyThatItem() async throws {
    let (server, local) = (try makeTempDir(), try makeTempDir())
    try makeTree(at: server, files: ["data[12].csv": "exact", "data1.csv": "one", "data2.csv": "two",
                                     "exp[12]/a.txt": "right", "exp1/a.txt": "wrong", "q?.txt": "q", "qx.txt": "x"])
    let c = try await client(cache: local)
    try await c.download(RemoteLocation(host: "example-host", path: server.path + "/data[12].csv"), isDirectory: false,
                         to: local.appendingPathComponent("data[12].csv"), progress: { _ in })
    try await c.download(RemoteLocation(host: "example-host", path: server.path + "/exp[12]"), isDirectory: true,
                         to: local.appendingPathComponent("exp[12]"), progress: { _ in })
    try await c.download(RemoteLocation(host: "example-host", path: server.path + "/q?.txt"), isDirectory: false,
                         to: local.appendingPathComponent("q?.txt"), progress: { _ in })
    #expect(try String(contentsOf: local.appendingPathComponent("data[12].csv"), encoding: .utf8) == "exact")
    #expect(try FileManager.default.contentsOfDirectory(atPath: local.appendingPathComponent("exp[12]").path) == ["a.txt"])
    #expect(try String(contentsOf: local.appendingPathComponent("exp[12]/a.txt"), encoding: .utf8) == "right")
    #expect(try String(contentsOf: local.appendingPathComponent("q?.txt"), encoding: .utf8) == "q")
}
