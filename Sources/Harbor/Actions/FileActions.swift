import AppKit
import HarborCore

/// Everyday file actions, wired to the core engine and the window's undo manager.
@MainActor
enum FileActions {
    static var ops: FileOperations { AppModel.shared.operations }

    // MARK: Clipboard

    static func copyPaths(_ urls: [URL], format: PathFormat) {
        let text = formatPaths(urls, as: format, home: AppModel.shared.home)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func writeToPasteboard(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL]? {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    }

    /// Dropped items: local files, or server items dragged out of a server pane (downloaded).
    static func droppedURLs(from pasteboard: NSPasteboard) -> [URL]? {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.filter { $0.isFileURL || $0.isRemote }
        return urls?.isEmpty == false ? urls : nil
    }

    static var pasteboardHasFiles: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    static func paste(into folder: URL, mode: TransferMode, in window: WindowModel) {
        guard let urls = fileURLs(from: .general), !urls.isEmpty else { NSSound.beep(); return }
        transfer(urls, to: folder, mode: mode, in: window)
    }

    // MARK: Undo

    static func register(_ record: OperationRecord, name: String, in window: WindowModel) {
        guard !record.isEmpty else { return }
        register(pending: Task { record }, name: name, in: window)
    }

    /// Registers an undo for a record that may still be being produced.
    ///
    /// NSUndoManager only puts an action on the redo stack if it is registered
    /// *while* the undo runs, so the inverse is registered right away, holding
    /// the task that will produce its record. Tasks chain, so undo/redo steps
    /// run in order even when the user presses ⌘Z quickly.
    private static func register(pending: Task<OperationRecord, Error>, name: String, in window: WindowModel) {
        guard let undo = window.controller?.window?.undoManager else { return }
        undo.registerUndo(withTarget: window) { window in
            let next = Task { @MainActor () throws -> OperationRecord in
                let record = try await pending.value
                do {
                    return try await ops.undo(record)
                } catch {
                    show(error, in: window)
                    throw error
                }
            }
            register(pending: next, name: name, in: window)
            Task { @MainActor in _ = try? await next.value; window.reloadVisibleTabs() }
        }
        undo.setActionName(name)
    }

    /// Registers whatever part of a failed operation was done, then shows the error.
    static func fail(_ error: Error, name: String, in window: WindowModel) {
        if let partial = error as? PartialOperationError {
            register(partial.completed, name: name, in: window)
        }
        show(error, in: window)
    }

    static func show(_ error: Error, in window: WindowModel) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The operation couldn't be completed."
        alert.informativeText = (error as? FileOpError)?.message ?? (error as? PartialOperationError)?.message ?? error.localizedDescription
        if let w = window.controller?.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
    }

    // MARK: Create

    static func newFile(_ template: FileTemplate, in window: WindowModel) {
        let tab = window.activeTabModel
        let folder = window.activeTab.url
        do {
            let url = try AppModel.shared.templates.createFile(from: template, in: folder)
            register(FileOperations.recordCreation(url), name: "New File", in: window)
            tab.pendingSelection = [url]
            tab.pendingRename = url
            tab.reload()
        } catch {
            show(error, in: window)
        }
    }

    static func newFolder(in window: WindowModel) {
        let tab = window.activeTabModel
        let folder = window.activeTab.url
        Task {
            do {
                let (url, record) = try await ops.createFolder(in: folder)
                register(record, name: "New Folder", in: window)
                tab.pendingSelection = [url]
                tab.pendingRename = url
                tab.reload()
            } catch {
                show(error, in: window)
            }
        }
    }

    // MARK: Modify

    static func rename(_ url: URL, to name: String, in window: WindowModel, tab: TabModel) {
        Task {
            do {
                let (newURL, record) = try await ops.rename(url, to: name)
                register(record, name: "Rename", in: window)
                IconCache.invalidate(url)
                tab.pendingSelection = [newURL]
                tab.reload()
            } catch {
                show(error, in: window)
                tab.renamingURL = url    // let them try again
            }
        }
    }

    static func duplicate(_ urls: [URL], in window: WindowModel) {
        guard !urls.isEmpty else { NSSound.beep(); return }
        let tab = window.activeTabModel
        Task {
            do {
                let (created, record) = try await ops.duplicate(urls)
                register(record, name: "Duplicate", in: window)
                tab.pendingSelection = created
                tab.reload()
            } catch {
                fail(error, name: "Duplicate", in: window)
                tab.reload()
            }
        }
    }

    static func trash(_ urls: [URL], in window: WindowModel) {
        guard !urls.isEmpty else { NSSound.beep(); return }
        Task {
            do {
                let record = try await ops.trash(urls)
                register(record, name: "Move to Trash", in: window)
            } catch {
                fail(error, name: "Move to Trash", in: window)
            }
        }
    }

    // MARK: Copy / move

    static func transfer(_ urls: [URL], to folder: URL, mode: TransferMode, in window: WindowModel) {
        guard !urls.isEmpty else { return }
        guard !folder.isRemote, !folder.isVirtualPane else { NSSound.beep(); return }   // nothing is written to servers; a tag is no folder
        if urls.contains(where: \.isRemote) {
            let remote = urls.compactMap(RemoteLocation.init(url:))
            RemoteActions.download(remote, to: folder, in: window)
            return
        }
        let progress = OperationProgress(title: mode == .copy ? "Copying" : "Moving")
        progress.total = urls.count
        let resolver = AlertConflictResolver(window: window)
        let flag = progress.cancelFlag
        let showTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { window.progress = progress }
        }
        Task {
            defer {
                showTask.cancel()
                if window.progress === progress { window.progress = nil }
            }
            do {
                // Own engine instance: a long copy must not hold up rename, trash or undo.
                let record = try await FileOperations().transfer(urls, to: folder, mode: mode, resolver: resolver,
                                                    progress: { p in
                                                        Task { @MainActor in
                                                            progress.completed = p.completedItems
                                                            progress.currentName = p.currentName
                                                        }
                                                    },
                                                    isCancelled: { flag.isCancelled })
                register(record, name: mode == .copy ? "Copy" : "Move", in: window)
                let created = record.steps.compactMap { step -> URL? in
                    switch step {
                    case .created(let u): return u
                    case .moved(_, let to): return to
                    default: return nil
                    }
                }
                for pane in window.state.panes {
                    let m = window.tabModel(pane.activeTabID)
                    if m.loadedURL?.standardizedFileURL == folder.standardizedFileURL {
                        m.pendingSelection = created
                        m.reload()
                    }
                }
            } catch {
                fail(error, name: mode == .copy ? "Copy" : "Move", in: window)
                window.reloadVisibleTabs()
            }
        }
    }

    static func transferToOtherPane(mode: TransferMode, in window: WindowModel) {
        let urls = window.activeTabModel.selectedURLs
        guard let destination = window.otherPaneFolder, !urls.isEmpty else { NSSound.beep(); return }
        let alert = NSAlert()
        let count = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) items"
        let folderName = FileManager.default.displayName(atPath: destination.path)
        guard !destination.isRemote, !destination.isVirtualPane else { NSSound.beep(); return }   // nothing is written to servers; a tag is no folder
        let verb = urls.contains(where: \.isRemote) ? "Download" : (mode == .copy ? "Copy" : "Move")
        alert.messageText = "\(verb) \(count) to “\(folderName)”?"
        alert.informativeText = destination.path
        alert.addButton(withTitle: verb)
        alert.addButton(withTitle: "Cancel")
        guard let w = window.controller?.window else { return }
        alert.beginSheetModal(for: w) { response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { transfer(urls, to: destination, mode: mode, in: window) }
        }
    }
}

/// Asks about name clashes with a sheet: Replace / Keep Both / Skip / (Merge) / Stop.
final class AlertConflictResolver: ConflictResolver, @unchecked Sendable {
    weak var window: WindowModel?

    @MainActor init(window: WindowModel) { self.window = window }

    func resolve(_ conflict: Conflict) async -> (choice: ConflictChoice, applyToAll: Bool)? {
        await MainActor.run { () -> NSAlert in
            let alert = NSAlert()
            alert.alertStyle = .warning
            let name = conflict.existing.lastPathComponent
            let folder = FileManager.default.displayName(atPath: conflict.existing.deletingLastPathComponent().path)
            alert.messageText = "An item named “\(name)” already exists in “\(folder)”."
            alert.informativeText = conflict.bothDirectories
                ? "Merge combines both folders, asking about any files with the same name. Replace moves the existing folder to the Trash."
                : "Replace moves the existing item to the Trash, so you can get it back."
            alert.addButton(withTitle: "Keep Both")
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Skip")
            if conflict.bothDirectories { alert.addButton(withTitle: "Merge") }
            alert.addButton(withTitle: "Stop")
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Apply to all"
            return alert
        }.run(in: window, bothDirectories: conflict.bothDirectories)
    }
}

extension NSAlert {
    @MainActor
    func run(in window: WindowModel?, bothDirectories: Bool) async -> (choice: ConflictChoice, applyToAll: Bool)? {
        let response: NSApplication.ModalResponse
        if let w = window?.controller?.window {
            response = await withCheckedContinuation { c in beginSheetModal(for: w) { c.resume(returning: $0) } }
        } else {
            response = runModal()
        }
        let all = suppressionButton?.state == .on
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let choices: [ConflictChoice?] = bothDirectories ? [.keepBoth, .replace, .skip, .merge, nil] : [.keepBoth, .replace, .skip, nil]
        guard choices.indices.contains(index), let choice = choices[index] else { return nil }
        return (choice, all)
    }
}
