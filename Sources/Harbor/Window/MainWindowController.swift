import AppKit
import HarborCore
import Quartz
import SwiftTerm
import SwiftUI

/// One Harbor window: sidebar + panes, native toolbar, and the target of menu commands.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let model: WindowModel
    let toolbarController: ToolbarController
    private var quickLookURLs: [URL] = []

    init(state: WindowState, index: Int) {
        model = WindowModel(state: state)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 640, height: 360)
        window.tabbingMode = .disallowed
        window.isRestorable = false
        toolbarController = ToolbarController()
        super.init(window: window)
        model.controller = self
        toolbarController.controller = self
        window.delegate = self

        let split = NSSplitViewController()
        let sidebar = NSSplitViewItem(sidebarWithViewController: NSHostingController(rootView: SidebarView(window: model)))
        sidebar.minimumThickness = 180
        sidebar.maximumThickness = 320
        sidebar.canCollapse = true
        let content = NSSplitViewItem(viewController: NSHostingController(rootView: PanesView(model: model)))
        split.addSplitViewItem(sidebar)
        split.addSplitViewItem(content)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1100, height: 680))

        let toolbar = NSToolbar(identifier: "HarborToolbar")
        toolbar.delegate = toolbarController
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        window.setFrameAutosaveName("HarborWindow-\(index)")
        if index > 0, window.frame.origin == .zero { window.center() }
        stateDidChange()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        model.closeTerminals()
        AppModel.shared.windowWillClose(self)
    }

    /// Title, toolbar enablement, Quick Look contents.
    func stateDidChange() {
        let tab = model.activeTab
        window?.title = model.displayName(tab.url)
        toolbarController.update(for: model)
        refreshQuickLook()
    }

    // MARK: Helpers

    var tab: TabModel { model.activeTabModel }
    var selection: [URL] { tab.selectedURLs }
    var currentFolder: URL { model.activeTab.url }

    // MARK: Navigation

    @objc func goBack(_ sender: Any?) { model.goBack() }
    @objc func goForward(_ sender: Any?) { model.goForward() }
    @objc func goToEnclosingFolder(_ sender: Any?) { model.goUp() }
    @objc func goHome(_ sender: Any?) { model.open(AppModel.shared.home) }

    @objc func openSelection(_ sender: Any?) {
        let items = tab.selectedItems
        guard !items.isEmpty else { NSSound.beep(); return }
        let inNewTab = NSEvent.modifierFlags.contains(.command) && items.count == 1 && (sender as? NSMenuItem) == nil
        for item in items { model.openItem(item, inNewTab: inNewTab) }
    }

    @objc func openPin(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag else { return }
        let pins = AppModel.shared.pins.shortcutPins
        guard pins.indices.contains(tag) else { NSSound.beep(); return }
        SidebarActions.open(pins[tag], in: model, newTab: false)
    }

    // MARK: Tabs, panes, views

    @objc func newTab(_ sender: Any?) { model.newTab() }
    @objc func closeTab(_ sender: Any?) { model.closeTab() }
    @objc func nextTab(_ sender: Any?) { model.selectTab(offset: 1) }
    @objc func previousTab(_ sender: Any?) { model.selectTab(offset: -1) }
    @objc func toggleSplit(_ sender: Any?) { model.toggleSplit() }
    @objc func switchPane(_ sender: Any?) { model.switchPane() }
    @objc func previousPane(_ sender: Any?) { model.switchPane(offset: -1) }
    @objc func addPane(_ sender: Any?) { model.addPane() }
    @objc func closePane(_ sender: Any?) { model.closePane() }
    @objc func showAsList(_ sender: Any?) { model.setViewMode(.list) }
    @objc func showAsIcons(_ sender: Any?) { model.setViewMode(.icons) }
    @objc func toggleHiddenFiles(_ sender: Any?) { model.toggleHidden() }
    @objc func showFilter(_ sender: Any?) { tab.showFilter() }
    @objc func toggleTerminal(_ sender: Any?) { model.toggleTerminal() }
    @objc func editPath(_ sender: Any?) { model.editingPathPane = model.state.activePaneIndex }
    @objc func refresh(_ sender: Any?) { model.refresh() }
    @objc func connectToServer(_ sender: Any?) {
        model.connectPrompt = true
        model.editingPathPane = model.state.activePaneIndex
    }
    @objc func downloadTo(_ sender: Any?) { RemoteActions.downloadTo(in: model) }
    /// The selected folder if Harbor downloaded it, else the folder shown.
    var updatableFolder: URL? {
        let selected = tab.selectedItems
        if selected.count == 1, selected[0].isBrowsable, RemoteActions.source(of: selected[0].url) != nil { return selected[0].url }
        return RemoteActions.source(of: currentFolder) != nil ? currentFolder : nil
    }
    @objc func updateFromServer(_ sender: Any?) {
        guard let folder = updatableFolder else { NSSound.beep(); return }
        Task { await RemoteActions.updateFromServer(folder, in: model) }
    }

    // MARK: File actions

    @objc func copyPath(_ sender: Any?) {
        let urls = selection.isEmpty ? [currentFolder] : selection
        FileActions.copyPaths(urls, format: .absolute)
    }
    @objc func newFileDefault(_ sender: Any?) {
        let id = AppModel.shared.settings.defaultNewFileTemplateID
        let template = AppModel.shared.templates.templates().first { $0.id == id } ?? .plainText
        FileActions.newFile(template, in: model)
    }
    @objc func newFileFromTemplate(_ sender: Any?) {
        guard let id = (sender as? NSMenuItem)?.representedObject as? String,
              let template = AppModel.shared.templates.templates().first(where: { $0.id == id }) else { return }
        FileActions.newFile(template, in: model)
    }
    @objc func openTemplatesFolder(_ sender: Any?) {
        NSWorkspace.shared.open(AppModel.shared.templates.folder)
    }
    @objc func newFolder(_ sender: Any?) { FileActions.newFolder(in: model) }
    @objc func renameSelection(_ sender: Any?) {
        guard selection.count == 1 else { NSSound.beep(); return }
        tab.renamingURL = selection[0]
    }
    @objc func duplicateSelection(_ sender: Any?) { FileActions.duplicate(selection, in: model) }
    @objc func moveToTrash(_ sender: Any?) { FileActions.trash(selection, in: model) }
    @objc func toggleTagColor(_ sender: NSMenuItem) {
        guard let color = TagColor(rawValue: sender.tag) else { return }
        TagActions.toggle(color, on: TagActions.taggable(tab.selectedItems), in: model)
    }
    @objc func newTag(_ sender: Any?) {
        TagActions.newTag(on: TagActions.taggable(tab.selectedItems), in: model)
    }
    @objc func getInfo(_ sender: Any?) {
        for item in tab.selectedItems.prefix(5) { InfoPanel.show(item.url) }
        if tab.selectedItems.isEmpty { InfoPanel.show(currentFolder) }
    }
    @objc func newSidebarGroup(_ sender: Any?) {
        model.newGroupToken += 1
    }
    @objc func pinSelection(_ sender: Any?) {
        let folders = tab.selectedItems.filter(\.isBrowsable).map(\.url)
        let targets = folders.isEmpty ? [currentFolder] : folders
        for url in targets { try? AppModel.shared.pins.pin(url) }
    }
    @objc func copy(_ sender: Any?) {
        guard !selection.isEmpty else { NSSound.beep(); return }
        FileActions.writeToPasteboard(selection)
    }
    @objc func paste(_ sender: Any?) { FileActions.paste(into: currentFolder, mode: .copy, in: model) }
    @objc func pasteMove(_ sender: Any?) { FileActions.paste(into: currentFolder, mode: .move, in: model) }
    @objc override func selectAll(_ sender: Any?) { tab.selection = Set(tab.items.map(\.url)) }
    @objc func copyToOtherPane(_ sender: Any?) { FileActions.transferToOtherPane(mode: .copy, in: model) }
    @objc func moveToOtherPane(_ sender: Any?) { FileActions.transferToOtherPane(mode: .move, in: model) }

    /// Commands whose shortcuts are also text-editing keys (⌘⌫, ⌘↑, ⌘↓, Return…).
    /// While a text field has focus they must not act on files.
    static let fileCommands: Set<Selector> = [
        #selector(openSelection(_:)), #selector(goToEnclosingFolder(_:)), #selector(duplicateSelection(_:)),
        #selector(moveToTrash(_:)), #selector(renameSelection(_:)), #selector(copyToOtherPane(_:)),
        #selector(moveToOtherPane(_:)), #selector(pinSelection(_:)), #selector(toggleTagColor(_:)), #selector(newTag(_:)),
    ]

    /// Commands that would change the folder shown. Off on servers (Harbor never writes there).
    static let writeCommands: Set<Selector> = [
        #selector(newFileDefault(_:)), #selector(newFileFromTemplate(_:)), #selector(newFolder(_:)),
        #selector(renameSelection(_:)), #selector(duplicateSelection(_:)), #selector(moveToTrash(_:)),
        #selector(paste(_:)), #selector(pasteMove(_:)), #selector(moveToOtherPane(_:)),
    ]

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasSelection = !selection.isEmpty
        if let action = item.action, Self.writeCommands.contains(action), model.activeTab.url.isRemote {
            return false
        }
        // Recents and tag lists aren't folders: nothing can be created or pasted "here", but its files work as usual.
        if model.activeTab.url.isVirtualPane {
            switch item.action {
            case #selector(newFileDefault(_:)), #selector(newFileFromTemplate(_:)), #selector(newFolder(_:)),
                 #selector(paste(_:)), #selector(pasteMove(_:)):
                return false
            case #selector(getInfo(_:)), #selector(pinSelection(_:)), #selector(copyPath(_:)):
                if !hasSelection { return false }
            default: break
            }
        }
        // Nothing is written to a server: no copying into a server pane either.
        if item.action == #selector(copyToOtherPane(_:)), model.otherPaneFolder?.isRemote == true { return false }
        if item.action == #selector(getInfo(_:)), model.activeTab.url.isRemote { return false }
        if item.action == #selector(moveToOtherPane(_:)), model.otherPaneFolder?.isRemote == true { return false }
        if item.action == #selector(downloadTo(_:)) { return model.activeTab.url.isRemote && hasSelection }
        if item.action == #selector(updateFromServer(_:)) { return updatableFolder != nil }
        if item.action == #selector(copyToOtherPane(_:)), model.activeTab.url.isRemote, model.state.isSplit, hasSelection {
            item.title = "Download to Next Pane"
            return true
        }
        if item.action == #selector(copyToOtherPane(_:)) { item.title = "Copy to Next Pane" }
        if let action = item.action, Self.fileCommands.contains(action),
           window?.firstResponder is NSText || window?.firstResponder is TerminalView || tab.renamingURL != nil {
            return false
        }
        if item.action == #selector(toggleTagColor(_:)) || item.action == #selector(newTag(_:)) {
            let urls = TagActions.taggable(tab.selectedItems)
            if let color = TagColor(rawValue: item.tag), item.action == #selector(toggleTagColor(_:)), urls.count <= 200 {
                let sets = urls.map(readTags)
                item.state = !sets.isEmpty && sets.allSatisfy { $0.contains { $0.isStandard(color) } } ? .on : .off
            }
            return !urls.isEmpty
        }
        switch item.action {
        case #selector(toggleTerminal(_:)):
            item.title = model.terminalPanes.contains(model.activePane.id) ? "Hide Terminal" : "Show Terminal"
            return true
        case #selector(goBack(_:)): return model.activeTab.canGoBack
        case #selector(goForward(_:)): return model.activeTab.canGoForward
        case #selector(goToEnclosingFolder(_:)): return model.canGoUp
        case #selector(openSelection(_:)), #selector(duplicateSelection(_:)), #selector(moveToTrash(_:)), #selector(copy(_:)):
            return hasSelection
        case #selector(renameSelection(_:)): return selection.count == 1
        case #selector(copyToOtherPane(_:)), #selector(moveToOtherPane(_:)): return hasSelection && model.state.isSplit
        case #selector(switchPane(_:)), #selector(previousPane(_:)), #selector(closePane(_:)): return model.state.isSplit
        case #selector(addPane(_:)): return model.state.canAddPane
        case #selector(paste(_:)), #selector(pasteMove(_:)): return FileActions.pasteboardHasFiles
        case #selector(toggleSplit(_:)):
            item.state = model.state.isSplit ? .on : .off
            return true
        case #selector(toggleHiddenFiles(_:)):
            item.state = model.state.showHidden ? .on : .off
            return true
        case #selector(showAsList(_:)):
            item.state = model.activeTab.viewMode == .list ? .on : .off
            return true
        case #selector(showAsIcons(_:)):
            item.state = model.activeTab.viewMode == .icons ? .on : .off
            return true
        case #selector(openPin(_:)):
            let pins = AppModel.shared.pins.shortcutPins
            if pins.indices.contains(item.tag) { item.title = pins[item.tag].displayName; return true }
            item.title = "Pin \(item.tag + 1)"
            return false
        default: return true
        }
    }

    // MARK: Quick Look

    @objc func toggleQuickLook(_ sender: Any?) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists(), panel.isVisible {
            panel.orderOut(nil)
        } else if !selection.isEmpty {
            if selection.contains(where: \.isRemote) {
                // Server files: fetch copies first, then preview those.
                Task {
                    await cacheForQuickLook(tab.selectedItems)
                    panel.makeKeyAndOrderFront(nil)
                }
            } else {
                panel.makeKeyAndOrderFront(nil)
            }
        }
    }

    /// Server file → its local cache copy, once fetched.
    private var quickLookCache: [URL: URL] = [:]

    private func cacheForQuickLook(_ items: [FileItem]) async {
        let files = items.filter { !$0.isDirectory && quickLookCache[$0.url] == nil }
        let locations = files.compactMap { RemoteLocation(url: $0.url) }
        guard !locations.isEmpty, let local = await RemoteActions.cache(locations, in: model) else { return }
        for (item, url) in zip(files, local) { quickLookCache[item.url] = url }
    }

    /// What Quick Look shows for the selection: cache copies stand in for server files.
    private var previewURLs: [URL] {
        tab.selectedItems.compactMap { item in
            guard item.url.isRemote else { return item.url }
            return item.isDirectory ? nil : quickLookCache[item.url]
        }
    }

    func refreshQuickLook() {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(),
              panel.isVisible, panel.dataSource === self else { return }
        quickLookURLs = previewURLs
        panel.reloadData()
        if tab.selectedItems.contains(where: { $0.url.isRemote && !$0.isDirectory && quickLookCache[$0.url] == nil }) {
            Task {
                await cacheForQuickLook(tab.selectedItems)
                quickLookURLs = previewURLs
                panel.reloadData()
            }
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        quickLookURLs = previewURLs
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

extension MainWindowController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { quickLookURLs.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { quickLookURLs[index] as NSURL }
    }

    /// Arrow keys in the Quick Look panel move the selection in the file list.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        return MainActor.assumeIsolated {
            let items = tab.items
            guard let current = items.firstIndex(where: { tab.selection.contains($0.url) }) else { return false }
            let delta: Int
            switch event.keyCode {
            case 125, 124: delta = 1   // down, right
            case 126, 123: delta = -1  // up, left
            default: return false
            }
            let next = min(max(current + delta, 0), items.count - 1)
            tab.selection = [items[next].url]
            refreshQuickLook()
            return true
        }
    }
}
