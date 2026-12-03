import AppKit
import SwiftTerm
import SwiftUI

/// Hosts a pane's shell below its folder view, with a draggable top edge.
struct TerminalPanel: View {
    @Bindable var model: WindowModel
    let paneID: UUID
    let session: TerminalSession
    @State private var dragStart: CGFloat?

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
                .overlay(Color.clear.frame(height: 7).contentShape(Rectangle())
                    .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { g in
                            let start = dragStart ?? model.terminalHeight
                            dragStart = start
                            model.terminalHeight = min(max(start - g.translation.height, 90), 700)
                        }
                        .onEnded { _ in dragStart = nil }))
            TerminalHost(session: session)
                .padding(.leading, 6)
                .frame(height: model.terminalHeight)
                .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

/// The SwiftTerm view itself. The session owns it so the shell survives redraws.
struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if session.view.superview !== container { attach(to: container) }
    }

    private func attach(to container: NSView) {
        let view = session.view
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}
