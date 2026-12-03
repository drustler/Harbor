import Foundation
import Testing
@testable import HarborCore

func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("HarborTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

@Test func supportFolderIsCreatedUnderHome() throws {
    let home = try makeTempDir()
    let support = try AppPaths.supportFolder(home: home)
    #expect(support.path == home.appendingPathComponent("Library/Application Support/Harbor").path)
    #expect(FileManager.default.fileExists(atPath: support.path))
    let templates = try AppPaths.templates(home: home)
    #expect(templates.path.hasSuffix("Harbor/Templates"))
    #expect(FileManager.default.fileExists(atPath: templates.path))
    #expect(try AppPaths.pinsFile(home: home).path.hasSuffix("Harbor/pins.json"))
    #expect(try AppPaths.sessionFile(home: home).path.hasSuffix("Harbor/session.json"))
    #expect(try AppPaths.settingsFile(home: home).path.hasSuffix("Harbor/settings.json"))
}
