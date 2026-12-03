import Foundation
import Testing
@testable import HarborCore

struct PathInputTests {
    let home: URL
    let input: PathInput

    init() throws {
        home = try makeTempDir()
        let fm = FileManager.default
        for d in ["Documents/Projects", "Documents/Photos", "Documents/.secret", "My Folder"] {
            try fm.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        try Data().write(to: home.appendingPathComponent("Documents/notes.md"))
        input = PathInput(home: home)
    }

    @Test func expandsTilde() {
        #expect(input.expand("~", relativeTo: home).path == home.path)
        #expect(input.expand("~/Documents", relativeTo: home).path == home.appendingPathComponent("Documents").path)
    }

    @Test func expandsRelativeToBase() {
        let docs = home.appendingPathComponent("Documents")
        #expect(input.expand("Projects", relativeTo: docs).path == docs.appendingPathComponent("Projects").path)
        #expect(input.expand("../My Folder", relativeTo: docs).path == home.appendingPathComponent("My Folder").path)
    }

    @Test func trimsWhitespaceQuotesAndEscapes() {
        let target = home.appendingPathComponent("My Folder").path
        #expect(input.expand("  '~/My Folder'  ", relativeTo: home).path == target)
        #expect(input.expand("\"~/My Folder\"", relativeTo: home).path == target)
        #expect(input.expand("~/My\\ Folder", relativeTo: home).path == target)
        let fileURL = URL(fileURLWithPath: target).absoluteString
        #expect(input.expand(fileURL, relativeTo: home).standardizedFileURL.path == target)
    }

    @Test func resolvesKinds() {
        #expect(input.resolve("~/Documents", relativeTo: home) == .directory(home.appendingPathComponent("Documents")))
        #expect(input.resolve("~/Documents/notes.md", relativeTo: home) == .file(home.appendingPathComponent("Documents/notes.md")))
        #expect(input.resolve("~/nope", relativeTo: home) == .invalid)
        #expect(input.resolve("", relativeTo: home) == .invalid)
    }

    @Test func completesFolderNames() {
        #expect(input.completions(for: "~/Documents/P", relativeTo: home, showHidden: false)
                == ["~/Documents/Photos/", "~/Documents/Projects/"])
        #expect(input.completions(for: "~/documents/p", relativeTo: home, showHidden: false).count == 2)
        #expect(input.completions(for: "~/Documents/.", relativeTo: home, showHidden: false) == [])
        #expect(input.completions(for: "~/Documents/.", relativeTo: home, showHidden: true) == ["~/Documents/.secret/"])
    }
}
