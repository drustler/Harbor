import Foundation
import Testing
@testable import HarborCore

private func item(_ name: String) -> FileItem {
    FileItem(url: URL(fileURLWithPath: "/x/\(name)"), name: name, isDirectory: false, isPackage: false, isHidden: false,
             isSymlink: false, isBrokenSymlink: false, size: 0, modified: nil, kind: "")
}

@Test func emptyQueryKeepsEverything() {
    let items = ["a.txt", "b.md"].map(item)
    #expect(filterItems(items, matching: "") == items)
    #expect(filterItems(items, matching: "   ") == items)
}

@Test func matchesIgnoringCaseAndAccents() {
    let items = ["Café Notes.md", "budget.xlsx", "CAFETERIA.pdf", "photo.jpg"].map(item)
    #expect(filterItems(items, matching: "cafe").map(\.name) == ["Café Notes.md", "CAFETERIA.pdf"])
    #expect(filterItems(items, matching: "CAFÉ").map(\.name) == ["Café Notes.md", "CAFETERIA.pdf"])
}

@Test func everyWordMustMatchInAnyOrder() {
    let items = ["2026 tax report.pdf", "report draft.txt", "tax 2025.pdf"].map(item)
    #expect(filterItems(items, matching: "report 2026").map(\.name) == ["2026 tax report.pdf"])
    #expect(filterItems(items, matching: "tax").count == 2)
}

@Test func keepsOrder() {
    let items = ["b-x", "a-x", "c"].map(item)
    #expect(filterItems(items, matching: "x").map(\.name) == ["b-x", "a-x"])
}
