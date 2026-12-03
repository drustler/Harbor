import AppKit
import HarborCore
import Photos
import SwiftUI

/// The Photos library in a pane: a grid of thumbnails, newest first. Photos can be opened,
/// exported, copied and dragged out; nothing in the library is changed.
struct PhotoGridView: View {
    let window: WindowModel
    let paneIndex: Int
    let iconSize: Double
    @State private var library = PhotoLibrary.shared
    @State private var selection: Set<String> = []
    @State private var anchor: Int?
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if library.isAllowed {
                grid
            } else {
                PhotoAccessView(library: library)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear { library.loadIfAllowed() }
    }

    var grid: some View {
        let columns = [GridItem(.adaptive(minimum: iconSize + 8, maximum: iconSize + 40), spacing: 6)]
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(0..<library.count, id: \.self) { index in
                    if let asset = library.asset(at: index) {
                        PhotoCell(asset: asset, size: iconSize, isSelected: selection.contains(asset.localIdentifier))
                            .onTapGesture(count: 2) { PhotoActions.open([asset], in: window) }
                            .simultaneousGesture(TapGesture().onEnded { click(index, asset) })
                            .overlay(RightClickMenu {
                                window.activate(pane: paneIndex)
                                if !selection.contains(asset.localIdentifier) { selection = [asset.localIdentifier] }
                                return ContextMenus.nsMenu(PhotoActions.menu(for: selectedAssets, in: window))
                            })
                            .onDrag { PhotoLibrary.dragProvider(for: asset) }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            window.activate(pane: paneIndex)
            selection = []
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.return, .space]) { _ in
            let assets = selectedAssets
            guard !assets.isEmpty else { return .ignored }
            PhotoActions.open(assets, in: window)
            return .handled
        }
        .onChange(of: window.focusToken) { _, _ in
            if window.state.activePaneIndex == paneIndex, window.editingPathPane == nil { focused = true }
        }
    }

    var selectedAssets: [PHAsset] {
        guard !selection.isEmpty else { return [] }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: Array(selection), options: nil)
        return (0..<found.count).map { found.object(at: $0) }
    }

    func click(_ index: Int, _ asset: PHAsset) {
        window.activate(pane: paneIndex)
        focused = true
        let id = asset.localIdentifier
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = index
        } else if mods.contains(.shift), let anchor {
            selection = Set((min(anchor, index)...max(anchor, index)).compactMap { library.asset(at: $0)?.localIdentifier })
        } else {
            selection = [id]
            anchor = index
        }
    }
}

struct PhotoCell: View {
    let asset: PHAsset
    let size: Double
    let isSelected: Bool
    @State private var image: NSImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.12))
                }
            }
            .frame(width: size, height: size)
            .clipped()
            if asset.mediaType == .video {
                Text(Self.duration(asset.duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .padding(4)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : 0))
        .contentShape(Rectangle())
        .help(Self.caption(asset))
        .task(id: "\(asset.localIdentifier)|\(Int(size))") {
            image = await PhotoLibrary.shared.thumbnail(for: asset, side: size)
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func caption(_ asset: PHAsset) -> String {
        let name = PhotoLibrary.suggestedName(for: asset)
        guard let date = asset.creationDate else { return name }
        return "\(name)\n\(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// Before Harbor may read the library: ask, or explain how to allow it.
struct PhotoAccessView: View {
    let library: PhotoLibrary

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle").font(.system(size: 34)).foregroundStyle(.secondary)
            if library.status == .notDetermined {
                Text("Show your Photos library in Harbor?").font(.headline)
                Text("Harbor shows your photos and videos, iCloud ones included, and can export copies. It never changes your library.")
                    .foregroundStyle(.secondary)
                Button("Allow Access to Photos…") { library.requestAccess() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Text("Harbor can't see your photos.").font(.headline)
                Text("Allow Harbor in System Settings › Privacy & Security › Photos.").foregroundStyle(.secondary)
                Button("Open Privacy Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
                }
            }
            Button("Open the Photos App") { PhotoActions.openPhotosApp() }.buttonStyle(.link)
        }
        .multilineTextAlignment(.center)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Open, export and copy photos. Every action writes copies; the library stays as it is.
@MainActor
enum PhotoActions {
    static func menu(for assets: [PHAsset], in window: WindowModel) -> [MenuEntry] {
        var entries = [
            MenuEntry(title: "Open", systemImage: "arrow.up.forward.app") { open(assets, in: window) },
            .separator,
            MenuEntry(title: "Export to Downloads", systemImage: "arrow.down.circle") {
                export(assets, to: AppModel.shared.home.appendingPathComponent("Downloads"), in: window)
            },
        ]
        if let folder = window.otherPaneFolder, folder.isFileURL {
            entries.append(MenuEntry(title: "Export to \(window.otherPaneTitle ?? "Other") Pane", systemImage: "rectangle.split.2x1") {
                export(assets, to: folder, in: window)
            })
        }
        entries.append(MenuEntry(title: "Export To…", systemImage: "folder") { chooseFolder(for: assets, in: window) })
        entries.append(MenuEntry(title: "Copy", systemImage: "doc.on.doc") { copy(assets, in: window) })
        entries.append(.separator)
        entries.append(MenuEntry(title: "Open the Photos App", systemImage: "photo") { openPhotosApp() })
        return entries
    }

    /// Opens copies with their default app (Preview, QuickTime…).
    static func open(_ assets: [PHAsset], in window: WindowModel) {
        Task {
            do {
                let urls = try await PhotoLibrary.shared.export(assets, to: try PhotoLibrary.temporaryFolder())
                urls.forEach { NSWorkspace.shared.open($0) }
            } catch {
                FileActions.show(PhotoFailure(message: error.localizedDescription), in: window)
            }
        }
    }

    static func export(_ assets: [PHAsset], to folder: URL, in window: WindowModel) {
        Task {
            do {
                _ = try await PhotoLibrary.shared.export(assets, to: folder)
                window.reloadVisibleTabs()
            } catch {
                FileActions.show(PhotoFailure(message: error.localizedDescription), in: window)
            }
        }
    }

    static func chooseFolder(for assets: [PHAsset], in window: WindowModel) {
        guard let w = window.controller?.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = assets.count == 1 ? "Export a copy of this photo." : "Export copies of \(assets.count) photos."
        panel.beginSheetModal(for: w) { response in
            MainActor.assumeIsolated {
                if response == .OK, let folder = panel.url { export(assets, to: folder, in: window) }
            }
        }
    }

    /// Puts copies on the clipboard; paste them into any folder.
    static func copy(_ assets: [PHAsset], in window: WindowModel) {
        Task {
            do {
                let urls = try await PhotoLibrary.shared.export(assets, to: try PhotoLibrary.temporaryFolder())
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(urls as [NSURL])
            } catch {
                FileActions.show(PhotoFailure(message: error.localizedDescription), in: window)
            }
        }
    }

    static func openPhotosApp() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") else { NSSound.beep(); return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

struct PhotoFailure: LocalizedError {
    let message: String
    var errorDescription: String? { "Harbor couldn't export the photo: \(message)" }
}
