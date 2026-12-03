import Foundation
import Testing
@testable import HarborCore

@Test func templatesListBuiltinsThenUserFiles() throws {
    let folder = try makeTempDir()
    for n in ["starter.py", ".DS_Store", "page.html"] { try Data().write(to: folder.appendingPathComponent(n)) }
    let ids = TemplateLibrary(folder: folder).templates().map(\.id)
    #expect(ids == ["plain-text", "markdown", "empty", "user:page.html", "user:starter.py"])
    let starter = TemplateLibrary(folder: folder).templates().last!
    #expect(starter.displayName == "starter")
    #expect(starter.fileExtension == "py")
}

@Test func createsFromTemplate() throws {
    let folder = try makeTempDir()
    let target = try makeTempDir()
    try "print()".write(to: folder.appendingPathComponent("starter.py"), atomically: true, encoding: .utf8)
    let lib = TemplateLibrary(folder: folder)
    let md = try lib.createFile(from: .markdown, in: target)
    #expect(md.lastPathComponent == "untitled.md")
    #expect(try Data(contentsOf: md).isEmpty)
    let starter = lib.templates().first { $0.id == "user:starter.py" }!
    let py = try lib.createFile(from: starter, in: target)
    #expect(py.lastPathComponent == "untitled.py")
    #expect(try String(contentsOf: py, encoding: .utf8) == "print()")
    #expect(try lib.createFile(from: starter, in: target).lastPathComponent == "untitled 2.py")
}
