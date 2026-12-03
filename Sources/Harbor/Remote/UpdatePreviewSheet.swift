import AppKit
import HarborCore
import SwiftUI

/// Update from Server: "Checking…" while the dry run runs, then what would change.
/// Only the Update button copies anything.
@MainActor
final class UpdatePreviewSheet {
    @Observable final class State {
        var preview: UpdatePreview?
    }

    private let state = State()
    private let sheet: NSWindow
    private weak var parent: NSWindow?
    private var answer: CheckedContinuation<Bool, Never>?

    static func present(folder: URL, source: RemoteLocation, in window: WindowModel) -> UpdatePreviewSheet? {
        guard let parent = window.controller?.window else { return nil }
        return UpdatePreviewSheet(folder: folder, source: source, parent: parent)
    }

    private init(folder: URL, source: RemoteLocation, parent: NSWindow) {
        self.parent = parent
        sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        let view = UpdatePreviewView(state: state, folderName: folder.lastPathComponent, source: source.display,
                                     done: { [weak self] update in self?.finish(update) })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]   // the sheet grows when the preview arrives
        sheet.contentViewController = host
        parent.beginSheet(sheet)
    }

    /// Shows `preview` and waits for Update (true) or Cancel (false).
    func ask(_ preview: UpdatePreview) async -> Bool {
        state.preview = preview
        return await withCheckedContinuation { answer = $0 }
    }

    func close() { finish(false) }

    private func finish(_ update: Bool) {
        parent?.endSheet(sheet)
        sheet.orderOut(nil)
        answer?.resume(returning: update)
        answer = nil
    }
}

struct UpdatePreviewView: View {
    let state: UpdatePreviewSheet.State
    let folderName: String
    let source: String
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Update “\(folderName)” from \(source)").font(.headline).lineLimit(2)
            if let preview = state.preview {
                if preview.isEmpty {
                    Text("Everything is up to date.").foregroundStyle(.secondary)
                    HStack { Spacer(); Button("OK") { done(false) }.keyboardShortcut(.defaultAction) }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            group("New", preview.new, preview.stillChanging)
                            group("Changed on the server", preview.changed, preview.stillChanging)
                            group("Edited here (kept, server copy saved as “name (server)”)", preview.editedHere, preview.stillChanging)
                            if !preview.stillChanging.isEmpty {
                                Label("\(preview.stillChanging.count) changed on the server in the last minute and may still be changing.",
                                      systemImage: "clock").font(.callout).foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: listHeight(preview))
                    Text("Nothing on the server changes. Files deleted on the server stay here.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Cancel") { done(false) }.keyboardShortcut(.cancelAction)
                        Button("Update") { done(true) }.keyboardShortcut(.defaultAction)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking \(source)…").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                HStack { Spacer(); Button("Cancel") { done(false) }.keyboardShortcut(.cancelAction) }
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    /// A ScrollView has no height of its own: room for each group's header, more when long.
    func listHeight(_ preview: UpdatePreview) -> CGFloat {
        let groups = [preview.new, preview.changed, preview.editedHere].filter { !$0.isEmpty }.count
        let files = preview.new.count + preview.changed.count + preview.editedHere.count
        return min(320, CGFloat(groups) * 28 + (preview.stillChanging.isEmpty ? 0 : 40) + (files > 3 ? 120 : 40))
    }

    @ViewBuilder func group(_ title: String, _ paths: [String], _ recent: Set<String>) -> some View {
        if !paths.isEmpty {
            DisclosureGroup("\(title): \(paths.count)") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(paths.prefix(200), id: \.self) { path in
                        HStack(spacing: 4) {
                            Text(path).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                            if recent.contains(path) { Image(systemName: "clock").font(.caption2).foregroundStyle(.orange) }
                        }
                    }
                    if paths.count > 200 { Text("\(paths.count - 200) more…").font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
