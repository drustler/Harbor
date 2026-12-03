import Foundation
import Testing
@testable import HarborCore

private func rec(_ fields: String...) -> Data { Data(fields.map { $0 + "\0" }.joined().utf8) }

@Test func parsesListingRecords() throws {
    var d = rec("/srv/runs")
    d += rec("d", "4096", "1700000000.5", "d", "exp42")      // GNU find shape: %Y repeats %y for non-links
    d += rec("f", "12", "1700000001", "-", "log.txt")
    d += rec("l", "7", "1700000002", "f", "latest")
    d += rec("l", "7", "1700000002", "N", "gone")
    d += rec("l", "7", "1700000002", "d", "data")
    d += rec("p", "0", "1700000002", "p", "fifo")
    let (folder, items) = try parseListing(d, host: "example-host")
    #expect(folder == "/srv/runs")
    #expect(items.map(\.name) == ["exp42", "log.txt", "latest", "gone", "data", "fifo"])
    #expect(items[0].isDirectory && items[0].size == nil && items[0].kind == "Folder")
    #expect(items[0].modified == Date(timeIntervalSince1970: 1_700_000_000))
    #expect(items[1].size == 12 && items[1].modified == Date(timeIntervalSince1970: 1_700_000_001))
    #expect(items[2].isSymlink && !items[2].isDirectory && !items[2].isBrokenSymlink)
    #expect(items[3].isBrokenSymlink)
    #expect(items[4].isSymlink && items[4].isBrowsable)
    #expect(!items[5].isDirectory)
    #expect(RemoteLocation(url: items[1].url) == RemoteLocation(host: "example-host", path: "/srv/runs/log.txt"))
}

@Test func rejectsGarbledListing() {
    #expect(throws: RemoteError.self) { try parseListing(rec("/x") + rec("f", "1"), host: "h1") }
    #expect(throws: RemoteError.self) { try parseListing(Data(), host: "h1") }
}

@Test func listsRealFolderThroughFakeSSH() async throws {
    let dir = try makeTempDir()
    try makeTree(at: dir, files: ["a.txt": "hi", "sub/x": "", ".hidden": "x"])
    try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent("link").path, withDestinationPath: "sub")
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: dir)
    let loc = RemoteLocation(host: "example-host", path: dir.path)
    let (resolved, shown) = try await client.list(loc, showHidden: false)
    #expect(resolved.path == realPath(dir))
    #expect(Set(shown.map(\.name)) == ["a.txt", "sub", "link"])
    #expect(shown.first { $0.name == "a.txt" }?.size == 2)
    #expect(shown.first { $0.name == "link" }.map { $0.isSymlink && $0.isDirectory } == true)
    let (_, all) = try await client.list(loc, showHidden: true)
    #expect(Set(all.map(\.name)) == ["a.txt", "sub", "link", ".hidden"])
}

@Test func listsOddNames() async throws {
    let dir = try makeTempDir()
    let names = ["it's", "a b", "$HOME", "-rf", "line\nbreak", "ünï", "*"]
    for n in names { try Data().write(to: dir.appendingPathComponent(n)) }
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: dir)
    let (_, items) = try await client.list(RemoteLocation(host: "example-host", path: dir.path), showHidden: false)
    #expect(Set(items.map(\.name)) == Set(names))
}

@Test func listsEmptyFolder() async throws {
    let dir = try makeTempDir()
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: dir)
    let (_, items) = try await client.list(RemoteLocation(host: "example-host", path: dir.path), showHidden: true)
    #expect(items.isEmpty)
}

@Test func listingErrorsMapToListingError() async throws {
    let dir = try makeTempDir()
    try Data().write(to: dir.appendingPathComponent("file"))
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: dir)
    await #expect(throws: RemoteError.notFound) {
        try await client.list(RemoteLocation(host: "example-host", path: dir.path + "/missing"), showHidden: false)
    }
    await #expect(throws: RemoteError.notADirectory) {
        try await client.list(RemoteLocation(host: "example-host", path: dir.path + "/file"), showHidden: false)
    }
}

@Test func resolvesHomeFolder() async throws {
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: try makeTempDir())
    let (resolved, _) = try await client.list(RemoteLocation(host: "example-host", path: "~"), showHidden: false)
    #expect(resolved == RemoteLocation(host: "example-host", path: realPath(FileManager.default.homeDirectoryForCurrentUser)))
}

@Test func cancelledListingKillsProcess() async throws {
    let slow = try makeFakeSSH(prefix: "sleep 30")
    let client = RemoteClient(ssh: slow, cacheFolder: try makeTempDir())
    let task = Task { try await client.list(RemoteLocation(host: "example-host", path: "/"), showHidden: false) }
    try await Task.sleep(for: .milliseconds(300))
    let start = Date()
    task.cancel()
    await #expect(throws: RemoteError.cancelled) { try await task.value }
    #expect(Date().timeIntervalSince(start) < 3)
}

@Test func loginCommandPromptsAndKeepsConnection() async throws {
    let cache = try makeTempDir()
    let client = RemoteClient(ssh: URL(fileURLWithPath: "/usr/bin/ssh-fake"), cacheFolder: cache)
    let args = await client.loginArguments(host: "example-host")
    #expect(args.first == "/usr/bin/ssh-fake")
    #expect(!args.contains("BatchMode=yes"))
    #expect(args.contains("ControlPersist=10m") && args.contains("ControlMaster=auto"))
    #expect(Array(args.suffix(2)) == ["example-host", "true"])
}

@Test func checksIfItemIsAFolder() async throws {
    let dir = try makeTempDir()
    try makeTree(at: dir, files: ["f.txt": "1", "d/x": ""])
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: dir)
    #expect(try await client.isDirectory(RemoteLocation(host: "example-host", path: dir.path + "/d")))
    #expect(try await !client.isDirectory(RemoteLocation(host: "example-host", path: dir.path + "/f.txt")))
    #expect(await client.isConnected(host: "example-host"))
}

@Test func hostAlwaysFollowsDoubleDash() async throws {
    let c = RemoteClient(ssh: try makeFakeSSH(), rsync: nil, cacheFolder: try makeTempDir())
    #expect(Array(await c.loginArguments(host: "example-host").suffix(3)) == ["--", "example-host", "true"])
    let cmd = await c.sshCommand("example-host", "true")
    #expect(Array(cmd.suffix(3).prefix(2)) == ["--", "example-host"])
}

@Test func listingErrorsDontDependOnTheShellsWording() async throws {
    // dash (Debian/Ubuntu) says only "can't cd to /x": the script's own exit codes decide.
    #expect(classifySSHFailure(status: 73, stderr: "sh: 1: cd: can't cd to /x") == .notFound)
    #expect(classifySSHFailure(status: 74, stderr: "sh: 1: cd: can't cd to /x") == .notADirectory)
    #expect(classifySSHFailure(status: 75, stderr: "sh: 1: cd: can't cd to /x") == .permissionDenied)
    let dir = try makeTempDir()
    let locked = dir.appendingPathComponent("locked")
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    let client = RemoteClient(ssh: try makeFakeSSH(prefix: "export LC_ALL=C"), cacheFolder: dir)
    await #expect(throws: RemoteError.permissionDenied) {
        try await client.list(RemoteLocation(host: "example-host", path: locked.path), showHidden: false)
    }
    #expect(listingCommand(path: "~/a b", showHidden: false).contains("[ -e \"$HOME\"/'a b' ] || exit 73"))
}
