import Foundation
import Testing
@testable import HarborCore

@Test func tagsRoundTripThroughFinderStorage() throws {
    let dir = try makeTempDir()
    let file = dir.appendingPathComponent("a.txt")
    try Data("x".utf8).write(to: file)
    #expect(readTags(file).isEmpty)
    try writeTags([FileTag(color: .red), FileTag(name: "Thesis", color: .none)], to: file)
    #expect(readTags(file) == [FileTag(name: "Red", color: .red), FileTag(name: "Thesis", color: .none)])
    // macOS reads the same storage: Finder and Spotlight see these tags.
    #expect(try file.resourceValues(forKeys: [.tagNamesKey]).tagNames == ["Red", "Thesis"])
    try writeTags([], to: file)
    #expect(readTags(file).isEmpty)
}

@Test func readsTagsFinderWrote() throws {
    let dir = try makeTempDir()
    let file = dir.appendingPathComponent("b.txt")
    try Data().write(to: file)
    var values = URLResourceValues()
    values.tagNames = ["Blue", "Work"]
    var url = file
    try url.setResourceValues(values)
    let tags = readTags(file)
    #expect(tags.map(\.name) == ["Blue", "Work"])
    #expect(tags.first?.color == .blue)   // a standard color name without a stored color still shows its color
}

@Test func parsesFinderTagStrings() {
    #expect(FileTag(finderString: "Red\n6") == FileTag(name: "Red", color: .red))
    #expect(FileTag(finderString: "Project\n4") == FileTag(name: "Project", color: .blue))
    #expect(FileTag(finderString: "Rot") == FileTag(name: "Rot", color: .red))   // German Finder
    #expect(FileTag(finderString: "Notes") == FileTag(name: "Notes", color: .none))
    #expect(FileTag(name: "Red", color: .red).finderString == "Red\n6")
}

@Test func colorShortcutsToggleLikeFinder() {
    // ⌃1…⌃7 = Red, Orange, Yellow, Green, Blue, Purple, Gray (Finder's menu order).
    #expect(TagColor.menuOrder == [.red, .orange, .yellow, .green, .blue, .purple, .gray])
    let none: [FileTag] = []
    let red = [FileTag(color: .red)]
    let both = [FileTag(color: .red), FileTag(name: "Work", color: .none)]
    // Some have it, some don't: add to all. All have it: remove from all.
    #expect(toggling(.red, in: [none, red]) == [red, red])
    #expect(toggling(.red, in: [red, both]) == [[], [FileTag(name: "Work", color: .none)]])
    // A German "Rot" counts as the red tag.
    #expect(toggling(.red, in: [[FileTag(name: "Rot", color: .red)]]) == [[]])
}

@Test func namedTagToggle() {
    let work = FileTag(name: "Work", color: .none)
    #expect(toggling(work, in: [[], [work]]) == [[work], [work]])
    #expect(toggling(work, in: [[work], [work]]) == [[], []])
}

@Test func undoRestoresTags() async throws {
    let dir = try makeTempDir()
    let file = dir.appendingPathComponent("c.txt")
    try Data().write(to: file)
    try writeTags([FileTag(color: .green)], to: file)
    let record = OperationRecord(steps: [.tagged(file, before: [FileTag(color: .green)], after: [FileTag(color: .red)])])
    try writeTags([FileTag(color: .red)], to: file)
    let redo = try await FileOperations().undo(record)
    #expect(readTags(file) == [FileTag(color: .green)])
    _ = try await FileOperations().undo(redo)
    #expect(readTags(file) == [FileTag(color: .red)])
}

@Test func tagSearchLinksAndQuery() {
    let url = TagSearch(name: "Red").url
    #expect(url.isTagSearch && !url.isFileURL && !url.isRemote)
    #expect(TagSearch(url: url) == TagSearch(name: "Red"))
    #expect(TagSearch(url: TagSearch(name: "it's \"x\" & y").url)?.name == "it's \"x\" & y")
    #expect(TagSearch(name: "a\"b\\c").spotlightQuery == #"kMDItemUserTags == "a\"b\\c""#)
}

@Test func tagPanesKeepTheirPlace() {
    let url = TagSearch(name: "Red").url
    #expect(breadcrumbs(for: url, home: URL(fileURLWithPath: "/Users/me")) == [Breadcrumb(title: "Tag “Red”", url: url)])
    var tab = TabState(url: url)
    tab.repairIfMissing()   // not a folder, so never "missing"
    #expect(tab.url == url)
}
