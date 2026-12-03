import AppKit
import HarborCore
import Observation

/// App-wide state: pins, settings, templates, the file-operation engine and open windows.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let home = FileManager.default.homeDirectoryForCurrentUser
    let pins: PinStore
    let templates: TemplateLibrary
    let operations = FileOperations()
    let session: SessionStore
    let settingsURL: URL
    var settings: AppSettings {
        didSet { try? settings.save(to: settingsURL) }
    }
    /// Bumped when templates may have changed, so menus rebuild.
    var templatesVersion = 0

    @ObservationIgnored var controllers: [MainWindowController] = []
    @ObservationIgnored private var lastWindowClosing = false
    @ObservationIgnored private var saveTimer: Timer?

    private init() {
        let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("Harbor")
        pins = PinStore(fileURL: (try? AppPaths.pinsFile()) ?? fallback.appendingPathComponent("pins.json"))
        templates = TemplateLibrary(folder: (try? AppPaths.templates()) ?? fallback)
        session = SessionStore(fileURL: (try? AppPaths.sessionFile()) ?? fallback.appendingPathComponent("session.json"))
        settingsURL = (try? AppPaths.settingsFile()) ?? fallback.appendingPathComponent("settings.json")
        settings = AppSettings.load(from: settingsURL)
    }

    func start() {
        let restored = session.load()
        if restored.isEmpty {
            newWindow()
        } else {
            for state in restored { newWindow(state: state) }
        }
        saveTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared.saveSession() }
        }
    }

    @discardableResult
    func newWindow(state: WindowState? = nil, at url: URL? = nil) -> MainWindowController {
        let initial = state ?? WindowState(url: url ?? home, settings: settings)
        let controller = MainWindowController(state: initial, index: controllers.count)
        controllers.append(controller)
        controller.showWindow(nil)
        return controller
    }

    func windowWillClose(_ controller: MainWindowController) {
        if controllers.count == 1 {
            // Closing the last window quits Harbor: remember it for next launch.
            saveSession()
            lastWindowClosing = true
        }
        controllers.removeAll { $0 === controller }
    }

    func saveSession() {
        guard !lastWindowClosing else { return }
        try? session.save(controllers.map(\.model.state))
    }

    var keyController: MainWindowController? {
        controllers.first { $0.window?.isKeyWindow == true } ?? controllers.first
    }
}
