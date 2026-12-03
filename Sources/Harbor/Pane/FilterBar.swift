import HarborCore
import SwiftUI

/// ⌘I: narrows the current folder while you type. Esc clears and closes it,
/// ↓ or Return moves to the list with the first match selected.
struct FilterBar: View {
    @Bindable var tab: TabModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(.secondary)
            TextField("Filter this folder", text: $tab.filterText)
                .textFieldStyle(.plain)
                .focused($focused)
                .onKeyPress(.escape) { tab.hideFilter(); return .handled }
                .onKeyPress(.downArrow) { goToList(); return .handled }
                .onSubmit(goToList)
            if !tab.filterText.isEmpty {
                Text("\(tab.items.count) of \(tab.totalCount)")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Button { tab.hideFilter() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Close Filter (Esc)")
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: tab.filterFocusToken) { _, _ in focused = true }
    }

    func goToList() {
        if let first = tab.items.first, tab.selection.isEmpty || !tab.items.contains(where: { tab.selection.contains($0.url) }) {
            tab.selection = [first.url]
        }
        tab.window?.focusToken += 1
    }
}
