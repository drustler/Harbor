import Foundation

/// A pane: its tabs and which one is showing.
public struct PaneState: Codable, Equatable, Sendable, Identifiable {
    /// Stable identity so views follow a pane when panes before it close.
    public var id: UUID
    public var tabs: [TabState]
    public var activeTabID: UUID

    public init(url: URL, viewMode: ViewMode) {
        let tab = TabState(url: url, viewMode: viewMode)
        id = UUID()
        tabs = [tab]
        activeTabID = tab.id
    }

    private enum CodingKeys: String, CodingKey { case id, tabs, activeTabID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()   // sessions saved before panes had ids
        tabs = try c.decode([TabState].self, forKey: .tabs)
        activeTabID = try c.decode(UUID.self, forKey: .activeTabID)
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
/// A window shows 1…`maxPanes` panes side by side.
public struct WindowState: Codable, Equatable, Sendable {
    public static let maxPanes = 4
    /// Smallest share of the window width a pane can be dragged down to.
    public static let minPaneWidth = 0.12

    public var panes: [PaneState]
    public var activePaneIndex: Int
    /// Each pane's share of the width; same count as `panes`, sums to 1.
    public var paneWidths: [Double]
    public var showHidden: Bool

    public init(url: URL, settings: AppSettings) {
        panes = [PaneState(url: url, viewMode: settings.defaultViewMode)]
        activePaneIndex = 0
        paneWidths = [1]
        showHidden = settings.showHiddenByDefault
        if settings.openNewWindowsSplit { toggleSplit() }
    }

    private enum CodingKeys: String, CodingKey { case panes, activePaneIndex, paneWidths, showHidden }
    private enum LegacyKeys: String, CodingKey { case dividerFraction }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        panes = try c.decode([PaneState].self, forKey: .panes)
        if panes.isEmpty { throw DecodingError.dataCorruptedError(forKey: .panes, in: c, debugDescription: "no panes") }
        if panes.count > Self.maxPanes { panes = Array(panes.prefix(Self.maxPanes)) }
        activePaneIndex = min(max(try c.decode(Int.self, forKey: .activePaneIndex), 0), panes.count - 1)
        showHidden = try c.decode(Bool.self, forKey: .showHidden)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if let widths = try c.decodeIfPresent([Double].self, forKey: .paneWidths), widths.count == panes.count {
            paneWidths = widths
        } else if panes.count == 2, let f = try legacy.decodeIfPresent(Double.self, forKey: .dividerFraction) {
            paneWidths = [f, 1 - f]
        } else {
            paneWidths = Array(repeating: 1 / Double(panes.count), count: panes.count)
        }
    }

    public var isSplit: Bool { panes.count > 1 }
    public var canAddPane: Bool { panes.count < Self.maxPanes }

    /// The pane F5/F6 and "Other Pane" commands target: the next one to the right, wrapping.
    public var otherPaneIndex: Int? { isSplit ? (activePaneIndex + 1) % panes.count : nil }

    /// Opens a pane right of the active one, at the active tab's folder, and makes it active.
    @discardableResult
    public mutating func addPane() -> Bool {
        guard canAddPane else { return false }
        let active = panes[activePaneIndex].activeTab
        panes.insert(PaneState(url: active.url, viewMode: active.viewMode), at: activePaneIndex + 1)
        activePaneIndex += 1
        paneWidths = Array(repeating: 1 / Double(panes.count), count: panes.count)
        return true
    }

    /// Closes a pane; its width goes to a neighbour. Returns false for the last pane.
    @discardableResult
    public mutating func closePane(_ index: Int) -> Bool {
        guard isSplit, panes.indices.contains(index) else { return false }
        let width = paneWidths[index]
        panes.remove(at: index)
        paneWidths.remove(at: index)
        paneWidths[max(index - 1, 0)] += width
        if panes.count == 1 { paneWidths = [1] }
        if index < activePaneIndex { activePaneIndex -= 1 }
        activePaneIndex = min(activePaneIndex, panes.count - 1)
        return true
    }

    /// One pane → two panes; several panes → only the active one stays.
    public mutating func toggleSplit() {
        if isSplit {
            panes = [panes[activePaneIndex]]
            paneWidths = [1]
            activePaneIndex = 0
        } else {
            addPane()
            activePaneIndex = 0
        }
    }

    public mutating func switchPane(offset: Int = 1) {
        guard isSplit else { return }
        let n = panes.count
        activePaneIndex = ((activePaneIndex + offset) % n + n) % n
    }

    public mutating func closeTab(_ id: UUID, inPane pane: Int) -> CloseTabResult {
        guard panes.indices.contains(pane) else { return .tabClosed }
        if panes[pane].closeTab(id) { return .tabClosed }
        if closePane(pane) { return .splitClosed }
        return .windowShouldClose
    }

    /// Drags the divider right of pane `index` to `position` (0…1 of the total width).
    public mutating func moveDivider(_ index: Int, to position: Double) {
        guard index >= 0, index + 1 < panes.count else { return }
        let left = paneWidths[..<index].reduce(0, +)
        let right = left + paneWidths[index] + paneWidths[index + 1]
        let x = min(max(position, left + Self.minPaneWidth), right - Self.minPaneWidth)
        paneWidths[index] = x - left
        paneWidths[index + 1] = right - x
    }
}
