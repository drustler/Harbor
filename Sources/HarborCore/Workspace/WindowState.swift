import Foundation

/// A pane: its tabs and which one is showing.
public struct PaneState: Codable, Equatable, Sendable {
    public var tabs: [TabState]
    public var activeTabID: UUID

    public init(url: URL, viewMode: ViewMode) {
        let tab = TabState(url: url, viewMode: viewMode)
        tabs = [tab]
        activeTabID = tab.id
    }

    var activeIndex: Int { tabs.firstIndex { $0.id == activeTabID } ?? 0 }

    public var activeTab: TabState { tabs[activeIndex] }

    /// Opens a tab right after the active one and makes it active.
    public mutating func addTab(url: URL, viewMode: ViewMode) -> UUID {
        let tab = TabState(url: url, viewMode: viewMode)
        tabs.insert(tab, at: activeIndex + 1)
        activeTabID = tab.id
        return tab.id
    }

    /// Returns false (and changes nothing) when `id` is the only tab.
    public mutating func closeTab(_ id: UUID) -> Bool {
        guard tabs.count > 1, let i = tabs.firstIndex(where: { $0.id == id }) else { return false }
        let wasActive = id == activeTabID
        tabs.remove(at: i)
        if wasActive { activeTabID = tabs[min(i, tabs.count - 1)].id }
        return true
    }

    public mutating func selectTab(offset: Int) {
        let n = tabs.count
        activeTabID = tabs[((activeIndex + offset) % n + n) % n].id
    }

    public mutating func moveTab(from: Int, to: Int) {
        guard tabs.indices.contains(from) else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: min(max(to, 0), tabs.count))
    }

    public mutating func updateActiveTab(_ change: (inout TabState) -> Void) {
        change(&tabs[activeIndex])
    }
}

public enum CloseTabResult: Equatable, Sendable {
    case tabClosed, splitClosed, windowShouldClose
}

/// Everything about one window that is saved between launches.
public struct WindowState: Codable, Equatable, Sendable {
    public var panes: [PaneState]
    public var activePaneIndex: Int
    public var dividerFraction: Double
    public var showHidden: Bool

    public init(url: URL, settings: AppSettings) {
        panes = [PaneState(url: url, viewMode: settings.defaultViewMode)]
        activePaneIndex = 0
        dividerFraction = 0.5
        showHidden = settings.showHiddenByDefault
        if settings.openNewWindowsSplit { toggleSplit() }
    }

    public var isSplit: Bool { panes.count == 2 }

    /// Opens a second pane at the active tab's folder, or closes the split keeping the active pane.
    public mutating func toggleSplit() {
        if isSplit {
            panes = [panes[activePaneIndex]]
            activePaneIndex = 0
        } else {
            let active = panes[activePaneIndex].activeTab
            panes.append(PaneState(url: active.url, viewMode: active.viewMode))
        }
    }

    public mutating func switchPane() {
        guard isSplit else { return }
        activePaneIndex = 1 - activePaneIndex
    }

    public mutating func closeTab(_ id: UUID, inPane pane: Int) -> CloseTabResult {
        guard panes.indices.contains(pane) else { return .tabClosed }
        if panes[pane].closeTab(id) { return .tabClosed }
        if isSplit {
            panes.remove(at: pane)
            activePaneIndex = 0
            return .splitClosed
        }
        return .windowShouldClose
    }

    public mutating func setDividerFraction(_ f: Double) {
        dividerFraction = min(max(f, 0.2), 0.8)
    }
}
