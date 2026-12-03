import Foundation
import Testing
@testable import HarborCore

@Test func validatesNames() {
    #expect(validateFileName("") == .empty)
    #expect(validateFileName("   ") == .empty)
    #expect(validateFileName("a/b") == .containsSlash)
    #expect(validateFileName(".") == .reserved)
    #expect(validateFileName("..") == .reserved)
    #expect(validateFileName(String(repeating: "a", count: 256)) == .tooLong)
    #expect(validateFileName(String(repeating: "é", count: 85)) == nil)
    #expect(validateFileName("report: final") == nil)
    #expect(validateFileName(".env") == nil)
    #expect(validateFileName("🙂 notes") == nil)
}

@Test func uniqueNames() throws {
    let dir = try makeTempDir()
    #expect(uniqueName(base: "untitled", ext: "md", in: dir) == "untitled.md")
    try Data().write(to: dir.appendingPathComponent("untitled.md"))
    #expect(uniqueName(base: "untitled", ext: "md", in: dir) == "untitled 2.md")
    try Data().write(to: dir.appendingPathComponent("untitled 2.md"))
    #expect(uniqueName(base: "untitled", ext: "md", in: dir) == "untitled 3.md")
    #expect(uniqueName(base: "untitled", ext: "", in: dir) == "untitled")
    try Data().write(to: dir.appendingPathComponent("untitled"))
    #expect(uniqueName(base: "untitled", ext: "", in: dir) == "untitled 2")
}

@Test func duplicateNames() throws {
    let dir = try makeTempDir()
    try Data().write(to: dir.appendingPathComponent("report.pdf"))
    #expect(duplicateName(for: "report.pdf", in: dir) == "report copy.pdf")
    try Data().write(to: dir.appendingPathComponent("report copy.pdf"))
    #expect(duplicateName(for: "report.pdf", in: dir) == "report copy 2.pdf")
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("app"), withIntermediateDirectories: true)
    #expect(duplicateName(for: "app", in: dir) == "app copy")
}
