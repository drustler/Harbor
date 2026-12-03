import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        AppModel.shared.start()
        NSApp.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.saveSession()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppModel.shared.newWindow() }
        return true
    }

    @objc func newWindow(_ sender: Any?) {
        let url = AppModel.shared.keyController?.model.activeTab.url
        AppModel.shared.newWindow(at: url)
    }

    @objc func showSettings(_ sender: Any?) {
        SettingsWindow.show()
    }
}
