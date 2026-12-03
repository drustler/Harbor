import AppKit
import HarborCore
import SwiftUI

/// A menu described once and shown either as an NSMenu (list view) or SwiftUI menu (icon view).
struct MenuEntry: Identifiable {
    let id = UUID()
    var title = ""
    var systemImage: String?
    /// Submenu built only when it is opened (e.g. Open With, which asks Launch Services).
    var lazyChildren: LazyMenu?
    var action: (@MainActor () -> Void)?
    var children: [MenuEntry] = []
    var isSeparator = false
    var isEnabled = true
    /// Shows a colored dot (Tags menu).
    var tagColor: TagColor?
    var isChecked = false

    static let separator = MenuEntry(isSeparator: true)
}

@MainActor
enum ContextMenus {
    /// Menu for right-clicking selected items.
    static func fileMenu(for items: [FileItem], window: WindowModel) -> [MenuEntry] {
        if items.contains(where: { $0.url.isRemote }) { return remoteFileMenu(for: items, window: window) }
        let urls = items.map(\.url)
        let single = items.count == 1 ? items[0] : nil
        var entries: [MenuEntry] = [
            MenuEntry(title: "Open", systemImage: "arrow.up.forward.app") { for item in items { window.openItem(item) } },
        ]
        if let single, single.isBrowsable {
            entries.append(MenuEntry(title: "Open in New Tab", systemImage: "plus.square.on.square") { window.openItem(single, inNewTab: true) })
            if let other = window.otherPaneIndex {
                entries.append(MenuEntry(title: "Open in \(window.otherPaneTitle ?? "Other") Pane", systemImage: "rectangle.split.2x1") {
                    window.open(single.url.resolvingSymlinksInPath(), pane: other)
                })
            }
        }
        if let single, !single.isBrowsable {
            entries.append(MenuEntry(title: "Open With", systemImage: "app", lazyChildren: LazyMenu { openWithEntries(single.url) }))
        }
        entries += [
            .separator,
            MenuEntry(title: "Tags", systemImage: "tag", lazyChildren: LazyMenu { TagActions.menuEntries(for: items, in: window) }),
            .separator,
            MenuEntry(title: "Rename", systemImage: "pencil", action: { window.activeTabModel.renamingURL = single?.url }, isEnabled: single != nil),
            MenuEntry(title: "Duplicate", systemImage: "plus.square.on.square") { FileActions.duplicate(urls, in: window) },
            MenuEntry(title: "Move to Trash", systemImage: "trash") { FileActions.trash(urls, in: window) },
            .separator,
            MenuEntry(title: "Copy", systemImage: "doc.on.doc") { FileActions.writeToPasteboard(urls) },
            MenuEntry(title: "Copy Path", systemImage: "link") { FileActions.copyPaths(urls, format: .absolute) },
            MenuEntry(title: "Copy Path as ~/…", systemImage: "house") { FileActions.copyPaths(urls, format: .tilde) },
            MenuEntry(title: "Copy as Shell-Quoted Path", systemImage: "terminal") { FileActions.copyPaths(urls, format: .shellQuoted) },
            .separator,
            MenuEntry(title: "Quick Look", systemImage: "eye") { window.controller?.toggleQuickLook(nil) },
            MenuEntry(title: "Get Info", systemImage: "info.circle") { for url in urls.prefix(5) { InfoPanel.show(url) } },
            MenuEntry(title: "Reveal in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting(urls) },
        ]
        let folders = items.filter(\.isBrowsable)
        if let single, single.isBrowsable, RemoteActions.source(of: single.url) != nil {
            entries.append(.separator)
            entries.append(MenuEntry(title: "Update from Server…", systemImage: "arrow.down.circle") {
                Task { await RemoteActions.updateFromServer(single.url, in: window) }
            })
        }
        if !folders.isEmpty {
            entries.append(.separator)
            entries.append(MenuEntry(title: "Pin to Sidebar", systemImage: "pin") {
                for f in folders { try? AppModel.shared.pins.pin(f.url) }
            })
        }
        if window.state.isSplit {
            entries.append(.separator)
            let name = window.otherPaneTitle ?? "Other"
            entries.append(MenuEntry(title: "Copy to \(name) Pane (F5)") { FileActions.transferToOtherPane(mode: .copy, in: window) })
            entries.append(MenuEntry(title: "Move to \(name) Pane (F6)") { FileActions.transferToOtherPane(mode: .move, in: window) })
        }
        return entries
    }

    /// Server items: look, copy paths, download. Nothing that would change the server.
    static func remoteFileMenu(for items: [FileItem], window: WindowModel) -> [MenuEntry] {
        let urls = items.map(\.url)
        let single = items.count == 1 ? items[0] : nil
        var entries: [MenuEntry] = [
            MenuEntry(title: "Open", systemImage: "arrow.up.forward.app") { for item in items { window.openItem(item) } },
        ]
        if let single, single.isBrowsable {
            entries.append(MenuEntry(title: "Open in New Tab", systemImage: "plus.square.on.square") { window.openItem(single, inNewTab: true) })
            if let other = window.otherPaneIndex {
                entries.append(MenuEntry(title: "Open in \(window.otherPaneTitle ?? "Other") Pane", systemImage: "rectangle.split.2x1") {
                    window.open(single.url, pane: other)
                })
            }
        }
        entries += [
            .separator,
            MenuEntry(title: "Download To…", systemImage: "arrow.down.circle") { RemoteActions.downloadTo(in: window) },
        ]
        if window.state.isSplit, let other = window.otherPaneFolder, !other.isRemote {
            entries.append(MenuEntry(title: "Download to \(window.otherPaneTitle ?? "Other") Pane (F5)") {
                FileActions.transferToOtherPane(mode: .copy, in: window)
            })
        }
        entries += [
            .separator,
            MenuEntry(title: "Copy Path", systemImage: "link") { FileActions.copyPaths(urls, format: .absolute) },
            MenuEntry(title: "Copy as Shell-Quoted Path", systemImage: "terminal") { FileActions.copyPaths(urls, format: .shellQuoted) },
            .separator,
            MenuEntry(title: "Quick Look", systemImage: "eye") { window.controller?.toggleQuickLook(nil) },
        ]
        let folders = items.filter(\.isBrowsable)
        if !folders.isEmpty {
            entries.append(.separator)
            entries.append(MenuEntry(title: "Pin to Sidebar", systemImage: "pin") {
                for f in folders { try? AppModel.shared.pins.pin(f.url) }
            })
        }
        return entries
    }

    /// "Add “host” to Servers", unless it's already in the sidebar.
    static func serverEntry(_ folder: URL) -> [MenuEntry] {
        guard let host = RemoteLocation(url: folder)?.host, !AppModel.shared.servers.hosts.contains(host) else { return [] }
        return [MenuEntry(title: "Add “\(host)” to Servers", systemImage: "server.rack") { AppModel.shared.servers.add(host) }]
    }

    /// Menu for right-clicking empty space in a folder.
    static func backgroundMenu(folder: URL, window: WindowModel) -> [MenuEntry] {
        if folder.isVirtualPane {
            return [MenuEntry(title: "Refresh", systemImage: "arrow.clockwise") { window.refresh() }]
        }
        if folder.isRemote {
            return [
                MenuEntry(title: "Refresh", systemImage: "arrow.clockwise") { window.refresh() },
                .separator,
                MenuEntry(title: "Copy Path of This Folder", systemImage: "link") { FileActions.copyPaths([folder], format: .absolute) },
                MenuEntry(title: "Pin This Folder to Sidebar", systemImage: "pin") { try? AppModel.shared.pins.pin(folder) },
            ] + serverEntry(folder) + [
                .separator,
                MenuEntry(title: window.state.showHidden ? "Hide Hidden Files" : "Show Hidden Files") { window.toggleHidden() },
            ]
        }
        let templates = AppModel.shared.templates.templates().map { t in
            MenuEntry(title: t.fileExtension.isEmpty ? t.displayName : "\(t.displayName) (.\(t.fileExtension))") {
                FileActions.newFile(t, in: window)
            }
        } + [.separator, MenuEntry(title: "Open Templates Folder…") { NSWorkspace.shared.open(AppModel.shared.templates.folder) }]
        return [
            MenuEntry(title: "New File", systemImage: "doc.badge.plus", children: templates),
            MenuEntry(title: "New Folder", systemImage: "folder.badge.plus") { FileActions.newFolder(in: window) },
            .separator,
            MenuEntry(title: "Paste", systemImage: "doc.on.clipboard", action: { FileActions.paste(into: folder, mode: .copy, in: window) },
                      isEnabled: FileActions.pasteboardHasFiles),
            MenuEntry(title: "Move Items Here", action: { FileActions.paste(into: folder, mode: .move, in: window) },
                      isEnabled: FileActions.pasteboardHasFiles),
            .separator,
            MenuEntry(title: "Copy Path of This Folder", systemImage: "link") { FileActions.copyPaths([folder], format: .absolute) },
            MenuEntry(title: "Pin This Folder to Sidebar", systemImage: "pin") { try? AppModel.shared.pins.pin(folder) },
            MenuEntry(title: "Open in Terminal", systemImage: "terminal") {
                if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                    NSWorkspace.shared.open([folder], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
                }
            },
            .separator,
            MenuEntry(title: window.state.showHidden ? "Hide Hidden Files" : "Show Hidden Files") { window.toggleHidden() },
        ]
    }

    static func openWithEntries(_ url: URL) -> [MenuEntry] {
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: url)
        var entries = apps.prefix(20).map { app in
            let name = FileManager.default.displayName(atPath: app.path)
            return MenuEntry(title: app == defaultApp ? "\(name) (default)" : name) {
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
        entries.append(.separator)
        entries.append(MenuEntry(title: "Other…") {
            let panel = NSOpenPanel()
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.application]
            if panel.runModal() == .OK, let app = panel.url {
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        })
        return entries
    }

    // MARK: Rendering

    static func nsMenu(_ entries: [MenuEntry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries { menu.addItem(nsItem(entry)) }
        return menu
    }

    static func nsItem(_ entry: MenuEntry) -> NSMenuItem {
        if entry.isSeparator { return .separator() }
        let item = ClosureMenuItem(title: entry.title, action: entry.action)
        if let symbol = entry.systemImage { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if let color = entry.tagColor { item.image = TagActions.dotImage(color) }
        item.state = entry.isChecked ? .on : .off
        item.isEnabled = entry.isEnabled
        if !entry.children.isEmpty { item.submenu = nsMenu(entry.children) }
        if let lazy = entry.lazyChildren { item.submenu = nsMenu(lazy.make()) }
        return item
    }
}

/// Renders MenuEntry values as SwiftUI menu content.
struct MenuEntriesView: View {
    let entries: [MenuEntry]

    var body: some View {
        ForEach(entries) { entry in
            if entry.isSeparator {
                Divider()
            } else if !entry.children.isEmpty {
                Menu(entry.title) { MenuEntriesView(entries: entry.children) }
            } else if let lazy = entry.lazyChildren {
                Menu(entry.title) { LazyMenuEntries(make: lazy.make) }
            } else if let color = entry.tagColor {
                Button { entry.action?() } label: {
                    Label { Text((entry.isChecked ? "✓ " : "") + entry.title) } icon: { Image(nsImage: TagActions.dotImage(color)) }
                }
            } else if let symbol = entry.systemImage {
                Button { entry.action?() } label: { Label(entry.title, systemImage: symbol) }.disabled(!entry.isEnabled)
            } else {
                Button(entry.title) { entry.action?() }.disabled(!entry.isEnabled)
            }
        }
    }
}

/// A submenu whose entries are computed when it opens.
struct LazyMenu {
    let make: @MainActor () -> [MenuEntry]
}

/// Builds its entries only when SwiftUI shows them.
struct LazyMenuEntries: View {
    let make: @MainActor () -> [MenuEntry]
    var body: some View { MenuEntriesView(entries: make()) }
}

final class ClosureMenuItem: NSMenuItem {
    private var handler: (@MainActor () -> Void)?

    convenience init(title: String, action: (@MainActor () -> Void)?) {
        self.init(title: title, action: action == nil ? nil : #selector(run), keyEquivalent: "")
        handler = action
        target = self
    }

    @objc private func run() {
        MainActor.assumeIsolated { handler?() }
    }
}
