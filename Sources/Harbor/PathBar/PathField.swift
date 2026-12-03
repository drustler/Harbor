import AppKit
import HarborCore
import SwiftUI

/// Editable path: type or paste, Tab completes folder names, Enter goes, Esc cancels.
struct PathField: View {
    @Bindable var model: WindowModel
    let paneIndex: Int
    let start: URL
    @State private var text = ""
    @State private var suggestions: [String] = []
    @State private var shake: CGFloat = 0
    @FocusState private var focused: Bool

    var input: PathInput { PathInput(home: AppModel.shared.home) }

    var body: some View {
        TextField("Type a path, or host:/path for a server", text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.callout.monospaced())
            .focused($focused)
            .offset(x: shake)
            .onAppear {
                if model.connectPrompt {
                    model.connectPrompt = false
                    text = ""
                } else {
                    text = formatPaths([start], as: .tilde, home: AppModel.shared.home)
                }
                focused = true
                // A click in the path bar ends with the table still first responder; take focus
                // again on the next runloop turn so typing goes into the field.
                DispatchQueue.main.async {
                    focused = true
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            }
            .onKeyPress(.tab) {
                complete()
                return .handled
            }
            .onKeyPress(.escape) {
                finish()
                return .handled
            }
            .onSubmit(go)
            .onChange(of: focused) { _, isFocused in if !isFocused { finish() } }
            .onChange(of: text) { _, _ in suggestions = [] }
            .popover(isPresented: Binding(get: { suggestions.count > 1 }, set: { if !$0 { suggestions = [] } }),
                     arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions.prefix(12), id: \.self) { s in
                        Button {
                            text = s
                            suggestions = []
                            focused = true
                        } label: {
                            Label((s as NSString).lastPathComponent, systemImage: "folder")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                        .padding(.vertical, 3)
                    }
                    if suggestions.count > 12 {
                        Text("\(suggestions.count - 12) more…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(minWidth: 220)
            }
    }

    func complete() {
        guard RemoteLocation.parse(text) == nil else { NSSound.beep(); return }   // no completion on servers
        let found = input.completions(for: text, relativeTo: start, showHidden: model.state.showHidden)
        guard !found.isEmpty else { NSSound.beep(); return }
        if found.count == 1 {
            text = found[0]
            return
        }
        let prefix = found.dropFirst().reduce(found[0]) { common, s in
            String(zip(common, s).prefix { $0.0.lowercased() == $0.1.lowercased() }.map(\.0))
        }
        if prefix.count > text.count { text = prefix }
        DispatchQueue.main.async { suggestions = found }
    }

    func go() {
        switch input.resolve(text, relativeTo: start) {
        case .directory(let url):
            model.open(url, pane: paneIndex)
            finish()
        case .file(let url):
            model.open(url.deletingLastPathComponent(), pane: paneIndex)
            model.pane(paneIndex).map { model.tabModel($0.activeTabID) }?.pendingSelection = [url]
            finish()
        case .remote(let location):
            model.open(location.url, pane: paneIndex)
            finish()
        case .invalid:
            NSSound.beep()
            withAnimation(.default.repeatCount(3, autoreverses: true).speed(6)) { shake = 6 }
            Task { try? await Task.sleep(for: .milliseconds(300)); shake = 0 }
            focused = true
        }
    }

    func finish() {
        if model.editingPathPane == paneIndex { model.editingPathPane = nil }
        model.focusToken += 1
    }
}
