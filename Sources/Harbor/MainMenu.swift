import AppKit
import HarborCore

/// Builds the menu bar. Most items target nil, so they reach the key window's
/// MainWindowController through the responder chain.
@MainActor
enum MainMenu {
    static func item(_ title: String, _ action: Selector?, _ key: String = "",
                     _ mods: NSEvent.ModifierFlags = [.command], tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.tag = tag
        return item
    }

    static func fkey(_ code: Int) -> String { String(UnicodeScalar(UInt16(code))!.description) }

    static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        top.submenu = menu
        return top
    }

    static func build() -> NSMenu {
        let main = NSMenu()
        let arrowUp = fkey(NSUpArrowFunctionKey), arrowDown = fkey(NSDownArrowFunctionKey)
        let backspace = String(UnicodeScalar(8))

        main.addItem(submenu("Harbor", [
            item("About Harbor", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item("Settings…", #selector(AppDelegate.showSettings(_:)), ","),
            .separator(),
            item("Hide Harbor", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""),
            .separator(),
            item("Quit Harbor", #selector(NSApplication.terminate(_:)), "q"),
        ]))

        let newFileMenu = submenu("New File From Template", [])
        newFileMenu.submenu?.delegate = NewFileMenuDelegate.shared
        main.addItem(submenu("File", [
            item("New Window", #selector(AppDelegate.newWindow(_:)), "n"),
            item("New Tab", #selector(MainWindowController.newTab(_:)), "t"),
            item("New File", #selector(MainWindowController.newFileDefault(_:)), "n", [.command, .option]),
            newFileMenu,
            item("New Folder", #selector(MainWindowController.newFolder(_:)), "n", [.command, .shift]),
            .separator(),
            item("Open", #selector(MainWindowController.openSelection(_:)), "o"),
            item("Rename", #selector(MainWindowController.renameSelection(_:)), fkey(NSF2FunctionKey), []),
            item("Duplicate", #selector(MainWindowController.duplicateSelection(_:)), "d", [.command, .shift]),
            item("Get Info", #selector(MainWindowController.getInfo(_:)), "i", [.command, .option]),
            item("Quick Look", #selector(MainWindowController.toggleQuickLook(_:)), "y"),
            .separator(),
            submenu("Tags", TagColor.menuOrder.enumerated().map { i, color in
                let entry = item(color.standardName, #selector(MainWindowController.toggleTagColor(_:)), "\(i + 1)", [.control], tag: color.rawValue)
                entry.image = TagActions.dotImage(color)
                return entry
            } + [.separator(), item("New Tag…", #selector(MainWindowController.newTag(_:)), "")]),
            item("Pin to Sidebar", #selector(MainWindowController.pinSelection(_:)), "d"),
            item("New Sidebar Group", #selector(MainWindowController.newSidebarGroup(_:)), ""),
            item("Copy Path", #selector(MainWindowController.copyPath(_:)), "c", [.command, .option]),
            .separator(),
            item("Download To…", #selector(MainWindowController.downloadTo(_:)), ""),
            item("Update from Server…", #selector(MainWindowController.updateFromServer(_:)), "u", [.command, .shift]),
            .separator(),
            item("Move to Trash", #selector(MainWindowController.moveToTrash(_:)), backspace),
            .separator(),
            item("Close Tab", #selector(MainWindowController.closeTab(_:)), "w"),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]),
        ]))

        let moveHere = item("Move Item Here", #selector(MainWindowController.pasteMove(_:)), "v", [.command, .option])
        moveHere.isAlternate = true
        main.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            moveHere,
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]))

        main.addItem(submenu("View", [
            item("as List", #selector(MainWindowController.showAsList(_:)), "1", [.command, .control]),
            item("as Icons", #selector(MainWindowController.showAsIcons(_:)), "2", [.command, .control]),
            .separator(),
            item("Split View", #selector(MainWindowController.toggleSplit(_:)), "\\"),
            item("Add Pane", #selector(MainWindowController.addPane(_:)), "\\", [.command, .option]),
            item("Close Pane", #selector(MainWindowController.closePane(_:)), "\\", [.command, .shift]),
            item("Show Hidden Files", #selector(MainWindowController.toggleHiddenFiles(_:)), ".", [.command, .shift]),
            item("Toggle Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]),
            .separator(),
            item("Edit Path…", #selector(MainWindowController.editPath(_:)), "l"),
            item("Refresh", #selector(MainWindowController.refresh(_:)), "r"),
            item("Filter…", #selector(MainWindowController.showFilter(_:)), "i"),
            item("Show Terminal", #selector(MainWindowController.toggleTerminal(_:)), fkey(NSF4FunctionKey), []),
        ]))

        var goItems = [
            item("Back", #selector(MainWindowController.goBack(_:)), "["),
            item("Forward", #selector(MainWindowController.goForward(_:)), "]"),
            item("Enclosing Folder", #selector(MainWindowController.goToEnclosingFolder(_:)), arrowUp),
            item("Open Selected", #selector(MainWindowController.openSelection(_:)), arrowDown),
            .separator(),
            item("Home", #selector(MainWindowController.goHome(_:)), "h", [.command, .shift]),
            item("Connect to Server…", #selector(MainWindowController.connectToServer(_:)), "k"),
            .separator(),
        ]
        for i in 1...9 {
            goItems.append(item("Pin \(i)", #selector(MainWindowController.openPin(_:)), "\(i)", [.command], tag: i - 1))
        }
        main.addItem(submenu("Go", goItems))

        let windowMenu = submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:)), ""),
            .separator(),
            item("Show Next Tab", #selector(MainWindowController.nextTab(_:)), "\t", [.control]),
            item("Show Previous Tab", #selector(MainWindowController.previousTab(_:)), "\t", [.control, .shift]),
            item("Next Pane", #selector(MainWindowController.switchPane(_:)), ""),
            item("Previous Pane", #selector(MainWindowController.previousPane(_:)), ""),
            .separator(),
            item("Copy to Next Pane", #selector(MainWindowController.copyToOtherPane(_:)), fkey(NSF5FunctionKey), []),
            item("Move to Next Pane", #selector(MainWindowController.moveToOtherPane(_:)), fkey(NSF6FunctionKey), []),
        ])
        main.addItem(windowMenu)
        NSApp.windowsMenu = windowMenu.submenu
        return main
    }
}

/// Fills File › New File with the current templates each time it opens.
@MainActor
final class NewFileMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = NewFileMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in Self.templateItems() { menu.addItem(item) }
    }

    static func templateItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = AppModel.shared.templates.templates().map { template in
            let title = template.fileExtension.isEmpty ? template.displayName : "\(template.displayName) (.\(template.fileExtension))"
            let item = NSMenuItem(title: title, action: #selector(MainWindowController.newFileFromTemplate(_:)), keyEquivalent: "")
            item.representedObject = template.id
            return item
        }
        items.append(.separator())
        items.append(NSMenuItem(title: "Open Templates Folder…", action: #selector(MainWindowController.openTemplatesFolder(_:)), keyEquivalent: ""))
        return items
    }
}
