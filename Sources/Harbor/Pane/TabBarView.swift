import AppKit
import HarborCore
import SwiftUI
import UniformTypeIdentifiers

/// The tabs of one pane. Always shown so “+” is reachable.
struct TabBarView: View {
    @Bindable var model: WindowModel
    let paneIndex: Int

    var body: some View {
        // The pane can be gone for one render after it closes; draw nothing then.
        if let pane = model.pane(paneIndex) { bar(pane) }
    }

    func bar(_ pane: PaneState) -> some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(pane.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabButton(title: title(for: tab.url), path: tab.url.path,
                                  isActive: tab.id == pane.activeTabID,
                                  canClose: pane.tabs.count > 1 || model.state.isSplit,
                                  select: {
                                      guard model.pane(paneIndex) != nil else { return }
                                      model.state.panes[paneIndex].activeTabID = tab.id
                                      model.activate(pane: paneIndex)
                                  },
                                  close: { model.closeTab(tab.id, pane: paneIndex) })
                        .draggable(tab.id.uuidString)
                        .dropDestination(for: String.self) { ids, _ in
                            guard let id = ids.first.flatMap(UUID.init(uuidString:)),
                                  let from = model.pane(paneIndex)?.tabs.firstIndex(where: { $0.id == id }) else { return false }
                            model.state.panes[paneIndex].moveTab(from: from, to: index)
                            return true
                        }
                    }
                }
                .padding(.horizontal, 6)
            }
            Button {
                model.activate(pane: paneIndex)
                model.newTab()
            } label: {
                Image(systemName: "plus").frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help("New Tab (⌘T)")
            if model.state.canAddPane {
                Button {
                    model.activate(pane: paneIndex)
                    model.addPane()
                } label: {
                    Image(systemName: "rectangle.split.2x1").frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Open Another Pane to the Right (⌥⌘\\)")
                .accessibilityLabel("Add Pane")
            }
            if model.state.isSplit {
                Button {
                    model.closePane(paneIndex)
                } label: {
                    Image(systemName: "xmark.rectangle").frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Close This Pane (⇧⌘\\)")
                .accessibilityLabel("Close Pane")
            }
            Spacer().frame(width: 6)
        }
        .frame(height: 30)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    func title(for url: URL) -> String {
        url.path == "/" ? "Macintosh HD" : FileManager.default.displayName(atPath: url.path)
    }
}

struct TabButton: View {
    let title: String
    let path: String
    let isActive: Bool
    let canClose: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder.fill").font(.caption).foregroundStyle(.secondary)
            Text(title).lineLimit(1).font(.callout)
            if canClose {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .opacity(hovering || isActive ? 1 : 0)
                .help("Close Tab (⌘W)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .frame(minWidth: 90, maxWidth: 200)
        .background(RoundedRectangle(cornerRadius: 6)
            .fill(isActive ? Color(nsColor: .controlBackgroundColor) : (hovering ? Color.primary.opacity(0.06) : .clear)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isActive ? Color.primary.opacity(0.12) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .help(path)
    }
}
