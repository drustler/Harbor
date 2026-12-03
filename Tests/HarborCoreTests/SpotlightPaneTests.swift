import Foundation
import Testing
@testable import HarborCore

@Test func recentsAndTagsAreSearchPanes() {
    let recents = SpotlightPane.recents.url
    #expect(recents.isSearchResults && !recents.isTagSearch && !recents.isFileURL && !recents.isRemote)
    #expect(SpotlightPane(url: recents) == .recents)
    let red = TagSearch(name: "Red")
    #expect(red.url.isSearchResults)
    #expect(SpotlightPane(url: red.url) == .tag(red))
    #expect(SpotlightPane(url: URL(fileURLWithPath: "/tmp")) == nil)
    #expect(SpotlightPane.recents.title == "Recents" && SpotlightPane.tag(red).title == "Red")
}

@Test func recentsFindsFilesUsedInTheLastMonth() {
    // Like Finder: files opened in the last 30 days, no folders, no apps.
    #expect(SpotlightPane.recents.query == #"kMDItemLastUsedDate >= $time.today(-30) && kMDItemContentType != "public.folder" && kMDItemContentTypeTree != "com.apple.application""#)
    #expect(SpotlightPane.tag(TagSearch(name: "Red")).query == TagSearch(name: "Red").spotlightQuery)
}

@Test func recentsKeepsItsPlace() {
    let url = SpotlightPane.recents.url
    #expect(breadcrumbs(for: url, home: URL(fileURLWithPath: "/Users/me")) == [Breadcrumb(title: "Recents", url: url)])
    var tab = TabState(url: url)
    tab.repairIfMissing()
    #expect(tab.url == url)
}
