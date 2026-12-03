import AppKit
import HarborCore
import SwiftUI
import UniformTypeIdentifiers

/// Icon view with Quick Look thumbnails.
struct FileGridView: View {
    let window: WindowModel
    @Bindable var tab: TabModel
    let paneIndex: Int
    let iconSize: Double
    @FocusState private var focused: Bool
    @State private var anchor: URL?

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: iconSize + 36, maximum: iconSize + 60), spacing: 8)]
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(tab.items) { item in
                        GridCell(item: item, git: tab.gitStatus(item), size: iconSize, isSelected: tab.selection.contains(item.url),
                                 isRenaming: tab.renamingURL == item.url,
                                 commitRename: { name in commitRename(item, name) })
                            .id(item.url)
                            .onTapGesture(count: 2) { window.openItem(item, inNewTab: NSEvent.modifierFlags.contains(.command)) }
                            .simultaneousGesture(TapGesture().onEnded { click(item) })
                            .overlay(RightClickMenu {
                                window.activate(pane: paneIndex)
                                if !tab.selection.contains(item.url) { tab.selection = [item.url] }
                                return ContextMenus.nsMenu(ContextMenus.fileMenu(for: tab.selectedItems, window: window))
                            })
                            .onDrag { dragProvider(for: item) }
                            .dropDestination(for: URL.self) { urls, _ in
                                guard item.isBrowsable, !urls.contains(item.url) else { return false }
                                drop(urls, into: item.url)
                                return true
                            }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .onChange(of: tab.selection) { _, selection in
                if selection.count == 1, let url = selection.first { withAnimation { proxy.scrollTo(url) } }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture {
            window.activate(pane: paneIndex)
            tab.selection = []
        }
        .background(RightClickMenu {
            window.activate(pane: paneIndex)
            guard let folder = tab.loadedURL else { return nil }
            return ContextMenus.nsMenu(ContextMenus.backgroundMenu(folder: folder, window: window))
        })
        .dropDestination(for: URL.self) { urls, _ in
            guard let folder = tab.loadedURL else { return false }
            drop(urls, into: folder)
            return true
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.space) { window.controller?.toggleQuickLook(nil); return .handled }
        .onKeyPress(keys: [.return]) { press in
            // Return opens; ⇧↩ / ⌥↩ rename (like F2).
            if press.modifiers.contains(.shift) || press.modifiers.contains(.option) {
                window.controller?.renameSelection(nil)
            } else {
                window.controller?.openSelection(nil)
            }
            return .handled
        }
        .onKeyPress(.tab) {
            guard window.state.isSplit else { return .ignored }
            window.switchPane()
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            move(press.key)
            return .handled
        }
        .onChange(of: window.focusToken) { _, _ in
            if window.state.activePaneIndex == paneIndex, window.editingPathPane == nil { focused = true }
        }
        .onAppear {
            if window.state.activePaneIndex == paneIndex { focused = true }
        }
    }

    func click(_ item: FileItem) {
        window.activate(pane: paneIndex)
        focused = true
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if tab.selection.contains(item.url) { tab.selection.remove(item.url) } else { tab.selection.insert(item.url) }
            anchor = item.url
        } else if mods.contains(.shift), let anchor, let a = tab.items.firstIndex(where: { $0.url == anchor }),
                  let b = tab.items.firstIndex(where: { $0.url == item.url }) {
            tab.selection = Set(tab.items[min(a, b)...max(a, b)].map(\.url))
        } else {
            tab.selection = [item.url]
            anchor = item.url
        }
        window.controller?.refreshQuickLook()
    }

    /// Arrow keys move the selection; rows are estimated from the current column count.
    func move(_ key: KeyEquivalent) {
        let items = tab.items
        guard !items.isEmpty else { return }
        let current = items.firstIndex { tab.selection.contains($0.url) }
        let share = window.state.paneWidths.indices.contains(paneIndex) ? window.state.paneWidths[paneIndex] : 1
        let width = ((window.controller?.window?.frame.width ?? 900) - 200) * share
        let perRow = max(1, Int(width / (iconSize + 44)))
        var next = current ?? -1
        switch key {
        case .leftArrow: next -= 1
        case .rightArrow: next += 1
        case .upArrow: next -= perRow
        default: next += perRow
        }
        next = min(max(next, 0), items.count - 1)
        tab.selection = [items[next].url]
        anchor = items[next].url
        window.controller?.refreshQuickLook()
    }

    func dragProvider(for item: FileItem) -> NSItemProvider {
        NSItemProvider(object: item.url as NSURL)
    }

    func drop(_ urls: [URL], into folder: URL) {
        guard !folder.isVirtualPane else { NSSound.beep(); return }
        window.activate(pane: paneIndex)
        let mode: TransferMode = NSEvent.modifierFlags.contains(.option) || urls.contains(where: \.isRemote) || folder.isRemote ? .copy : defaultDragMode(sources: urls, destination: folder)
        FileActions.transfer(urls, to: folder, mode: mode, in: window)
    }

    func commitRename(_ item: FileItem, _ name: String?) {
        tab.renamingURL = nil
        focused = true
        guard let name, name != item.name else { return }
        FileActions.rename(item.url, to: name, in: window, tab: tab)
    }
}

struct GridCell: View {
    let item: FileItem
    var git: GitFileStatus?
    let size: Double
    let isSelected: Bool
    let isRenaming: Bool
    let commitRename: (String?) -> Void
    @State private var thumbnail: NSImage?
    @State private var draft = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: thumbnail ?? IconCache.icon(for: item))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? Color.primary.opacity(0.12) : .clear))
                .overlay(alignment: .bottomLeading) {
                    if item.isSymlink {
                        Image(systemName: "arrow.up.forward.square.fill").foregroundStyle(.secondary).font(.caption)
                    }
                }
                .opacity(item.isHidden ? 0.5 : 1)
            if isRenaming {
                TextField("", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .focused($nameFocused)
                    .onAppear { draft = item.name; nameFocused = true }
                    .onSubmit { commitRename(draft) }
                    .onExitCommand { commitRename(nil) }
            } else {
                Text(item.name)
                    .font(.caption)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .foregroundStyle(isSelected ? Color.white : (item.isBrokenSymlink ? Color.secondary : (git.map { Color(nsColor: $0.nsColor) } ?? Color.primary)))
                    .background(RoundedRectangle(cornerRadius: 4).fill(isSelected ? Color.accentColor : .clear))
                TagDots(colors: item.dotColors)
            }
        }
        .frame(width: size + 36)
        .contentShape(Rectangle())
        .help(git.map { "\(item.name)\n\($0.label)" } ?? item.name)
        .task(id: "\(item.url.path)|\(Int(size))") {
            // Real previews only for pictures, PDFs and videos; everything else keeps its icon.
            guard let type = UTType(filenameExtension: item.url.pathExtension),
                  type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .movie) else {
                thumbnail = nil
                return
            }
            thumbnail = await IconCache.thumbnail(for: item.url, size: size)
        }
    }
}

/// Shows a native menu on right-click (or control-click), built only at that moment.
/// Lets every other click pass through to the SwiftUI content underneath.
struct RightClickMenu: NSViewRepresentable {
    let makeMenu: @MainActor () -> NSMenu?

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ view: CatcherView, context: Context) { view.makeMenu = makeMenu }

    final class CatcherView: NSView {
        var makeMenu: (@MainActor () -> NSMenu?)?

        static func isMenuClick(_ event: NSEvent?) -> Bool {
            guard let event else { return false }
            return event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            Self.isMenuClick(NSApp.currentEvent) ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { show(event) }

        override func mouseDown(with event: NSEvent) {
            if Self.isMenuClick(event) { show(event) } else { super.mouseDown(with: event) }
        }

        private func show(_ event: NSEvent) {
            MainActor.assumeIsolated {
                guard let menu = makeMenu?() else { return }
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }
        }
    }
}
