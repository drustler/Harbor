import Foundation
import Testing
@testable import HarborCore

@Test func readsHostAliases() {
    let config = """
    # comment
    Host example-host other
      HostName 10.0.0.1
    host=third
    Host *.internal !bad *
    Host example-host
    Host *.lab box.example.org
    Match host x
    """
    // One entry per Host line: several names on a line are one server.
    #expect(sshHosts(inConfig: config) == ["example-host", "third", "box.example.org"])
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
    #expect(classifySSHFailure(status: 255, stderr: "Host key verification failed.") == .authRequired)
    #expect(classifySSHFailure(status: 255, stderr: "ssh: Could not resolve hostname nope: nodename nor servname provided") == .hostUnknown("nope"))
    #expect(classifySSHFailure(status: 255, stderr: "ssh: connect to host h port 22: Operation timed out") == .unreachable("h"))
    #expect(classifySSHFailure(status: 1, stderr: "cd: /x: No such file or directory") == .notFound)
    #expect(classifySSHFailure(status: 1, stderr: "cd: /root: Permission denied") == .permissionDenied)
    #expect(classifySSHFailure(status: 1, stderr: "cd: /etc/hosts: Not a directory") == .notADirectory)
    #expect(classifySSHFailure(status: 127, stderr: "bash: rsync: command not found") == .noRsyncOnServer)
    #expect(classifySSHFailure(status: 2, stderr: "weird\nlast line") == .failed("last line"))
}

@Test func errorMessages() {
    #expect(RemoteError.noLocalRsync.message == "Downloading needs rsync 3: brew install rsync")
    #expect(RemoteError.authRequired.message == "This server needs you to log in.")
}

@Test func cachesFolderIsUnderLibraryCaches() throws {
    let home = try makeTempDir()
    #expect(try AppPaths.caches(home: home).path == home.appendingPathComponent("Library/Caches/Harbor").path)
}
