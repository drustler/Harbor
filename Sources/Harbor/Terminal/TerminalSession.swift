import AppKit
import HarborCore
import SwiftTerm

/// One shell running under a pane. It follows the pane's folder, and a `cd` typed
/// in the shell moves the pane along.
@MainActor
final class TerminalSession: NSObject, LocalProcessTerminalViewDelegate {
    let view: LocalProcessTerminalView
    /// Called when the shell's current folder changes on its own (the user typed cd).
    var onDirectoryChange: ((URL) -> Void)?
    /// Called when the shell exits (the user typed exit).
    var onExit: (() -> Void)?

    /// Last folder both sides agree on, as a real path (/private/tmp, not /tmp).
    private var syncedPath: String?
    /// Folder the view wants while the shell was busy; sent once it's idle again.
    private var pendingFollow: URL?
    /// A command to type once the shell is at its prompt.
    private var pendingCommand: String?
    private var timer: Timer?

    init(folder: URL) {
        view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 220))
        super.init()
        view.processDelegate = self
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = .textBackgroundColor
        view.nativeForegroundColor = .textColor

        let shell = loginShell()
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.append("TERM_PROGRAM=Harbor")
        env.append("SHELL=\(shell)")
        env.append("PATH=\(ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")")
        // A leading "-" makes it a login shell, so it reads the user's profile like Terminal does.
        view.startProcess(executable: shell, args: [], environment: env,
                          execName: "-" + (shell as NSString).lastPathComponent, currentDirectory: folder.path)
        syncedPath = realPath(folder)

        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func terminate() {
        timer?.invalidate()
        timer = nil
        onDirectoryChange = nil
        onExit = nil
        view.process?.terminate()
    }

    /// True when the shell itself is in the foreground (at its prompt, no program running).
    private var shellIsIdle: Bool {
        guard let process = view.process, process.running else { return false }
        let fd = process.childfd
        return fd >= 0 && tcgetpgrp(fd) == process.shellPid
    }

    /// The pane moved to `url`: cd the shell there, now or once it's idle.
    func follow(_ url: URL) {
        let target = realPath(url)
        guard target != syncedPath else { pendingFollow = nil; return }
        if shellIsIdle {
            syncedPath = target
            pendingFollow = nil
            view.process.send(data: ArraySlice(Array(shellCDCommand(to: url, home: AppModel.shared.home).utf8)))
        } else {
            pendingFollow = url   // don't type into a running program
        }
    }

    /// Types `command` and Return at the prompt (now, or once the shell is idle).
    func run(_ command: String) {
        if shellIsIdle {
            pendingCommand = nil
            view.process.send(data: ArraySlice(Array(("\u{15}" + command + "\r").utf8)))
        } else {
            pendingCommand = command
        }
    }

    private func poll() {
        guard let process = view.process, process.running else { return }
        if let command = pendingCommand, shellIsIdle { run(command); return }
        if let url = pendingFollow { follow(url); return }
        guard shellIsIdle, let cwd = processWorkingDirectory(pid: process.shellPid), cwd != syncedPath else { return }
        syncedPath = cwd
        onDirectoryChange?(URL(fileURLWithPath: cwd, isDirectory: true))
    }

    // MARK: LocalProcessTerminalViewDelegate

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor in
            self.timer?.invalidate()
            self.onExit?()
        }
    }
}
