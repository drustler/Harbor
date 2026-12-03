import AppKit
import HarborCore
import SwiftUI

/// ⌘I: a small floating panel with an item's details.
@MainActor
enum InfoPanel {
    private static var panels: [NSPanel] = []

    static func show(_ url: URL) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 260),
                            styleMask: [.titled, .closable, .utilityWindow, .hudWindow], backing: .buffered, defer: false)
        panel.title = "\(url.lastPathComponent) Info"
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: InfoView(url: url))
        panel.center()
        panel.cascadeTopLeft(from: NSPoint(x: panel.frame.minX + CGFloat(panels.count * 20), y: panel.frame.maxY - CGFloat(panels.count * 20)))
        panel.makeKeyAndOrderFront(nil)
        panels.append(panel)
        if panels.count > 10 { panels.removeFirst() }
    }
}

struct InfoView: View {
    let url: URL
    @State private var folderSize: Int64?

    var values: URLResourceValues? {
        try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey, .creationDateKey,
                                          .contentModificationDateKey, .isDirectoryKey, .isPackageKey])
    }

    var body: some View {
        let v = values
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading) {
                    Text(url.lastPathComponent).font(.headline).lineLimit(2)
                    Text(v?.localizedTypeDescription ?? "").foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, verticalSpacing: 6) {
                row("Size", sizeText(v))
                row("Created", v?.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                row("Modified", v?.contentModificationDate?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                GridRow {
                    Text("Where").foregroundStyle(.secondary)
                    HStack {
                        Text(url.deletingLastPathComponent().path).textSelection(.enabled).lineLimit(3)
                        Button { FileActions.copyPaths([url], format: .absolute) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).help("Copy full path")
                    }
                }
            }
            Spacer()
        }
        .padding(16)
        .frame(width: 320, height: 240)
        .task {
            guard v?.isDirectory == true, v?.isPackage != true else { return }
            folderSize = await Task.detached { Self.size(of: url) }.value
        }
    }

    func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }

    func sizeText(_ v: URLResourceValues?) -> String {
        if v?.isDirectory == true && v?.isPackage != true {
            return folderSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Calculating…"
        }
        return v?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "—"
    }

    nonisolated static func size(of folder: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}
