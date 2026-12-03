import AppKit
import HarborCore
import SwiftUI

/// Breadcrumbs for the pane's folder. Click empty space or press ⌘L to type a path.
struct PathBarView: View {
    @Bindable var model: WindowModel
    let paneIndex: Int
    let url: URL
    let isActive: Bool
    @State private var copied = false

    var home: URL { AppModel.shared.home }
    var isEditing: Bool { model.editingPathPane == paneIndex }

    var body: some View {
        HStack(spacing: 6) {
            if model.state.isSplit {
            Button { model.activate(pane: paneIndex); model.goBackIn(pane: paneIndex) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless).disabled(!(model.pane(paneIndex)?.activeTab.canGoBack ?? false)).help("Back (⌘[)")
            Button { model.activate(pane: paneIndex); model.goForwardIn(pane: paneIndex) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless).disabled(!(model.pane(paneIndex)?.activeTab.canGoForward ?? false)).help("Forward (⌘])")
            }

            if isEditing {
                PathField(model: model, paneIndex: paneIndex, start: url)
            } else {
                crumbs
            }

            Button {
                FileActions.copyPaths([url], format: .absolute)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help(copied ? "Copied" : "Copy path of this folder")
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(isActive && model.state.isSplit ? Color.accentColor.opacity(0.10) : Color.clear)
        .overlay(alignment: .bottom) {
            if isActive && model.state.isSplit { Rectangle().fill(Color.accentColor).frame(height: 2) }
        }
    }

    var crumbs: some View {
        let list = breadcrumbs(for: url, home: home)
        return HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                crumbRow(list)
                ScrollView(.horizontal, showsIndicators: false) { crumbRow(list) }
                    .defaultScrollAnchor(.trailing)
            }
            Color.clear
                .frame(minWidth: 30, maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    model.activate(pane: paneIndex)
                    model.editingPathPane = paneIndex
                }
                .help("Click to type a path (⌘L)")
        }
    }

    func crumbRow(_ list: [Breadcrumb]) -> some View {
                HStack(spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.offset) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.compact.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        CrumbButton(crumb: crumb, isLast: index == list.count - 1) { newTab in
                            model.open(crumb.url, inNewTab: newTab, pane: paneIndex)
                        } openChild: { child in
                            model.open(child, pane: paneIndex)
                        }
                    }
                }
                .fixedSize()
    }
}

struct CrumbButton: View {
    let crumb: Breadcrumb
    let isLast: Bool
    let open: (_ newTab: Bool) -> Void
    let openChild: (URL) -> Void
    @State private var hovering = false

    var body: some View {
        Text(crumb.title)
            .font(.callout)
            .fontWeight(isLast ? .semibold : .regular)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(hovering ? Color.primary.opacity(0.08) : .clear))
            .onHover { hovering = $0 }
            .onTapGesture { open(NSEvent.modifierFlags.contains(.command)) }
            .contextMenu {
                ForEach(subfolders(), id: \.self) { child in
                    Button(child.lastPathComponent) { openChild(child) }
                }
            }
            .help(crumb.url.path)
    }

    func subfolders() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: crumb.url.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { crumb.url.appendingPathComponent($0) }
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false }
            .prefix(60).map { $0 }
    }
}
