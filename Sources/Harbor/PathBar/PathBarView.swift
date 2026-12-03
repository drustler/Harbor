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

            if let git = model.pane(paneIndex).map({ model.tabModel($0.activeTab.id) })?.git {
                GitBranchChip(git: git, model: model)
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
        // With several panes, the inactive ones' path bars fade back. No colour tint.
        .opacity(isActive || !model.state.isSplit ? 1 : 0.45)
        .animation(.easeOut(duration: 0.12), value: isActive)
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

/// The repository's branch, with commits not yet pushed (↑) or pulled (↓). Click it to
/// switch branches, create one, fetch, pull or push.
struct GitBranchChip: View {
    let git: GitSnapshot
    let model: WindowModel
    @State private var branches: [String] = []
    @State private var running: GitCommand?

    var body: some View {
        Menu {
            Section("Switch Branch") {
                ForEach(branches, id: \.self) { branch in
                    Button { run(.switchTo(branch)) } label: {
                        if branch == git.branch { Label(branch, systemImage: "checkmark") } else { Text(branch) }
                    }
                    .disabled(branch == git.branch)
                }
            }
            Button("New Branch…") { newBranch() }
            Divider()
            Button("Fetch") { run(.fetch) }
            Button(git.behind > 0 ? "Pull \(git.behind) Commit\(git.behind == 1 ? "" : "s")" : "Pull") { run(.pull) }
                .disabled(git.upstream == nil)
            Button(git.ahead > 0 ? "Push \(git.ahead) Commit\(git.ahead == 1 ? "" : "s")" : "Push") { run(.push) }
        } label: {
            chip
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(running != nil)
        .help(help)
        .task(id: "\(git.root.path)|\(git.branch)") { branches = await gitBranches(in: git.root) }
    }

    var chip: some View {
        HStack(spacing: 4) {
            if running != nil {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "arrow.triangle.branch")
            }
            Text(running?.title ?? git.branch).lineLimit(1)
            if running == nil, git.ahead > 0 { Text("↑\(git.ahead)") }
            if running == nil, git.behind > 0 { Text("↓\(git.behind)") }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    func run(_ command: GitCommand) {
        running = command
        Task {
            do {
                try await command.run(in: git)
            } catch {
                FileActions.show(error, in: model)
            }
            running = nil
            model.reloadVisibleTabs()   // new files, new branch, new ahead/behind counts
        }
    }

    func newBranch() {
        guard let w = model.controller?.window else { return }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "feature/my-change"
        let alert = NSAlert()
        alert.messageText = "New Branch"
        alert.informativeText = "Starts from “\(git.branch)” and switches to it. Your uncommitted changes come along."
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: w) { response in
            MainActor.assumeIsolated {
                let name = field.stringValue.trimmingCharacters(in: .whitespaces)
                guard response == .alertFirstButtonReturn, !name.isEmpty else { return }
                guard validBranchName(name) else { FileActions.show(GitError(stderr: "“\(name)” isn't a valid branch name."), in: model); return }
                run(.newBranch(name))
            }
        }
    }

    var help: String {
        var lines = ["Git branch “\(git.branch)” in \(git.root.lastPathComponent). Click to switch, pull or push."]
        if git.ahead > 0 { lines.append("\(git.ahead) commit\(git.ahead == 1 ? "" : "s") not pushed yet") }
        if git.behind > 0 { lines.append("\(git.behind) commit\(git.behind == 1 ? "" : "s") to pull") }
        let changed = git.statuses.values.filter { $0 != .ignored }.count
        lines.append(changed == 0 ? "No changes" : "\(changed) changed or new item\(changed == 1 ? "" : "s")")
        return lines.joined(separator: "\n")
    }
}
