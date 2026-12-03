import AppKit
import HarborCore

/// The native window toolbar: back/forward, view mode, New File, New Folder, split.
@MainActor
final class ToolbarController: NSObject, NSToolbarDelegate, NSMenuDelegate {
    weak var controller: MainWindowController?

    static let nav = NSToolbarItem.Identifier("nav")
    static let viewMode = NSToolbarItem.Identifier("viewMode")
    static let newFile = NSToolbarItem.Identifier("newFile")
    static let newFolder = NSToolbarItem.Identifier("newFolder")
    static let split = NSToolbarItem.Identifier("split")

    private var navGroup: NSToolbarItemGroup?
    private var viewGroup: NSToolbarItemGroup?
    private var splitItem: NSToolbarItem?

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, Self.nav, .flexibleSpace, Self.viewMode, Self.newFile, Self.newFolder, Self.split]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func image(_ name: String, _ label: String) -> NSImage {
            NSImage(systemSymbolName: name, accessibilityDescription: label)!
        }
        switch id {
        case Self.nav:
            let group = NSToolbarItemGroup(itemIdentifier: id, images: [image("chevron.left", "Back"), image("chevron.right", "Forward")],
                                           selectionMode: .momentary, labels: ["Back", "Forward"],
                                           target: self, action: #selector(navClicked(_:)))
            group.label = "Back/Forward"
            group.isNavigational = true
            navGroup = group
            return group
        case Self.viewMode:
            let group = NSToolbarItemGroup(itemIdentifier: id, images: [image("list.bullet", "List"), image("square.grid.2x2", "Icons")],
                                           selectionMode: .selectOne, labels: ["List", "Icons"],
                                           target: self, action: #selector(viewModeClicked(_:)))
            group.label = "View"
            viewGroup = group
            return group
        case Self.newFile:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = image("doc.badge.plus", "New File")
            item.label = "New File"
            item.toolTip = "New File (⌥⌘N) — click the arrow to choose a type"
            item.target = controller
            item.action = #selector(MainWindowController.newFileDefault(_:))
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            item.showsIndicator = true
            return item
        case Self.newFolder:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = image("folder.badge.plus", "New Folder")
            item.label = "New Folder"
            item.toolTip = "New Folder (⇧⌘N)"
            item.target = controller
            item.action = #selector(MainWindowController.newFolder(_:))
            return item
        case Self.split:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = image("rectangle.split.2x1", "Split View")
            item.label = "Split View"
            item.toolTip = "Split View (⌘\\)"
            item.target = controller
            item.action = #selector(MainWindowController.toggleSplit(_:))
            splitItem = item
            return item
        default:
            return nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in NewFileMenuDelegate.templateItems() {
            item.target = controller
            menu.addItem(item)
        }
    }

    @objc func navClicked(_ sender: NSToolbarItemGroup) {
        if sender.selectedIndex == 0 { controller?.goBack(nil) } else { controller?.goForward(nil) }
    }

    @objc func viewModeClicked(_ sender: NSToolbarItemGroup) {
        controller?.model.setViewMode(sender.selectedIndex == 0 ? .list : .icons)
    }

    func update(for model: WindowModel) {
        if let nav = navGroup, nav.subitems.count == 2 {
            nav.subitems[0].isEnabled = model.activeTab.canGoBack
            nav.subitems[1].isEnabled = model.activeTab.canGoForward
        }
        viewGroup?.selectedIndex = model.activeTab.viewMode == .list ? 0 : 1
        splitItem?.image = NSImage(systemSymbolName: model.state.isSplit ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
                                   accessibilityDescription: "Split View")
    }
}
