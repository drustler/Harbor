import Foundation
import Testing
@testable import HarborCore

@MainActor @Test func serverListStartsEmptyAndKeepsWhatYouAdd() throws {
    let dir = try makeTempDir()
    let file = dir.appendingPathComponent("servers.json")
    let list = ServerList(fileURL: file)
    #expect(list.hosts.isEmpty)   // nothing appears on its own, not even from ~/.ssh/config
    #expect(list.add(" example-host ") == true)
    #expect(list.add("example-host") == false)   // once only
    #expect(list.add("bad host;rm") == false)    // not a host name
    #expect(list.add("") == false)
    #expect(list.add("other-server") == true)
    #expect(ServerList(fileURL: file).hosts == ["example-host", "other-server"])
    list.remove("example-host")
    #expect(ServerList(fileURL: file).hosts == ["other-server"])
}

@MainActor @Test func unreadableServerListIsKeptAside() throws {
    let dir = try makeTempDir()
    let file = dir.appendingPathComponent("servers.json")
    try Data("not json".utf8).write(to: file)
    #expect(ServerList(fileURL: file).hosts.isEmpty)
    #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("servers.json.bak").path))
}
