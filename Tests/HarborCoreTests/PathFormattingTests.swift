import Foundation
import Testing
@testable import HarborCore

@Test func formatsPaths() {
    let home = URL(fileURLWithPath: "/Users/x")
    let urls = [URL(fileURLWithPath: "/Users/x/My Folder/a.txt"), URL(fileURLWithPath: "/tmp/b")]
    #expect(formatPaths(urls, as: .absolute, home: home) == "/Users/x/My Folder/a.txt\n/tmp/b")
    #expect(formatPaths(urls, as: .tilde, home: home) == "~/My Folder/a.txt\n/tmp/b")
    #expect(formatPaths(urls, as: .shellQuoted, home: home) == "'/Users/x/My Folder/a.txt'\n'/tmp/b'")
    #expect(formatPaths([URL(fileURLWithPath: "/tmp/it's")], as: .shellQuoted, home: home) == "'/tmp/it'\\''s'")
    #expect(formatPaths([URL(fileURLWithPath: "/Users/xy/a")], as: .tilde, home: home) == "/Users/xy/a")
}

@Test func breadcrumbsUnderHome() {
    let home = URL(fileURLWithPath: "/Users/x")
    let crumbs = breadcrumbs(for: URL(fileURLWithPath: "/Users/x/Documents/Projects"), home: home)
    #expect(crumbs.map(\.title) == ["~", "Documents", "Projects"])
    #expect(crumbs.last?.url.path == "/Users/x/Documents/Projects")
    let outside = breadcrumbs(for: URL(fileURLWithPath: "/Applications"), home: home)
    #expect(outside.count == 2)
    #expect(outside[0].url.path == "/")
    #expect(!outside[0].title.isEmpty && outside[0].title != "/")
    #expect(outside[1].title == "Applications")
}

@Test func nearestExistingAncestorWalksUp() throws {
    let tmp = try makeTempDir()
    let a = tmp.appendingPathComponent("a")
    try FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
    #expect(nearestExistingAncestor(of: a.appendingPathComponent("b/c")).path == a.path)
    #expect(nearestExistingAncestor(of: a).path == a.path)
}
