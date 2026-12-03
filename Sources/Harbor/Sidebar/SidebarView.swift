import AppKit
import HarborCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum SidebarActions {
    /// Asks for a server name; the list suggests hosts from ~/.ssh/config that aren't added yet.
    static func addServer(in window: WindowModel) {
        let servers = AppModel.shared.servers
        let config = AppModel.shared.home.appendingPathComponent(".ssh/config")
        let suggestions = sshHosts(inConfig: (try? String(contentsOf: config, encoding: .utf8)) ?? "")
            .filter { !servers.hosts.contains($0) }
        let field = NSComboBox(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        field.addItems(withObjectValues: suggestions)
        field.placeholderString = "Host name from ~/.ssh/config, or user@host"
        field.completes = true
        if let first = suggestions.first { field.stringValue = first }
        let alert = NSAlert()
        alert.messageText = "Add a Server"
        alert.informativeText = "It appears under Servers in the sidebar. Harbor only reads from servers."
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard let w = window.controller?.window else { return }
        alert.beginSheetModal(for: w) { response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated {
                let host = field.stringValue.trimmingCharacters(in: .whitespaces)
                if !servers.add(host), !servers.hosts.contains(host) { NSSound.beep() }
            }
        }
    }

    static func open(_ pin: Pin, in window: WindowModel, newTab: Bool) {
        switch AppModel.shared.pins.resolve(pin) {
        case .available(let url):
            window.open(url, inNewTab: newTab)
        case .missing:
            missing(pin, in: window)
        }
    }

    static func missing(_ pin: Pin, in window: WindowModel) {
        let alert = NSAlert()
        alert.messageText = "“\(pin.displayName)” can't be found."
        alert.informativeText = "It was last at \(pin.lastKnownPath). It may have been moved, deleted, or be on a disconnected drive."
        alert.addButton(withTitle: "Locate…")
        alert.addButton(withTitle: "Remove Pin")
        alert.addButton(withTitle: "Cancel")
        guard let w = window.controller?.window else { return }
        alert.beginSheetModal(for: w) { response in
            MainActor.assumeIsolated {
                switch response {
                case .alertFirstButtonReturn:
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.directoryURL = nearestExistingAncestor(of: URL(fileURLWithPath: pin.lastKnownPath))
                    panel.beginSheetModal(for: w) { r in
                        MainActor.assumeIsolated {
                            if r == .OK, let url = panel.url { try? AppModel.shared.pins.relocate(pin.id, to: url) }
                        }
                    }
                case .alertSecondButtonReturn:
                    AppModel.shared.pins.unpin(pin.id)
                default: break
                }
            }
        }
    }
}

/// Pinned folders in user groups, then mounted volumes.
struct SidebarView: View {
    let window: WindowModel
    @State private var pins = AppModel.shared.pins
    @State private var volumes = Volumes()
    private var servers: ServerList { AppModel.shared.servers }
    @State private var renamingGroup: UUID?
    @State private var editingPin: UUID?

    var body: some View {
        let shortcuts = pins.shortcutPins.map(\.id)
        List {
            ForEach(pins.groups) { group in
                Section(isExpanded: Binding(get: { !group.isCollapsed }, set: { pins.setCollapsed(group.id, !$0) })) {
                    ForEach(group.pins) { pin in
                        PinRow(pin: pin, shortcut: shortcuts.firstIndex(of: pin.id).map { $0 + 1 },
                               isCurrent: isCurrent(pin), isEditing: Binding(get: { editingPin == pin.id },
                                                                              set: { editingPin = $0 ? pin.id : nil }))
                            .contentShape(Rectangle())
                            .onTapGesture { SidebarActions.open(pin, in: window, newTab: NSEvent.modifierFlags.contains(.command)) }
                            .draggable(PinDrag(id: pin.id.uuidString))
                            .dropDestination(for: PinOrFolder.self) { values, _ in
                                drop(values, group: group.id, index: group.pins.firstIndex { $0.id == pin.id } ?? 0)
                            }
                            .contextMenu { pinMenu(pin) }
                    }
                    if group.pins.isEmpty {
                        Text("Drag folders here").font(.caption).foregroundStyle(.tertiary)
                            .dropDestination(for: PinOrFolder.self) { values, _ in drop(values, group: group.id, index: 0) }
                    }
                } header: {
                    GroupHeader(group: group, isRenaming: Binding(get: { renamingGroup == group.id },
                                                                  set: { renamingGroup = $0 ? group.id : nil }))
                        .dropDestination(for: PinOrFolder.self) { values, _ in drop(values, group: group.id, index: group.pins.count) }
                        .contextMenu { groupMenu(group) }
                }
            }
            Section {
                ForEach(servers.hosts, id: \.self) { host in
                    let home = RemoteLocation(host: host, path: "~").url
                    Label(host, systemImage: "server.rack")
                        .fontWeight(RemoteLocation(url: window.activeTab.url)?.host == host ? .semibold : .regular)
                        .contentShape(Rectangle())
                        .onTapGesture { window.open(home, inNewTab: NSEvent.modifierFlags.contains(.command)) }
                        .contextMenu {
                            Button("Open in New Tab") { window.open(home, inNewTab: true) }
                            if let other = window.otherPaneIndex {
                                Button("Open in \(window.otherPaneTitle ?? "Other") Pane") { window.open(home, pane: other) }
                            }
                            Divider()
                            Button("Remove from Servers") { servers.remove(host) }
                        }
                        .help("\(host): your home folder on this server")
                }
                if servers.hosts.isEmpty {
                    Text("Click + to add a server").font(.caption).foregroundStyle(.tertiary)
                }
            } header: {
                HStack {
                    Text("Servers")
                    Spacer()
                    Button { SidebarActions.addServer(in: window) } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .help("Add a server from your ~/.ssh/config or by name")
                }
            }
            Section("Locations") {
                ForEach(volumes.urls, id: \.self) { url in
                    Label(FileManager.default.displayName(atPath: url.path), systemImage: url.path == "/" ? "internaldrive" : "externaldrive")
                        .contentShape(Rectangle())
                        .onTapGesture { window.open(url, inNewTab: NSEvent.modifierFlags.contains(.command)) }
                        .contextMenu {
                            Button("Open in New Tab") { window.open(url, inNewTab: true) }
                            if url.path != "/" {
                                Button("Eject") { try? NSWorkspace.shared.unmountAndEjectDevice(at: url) }
                            }
                        }
                }
            }
            Section("Tags") {
                ForEach(TagColor.menuOrder, id: \.self) { color in
                    let search = TagSearch(name: color.standardName)
                    Label { Text(color.standardName) } icon: { Image(nsImage: TagActions.dotImage(color)) }
                        .fontWeight(TagSearch(url: window.activeTab.url) == search ? .semibold : .regular)
                        .contentShape(Rectangle())
                        .onTapGesture { window.open(search.url, inNewTab: NSEvent.modifierFlags.contains(.command)) }
                        .contextMenu {
                            Button("Open in New Tab") { window.open(search.url, inNewTab: true) }
                            if let other = window.otherPaneIndex {
                                Button("Open in \(window.otherPaneTitle ?? "Other") Pane") { window.open(search.url, pane: other) }
                            }
                        }
                        .help("Every file tagged \(color.standardName), found with Spotlight")
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    renamingGroup = pins.addGroup(name: "New Group")
                } label: { Label("New Group", systemImage: "plus") }
                    .buttonStyle(.borderless)
                    .help("Add a group of pinned folders")
                Spacer()
            }
            .padding(8)
        }
    }

    func isCurrent(_ pin: Pin) -> Bool {
        if let remote = pin.remote { return RemoteLocation(url: window.activeTab.url) == remote }
        return pin.lastKnownPath == window.activeTab.url.standardizedFileURL.path
    }

    @ViewBuilder func pinMenu(_ pin: Pin) -> some View {
        Button("Open in New Tab") { SidebarActions.open(pin, in: window, newTab: true) }
        if let other = window.otherPaneIndex {
            Button("Open in \(window.otherPaneTitle ?? "Other") Pane") {
                if case .available(let url) = pins.resolve(pin) { window.open(url, pane: other) }
            }
        }
        Divider()
        Button("Edit Pin…") { editingPin = pin.id }
        Button("Copy Path") { FileActions.copyPaths([pin.remote?.url ?? URL(fileURLWithPath: pin.lastKnownPath)], format: .absolute) }
        if pin.remote == nil {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: pin.lastKnownPath)]) }
        }
        Divider()
        Menu("Move to Group") {
            ForEach(pins.groups) { g in
                Button(g.name) { pins.movePin(pin.id, toGroup: g.id, at: g.pins.count) }
            }
        }
        Button("Unpin") { pins.unpin(pin.id) }
    }

    @ViewBuilder func groupMenu(_ group: PinGroup) -> some View {
        Button("Rename Group") { renamingGroup = group.id }
        Button("New Group") { renamingGroup = pins.addGroup(name: "New Group") }
        if let i = pins.groups.firstIndex(where: { $0.id == group.id }) {
            Button("Move Up") { pins.moveGroups(from: [i], to: i - 1) }.disabled(i == 0)
            Button("Move Down") { pins.moveGroups(from: [i], to: i + 2) }.disabled(i == pins.groups.count - 1)
        }
        Divider()
        Button("Delete Group…", role: .destructive) { confirmDelete(group) }
    }

    func confirmDelete(_ group: PinGroup) {
        guard !group.pins.isEmpty else { pins.removeGroup(group.id); return }
        let alert = NSAlert()
        alert.messageText = "Delete the group “\(group.name)”?"
        alert.informativeText = "Its \(group.pins.count) pins will be removed from the sidebar. The folders themselves are not touched."
        alert.addButton(withTitle: "Delete Group")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { pins.removeGroup(group.id) }
    }

    func drop(_ values: [PinOrFolder], group: UUID, index: Int) -> Bool {
        var at = index
        for value in values {
            switch value {
            case .pin(let id):
                guard let uuid = UUID(uuidString: id) else { continue }
                pins.movePin(uuid, toGroup: group, at: at)
            case .folder(let url):
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                _ = try? pins.pin(url, toGroup: group, at: at)
            }
            at += 1
        }
        return true
    }
}

struct PinRow: View {
    let pin: Pin
    let shortcut: Int?
    let isCurrent: Bool
    @Binding var isEditing: Bool
    var missing: Bool { pin.remote == nil && !FileManager.default.fileExists(atPath: pin.lastKnownPath) }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: pin.symbol)
                .foregroundStyle(pin.color.color)
                .frame(width: 18)
            Text(pin.displayName)
                .lineLimit(1)
                .fontWeight(isCurrent ? .semibold : .regular)
            Spacer(minLength: 4)
            if let shortcut {
                Text("⌘\(shortcut)").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .opacity(missing ? 0.45 : 1)
        .help(missing ? "Can't find \(pin.lastKnownPath)" : pin.lastKnownPath)
        .popover(isPresented: $isEditing, arrowEdge: .trailing) {
            EditPinPopover(pin: pin)
        }
    }
}

struct GroupHeader: View {
    let group: PinGroup
    @Binding var isRenaming: Bool
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        if isRenaming {
            TextField("Group name", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onAppear { draft = group.name; focused = true }
                .onSubmit(commit)
                .onExitCommand { isRenaming = false }
                .onChange(of: focused) { _, f in if !f { commit() } }
        } else {
            Text(group.name)
                .onTapGesture(count: 2) { isRenaming = true }
        }
    }

    func commit() {
        let name = draft.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { AppModel.shared.pins.renameGroup(group.id, to: name) }
        isRenaming = false
    }
}

/// What can be dropped on the sidebar: a pin being reordered or a folder from a file list/Finder.
enum PinOrFolder: Transferable {
    case pin(String)
    case folder(URL)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (drag: PinDrag) in PinOrFolder.pin(drag.id) })
        ProxyRepresentation(importing: { (url: URL) in PinOrFolder.folder(url) })
    }
}

struct PinDrag: Codable, Transferable {
    let id: String
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .harborPin)
    }
}

extension UTType {
    static let harborPin = UTType(exportedAs: "com.local.harbor.pin")
}

extension PinColor {
    var color: Color {
        switch self {
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .gray: .gray
        }
    }
}

/// Mounted volumes, refreshed when drives come and go.
@MainActor @Observable
final class Volumes {
    var urls: [URL] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    func refresh() {
        urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
    }
}
