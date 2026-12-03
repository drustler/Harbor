import AppKit
import HarborCore
import Observation

/// One window's state plus the live models behind its tabs.
@MainActor @Observable
final class WindowModel {
    var state: WindowState {
        didSet { stateDidChange(from: oldValue) }
    }
    @ObservationIgnored private var tabModels: [UUID: TabModel] = [:]
    @ObservationIgnored weak var controller: MainWindowController?

    /// Pane whose path bar is in text-editing mode (⌘L).
    var editingPathPane: Int?
    /// Bumped to ask the active pane's file view to take keyboard focus.
    var focusToken = 0
    /// Shown while a long copy/move runs.
    var progress: OperationProgress?

    init(state: WindowState) {
        self.state = state
        syncTabs()
    }

    // MARK: Tabs and panes

    func tabModel(_ id: UUID) -> TabModel {
        if let m = tabModels[id] { return m }
        let m = TabModel(id: id, window: self)
        tabModels[id] = m
        return m
    }

    var activePane: PaneState { state.panes[state.activePaneIndex] }
    var activeTab: TabState { activePane.activeTab }
    var activeTabModel: TabModel { tabModel(activeTab.id) }

    /// The pane at `index`, or nil if it has closed.
    func pane(_ index: Int) -> PaneState? { state.panes.indices.contains(index) ? state.panes[index] : nil }

    var otherPaneIndex: Int? { state.otherPaneIndex }
    var otherPaneFolder: URL? { otherPaneIndex.map { state.panes[$0].activeTab.url } }
    /// "“Downloads”" — names the pane F5/F6 target, since with 3+ panes "other" is ambiguous.
    var otherPaneTitle: String? {
        otherPaneFolder.map { "“\(FileManager.default.displayName(atPath: $0.path))”" }
    }

    func paneIndex(ofTab id: UUID) -> Int? {
        state.panes.firstIndex { $0.tabs.contains { $0.id == id } }
    }

    func tabState(_ id: UUID) -> TabState? {
        for pane in state.panes { if let t = pane.tabs.first(where: { $0.id == id }) { return t } }
        return nil
    }

    func updateTab(_ id: UUID, _ change: (inout TabState) -> Void) {
        for p in state.panes.indices {
            if let t = state.panes[p].tabs.firstIndex(where: { $0.id == id }) {
                change(&state.panes[p].tabs[t])
                return
            }
        }
    }

    private func stateDidChange(from old: WindowState) {
        syncTabs()
        controller?.stateDidChange()
    }

    /// Loads visible tabs, drops models for closed tabs, toggles watchers.
    private func syncTabs() {
        let live = Set(state.panes.flatMap { $0.tabs.map(\.id) })
        for (id, model) in tabModels where !live.contains(id) {
            model.close()
            tabModels[id] = nil
        }
        let visible = Set(state.panes.map(\.activeTabID))
        for pane in state.panes {
            for tab in pane.tabs {
                let m = tabModel(tab.id)
                if visible.contains(tab.id) {
                    m.isVisible = true
                    m.load(tab.url, showHidden: state.showHidden, sort: tab.sort)
                } else {
                    m.isVisible = false
                }
            }
        }
    }

    func activate(pane: Int) {
        guard pane != state.activePaneIndex, state.panes.indices.contains(pane) else { return }
        state.activePaneIndex = pane
    }

    func navigate(tab id: UUID, to url: URL) {
        updateTab(id) { $0.navigate(to: url) }
    }

    /// Opens a folder in the active pane, optionally in a new tab.
    func open(_ url: URL, inNewTab: Bool = false, pane: Int? = nil) {
        let p = pane ?? state.activePaneIndex
        if inNewTab {
            let mode = state.panes[p].activeTab.viewMode
            _ = state.panes[p].addTab(url: url, viewMode: mode)
        } else {
            navigate(tab: state.panes[p].activeTabID, to: url)
        }
        if p != state.activePaneIndex { state.activePaneIndex = p }
        focusToken += 1
    }

    /// Opens an item: folders are browsed, everything else opens in its app.
    func openItem(_ item: FileItem, inNewTab: Bool = false) {
        if item.isBrokenSymlink { NSSound.beep(); return }
        if item.isBrowsable {
            open(item.url.resolvingSymlinksInPath(), inNewTab: inNewTab)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func goBack() { state.panes[state.activePaneIndex].updateActiveTab { _ = $0.goBack() } }
    func goForward() { state.panes[state.activePaneIndex].updateActiveTab { _ = $0.goForward() } }

    func goUp() {
        let url = activeTab.url
        guard url.path != "/" else { return }
        let child = url
        navigate(tab: activeTab.id, to: url.deletingLastPathComponent())
        activeTabModel.pendingSelection = [child]
    }

    func newTab() {
        let tab = activeTab
        _ = state.panes[state.activePaneIndex].addTab(url: tab.url, viewMode: tab.viewMode)
        focusToken += 1
    }

    func closeTab(_ id: UUID? = nil, pane: Int? = nil) {
        let p = pane ?? state.activePaneIndex
        let tabID = id ?? state.panes[p].activeTabID
        if state.closeTab(tabID, inPane: p) == .windowShouldClose {
            controller?.window?.performClose(nil)
        }
    }

    func selectTab(offset: Int) { state.panes[state.activePaneIndex].selectTab(offset: offset) }

    func toggleSplit() {
        state.toggleSplit()
        focusToken += 1
    }

    func switchPane(offset: Int = 1) {
        state.switchPane(offset: offset)
        focusToken += 1
    }

    func addPane() {
        if state.addPane() { focusToken += 1 } else { NSSound.beep() }
    }

    func closePane(_ index: Int? = nil) {
        if editingPathPane != nil { editingPathPane = nil }
        state.closePane(index ?? state.activePaneIndex)
        focusToken += 1
    }

    func setViewMode(_ mode: ViewMode) {
        state.panes[state.activePaneIndex].updateActiveTab { $0.viewMode = mode }
        focusToken += 1
    }

    func setSort(_ sort: HarborCore.SortOrder, tab id: UUID) {
        updateTab(id) { $0.sort = sort }
    }

    func toggleHidden() { state.showHidden.toggle() }

    func reloadVisibleTabs() {
        for pane in state.panes { tabModel(pane.activeTabID).reload() }
    }
}

/// Progress of a running copy/move, with a way to cancel it.
@MainActor @Observable
final class OperationProgress {
    let title: String
    var completed = 0
    var total = 0
    var currentName = ""
    let cancelFlag = CancelFlag()
    init(title: String) { self.title = title }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.withLock { value = true } }
    var isCancelled: Bool { lock.withLock { value } }
}

extension WindowModel {
    func goBackIn(pane: Int) { state.panes[pane].updateActiveTab { _ = $0.goBack() } }
    func goForwardIn(pane: Int) { state.panes[pane].updateActiveTab { _ = $0.goForward() } }
}
