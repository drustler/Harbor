import Foundation
import Testing
@testable import HarborCore

func u(_ p: String) -> URL { URL(fileURLWithPath: p, isDirectory: true) }

@Test func navigateBackForward() {
    var tab = TabState(url: u("/A"))
    let r1 = tab.goBack(); #expect(!r1)
    tab.navigate(to: u("/B")); tab.navigate(to: u("/C"))
    let r2 = tab.goBack(); #expect(r2); #expect(tab.url == u("/B")); #expect(tab.forward == [u("/C")])
    let r3 = tab.goBack(); #expect(r3); #expect(tab.url == u("/A"))
    let r4 = tab.goForward(); #expect(r4); #expect(tab.url == u("/B"))
    tab.navigate(to: u("/D"))
    #expect(tab.forward.isEmpty); #expect(!tab.canGoForward); #expect(tab.canGoBack)
}

@Test func historyIsCapped() {
    var tab = TabState(url: u("/0"))
    for i in 1...60 { tab.navigate(to: u("/\(i)")) }
    #expect(tab.back.count == 50)
}

@Test func addAndCloseTabs() {
    var pane = PaneState(url: u("/A"), viewMode: .list)
    let a = pane.activeTabID
    let b = pane.addTab(url: u("/B"), viewMode: .list)
    #expect(pane.tabs.map(\.url) == [u("/A"), u("/B")]); #expect(pane.activeTabID == b)
    pane.activeTabID = a
    _ = pane.addTab(url: u("/C"), viewMode: .list)
    #expect(pane.tabs.map(\.url) == [u("/A"), u("/C"), u("/B")])
    let c = pane.activeTabID
    let r5 = pane.closeTab(c); #expect(r5); #expect(pane.activeTabID == b)   // right neighbour
    let r6 = pane.closeTab(b); #expect(r6); #expect(pane.activeTabID == a)   // was last → left
    let r7 = pane.closeTab(a); #expect(!r7); #expect(pane.tabs.count == 1)
}

@Test func selectTabWraps() {
    var pane = PaneState(url: u("/A"), viewMode: .list)
    _ = pane.addTab(url: u("/B"), viewMode: .list)
    _ = pane.addTab(url: u("/C"), viewMode: .list)
    pane.selectTab(offset: 1)
    #expect(pane.activeTab.url == u("/A"))
    pane.selectTab(offset: -1)
    #expect(pane.activeTab.url == u("/C"))
    pane.moveTab(from: 2, to: 0)
    #expect(pane.tabs.map(\.url) == [u("/C"), u("/A"), u("/B")])
}

@Test func toggleSplitOpensSecondPaneAtActiveFolder() {
    var w = WindowState(url: u("/tmp/x"), settings: AppSettings())
    _ = w.panes[0].addTab(url: u("/tmp/y"), viewMode: .list)
    w.toggleSplit()
    #expect(w.isSplit); #expect(w.panes[1].tabs.count == 1); #expect(w.panes[1].activeTab.url == u("/tmp/y"))
    #expect(w.activePaneIndex == 0)
    w.switchPane(); #expect(w.activePaneIndex == 1)
    w.toggleSplit()
    #expect(!w.isSplit); #expect(w.activePaneIndex == 0); #expect(w.panes[0].tabs.count == 1)
    #expect(w.panes[0].activeTab.url == u("/tmp/y"))
}

@Test func closeTabResults() {
    var w = WindowState(url: u("/A"), settings: AppSettings())
    let r8 = w.closeTab(w.panes[0].activeTabID, inPane: 0); #expect(r8 == .windowShouldClose)
    _ = w.panes[0].addTab(url: u("/B"), viewMode: .list)
    let r9 = w.closeTab(w.panes[0].activeTabID, inPane: 0); #expect(r9 == .tabClosed)
    w.toggleSplit()
    let r10 = w.closeTab(w.panes[1].activeTabID, inPane: 1); #expect(r10 == .splitClosed)
    #expect(!w.isSplit)
    w.toggleSplit(); w.activePaneIndex = 1
    let r11 = w.closeTab(w.panes[0].activeTabID, inPane: 0); #expect(r11 == .splitClosed)
    #expect(w.panes.count == 1); #expect(w.activePaneIndex == 0)
}

@Test func addAndClosePanesUpToFour() {
    var w = WindowState(url: u("/A"), settings: AppSettings())
    #expect(!w.isSplit); #expect(w.paneWidths == [1])
    let a1 = w.addPane(); #expect(a1); #expect(w.panes.count == 2); #expect(w.activePaneIndex == 1)
    w.activePaneIndex = 0
    let a2 = w.addPane(); #expect(a2); #expect(w.panes.count == 3)
    #expect(w.activePaneIndex == 1)                       // new pane sits right of the active one
    let a3 = w.addPane(); #expect(a3); #expect(w.panes.count == 4)
    let a4 = w.addPane(); #expect(!a4); #expect(w.panes.count == WindowState.maxPanes)
    #expect(w.paneWidths.count == 4); #expect(abs(w.paneWidths.reduce(0, +) - 1) < 1e-9)
    #expect(Set(w.panes.map(\.id)).count == 4)
    w.activePaneIndex = 3
    let c1 = w.closePane(3); #expect(c1); #expect(w.panes.count == 3); #expect(w.activePaneIndex == 2)
    w.activePaneIndex = 2
    let c2 = w.closePane(0); #expect(c2); #expect(w.activePaneIndex == 1)  // follows the same pane
    let c3 = w.closePane(0); #expect(c3); #expect(w.panes.count == 1)
    let c4 = w.closePane(0); #expect(!c4); #expect(w.panes.count == 1)
    #expect(w.paneWidths == [1])
}

@Test func switchAndOtherPaneCycleThroughPanes() {
    var w = WindowState(url: u("/A"), settings: AppSettings())
    #expect(w.otherPaneIndex == nil)
    _ = w.addPane(); _ = w.addPane()
    w.activePaneIndex = 0
    #expect(w.otherPaneIndex == 1)
    w.switchPane(); #expect(w.activePaneIndex == 1)
    w.switchPane(); w.switchPane(); #expect(w.activePaneIndex == 0)
    w.switchPane(offset: -1); #expect(w.activePaneIndex == 2)
    #expect(w.otherPaneIndex == 0)
}

@Test func toggleSplitFromThreePanesKeepsActive() {
    var w = WindowState(url: u("/A"), settings: AppSettings())
    _ = w.addPane(); _ = w.addPane()
    let keep = w.panes[1].id
    w.activePaneIndex = 1
    w.toggleSplit()
    #expect(w.panes.map(\.id) == [keep]); #expect(w.activePaneIndex == 0)
}

@Test func dividerMovesAndClamps() {
    var w = WindowState(url: u("/A"), settings: AppSettings())
    _ = w.addPane(); _ = w.addPane()                      // thirds
    w.moveDivider(0, to: 0.5)
    #expect(abs(w.paneWidths[0] - 0.5) < 1e-9); #expect(abs(w.paneWidths[1] - 1.0/6) < 1e-9)
    w.moveDivider(0, to: 0.99)                             // can't squash pane 1 below the minimum
    #expect(abs(w.paneWidths[1] - WindowState.minPaneWidth) < 1e-9)
    w.moveDivider(1, to: 0.0)
    #expect(w.paneWidths.allSatisfy { $0 >= WindowState.minPaneWidth - 1e-9 })
    #expect(abs(w.paneWidths.reduce(0, +) - 1) < 1e-9)
}

@Test func decodesOldTwoPaneSession() throws {
    var w = WindowState(url: u("/A"), settings: AppSettings())
    _ = w.addPane()
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(w)) as! [String: Any]
    json["paneWidths"] = nil
    json["dividerFraction"] = 0.3
    json["panes"] = (json["panes"] as! [[String: Any]]).map { var p = $0; p["id"] = nil; return p }
    let old = try JSONDecoder().decode(WindowState.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(old.panes.count == 2); #expect(old.paneWidths == [0.3, 0.7])
    #expect(old.panes[0].id != old.panes[1].id)
}

@Test func newWindowFollowsSettings() {
    var s = AppSettings(); s.openNewWindowsSplit = true; s.defaultViewMode = .icons; s.showHiddenByDefault = true
    let w = WindowState(url: u("/A"), settings: s)
    #expect(w.isSplit); #expect(w.showHidden); #expect(w.panes[0].activeTab.viewMode == .icons)
}

@Test func sessionRoundTripAndRepair() throws {
    let tmp = try makeTempDir()
    let deep = tmp.appendingPathComponent("a/b", isDirectory: true)
    try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
    var one = WindowState(url: tmp, settings: AppSettings())
    one.toggleSplit()
    _ = one.panes[1].addTab(url: deep, viewMode: .icons)
    _ = one.panes[1].addTab(url: tmp, viewMode: .list)
    let two = WindowState(url: tmp, settings: AppSettings())
    let store = SessionStore(fileURL: tmp.appendingPathComponent("session.json"))
    try store.save([one, two])
    #expect(store.load() == [one, two])
    try FileManager.default.removeItem(at: tmp.appendingPathComponent("a/b"))
    let repaired = store.load()
    #expect(repaired[0].panes[1].tabs[1].url.standardizedFileURL.path == tmp.appendingPathComponent("a").path)
}

@Test func settingsDefaultsWhenMissing() throws {
    let tmp = try makeTempDir()
    let f = tmp.appendingPathComponent("settings.json")
    #expect(AppSettings.load(from: f) == AppSettings())
    var s = AppSettings(); s.defaultNewFileTemplateID = "markdown"
    try s.save(to: f)
    #expect(AppSettings.load(from: f).defaultNewFileTemplateID == "markdown")
}
