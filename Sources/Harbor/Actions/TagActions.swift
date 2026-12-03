import AppKit
import HarborCore

/// Finder tags on local files: the Tags menu, ⌃1…⌃7, New Tag…, all undoable.
@MainActor
enum TagActions {
    /// Selected items that can carry tags (local files, not server items).
    static func taggable(_ items: [FileItem]) -> [URL] {
        items.map(\.url).filter(\.isFileURL)
    }

    static func toggle(_ color: TagColor, on urls: [URL], in window: WindowModel) {
        apply(to: urls, name: "Tags", in: window) { toggling(color, in: $0) }
    }

    static func toggle(_ tag: FileTag, on urls: [URL], in window: WindowModel) {
        apply(to: urls, name: "Tags", in: window) { toggling(tag, in: $0) }
    }

    /// Reads the current tags from disk, changes them, writes back, registers undo.
    static func apply(to urls: [URL], name: String, in window: WindowModel, _ change: ([[FileTag]]) -> [[FileTag]]) {
        guard !urls.isEmpty else { NSSound.beep(); return }
        let before = urls.map(readTags)
        let after = change(before)
        var steps: [UndoStep] = []
        do {
            for (i, url) in urls.enumerated() where before[i] != after[i] {
                try writeTags(after[i], to: url)
                steps.append(.tagged(url, before: before[i], after: after[i]))
            }
        } catch {
            FileActions.show(TagFailure(message: "\(error)"), in: window)
        }
        FileActions.register(OperationRecord(steps: steps), name: name, in: window)
        window.reloadVisibleTabs()
    }

    /// Asks for a tag name and adds it to `urls`.
    static func newTag(on urls: [URL], in window: WindowModel) {
        guard !urls.isEmpty, let w = window.controller?.window else { return }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Tag name"
        let alert = NSAlert()
        alert.messageText = "New Tag"
        alert.informativeText = urls.count == 1 ? "Adds the tag to “\(urls[0].lastPathComponent)”." : "Adds the tag to \(urls.count) items."
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: w) { response in
            MainActor.assumeIsolated {
                let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard response == .alertFirstButtonReturn, !name.isEmpty else { return }
                let tag = TagColor.menuOrder.first { $0.standardName == name }.map(FileTag.init(color:)) ?? FileTag(name: name, color: .none)
                apply(to: urls, name: "Tags", in: window) { sets in
                    sets.map { $0.contains { $0.name == name } ? $0 : $0 + [tag] }
                }
            }
        }
    }

    /// The Tags submenu: the seven colors, other tags on the items, New Tag….
    /// A checkmark means every item has that tag.
    static func menuEntries(for items: [FileItem], in window: WindowModel) -> [MenuEntry] {
        let urls = taggable(items)
        let sets = urls.map(readTags)
        var entries = TagColor.menuOrder.map { color in
            MenuEntry(title: color.standardName, action: { toggle(color, on: urls, in: window) },
                      tagColor: color, isChecked: !sets.isEmpty && sets.allSatisfy { $0.contains { $0.isStandard(color) } })
        }
        var others: [FileTag] = []
        for tag in sets.joined() where TagColor.menuOrder.allSatisfy({ !tag.isStandard($0) }) && !others.contains(where: { $0.name == tag.name }) {
            others.append(tag)
        }
        if !others.isEmpty {
            entries.append(.separator)
            for tag in others.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                entries.append(MenuEntry(title: tag.name, action: { toggle(tag, on: urls, in: window) },
                                         tagColor: tag.color, isChecked: sets.allSatisfy { $0.contains { $0.name == tag.name } }))
            }
        }
        entries.append(.separator)
        entries.append(MenuEntry(title: "New Tag…", systemImage: "tag") { newTag(on: urls, in: window) })
        return entries
    }

    /// A filled circle in the tag's color for menus (an empty ring for colorless tags).
    static func dotImage(_ color: TagColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            if color == .none {
                NSColor.secondaryLabelColor.setStroke()
                path.lineWidth = 1
                path.stroke()
            } else {
                color.nsColor.setFill()
                path.fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct TagFailure: LocalizedError {
    let message: String
    var errorDescription: String? { "Harbor couldn't change the tags: \(message)" }
}
