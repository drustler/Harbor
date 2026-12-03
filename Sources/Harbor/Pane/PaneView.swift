import AppKit
import HarborCore
import SwiftUI

/// 1…4 panes side by side with draggable dividers, plus the progress bar.
struct PanesView: View {
    @Bindable var model: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let width = geo.size.width
                let panes = model.state.panes
                let widths = model.state.paneWidths
                HStack(spacing: 0) {
                    ForEach(Array(panes.enumerated()), id: \.element.id) { index, _ in
                        if index > 0 {
                            PaneDivider { x in model.state.moveDivider(index - 1, to: Double(x / width)) }
                        }
                        if index == panes.count - 1 {
                            PaneView(model: model, paneIndex: index)          // last pane takes what's left
                        } else {
                            PaneView(model: model, paneIndex: index)
                                .frame(width: (width * (widths.indices.contains(index) ? widths[index] : 0)).rounded())
                        }
                    }
                }
                .coordinateSpace(name: "panes")
            }
            if let progress = model.progress {
                ProgressBar(progress: progress)
            }
        }
    }
}

struct PaneDivider: View {
    let onDrag: (CGFloat) -> Void

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .overlay(Color.clear.frame(width: 9).contentShape(Rectangle())
                .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(coordinateSpace: .named("panes")).onChanged { onDrag($0.location.x) }))
    }
}

struct PaneView: View {
    @Bindable var model: WindowModel
    let paneIndex: Int

    var pane: PaneState? { model.state.panes.indices.contains(paneIndex) ? model.state.panes[paneIndex] : nil }
    var isActive: Bool { model.state.activePaneIndex == paneIndex }

    var body: some View {
        if let pane {
            let tab = pane.activeTab
            let tabModel = model.tabModel(tab.id)
            VStack(spacing: 0) {
                TabBarView(model: model, paneIndex: paneIndex)
                PathBarView(model: model, paneIndex: paneIndex, url: tab.url, isActive: isActive)
                if tabModel.isFiltering {
                    Divider()
                    FilterBar(tab: tabModel)
                }
                Divider()
                ZStack {
                    if tab.url.isPhotoLibrary {
                        PhotoGridView(window: model, paneIndex: paneIndex, iconSize: tab.iconSize)
                    } else {
                    switch tab.viewMode {
                    case .list:
                        FileTableView(window: model, tab: tabModel, paneIndex: paneIndex, sort: tab.sort)
                    case .icons:
                        FileGridView(window: model, tab: tabModel, paneIndex: paneIndex, iconSize: tab.iconSize)
                    }
                    }
                    if let error = tabModel.error {
                        ListingErrorView(error: error)
                    }
                    if let error = tabModel.remoteError, let location = RemoteLocation(url: tab.url) {
                        RemoteErrorView(error: error, location: location, model: model, tab: tabModel)
                    }
                }
                .mask(BottomFade(height: 10))   // rows fade into the status bar instead of being cut
                // No line above the status bar: it would run into the sidebar's rounded corner.
                StatusBar(model: model, tab: tabModel, tabState: tab)
                if let session = model.terminal(for: pane.id) {
                    TerminalPanel(model: model, paneID: pane.id, session: session)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .simultaneousGesture(TapGesture().onEnded { model.activate(pane: paneIndex) })
        }
    }
}

struct StatusBar: View {
    @Bindable var model: WindowModel
    let tab: TabModel
    let tabState: TabState

    var body: some View {
        HStack {
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            if tab.isLoading { ProgressView().controlSize(.mini) }
            Spacer()
            if tabState.viewMode == .icons || tabState.url.isPhotoLibrary {
                Image(systemName: "square.grid.3x3").font(.caption2).foregroundStyle(.secondary)
                Slider(value: Binding(get: { tabState.iconSize },
                                      set: { size in model.updateTab(tabState.id) { $0.iconSize = size } }),
                       in: 48...256)
                    .controlSize(.mini)
                    .frame(width: 110)
                Image(systemName: "square.grid.2x2").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
    }

    var summary: String {
        if tabState.url.isPhotoLibrary {
            let n = PhotoLibrary.shared.count
            return PhotoLibrary.shared.isAllowed ? (n == 1 ? "1 photo or video" : "\(n) photos and videos") : ""
        }
        let n = tab.items.count
        let selected = tab.selection.count
        var items = n == 1 ? "1 item" : "\(n) items"
        if tab.isFiltering && n != tab.totalCount { items = "\(n) of \(tab.totalCount) items" }
        return selected > 0 ? "\(selected) selected, \(items)" : items
    }
}

struct ListingErrorView: View {
    let error: ListingError

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: error == .permissionDenied ? "lock.fill" : "exclamationmark.triangle")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            switch error {
            case .permissionDenied:
                Text("Harbor can't read this folder.").font(.headline)
                Text("macOS protects it. Give Harbor Full Disk Access to browse it.")
                    .foregroundStyle(.secondary)
                Button("Open Privacy Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }
            case .other(let message):
                Text("This folder couldn't be opened.").font(.headline)
                Text(message).foregroundStyle(.secondary)
            default:
                Text("This folder is no longer available.").font(.headline)
            }
        }
        .multilineTextAlignment(.center)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct RemoteErrorView: View {
    let error: RemoteError
    let location: RemoteLocation
    let model: WindowModel
    let tab: TabModel

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: error == .authRequired ? "person.badge.key" : "exclamationmark.triangle")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text(error.message).font(.headline)
            Text(location.display).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            if error == .authRequired {
                Text("Log in once in the terminal below. Harbor keeps using that connection and never sees your password.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if error == .authRequired {
                    Button("Log In in Terminal") { RemoteActions.logIn(host: location.host, in: model, tab: tab) }
                        .keyboardShortcut(.defaultAction)
                }
                Button("Try Again") { tab.reload() }
            }
        }
        .multilineTextAlignment(.center)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct ProgressBar: View {
    let progress: OperationProgress

    var detail: String {
        if let bytes = progress.bytes {
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            return "\(progress.currentName) · \(size)" + (progress.percent.map { " · \($0)%" } ?? "")
        }
        return "\(progress.completed) of \(progress.total) · \(progress.currentName)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(progress.title).font(.callout)
            if let percent = progress.percent {
                ProgressView(value: Double(percent), total: 100).frame(maxWidth: 260)
            } else {
                ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                    .frame(maxWidth: 260)
            }
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Cancel") { progress.cancel() }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(.bar)
    }
}
