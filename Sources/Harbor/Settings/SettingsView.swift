import AppKit
import HarborCore
import SwiftUI

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "Harbor Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @State private var app = AppModel.shared

    var body: some View {
        Form {
            Picker("New File (⌥⌘N) creates", selection: $app.settings.defaultNewFileTemplateID) {
                ForEach(app.templates.templates()) { t in
                    Text(t.fileExtension.isEmpty ? t.displayName : "\(t.displayName) (.\(t.fileExtension))").tag(t.id)
                }
            }
            Picker("New tabs show items as", selection: $app.settings.defaultViewMode) {
                Text("List").tag(ViewMode.list)
                Text("Icons").tag(ViewMode.icons)
            }
            Toggle("Show hidden files in new windows", isOn: $app.settings.showHiddenByDefault)
            Toggle("Open new windows in split view", isOn: $app.settings.openNewWindowsSplit)
            LabeledContent("File templates") {
                Button("Open Templates Folder…") { NSWorkspace.shared.open(app.templates.folder) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
    }
}
