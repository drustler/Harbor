import HarborCore
import SwiftUI

/// Rename a pin and pick its icon and colour. Changes save immediately.
struct EditPinPopover: View {
    let pin: Pin
    @State private var name = ""

    var store: PinStore { AppModel.shared.pins }
    var current: Pin { store.groups.flatMap(\.pins).first { $0.id == pin.id } ?? pin }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
                .onChange(of: name) { _, _ in save() }
            Text("Icon").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(28)), count: 7), spacing: 6) {
                ForEach(PinSymbols.all, id: \.self) { symbol in
                    Button { store.updatePin(pin.id, displayName: nil, symbol: symbol, color: nil) } label: {
                        Image(systemName: symbol)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(current.symbol == symbol ? Color.accentColor.opacity(0.25) : .clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Color").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(PinColor.allCases, id: \.self) { color in
                    Button { store.updatePin(pin.id, displayName: nil, symbol: nil, color: color) } label: {
                        Circle().fill(color.color).frame(width: 18, height: 18)
                            .overlay(Circle().stroke(Color.primary, lineWidth: current.color == color ? 2 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                }
            }
            Divider()
            HStack {
                Text(current.lastKnownPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Unpin", role: .destructive) { store.unpin(pin.id) }
            }
        }
        .padding(14)
        .frame(width: 270)
        .onAppear { name = current.displayName }
    }

    func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != current.displayName else { return }
        store.updatePin(pin.id, displayName: trimmed, symbol: nil, color: nil)
    }
}
