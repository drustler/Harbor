# SSH Results Download Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Browse a server folder in a Harbor pane over the user's own SSH setup and pull files and folders down with rsync, including a previewed "Update from Server" that fetches only new and changed files.

**Architecture:** All SSH/rsync logic lives in `HarborCore/Remote/` behind one actor, `RemoteClient`, that runs `/usr/bin/ssh` and rsync 3 as child processes. Remote folders are tab URLs of the form `ssh://host/abs/path`, so tabs, history, panes and session restore work unchanged; `TabModel` picks `RemoteClient` instead of `DirectoryLister` for those URLs. Core is tested end to end without a server: tests point `RemoteClient` at a fake `ssh` script that runs the remote command locally, which rsync's `-e` also accepts.

**Tech Stack:** Swift 6.3 (HarborCore in Swift 6 mode, Harbor app in Swift 5 mode), SwiftPM, Swift Testing via `scripts/test.sh`, `/usr/bin/ssh`, rsync ≥ 3.0 (Homebrew), AppKit/SwiftUI, QuickLookUI.

**Spec:** `docs/superpowers/specs/2026-12-02-ssh-results-download-design.md`

## Global Constraints

- Nothing on the server changes. The only remote commands Harbor runs are the listing command, `find … -mmin -1`, `rsync --server --sender …` (via rsync) and `true`.
- Nothing copies unless the user triggered it. No timers, no background sync. Update always shows a preview first.
- ssh options on every call: `-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15`.
- If `ssh -G host` reports `controlpath none`, Harbor adds `-o ControlMaster=auto -o ControlPath=<~/Library/Caches/Harbor>/cm-%C -o ControlPersist=10m`. *(Plan call: Caches instead of the support folder, because the spec's "Application Support/Harbor/ssh-%C" path plus a 40-char hash gets close to the 104-byte Unix socket limit.)*
- rsync: rsync 3.x searched in `/opt/homebrew/bin/rsync`, `/usr/local/bin/rsync`, then `PATH`; accepted only if `--version` output contains `version 3.`. Missing → `RemoteError.noLocalRsync`, message "Downloading needs rsync 3: brew install rsync". Browsing works without it.
- Download flags: `-a -s --partial-dir=.harbor-partial --info=progress2,name1 -e "<ssh + options>"`. Never `--delete`.
- Harbor never types or stores passwords. Auth prompts happen only in the F4 terminal, typed by the user.
- Every remote path passed to a remote shell goes through `shellQuote(_:)` (single quotes, `'` → `'\''`).
- Local rules stay: Replace sends the local item to the Trash first; nothing appears under its real name half-written.
- Commits use the repo's noreply identity; no hostnames, usernames or paths of the user's servers in tests, fixtures or docs (use `example-host`).

## Review Focus

1. **Odd file names on the server** (spaces, quotes, `$`, leading `-`, newlines, non-UTF-8 bytes): the listing shows them and downloads fetch them. Test: `listsOddNames` in Task 3, `downloadsOddNames` in Task 4.
2. **Connection drops or Cancel mid-download, then retry:** nothing shows under the real name and the retry resumes from `.harbor-partial`. Test: `cancelLeavesNoRealNameAndResumes` in Task 4.
3. **Navigating away while a slow listing runs:** the ssh process is killed and its result never lands in the new folder. Test: `cancelledListingKillsProcess` in Task 3; app guard in Task 7 (`loadedURL == url` check, already used for local).
4. **`user@host`, `host:`, `host:~/x`, trailing slashes and Windows-ish paths typed into ⌘L:** parse to the right location or are rejected without a crash. Test: `parsesTypedRemotePaths` in Task 1.
5. **Server path is a file, missing, or unreadable:** the pane shows the same kind of message as local panes. Test: `listingErrorsMapToListingError` in Task 3.

---

## File Structure

Core (`Sources/HarborCore/Remote/`, new):
- `RemoteLocation.swift`: host + path value, `ssh://` URL mapping, `host:/path` parsing, shell quoting.
- `SSHConfig.swift`: Host aliases from `~/.ssh/config`, `ssh -G` parsing, ssh option list, error classification.
- `ProcessRunner.swift`: run a child process async with cancellation, line streaming of stdout.
- `RemoteListing.swift`: the listing command and its NUL-record parser.
- `Rsync.swift`: locating rsync 3, argument building, progress and itemize parsing.
- `RemoteClient.swift`: actor tying the above together: `list`, `download`, `previewUpdate`, `update`, `cacheCopy`.
- `DownloadRecords.swift`: remembered source + manifest per downloaded folder.
- `UpdatePlan.swift`: classifying dry-run output into New / Changed / Edited here / Still changing.

App (`Sources/Harbor/`):
- `Remote/RemoteActions.swift` (new): download, update, open/Quick Look glue, Log In in Terminal.
- `Remote/UpdatePreviewSheet.swift` (new): the preview sheet.
- Modified: `Pane/TabModel.swift`, `Pane/PaneView.swift`, `Sidebar/SidebarView.swift`, `PathBar/PathField.swift`, `Window/MainWindowController.swift`, `Window/WindowModel.swift`, `MainMenu.swift`, `FileList/ContextMenus.swift`, `FileList/FileTableView.swift` + `FileGridView.swift` (drag source), `Actions/FileActions.swift` (progress bytes), `Terminal/TerminalSession.swift` (send a command).

Tests (`Tests/HarborCoreTests/`): `RemoteLocationTests`, `SSHConfigTests`, `RemoteListingTests`, `RsyncTests`, `DownloadRecordsTests`, `UpdatePlanTests`, plus `Support/FakeSSH.swift` (writes the fake ssh script into a temp folder).

---

### Task 1: Remote locations

**Files:**
- Create: `Sources/HarborCore/Remote/RemoteLocation.swift`
- Modify: `Sources/HarborCore/Paths/PathInput.swift` (remote branch in `resolve`), `Sources/HarborCore/Paths/PathFormatting.swift` (Copy Path for ssh URLs)
- Test: `Tests/HarborCoreTests/RemoteLocationTests.swift`

**Interfaces:**
- Produces:
  - `public struct RemoteLocation: Hashable, Codable, Sendable { public let host: String; public let path: String }`. `path` is absolute (`/…`) or exactly `~` / starts with `~/` before the first listing resolves it.
  - `init?(url: URL)` (scheme `ssh`), `var url: URL` (`ssh://<host>/<percent-encoded path>`; `~` paths encode as `ssh://host/~/x`), `var display: String` (`host:/path`), `var name: String` (last component, or host for `/`), `var parent: RemoteLocation?`, `func appending(_ name: String) -> RemoteLocation`.
  - `public static func parse(_ text: String) -> RemoteLocation?`
  - `public extension URL { var isRemote: Bool }` (scheme == "ssh")
  - `public func shellQuote(_ s: String) -> String`
  - `PathResolution` gains `case remote(RemoteLocation)`; `PathInput.resolve` returns it for `RemoteLocation.parse` hits before local checks.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func parsesTypedRemotePaths() {
    #expect(RemoteLocation.parse("example-host:/data/runs") == RemoteLocation(host: "example-host", path: "/data/runs"))
    #expect(RemoteLocation.parse("example-host:/data/runs/") == RemoteLocation(host: "example-host", path: "/data/runs"))
    #expect(RemoteLocation.parse("example-host:~/runs") == RemoteLocation(host: "example-host", path: "~/runs"))
    #expect(RemoteLocation.parse("example-host:") == RemoteLocation(host: "example-host", path: "~"))
    #expect(RemoteLocation.parse("me@example-host:/x")?.host == "me@example-host")
    #expect(RemoteLocation.parse("ssh://example-host/data/a%20b")?.path == "/data/a b")
    #expect(RemoteLocation.parse("/Users/me") == nil)
    #expect(RemoteLocation.parse("~/Documents") == nil)
    #expect(RemoteLocation.parse("C:\\Users") == nil)          // one-letter "host" is a drive, not a server
    #expect(RemoteLocation.parse("example-host:relative/x") == nil)
}

@Test func urlRoundTripKeepsOddNames() {
    let loc = RemoteLocation(host: "example-host", path: "/r/it's #1 ü%")
    #expect(RemoteLocation(url: loc.url) == loc)
    #expect(loc.url.isRemote)
    #expect(loc.display == "example-host:/r/it's #1 ü%")
    #expect(loc.parent == RemoteLocation(host: "example-host", path: "/r"))
    #expect(RemoteLocation(host: "h", path: "/").parent == nil)
}

@Test func shellQuoteEscapesSingleQuotes() {
    #expect(shellQuote("a b") == "'a b'")
    #expect(shellQuote("it's") == "'it'\\''s'")
    #expect(shellQuote("-rf") == "'-rf'")
}

@Test func pathInputResolvesRemote() {
    #expect(PathInput().resolve("example-host:/x", relativeTo: URL(fileURLWithPath: "/")) ==
            .remote(RemoteLocation(host: "example-host", path: "/x")))
}

@Test func copyPathForRemoteIsHostColonPath() {
    let url = RemoteLocation(host: "example-host", path: "/a b").url
    #expect(formatPath(url, as: .absolute) == "example-host:/a b")   // use the existing PathFormatting entry point's real name
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `scripts/test.sh --filter RemoteLocationTests`
Expected: FAIL, "cannot find 'RemoteLocation' in scope".

- [ ] **Step 3: Implement `RemoteLocation`, `shellQuote`, `PathResolution.remote`, Copy Path**

Parse rule: text matches `^([A-Za-z0-9._@-]{2,}):(.*)$`; the part after `:` must be empty, start with `/`, be `~` or start with `~/`; standardize the path (`NSString.standardizingPath`) except keep a leading `~`. Also accept `ssh://` URLs via `init?(url:)`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `scripts/test.sh --filter RemoteLocationTests`
Expected: PASS. Then `scripts/test.sh`: all earlier tests still pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/HarborCore/Remote/RemoteLocation.swift Sources/HarborCore/Paths Tests/HarborCoreTests/RemoteLocationTests.swift
git commit -m "feat(core): remote locations (host:/path, ssh:// tab URLs)"
```

---

### Task 2: SSH config, options and error classification

**Files:**
- Create: `Sources/HarborCore/Remote/SSHConfig.swift`
- Modify: `Sources/HarborCore/AppPaths.swift` (add `caches(home:)` → `~/Library/Caches/Harbor`, created on demand)
- Test: `Tests/HarborCoreTests/SSHConfigTests.swift`

**Interfaces:**
- Produces:
  - `public func sshHosts(inConfig text: String) -> [String]`: aliases from `Host` lines in file order, de-duplicated, skipping patterns containing `*`, `?` or starting with `!`. Keyword match is case-insensitive; `Host=a b` form accepted. `Include` is ignored in v1.
  - `public func hasOwnControlPath(sshG output: String) -> Bool`: false when the `controlpath` line is missing or `none`.
  - `public func sshOptions(ownControlPath: Bool, cacheFolder: URL) -> [String]`: the `-o` list from Global Constraints.
  - `public enum RemoteError: Error, Equatable, Sendable { case authRequired, hostUnknown(String), unreachable(String), notFound, permissionDenied, notADirectory, noRsyncOnServer, noLocalRsync, cancelled, failed(String) }` with `public var message: String`.
  - `public func classifySSHFailure(status: Int32, stderr: String) -> RemoteError`

- [ ] **Step 1: Write the failing tests**

```swift
@Test func readsHostAliases() {
    let config = """
    Host example-host other
      HostName 10.0.0.1
    host=third
    Host *.internal !bad *
    Host example-host
    """
    #expect(sshHosts(inConfig: config) == ["example-host", "other", "third"])
}

@Test func detectsOwnControlPath() {
    #expect(hasOwnControlPath(sshG: "user me\ncontrolpath /Users/me/.ssh/cm-%C\n") == true)
    #expect(hasOwnControlPath(sshG: "user me\ncontrolpath none\n") == false)
    #expect(hasOwnControlPath(sshG: "user me\n") == false)
}

@Test func optionsAddControlMasterOnlyWhenMissing() {
    let cache = URL(fileURLWithPath: "/tmp/c")
    let base = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15"]
    #expect(sshOptions(ownControlPath: true, cacheFolder: cache) == base)
    #expect(sshOptions(ownControlPath: false, cacheFolder: cache) == base +
            ["-o", "ControlMaster=auto", "-o", "ControlPath=/tmp/c/cm-%C", "-o", "ControlPersist=10m"])
}

@Test func classifiesSSHFailures() {
    #expect(classifySSHFailure(status: 255, stderr: "me@h: Permission denied (publickey,password).") == .authRequired)
    #expect(classifySSHFailure(status: 255, stderr: "ssh: Could not resolve hostname nope: nodename nor servname provided") == .hostUnknown("nope"))
    #expect(classifySSHFailure(status: 255, stderr: "ssh: connect to host h port 22: Operation timed out") == .unreachable("h"))
    #expect(classifySSHFailure(status: 1, stderr: "cd: /x: No such file or directory") == .notFound)
    #expect(classifySSHFailure(status: 1, stderr: "cd: /root: Permission denied") == .permissionDenied)
    #expect(classifySSHFailure(status: 1, stderr: "cd: /etc/hosts: Not a directory") == .notADirectory)
    #expect(classifySSHFailure(status: 127, stderr: "bash: rsync: command not found") == .noRsyncOnServer)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `scripts/test.sh --filter SSHConfigTests`
Expected: FAIL, missing symbols.

- [ ] **Step 3: Implement the functions and `RemoteError.message`**

Messages, exact copy: `authRequired` "This server needs you to log in.", `noLocalRsync` "Downloading needs rsync 3: brew install rsync", `noRsyncOnServer` "The server has no rsync, so Harbor can't download from it.", `notFound` "This folder doesn't exist on the server.", `permissionDenied` "You don't have permission to read this folder on the server.", `hostUnknown(h)` "Harbor can't find a server called “h”.", `unreachable(h)` "Harbor can't reach “h”. Check the connection and try again.". Auth is any status 255 whose stderr contains `Permission denied (` or `Host key verification failed`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `scripts/test.sh --filter SSHConfigTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/HarborCore/Remote/SSHConfig.swift Sources/HarborCore/AppPaths.swift Tests/HarborCoreTests/SSHConfigTests.swift
git commit -m "feat(core): ssh config hosts, connection options, error messages"
```

---

### Task 3: Process runner and remote listing

**Files:**
- Create: `Sources/HarborCore/Remote/ProcessRunner.swift`, `Sources/HarborCore/Remote/RemoteListing.swift`, `Sources/HarborCore/Remote/RemoteClient.swift` (listing part)
- Create: `Tests/HarborCoreTests/Support/FakeSSH.swift`
- Test: `Tests/HarborCoreTests/RemoteListingTests.swift`

**Interfaces:**
- Consumes: Task 1 `RemoteLocation`, `shellQuote`; Task 2 `sshOptions`, `hasOwnControlPath`, `classifySSHFailure`, `RemoteError`.
- Produces:
  - `struct ProcessResult: Sendable { let status: Int32; let stdout: Data; let stderr: String }`
  - `func runProcess(_ executable: URL, _ args: [String], onLine: (@Sendable (String) -> Void)? = nil) async throws(RemoteError) -> ProcessResult`. Task cancellation sends SIGTERM, then SIGKILL after 2 s, and throws `.cancelled`. `onLine` gets stdout split on `\n` and `\r` (rsync progress uses `\r`).
  - `func listingCommand(path: String, showHidden: Bool) -> String`
  - `func parseListing(_ data: Data, host: String) throws(RemoteError) -> (folder: String, items: [FileItem])`
  - `public actor RemoteClient { public init(ssh: URL = URL(fileURLWithPath: "/usr/bin/ssh"), rsync: URL? = nil, cacheFolder: URL); public func list(_ loc: RemoteLocation, showHidden: Bool) async throws(RemoteError) -> (resolved: RemoteLocation, items: [FileItem]); func sshArgs(for host: String) async -> [String] }`. `sshArgs` runs `ssh -G host` once per host and caches the result.
  - Test helper `func makeFakeSSH() throws -> URL`: a `/bin/sh` script that answers `-G` with `controlpath none`, otherwise skips `-o X` pairs and other `-` flags, drops the host argument and runs `exec /bin/sh -c "$*"`.

Listing output format (decided here, the parser and command must agree): first the resolved absolute folder from `pwd -P`, then per entry five NUL-terminated fields: type (`f`, `d`, `l`, or `o` for other), size in bytes, mtime as integer seconds, target type for links (`d`, `f`, or `N` when broken; `-` otherwise), name. The command `cd`s into the folder (`cd -- <quoted>`, or `cd ~/<quoted rest>`/`cd` for `~` paths), then uses GNU `find . -mindepth 1 -maxdepth 1 -printf '%y\0%s\0%T@\0%Y\0%f\0'` when `find . -maxdepth 0 -printf ''` works, otherwise a POSIX `for f in * .[!.]* ..?*` loop with BSD `stat -f` (macOS servers). Hidden entries are filtered on the server side when `showHidden` is false. Truncate `%T@` decimals in the parser. Kind comes from `UTType(filenameExtension:)?.localizedDescription`, "Folder" for folders, "Document" fallback.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func parsesListingRecords() throws {
    var d = Data("/srv/runs\0".utf8)
    d += Data("d\0" + "4096\0" + "1700000000.5\0" + "-\0" + "exp42\0".utf8)
    d += Data("f\0" + "12\0" + "1700000001\0" + "-\0" + "log.txt\0".utf8)
    d += Data("l\0" + "7\0" + "1700000002\0" + "f\0" + "latest\0".utf8)
    d += Data("l\0" + "7\0" + "1700000002\0" + "N\0" + "gone\0".utf8)
    let (folder, items) = try parseListing(d, host: "example-host")
    #expect(folder == "/srv/runs")
    #expect(items.map(\.name) == ["exp42", "log.txt", "latest", "gone"])
    #expect(items[0].isDirectory && items[0].size == nil)
    #expect(items[1].size == 12 && items[1].modified == Date(timeIntervalSince1970: 1_700_000_001))
    #expect(items[2].isSymlink && !items[2].isDirectory && !items[2].isBrokenSymlink)
    #expect(items[3].isBrokenSymlink)
    #expect(RemoteLocation(url: items[1].url) == RemoteLocation(host: "example-host", path: "/srv/runs/log.txt"))
}

@Test func listsRealFolderThroughFakeSSH() async throws {
    let dir = try makeTempFolder()   // existing test helper, or add one to Support/
    try "hi".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: false)
    try "x".write(to: dir.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: dir)
    let (_, shown) = try await client.list(RemoteLocation(host: "example-host", path: dir.path), showHidden: false)
    #expect(Set(shown.map(\.name)) == ["a.txt", "sub"])
    let (_, all) = try await client.list(RemoteLocation(host: "example-host", path: dir.path), showHidden: true)
    #expect(Set(all.map(\.name)) == ["a.txt", "sub", ".hidden"])
}

@Test func listsOddNames() async throws {
    let dir = try makeTempFolder()
    let names = ["it's", "a b", "$HOME", "-rf", "line\nbreak", "ünï"]
    for n in names { try Data().write(to: dir.appendingPathComponent(n)) }
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: dir)
    let (_, items) = try await client.list(RemoteLocation(host: "example-host", path: dir.path), showHidden: false)
    #expect(Set(items.map(\.name)) == Set(names))
}

@Test func listingErrorsMapToListingError() async throws {
    let dir = try makeTempFolder()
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
    let client = RemoteClient(ssh: try makeFakeSSH(), cacheFolder: try makeTempFolder())
    let (resolved, _) = try await client.list(RemoteLocation(host: "example-host", path: "~"), showHidden: false)
    #expect(resolved.path == realPath(FileManager.default.homeDirectoryForCurrentUser))
}

@Test func cancelledListingKillsProcess() async throws {
    // A fake ssh that sleeps 30 s; cancelling the task must return within 3 s with .cancelled.
    let slow = try makeFakeSSH(prefix: "sleep 30;")
    let client = RemoteClient(ssh: slow, cacheFolder: try makeTempFolder())
    let task = Task { try await client.list(RemoteLocation(host: "example-host", path: "/"), showHidden: false) }
    try await Task.sleep(for: .milliseconds(200))
    let start = Date()
    task.cancel()
    await #expect(throws: RemoteError.cancelled) { try await task.value }
    #expect(Date().timeIntervalSince(start) < 3)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `scripts/test.sh --filter RemoteListingTests`
Expected: FAIL, missing symbols.

- [ ] **Step 3: Implement `ProcessRunner`, `listingCommand`, `parseListing`, `RemoteClient.list`**

`ProcessRunner` uses `Process` with pipes read on a background queue and `withTaskCancellationHandler`. On non-zero exit, `list` throws `classifySSHFailure(status:stderr:)`. The macOS-server fallback must print the same five fields; test it by forcing the fallback branch in a unit test of the command string run with `/bin/sh -c` locally (macOS `find` has no `-printf`, so on this Mac the fallback is the branch the fake-ssh tests exercise; add one test on a Linux-style record stream through `parseListing` to cover the GNU shape).

- [ ] **Step 4: Run tests to verify they pass**

Run: `scripts/test.sh --filter RemoteListingTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/HarborCore/Remote Tests/HarborCoreTests/Support Tests/HarborCoreTests/RemoteListingTests.swift
git commit -m "feat(core): list server folders over ssh"
```

---

### Task 4: rsync downloads

**Files:**
- Create: `Sources/HarborCore/Remote/Rsync.swift`
- Modify: `Sources/HarborCore/Remote/RemoteClient.swift` (download)
- Test: `Tests/HarborCoreTests/RsyncTests.swift`

**Interfaces:**
- Consumes: Tasks 1–3.
- Produces:
  - `public func findRsync(candidates: [URL] = defaultRsyncCandidates()) async -> URL?`, `public func defaultRsyncCandidates() -> [URL]` (Homebrew, /usr/local, then each `PATH` entry).
  - `public struct RsyncProgress: Sendable, Equatable { public var bytes: Int64; public var percent: Int; public var currentName: String? }`
  - `func parseProgressLine(_ line: String) -> RsyncProgress?` for progress2 lines like `  1,234,567  45%   10.00MB/s    0:00:12 (xfr#3, to-chk=5/10)`; returns nil for other lines (those are file names from `name1`).
  - `public func download(_ source: RemoteLocation, to target: URL, progress: @escaping @Sendable (RsyncProgress) -> Void) async throws(RemoteError)`: copies the server item at `source` to exactly the local path `target` (file or folder, the name of `target` may differ from the source's). Folder sources use a trailing `/` on both sides. Uses the rsync flags from Global Constraints with `-e` built from the ssh path and `sshArgs(for:)` (quoted for rsync's own `-e` word splitting).
  - Exit-code mapping: 20 → `.cancelled`; 255 or 12 with ssh text → `classifySSHFailure`; 127 with "rsync" in stderr → `.noRsyncOnServer`; other → `.failed(stderr last line)`.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func findsOnlyRsync3() async throws {
    let dir = try makeTempFolder()
    let old = try makeScript(in: dir, name: "old", body: "echo 'openrsync: protocol version 29'; echo 'rsync version 2.6.9 compatible'")
    let new = try makeScript(in: dir, name: "new", body: "echo 'rsync  version 3.4.1  protocol version 32'")
    #expect(await findRsync(candidates: [old, new]) == new)
    #expect(await findRsync(candidates: [old]) == nil)
}

@Test func parsesProgress2() {
    #expect(parseProgressLine("      1,234,567  45%   10.00MB/s    0:00:12 (xfr#3, to-chk=5/10)") ==
            RsyncProgress(bytes: 1_234_567, percent: 45, currentName: nil))
    #expect(parseProgressLine("exp42/ckpt_10.pt") == nil)
}

// Tests below need rsync 3; mark them `.enabled(if: rsync3Available)`.
@Test func downloadsFolderThroughFakeSSH() async throws {
    let (server, local) = (try makeTempFolder(), try makeTempFolder())
    try makeTree(at: server.appendingPathComponent("exp42"), files: ["log.txt": "a", "plots/p.png": "b"])
    try FileManager.default.createSymbolicLink(atPath: server.appendingPathComponent("exp42/latest").path, withDestinationPath: "log.txt")
    let client = RemoteClient(ssh: try makeFakeSSH(), rsync: await findRsync(), cacheFolder: local)
    try await client.download(RemoteLocation(host: "example-host", path: server.path + "/exp42"),
                              to: local.appendingPathComponent("exp42"), progress: { _ in })
    #expect(try String(contentsOf: local.appendingPathComponent("exp42/plots/p.png"), encoding: .utf8) == "b")
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: local.appendingPathComponent("exp42/latest").path) == "log.txt")
}

@Test func downloadsOddNames() async throws { /* files named "it's", "a b", "-rf", "$HOME" in a server folder; all arrive with the same bytes */ }

@Test func downloadIntoDifferentName() async throws { /* source exp42 → target "exp42 2"; contents equal */ }

@Test func cancelLeavesNoRealNameAndResumes() async throws {
    // Server file of 200 MB from /dev/urandom; fake ssh throttles via `pv`-free trick:
    // run with --bwlimit=20000 (pass through a test-only `extraArgs:` parameter), cancel after 1 s.
    // Expect: no file named big.bin in local, a .harbor-partial folder exists;
    // a second download completes and the file's size equals 200 MB.
}

@Test func reportsMissingServerRsync() async throws { /* fake ssh with PATH stripped so `rsync` is not found → .noRsyncOnServer */ }
```

The bodies sketched in comments are the implementer's to write; each line names the setup and the assertion.

- [ ] **Step 2: Run tests to verify they fail**

Run: `scripts/test.sh --filter RsyncTests`
Expected: FAIL, missing symbols.

- [ ] **Step 3: Implement `Rsync.swift` and `RemoteClient.download`**

If `rsync` is nil at call time, throw `.noLocalRsync`. Add `extraArgs: [String] = []` (internal) to `download` for the bandwidth-limited test.

- [ ] **Step 4: Run tests to verify they pass**

Run: `scripts/test.sh --filter RsyncTests`
Expected: PASS (rsync 3 is installed at `/opt/homebrew/bin/rsync` on this Mac, so none are skipped; check the output says so).

- [ ] **Step 5: Commit**

```bash
git add Sources/HarborCore/Remote Tests/HarborCoreTests/RsyncTests.swift
git commit -m "feat(core): download from servers with rsync, resumable"
```

---

### Task 5: Remembered sources and manifests

**Files:**
- Create: `Sources/HarborCore/Remote/DownloadRecords.swift`
- Test: `Tests/HarborCoreTests/DownloadRecordsTests.swift`

**Interfaces:**
- Produces:
  - `public struct FileStamp: Codable, Equatable, Sendable { public let size: Int64; public let mtime: Int64 }` (whole seconds)
  - `public struct DownloadRecord: Codable, Equatable, Sendable { public var id: UUID; public var source: RemoteLocation; public var files: [String: FileStamp] }` (keys are paths relative to the folder, `/`-separated)
  - `public struct DownloadRecords { public init(store: URL); public func record(for folder: URL) -> DownloadRecord?; public func save(_ record: DownloadRecord, for folder: URL) throws; public static func stamps(in folder: URL) -> [String: FileStamp] }`
  - Storage decision: the folder carries xattr `org.harbor.download-id` holding the UUID string; the record lives in `<store>/<uuid>.json` with `store` = `AppPaths.supportFolder()/downloads`. Renaming or moving the folder keeps the xattr. `stamps(in:)` skips `.harbor-partial` and does not follow symlinks.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func recordSurvivesRenameAndMove() throws {
    let (root, store) = (try makeTempFolder(), try makeTempFolder())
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
}

@Test func stampsSkipPartialFolder() throws {
    let folder = try makeTempFolder()
    try makeTree(at: folder, files: ["a.txt": "1", "d/b.txt": "22", ".harbor-partial/a.txt": "x"])
    #expect(Set(DownloadRecords.stamps(in: folder).keys) == ["a.txt", "d/b.txt"])
    #expect(DownloadRecords.stamps(in: folder)["d/b.txt"]?.size == 2)
}

@Test func folderWithoutRecordHasNone() throws {
    #expect(DownloadRecords(store: try makeTempFolder()).record(for: try makeTempFolder()) == nil)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `scripts/test.sh --filter DownloadRecordsTests`
Expected: FAIL.

- [ ] **Step 3: Implement `DownloadRecords`** with `setxattr`/`getxattr` and JSON files written atomically.

- [ ] **Step 4: Run tests to verify they pass**

Run: `scripts/test.sh --filter DownloadRecordsTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/HarborCore/Remote/DownloadRecords.swift Tests/HarborCoreTests/DownloadRecordsTests.swift
git commit -m "feat(core): remember where downloaded folders came from"
```

---

### Task 6: Update from Server (preview and run)

**Files:**
- Create: `Sources/HarborCore/Remote/UpdatePlan.swift`
- Modify: `Sources/HarborCore/Remote/Rsync.swift` (itemize parsing), `Sources/HarborCore/Remote/RemoteClient.swift` (`previewUpdate`, `update`)
- Test: `Tests/HarborCoreTests/UpdatePlanTests.swift`

**Interfaces:**
- Consumes: Task 4 `download` internals, Task 5 `DownloadRecord`, `DownloadRecords.stamps`.
- Produces:
  - `struct RsyncChange: Equatable, Sendable { let path: String; let isNew: Bool }` and `func parseItemize(_ output: String) -> [RsyncChange]`: dry run uses `--out-format=%i %n`; keep lines whose code starts with `>f` (files only); `isNew` when the code is `>f+++++++++`.
  - `public struct UpdatePreview: Equatable, Sendable { public var new: [String]; public var changed: [String]; public var editedHere: [String]; public var stillChanging: Set<String> }`
  - `func classify(changes: [RsyncChange], local: [String: FileStamp], record: DownloadRecord?, recentOnServer: Set<String>) -> UpdatePreview`: a change whose local file exists and whose local stamp differs from `record.files[path]` (or no record entry at all) is `editedHere`; other existing ones are `changed`; missing locally is `new`. `stillChanging` = changed/new paths found in `recentOnServer`.
  - `public func previewUpdate(folder: URL, record: DownloadRecord) async throws(RemoteError) -> UpdatePreview`: dry run (`-n`) of `source/` → `folder/`, plus one ssh call `cd <src> && find . -type f -mmin -1` for `recentOnServer`.
  - `public struct UpdateSummary: Equatable, Sendable { public var new: Int; public var updated: Int; public var keptLocally: Int; public var stillChanging: Int; public var errors: [String] }` with `public var text: String` → `"12 new, 3 updated, 1 kept locally, 0 errors"` and, when `stillChanging > 0`, a second sentence `"2 may still be changing, update again later."`
  - `public func update(folder: URL, record: DownloadRecord, preview: UpdatePreview, progress: @escaping @Sendable (RsyncProgress) -> Void) async throws(RemoteError) -> (UpdateSummary, DownloadRecord)`: one rsync pass for `new + changed` via `--files-from` (no `--delete`, no `--backup`), then each `editedHere` path downloaded to `name (server).ext` next to the local file (replacing an older `(server)` copy), then returns the record with stamps refreshed for the transferred files. A record for a folder that never had one (Merge) is created by the caller with empty `files`, so every differing existing file counts as edited here.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func parsesItemizeOutput() {
    let out = ">f+++++++++ new.txt\n>f.st...... logs/run.log\ncd+++++++++ plots/\n.d..t...... ./\n"
    #expect(parseItemize(out) == [RsyncChange(path: "new.txt", isNew: true), RsyncChange(path: "logs/run.log", isNew: false)])
}

@Test func classifiesChanges() {
    let rec = DownloadRecord(id: UUID(), source: RemoteLocation(host: "h", path: "/s"),
                             files: ["a": FileStamp(size: 1, mtime: 10), "b": FileStamp(size: 1, mtime: 10)])
    let p = classify(changes: [.init(path: "a", isNew: false), .init(path: "b", isNew: false), .init(path: "c", isNew: true)],
                     local: ["a": FileStamp(size: 1, mtime: 10), "b": FileStamp(size: 5, mtime: 99)],
                     record: rec, recentOnServer: ["c"])
    #expect(p == UpdatePreview(new: ["c"], changed: ["a"], editedHere: ["b"], stillChanging: ["c"]))
}

@Test func summaryText() {
    #expect(UpdateSummary(new: 12, updated: 3, keptLocally: 1, stillChanging: 0, errors: []).text == "12 new, 3 updated, 1 kept locally, 0 errors")
}

// End to end through the fake ssh (needs rsync 3):
@Test func updateFetchesNewAndChangedKeepsEditsAndLocalOnly() async throws {
    // server: a.txt "1", b.txt "1"; download → local. Record stamps.
    // Then server: a.txt "2" (changed), b.txt "2", new c.txt; local: b.txt edited to "mine", extra local.txt, server deletes nothing.
    // preview: new [c.txt], changed [a.txt], editedHere [b.txt].
    // update: a.txt == "2" (not in Trash), b.txt == "mine", "b (server).txt" == "2", c.txt exists, local.txt untouched.
    // summary.text == "1 new, 1 updated, 1 kept locally, 0 errors"
}

@Test func previewCopiesNothing() async throws {
    // after previewUpdate, the local folder's stamps are identical to before.
}

@Test func serverDeletionsStayLocal() async throws {
    // delete a.txt on the server, run preview + update: local a.txt still exists.
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `scripts/test.sh --filter UpdatePlanTests`
Expected: FAIL.

- [ ] **Step 3: Implement `UpdatePlan.swift` and the two client methods.**

- [ ] **Step 4: Run tests to verify they pass**

Run: `scripts/test.sh --filter UpdatePlanTests`, then `scripts/test.sh`.
Expected: PASS, whole suite green.

- [ ] **Step 5: Commit**

```bash
git add Sources/HarborCore/Remote Tests/HarborCoreTests/UpdatePlanTests.swift
git commit -m "feat(core): update downloaded folders from the server with a preview"
```

---

### Task 7: Remote panes in the app

**Files:**
- Modify: `Sources/Harbor/FileList/IconCache.swift`, `Sources/Harbor/AppModel.swift` (one shared `RemoteClient`, built with `findRsync()` at launch and `AppPaths.caches()`), `Sources/Harbor/Pane/TabModel.swift`, `Sources/Harbor/Pane/PaneView.swift`, `Sources/Harbor/Window/WindowModel.swift`, `Sources/Harbor/Window/MainWindowController.swift`, `Sources/Harbor/MainMenu.swift`, `Sources/Harbor/Terminal/TerminalSession.swift`
- Create: `Sources/Harbor/Remote/RemoteActions.swift` (Log In in Terminal)

**Interfaces:**
- Consumes: `RemoteClient.list`, `RemoteError.message`, `URL.isRemote`, `RemoteLocation`.
- Produces:
  - `TabModel`: `private(set) var remoteError: RemoteError?`; `var isRemote: Bool { loadedURL?.isRemote == true }`. For remote URLs `load` calls `AppModel.shared.remote.list` instead of `DirectoryLister`, starts no watcher, and if the resolved location differs (the `~` case) replaces the tab URL via the window model without adding history. Navigating away cancels `loadTask` (which kills ssh).
  - `WindowModel.refresh()` (⌘R, View › Refresh) forces a reload of the active tab; a remote tab also reloads when its pane becomes active and the last load is older than 60 s.
  - `IconCache`: remote items get `NSWorkspace.shared.icon(for: UTType(filenameExtension:) ?? .data)` (folders: `.folder`), never a file-system lookup of the ssh path. No thumbnails.
  - `TerminalSession.run(_ command: String)`: sends `\u{15}` + command + `\r` when idle, else queues it like `follow`.
  - `WindowModel.syncTerminals()`: a pane showing a remote URL keeps its terminal where it is (no `follow`).
  - `RemoteActions.logIn(host: String, in window: WindowModel)`: opens the pane's terminal and runs `ssh <options with ControlMaster=auto, Harbor ControlPath when the host has none, ControlPersist=10m, no BatchMode> <host> true`; then polls `ssh -O check` (with the same ControlPath options) every 1 s for up to 120 s and reloads the pane once it succeeds.
  - `MainWindowController`: `static let readOnlyRemoteCommands` = rename, trash, newFile, newFolder, duplicate, paste, move to next pane (F6), cut. `validateMenuItem` disables them when the active tab `isRemote`; drops onto a remote pane are refused (`validateDrop` returns `[]`).

- [ ] **Step 1: Build and launch Harbor**

Run: `scripts/build-app.sh && open build/Harbor.app`
Expected: builds without warnings from the new files.

- [ ] **Step 2: Implement the TabModel, refresh, read-only and terminal changes; show `remoteError.message` in the pane's existing error view, with a "Log In in Terminal" button for `.authRequired` and a "Try Again" button for every remote error.**

- [ ] **Step 3: Verify by hand with a local stand-in**

Do not edit `~/.ssh/config`. Type `example-host:/tmp` into ⌘L with `RemoteClient` pointed at the fake ssh through the env var `HARBOR_FAKE_SSH=<path>` (read only in DEBUG builds). Check: listing shows, ⌘R reloads, Rename/Trash/New Folder are greyed out, F4 terminal does not cd when the pane goes remote, and ⇧⌘. toggles hidden files.

- [ ] **Step 4: Verify against a real server, read-only**

With one of the user's own hosts (pick from the Servers section once Task 8 lands, or type `host:~` now): the home folder lists; a missing path shows "This folder doesn't exist on the server."; nothing is written on the server (`ssh host 'ls -la ~'` before and after is identical).

- [ ] **Step 5: Run the suite and commit**

Run: `scripts/test.sh`
Expected: PASS.

```bash
git add Sources/Harbor
git commit -m "feat: browse server folders in a pane (read-only)"
```

---

### Task 8: Getting to servers

**Files:**
- Modify: `Sources/Harbor/Sidebar/SidebarView.swift`, `Sources/Harbor/PathBar/PathField.swift`, `Sources/Harbor/MainMenu.swift`, `Sources/Harbor/Window/MainWindowController.swift`, `Sources/HarborCore/Pins/PinModels.swift` + `PinStore.swift` (remote pins)

**Interfaces:**
- Consumes: `sshHosts(inConfig:)`, `PathResolution.remote`, `RemoteLocation.display`.
- Produces:
  - Sidebar "Servers" section between the pin groups and "Locations", listing `sshHosts` of `~/.ssh/config` (re-read when the window becomes key). Click opens `RemoteLocation(host:, path: "~").url` in the active pane; ⌘-click in a new tab. Section hidden when there are no hosts.
  - Path field: `.remote(loc)` navigates to `loc.url`; the field shows `loc.display` for remote tabs; folder completion is off for remote text.
  - Go › Connect to Server… (⌘K) focuses the path field with the text `""` and placeholder "host:/path".
  - Pins: a pin may hold a remote location (`Pin.remote: RemoteLocation?`, decoded as nil from old pins.json). A remote pin is never "missing"; Pin… on a remote folder works; Copy Path gives `host:/path`.

- [ ] **Step 1: Write the failing core test (pins)**

```swift
@Test func remotePinRoundTripsAndOldFileStillLoads() throws {
    // save a pin with remote = RemoteLocation(host: "example-host", path: "/srv"), reload: equal.
    // decode a pins.json written before this change: loads, remote == nil.
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `scripts/test.sh --filter PinStoreTests`
Expected: FAIL.

- [ ] **Step 3: Implement pins, sidebar section, path field and ⌘K.**

- [ ] **Step 4: Verify**

Run: `scripts/test.sh` → PASS. In the app: the user's two hosts appear under Servers; ⌘K, typing `<host>:/tmp`, Return opens it; pinning that folder and restarting Harbor keeps the pin and the tab.

- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: Servers in the sidebar, host:/path in the path bar, ⌘K"
```

---

### Task 9: Downloading in the app

**Files:**
- Modify: `Sources/Harbor/Remote/RemoteActions.swift`, `Sources/Harbor/Actions/FileActions.swift` (route remote sources, bytes in progress), `Sources/Harbor/FileList/ContextMenus.swift` (Download To…), `Sources/Harbor/FileList/FileTableView.swift` + `FileGridView.swift` (remote drag source), `Sources/Harbor/Window/MainWindowController.swift` (F5 path)

**Interfaces:**
- Consumes: `RemoteClient.download`, `DownloadRecords`, existing `ConflictResolver` sheet (`AlertResolver` or its real name in FileActions), `FileActions.register(_:name:in:)`, `OperationProgress`.
- Produces:
  - `RemoteActions.download(_ items: [RemoteLocation], to folder: URL, in window: WindowModel)`. Per item: if `folder/<name>` exists, ask the existing conflict sheet (Merge only offered for folders). Skip → nothing. Keep Both → download to `uniqueName(...)`. Replace → `FileOperations().trash([existing])` first, then download to the real name; on download failure, move the trashed item back (same rule as local Replace). Merge → after the other items finish, open the Update preview (Task 10) for that folder, creating an empty record if it has none. New-name downloads append `.created(url)` steps; at the end register one undo record "Download". Folder downloads save a `DownloadRecord` with fresh stamps.
  - `OperationProgress` gains `bytes: Int64?` and `percent: Int?`; the progress view shows "Downloading exp42 · 1.2 GB · 45%" when bytes are set; Cancel cancels the task (which stops rsync).
  - F5 / Copy to Next Pane with a remote active pane and a local other pane → `download`. Remote other pane → disabled.
  - Drag from a remote list: pasteboard type `org.harbor.remote-location` (JSON `[RemoteLocation]`); local panes and local sidebar pins accept it as a download. Finder does not (no file promise in v1).
  - Right-click › Download To… opens an `NSOpenPanel` (folders only, "Download" button).

- [ ] **Step 1: Implement**

- [ ] **Step 2: Verify with the fake ssh (DEBUG env var from Task 7)**

Download a folder with 3 files into a local pane: files arrive, ⌘Z moves them to the Trash, ⌘⇧Z brings them back. Download it again: the conflict sheet appears; Keep Both creates "exp42 2"; Replace puts the old one in the Trash; Cancel during a large file leaves no item under the real name.

- [ ] **Step 3: Verify against a real server**

F5 a small folder from one of the user's hosts into a scratch folder: progress shows bytes, the folder matches (`diff -r` against a manual `rsync`), nothing written on the server.

- [ ] **Step 4: Run the suite and commit**

Run: `scripts/test.sh` → PASS.

```bash
git add Sources/Harbor
git commit -m "feat: download from servers with F5, drag and Download To…"
```

---

### Task 10: Update from Server in the app

**Files:**
- Create: `Sources/Harbor/Remote/UpdatePreviewSheet.swift`
- Modify: `Sources/Harbor/Remote/RemoteActions.swift`, `Sources/Harbor/FileList/ContextMenus.swift`, `Sources/Harbor/MainMenu.swift`, `Sources/Harbor/Window/MainWindowController.swift`

**Interfaces:**
- Consumes: `RemoteClient.previewUpdate`, `RemoteClient.update`, `UpdatePreview`, `UpdateSummary.text`, `DownloadRecords`.
- Produces:
  - `RemoteActions.updateFromServer(_ folder: URL, in window: WindowModel)`: shows a sheet with "Checking example-host:/srv/exp42…" and a spinner while the preview runs, then the groups *New*, *Changed on the server*, *Edited here (kept, server copy saved as “name (server)”)*, *May still be changing* with counts and collapsible file lists. Buttons: Cancel (default Esc) and Update. "Everything is up to date." with only an OK button when all groups are empty.
  - After Update: the existing progress bar, then an alert with `summary.text`; the record is saved.
  - Menu: File › Update from Server… (⇧⌘U), enabled when the selection or the shown folder has a record. Context menu item on such folders.

- [ ] **Step 1: Implement**

- [ ] **Step 2: Verify with the fake ssh**

Repeat the scenario of `updateFetchesNewAndChangedKeepsEditsAndLocalOnly` through the UI. Cancel in the preview copies nothing (folder stamps unchanged).

- [ ] **Step 3: Verify against a real server**

Download a folder, add a file to it on the server *by hand in the terminal* (the user's own action, not Harbor's), Update: the preview lists exactly that file under New; Update fetches it; summary "1 new, 0 updated, 0 kept locally, 0 errors".

- [ ] **Step 4: Commit**

```bash
git add Sources/Harbor
git commit -m "feat: Update from Server with a preview"
```

---

### Task 11: Quick Look and opening remote files

**Files:**
- Modify: `Sources/HarborCore/Remote/RemoteClient.swift` (`cacheCopy`), `Sources/Harbor/Remote/RemoteActions.swift`, `Sources/Harbor/Window/MainWindowController.swift` (Quick Look + open paths)
- Test: `Tests/HarborCoreTests/RsyncTests.swift` (one more test)

**Interfaces:**
- Produces:
  - `public func cacheCopy(_ file: RemoteLocation, progress: @escaping @Sendable (RsyncProgress) -> Void) async throws(RemoteError) -> URL`: downloads into `<cache>/<host>/<path without leading />` (rsync skips it when unchanged) and returns the local URL.
  - Space on remote files: download to cache (progress bar for files over 10 MB), then Quick Look the cached URLs. Double-click / Return / ⌘↓ on a remote file: cache, then `NSWorkspace.open`, and show once per session a notice "This is a copy on your Mac. Changes are not sent back to the server." Folders still navigate.

- [ ] **Step 1: Write the failing test**

```swift
@Test func cacheCopyMirrorsServerPath() async throws {
    // server file /tmp/x/a.txt → cache/example-host/tmp/x/a.txt with same contents; second call returns same URL.
}
```

- [ ] **Step 2: Run it to verify it fails**, `scripts/test.sh --filter RsyncTests` → FAIL.
- [ ] **Step 3: Implement**, then `scripts/test.sh` → PASS.
- [ ] **Step 4: Verify in the app** (fake ssh and one real host): Space previews a remote PNG; double-click opens a remote .txt in TextEdit with the notice.
- [ ] **Step 5: Commit**

```bash
git add Sources Tests
git commit -m "feat: Quick Look and open for server files via a local cache"
```

---

### Task 12: Docs and final check

**Files:**
- Modify: `README.md` (features list, a "Servers" usage section: needs `brew install rsync`, read-only, Update from Server keeps local edits, nothing syncs on its own; shortcuts ⌘K, ⌘R, ⇧⌘U), no em dashes.

- [ ] **Step 1: Update README.**
- [ ] **Step 2: Run** `scripts/test.sh` (PASS) and `scripts/make-dmg.sh` (builds `build/Harbor-<version>.dmg`).
- [ ] **Step 3: Confirm no server names, user names or private paths in the diff:** `git diff main --stat` and `git grep -n -i "<each of the user's host aliases>"` return nothing outside the user's own machine.
- [ ] **Step 4: Commit**

```bash
git add README.md
git commit -m "docs: servers over SSH"
```
