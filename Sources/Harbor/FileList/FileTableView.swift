import AppKit
import HarborCore
import SwiftUI

/// List view: an NSTableView for speed with big folders, drag and drop, inline rename.
struct FileTableView: NSViewRepresentable {
    let window: WindowModel
    let tab: TabModel
    let paneIndex: Int
    let sort: HarborCore.SortOrder

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = HarborTableView()
        table.coordinator = context.coordinator
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 6, height: 2)
        table.headerView = NSTableHeaderView()

        func column(_ id: String, _ title: String, _ width: CGFloat, _ key: SortKey) -> NSTableColumn {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            c.minWidth = 60
            c.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: true)
            return c
        }
        table.addTableColumn(column("name", "Name", 320, .name))
        table.addTableColumn(column("modified", "Date Modified", 170, .modified))
        table.addTableColumn(column("size", "Size", 80, .size))
        table.addTableColumn(column("kind", "Kind", 140, .kind))
        table.tableColumns[0].resizingMask = [.autoresizingMask, .userResizingMask]

        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.menu = NSMenu()
        table.menu?.delegate = context.coordinator

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.window = window
        c.tab = tab
        c.paneIndex = paneIndex
        guard let table = c.table else { return }

        let descriptor = NSSortDescriptor(key: sort.key.rawValue, ascending: sort.ascending)
        if table.sortDescriptors.first != descriptor {
            c.updatingFromModel = true
            table.sortDescriptors = [descriptor]
            c.updatingFromModel = false
        }

        let items = tab.items
        // Don't swap rows under an inline rename (a watcher reload could shift them).
        let renamingHere = c.editingURL != nil && c.folder == tab.loadedURL
        if c.git != tab.git && c.items == items && !renamingHere, let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == "name" }) {
            c.git = tab.git
            table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows), columnIndexes: [column])
        }
        if c.items != items && !renamingHere {
            c.git = tab.git
            let scrolledToTop = c.items.isEmpty || c.folder != tab.loadedURL
            c.items = items
            c.folder = tab.loadedURL
            c.updatingFromModel = true
            table.reloadData()
            c.updatingFromModel = false
            if scrolledToTop { table.scrollRowToVisible(0) }
        }
        c.syncSelection()
        c.beginRenameIfNeeded()

        // Focus follows the active pane.
        let isActive = window.state.activePaneIndex == paneIndex && window.editingPathPane == nil
        if isActive, c.lastFocusToken != window.focusToken || table.window?.firstResponder == nil {
            c.lastFocusToken = window.focusToken
            DispatchQueue.main.async {
                if table.window?.firstResponder !== table, !(table.window?.firstResponder is NSTextView) {
                    table.window?.makeFirstResponder(table)
                }
            }
        }
        _ = window.focusToken
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
        weak var table: HarborTableView?
        var window: WindowModel!
        var tab: TabModel!
        var paneIndex = 0
        var items: [FileItem] = []
        var git: GitSnapshot?
        var folder: URL?
        var updatingFromModel = false
        var lastFocusToken = -1
        var renamingRow: Int?

        static let dateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            f.doesRelativeDateFormatting = true
            return f
        }()

        func activate() { window.activate(pane: paneIndex) }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, items.indices.contains(row) else { return nil }
            let item = items[row]
            let id = column.identifier
            if id.rawValue == "name" {
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? NameCell) ?? NameCell(identifier: id)
                cell.configure(item, git: tab.gitStatus(item))
                cell.textField?.delegate = self
                return cell
            }
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? TextCell) ?? TextCell(identifier: id)
            switch id.rawValue {
            case "modified": cell.set(item.modified.map { Self.dateFormatter.string(from: $0) } ?? "—")
            case "size": cell.set(item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—", alignRight: true)
            default: cell.set(item.kind)
            }
            return cell
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            tableColumn?.identifier.rawValue == "name" ? items[row].name : nil
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !updatingFromModel, let d = tableView.sortDescriptors.first, let key = d.key.flatMap(SortKey.init(rawValue:)) else { return }
            window.setSort(HarborCore.SortOrder(key: key, ascending: d.ascending), tab: tab.id)
        }

        // MARK: Selection

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updatingFromModel, let table else { return }
            let urls = table.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0].url : nil }
            tab.selection = Set(urls)
            window.controller?.refreshQuickLook()
        }

        func syncSelection() {
            guard let table else { return }
            var rows = IndexSet()
            for (i, item) in items.enumerated() where tab.selection.contains(item.url) { rows.insert(i) }
            if rows != table.selectedRowIndexes {
                updatingFromModel = true
                table.selectRowIndexes(rows, byExtendingSelection: false)
                if let first = rows.first { table.scrollRowToVisible(first) }
                updatingFromModel = false
            }
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let table, table.clickedRow >= 0, items.indices.contains(table.clickedRow) else { return }
            let item = items[table.clickedRow]
            window.openItem(item, inNewTab: NSEvent.modifierFlags.contains(.command))
        }

        // MARK: Rename

        /// The item being renamed inline, fixed when editing starts.
        var editingURL: URL?

        func beginRenameIfNeeded() {
            guard let table, let url = tab.renamingURL, renamingRow == nil,
                  let row = items.firstIndex(where: { $0.url == url }) else { return }
            renamingRow = row
            editingURL = url
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
            DispatchQueue.main.async { [weak self] in
                guard let self, let table = self.table else { return }
                table.window?.makeFirstResponder(table)
                // Select just the name before the extension, like Finder.
                let name = self.items[row].name
                let base = self.items[row].isDirectory ? name : (name as NSString).deletingPathExtension
                let range = NSRange(location: 0, length: (base.isEmpty ? name : base).utf16.count)
                (table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NameCell)?.nameField.pendingSelection = range
                table.editColumn(0, row: row, with: nil, select: true)
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField, let table else { return }
            // Rename the item editing started on, not whatever is in that row now.
            let url = editingURL
            renamingRow = nil
            editingURL = nil
            tab.renamingURL = nil
            defer {
                if items != tab.items {        // catch up on reloads held back while editing
                    items = tab.items
                    table.reloadData()
                    syncSelection()
                }
            }
            guard let url, let item = items.first(where: { $0.url == url }) else { return }
            let movement = obj.userInfo?["NSTextMovement"] as? Int
            let newName = field.stringValue
            if movement == NSTextMovement.cancel.rawValue || newName == item.name {
                field.stringValue = item.name
                return
            }
            field.stringValue = item.name
            FileActions.rename(item.url, to: newName, in: window, tab: tab)
            window.focusToken += 1
        }

        // MARK: Drag and drop

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            items[row].url as NSURL
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
            guard !tab.isRemote, let urls = FileActions.droppedURLs(from: info.draggingPasteboard), !urls.isEmpty else { return [] }
            var target = tab.loadedURL
            if op == .on, items.indices.contains(row), items[row].isBrowsable, !urls.contains(items[row].url) {
                target = items[row].url
            } else {
                tableView.setDropRow(-1, dropOperation: .on)
            }
            guard let target, !target.isVirtualPane else { return [] }   // only onto real folders in a tag list
            if NSEvent.modifierFlags.contains(.option) || urls.contains(where: \.isRemote) { return .copy }
            return defaultDragMode(sources: urls, destination: target) == .move ? .move : .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            guard !tab.isRemote, let urls = FileActions.droppedURLs(from: info.draggingPasteboard), let folder = tab.loadedURL else { return false }
            let target = (row >= 0 && items.indices.contains(row) && items[row].isBrowsable) ? items[row].url : folder
            guard !target.isVirtualPane else { return false }
            let mode: TransferMode = NSEvent.modifierFlags.contains(.option) || urls.contains(where: \.isRemote)
                ? .copy : defaultDragMode(sources: urls, destination: target)
            activate()
            FileActions.transfer(urls, to: target, mode: mode, in: window)
            return true
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, let folder = tab.loadedURL else { return }
            activate()
            let row = table.clickedRow
            let entries: [MenuEntry]
            if row >= 0, items.indices.contains(row) {
                if !table.selectedRowIndexes.contains(row) {
                    table.selectRowIndexes([row], byExtendingSelection: false)
                }
                entries = ContextMenus.fileMenu(for: tab.selectedItems, window: window)
            } else {
                entries = ContextMenus.backgroundMenu(folder: folder, window: window)
            }
            for entry in entries { menu.addItem(ContextMenus.nsItem(entry)) }
        }
    }
}

/// Adds Harbor's keys: Return opens, ⇧/⌥ Return renames, Space previews, Tab switches pane.
final class HarborTableView: NSTableView {
    weak var coordinator: FileTableView.Coordinator?

    override func mouseDown(with event: NSEvent) {
        coordinator?.activate()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        coordinator?.activate()
        super.rightMouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard let c = coordinator else { return super.keyDown(with: event) }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        switch (event.keyCode, mods) {
        case (36, []), (76, []):                        // Return / Enter → open
            c.window.controller?.openSelection(nil)
        case (36, [.shift]), (76, [.shift]), (36, [.option]), (76, [.option]):   // ⇧↩ / ⌥↩ → rename (like F2)
            c.window.controller?.renameSelection(nil)
        case (49, []):                                  // Space → Quick Look
            c.window.controller?.toggleQuickLook(nil)
        case (48, []) where c.window.state.isSplit:     // Tab → other pane
            c.window.switchPane()
        case (48, [.shift]) where c.window.state.isSplit: // ⇧Tab → previous pane
            c.window.switchPane(offset: -1)
        default:
            super.keyDown(with: event)
        }
    }
}

/// Name field that can select only part of its text when editing starts.
final class RenameField: NSTextField {
    var pendingSelection: NSRange?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let range = pendingSelection {
            pendingSelection = nil
            currentEditor()?.selectedRange = range
            DispatchQueue.main.async { [weak self] in self?.currentEditor()?.selectedRange = range }
        }
        return ok
    }
}

final class NameCell: NSTableCellView {
    private let badge = NSImageView()
    private let dots = TagDotsView()
    /// The name's own width, so the dots sit right after it (it shrinks when the column is narrow).
    private var nameWidth: NSLayoutConstraint!
    let nameField: RenameField = {
        let f = RenameField(labelWithString: "")
        return f
    }()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        let image = NSImageView()
        image.translatesAutoresizingMaskIntoConstraints = false
        image.imageScaling = .scaleProportionallyUpOrDown
        let text = nameField
        text.translatesAutoresizingMaskIntoConstraints = false
        text.lineBreakMode = .byTruncatingMiddle
        text.isEditable = true
        text.isSelectable = true
        text.focusRingType = .none
        text.cell?.isScrollable = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.image = NSImage(systemSymbolName: "arrow.up.forward.square.fill", accessibilityDescription: "Alias")
        badge.contentTintColor = .secondaryLabelColor
        addSubview(image)
        addSubview(text)
        addSubview(badge)
        dots.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dots)
        // The name shrinks (truncates) before the dots do; dots sit right after the name.
        nameWidth = text.widthAnchor.constraint(equalToConstant: 100)
        nameWidth.priority = .defaultHigh
        nameWidth.isActive = true
        let fill = text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        fill.priority = .defaultLow   // without dots the name uses the whole column
        fill.isActive = true
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        dots.setContentCompressionResistancePriority(.required, for: .horizontal)
        imageView = image
        textField = text
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 18),
            image.heightAnchor.constraint(equalToConstant: 18),
            badge.leadingAnchor.constraint(equalTo: image.leadingAnchor, constant: -1),
            badge.bottomAnchor.constraint(equalTo: image.bottomAnchor, constant: 1),
            badge.widthAnchor.constraint(equalToConstant: 9),
            badge.heightAnchor.constraint(equalToConstant: 9),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
            dots.leadingAnchor.constraint(equalTo: text.trailingAnchor, constant: 4),
            dots.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
            dots.centerYAnchor.constraint(equalTo: centerYAnchor),
            dots.heightAnchor.constraint(equalToConstant: TagDotsView.dot + 2),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @MainActor func configure(_ item: FileItem, git: GitFileStatus? = nil) {
        imageView?.image = IconCache.icon(for: item)
        imageView?.alphaValue = item.isHidden ? 0.5 : 1
        textField?.stringValue = item.name
        textField?.textColor = item.isBrokenSymlink ? .secondaryLabelColor : (git?.nsColor ?? .labelColor)
        badge.isHidden = !item.isSymlink
        dots.colors = item.dotColors
        // No dots: the field may use the whole column (also while renaming).
        nameWidth.isActive = !item.dotColors.isEmpty
        if nameWidth.isActive { nameWidth.constant = ceil(nameField.attributedStringValue.size().width) + 6 }
        toolTip = item.isBrokenSymlink ? "\(item.name) — the original item can't be found" : git?.label
    }
}

final class TextCell: NSTableCellView {
    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        let text = NSTextField(labelWithString: "")
        text.translatesAutoresizingMaskIntoConstraints = false
        text.textColor = .secondaryLabelColor
        text.lineBreakMode = .byTruncatingTail
        addSubview(text)
        textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ string: String, alignRight: Bool = false) {
        textField?.stringValue = string
        textField?.alignment = alignRight ? .right : .left
    }
}
