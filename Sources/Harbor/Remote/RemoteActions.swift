import AppKit
import HarborCore

/// Server actions: logging in, downloading, Update from Server, opening server files.
/// Nothing here writes to a server.
@MainActor
enum RemoteActions {
    static var client: RemoteClient { AppModel.shared.remote }

    // MARK: Log in

    /// Runs ssh in the pane's terminal so the user can answer a password or 2FA prompt
    /// themselves. Once the shared connection is up, the pane lists again.
    static func logIn(host: String, in window: WindowModel, tab: TabModel) {
        Task {
            let args = await client.loginArguments(host: host)
            window.runInTerminal(args.map(shellQuote).joined(separator: " "))
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(1))
                if await client.isConnected(host: host) {
                    tab.reload()
                    window.focusToken += 1
                    return
                }
            }
        }
    }

    // MARK: Download

    /// Downloads server items into a local folder. Name clashes ask like local copies;
    /// Replace sends the local item to the Trash first; Merge on a folder runs Update.
    static func download(_ locations: [RemoteLocation], to folder: URL, in window: WindowModel) {
        guard !locations.isEmpty, !folder.isRemote else { NSSound.beep(); return }
        let progress = OperationProgress(title: "Downloading")
        progress.total = locations.count
        let resolver = AlertConflictResolver(window: window)
        let task = Task {
            defer { if window.progress === progress { window.progress = nil } }
            guard await client.rsync != nil else { show(.noLocalRsync, in: window); return }
            window.progress = progress
            var steps: [UndoStep] = []
            var created: [URL] = []
            var merges: [(URL, RemoteLocation)] = []
            var fileChoice: ConflictChoice?
            var folderChoice: ConflictChoice?
            do {
                for (index, location) in locations.enumerated() {
                    try Task.checkCancellation()
                    let isDirectory = try await knownIsDirectory(location, in: window)
                    var target = folder.appendingPathComponent(location.name)
                    var trashed: (original: URL, trashedAt: URL)?
                    if exists(target) {
                        let bothDirs = isDirectory && isRealDirectory(target)
                        var choice = bothDirs ? folderChoice : fileChoice
                        if choice == nil {
                            guard let answer = await resolver.resolve(Conflict(source: location.url, existing: target,
                                                                               bothDirectories: bothDirs)) else { break }
                            choice = answer.choice
                            if answer.applyToAll { if bothDirs { folderChoice = answer.choice } else { fileChoice = answer.choice } }
                        }
                        switch choice! {
                        case .skip:
                            continue
                        case .merge where bothDirs:
                            merges.append((target, location))
                            continue
                        case .keepBoth, .merge:
                            let name = location.name as NSString
                            let ext = isDirectory ? "" : name.pathExtension
                            let base = ext.isEmpty ? location.name : name.deletingPathExtension
                            target = folder.appendingPathComponent(uniqueName(base: base, ext: ext, in: folder))
                        case .replace:
                            let record = try await AppModel.shared.operations.trash([target])
                            if case .trashed(let original, let at)? = record.steps.first { trashed = (original, at) }
                        }
                    }
                    progress.completed = index
                    progress.currentName = location.name
                    progress.bytes = 0
                    do {
                        try await client.download(location, isDirectory: isDirectory, to: target) { p in
                            Task { @MainActor in
                                progress.bytes = p.bytes
                                progress.percent = p.percent
                                if let name = p.currentName { progress.currentName = name }
                            }
                        }
                    } catch {
                        // Finished files are under their real names: remember them so Update fetches the rest.
                        if isDirectory, exists(target), let records = try? DownloadRecords.standard() {
                            try? records.save(DownloadRecord(id: UUID(), source: location,
                                                             files: DownloadRecords.stamps(in: target)), for: target)
                        }
                        if let trashed {
                            if exists(target) {
                                // Partly downloaded: keep it undoable, keep the old one in the Trash.
                                steps.append(.trashed(original: trashed.original, trashedAt: trashed.trashedAt))
                                steps.append(.created(target))
                            } else {
                                try? FileManager.default.moveItem(at: trashed.trashedAt, to: trashed.original)
                            }
                        } else if exists(target) {
                            steps.append(.created(target))
                        }
                        throw error
                    }
                    if let trashed { steps.append(.trashed(original: trashed.original, trashedAt: trashed.trashedAt)) }
                    steps.append(.created(target))
                    created.append(target)
                    if isDirectory, let records = try? DownloadRecords.standard() {
                        try? records.save(DownloadRecord(id: UUID(), source: location,
                                                         files: DownloadRecords.stamps(in: target)), for: target)
                    }
                    progress.completed = index + 1
                }
            } catch {
                FileActions.register(OperationRecord(steps: steps), name: "Download", in: window)
                window.reloadVisibleTabs()
                if let remote = error as? RemoteError, remote != .cancelled { show(remote, in: window) }
                else if !(error is CancellationError), !(error is RemoteError) { FileActions.show(error, in: window) }
                return
            }
            FileActions.register(OperationRecord(steps: steps), name: "Download", in: window)
            for pane in window.state.panes {
                let m = window.tabModel(pane.activeTabID)
                if m.loadedURL?.standardizedFileURL == folder.standardizedFileURL {
                    m.pendingSelection = created
                    m.reload()
                }
            }
            if window.progress === progress { window.progress = nil }
            for (local, source) in merges { await updateFromServer(local, source: source, in: window) }
        }
        progress.cancelAction = { task.cancel() }
    }

    /// F5 / right-click target: the other pane's folder, after the usual confirmation.
    static func downloadTo(in window: WindowModel) {
        let items = window.activeTabModel.selectedItems.compactMap { RemoteLocation(url: $0.url) }
        guard !items.isEmpty else { NSSound.beep(); return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Download"
        panel.message = "Choose where to download \(items.count == 1 ? "“\(items[0].name)”" : "\(items.count) items")."
        guard let w = window.controller?.window else { return }
        panel.beginSheetModal(for: w) { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { download(items, to: url, in: window) }
        }
    }

    // MARK: Update from Server

    /// The source a local folder was downloaded from, if Harbor remembers one.
    static func source(of folder: URL) -> RemoteLocation? {
        guard !folder.isRemote, let records = try? DownloadRecords.standard() else { return nil }
        return records.record(for: folder)?.source
    }

    /// Shows what would change, and fetches only when the user clicks Update.
    /// `source` is given for a Merge into a folder Harbor may not know yet.
    static func updateFromServer(_ folder: URL, source: RemoteLocation? = nil, in window: WindowModel) async {
        guard let records = try? DownloadRecords.standard() else { return }
        var record = records.record(for: folder)
        if let source, record?.source != source {
            // Never downloaded here from this source: treat every differing file as edited here.
            record = DownloadRecord(id: record?.id ?? UUID(), source: source, files: [:])
        }
        guard let record else { NSSound.beep(); return }
        guard await client.rsync != nil else { show(.noLocalRsync, in: window); return }
        let sheet = UpdatePreviewSheet.present(folder: folder, source: record.source, in: window)
        let preview: UpdatePreview
        do {
            preview = try await client.previewUpdate(folder: folder, record: record)
        } catch {
            sheet?.close()
            if error != .cancelled { show(error, in: window) }
            return
        }
        guard let sheet, await sheet.ask(preview) else { return }
        let progress = OperationProgress(title: "Updating")
        progress.total = preview.new.count + preview.changed.count + preview.editedHere.count
        progress.currentName = folder.lastPathComponent
        window.progress = progress
        let task = Task { () -> (UpdateSummary, DownloadRecord)? in
            do {
                return try await client.update(folder: folder, record: record, preview: preview) { p in
                    Task { @MainActor in
                        progress.bytes = p.bytes
                        progress.percent = p.percent
                        if let name = p.currentName { progress.currentName = name }
                    }
                }
            } catch {
                if let e = error as? RemoteError, e != .cancelled { show(e, in: window) }
                return nil
            }
        }
        progress.cancelAction = { task.cancel() }
        let result = await task.value
        if window.progress === progress { window.progress = nil }
        window.reloadVisibleTabs()
        guard let (summary, newRecord) = result else { return }
        try? records.save(newRecord, for: folder)
        if summary.cancelled { return }
        let alert = NSAlert()
        alert.messageText = "Updated “\(folder.lastPathComponent)”"
        alert.informativeText = summary.text + (summary.errors.isEmpty ? "" : "\n\n" + summary.errors.prefix(5).joined(separator: "\n"))
        if let w = window.controller?.window { alert.beginSheetModal(for: w, completionHandler: nil) } else { alert.runModal() }
    }

    // MARK: Open and Quick Look

    private static var toldAboutCopies = false

    /// Downloads server files to Harbor's cache and opens them in their apps.
    static func openFiles(_ items: [FileItem], in window: WindowModel) {
        let files = items.filter { !$0.isDirectory }.compactMap { RemoteLocation(url: $0.url) }
        guard !files.isEmpty else { return }
        Task {
            guard let local = await cache(files, in: window) else { return }
            for url in local { NSWorkspace.shared.open(url) }
            if !toldAboutCopies {
                toldAboutCopies = true
                let alert = NSAlert()
                alert.messageText = "This is a copy on your Mac."
                alert.informativeText = "Changes you make are not sent back to the server."
                if let w = window.controller?.window { alert.beginSheetModal(for: w, completionHandler: nil) }
            }
        }
    }

    /// Local cache copies for `files`, with progress for big ones. nil if it failed or was cancelled.
    static func cache(_ files: [RemoteLocation], in window: WindowModel) async -> [URL]? {
        guard await client.rsync != nil else { show(.noLocalRsync, in: window); return nil }
        let progress = OperationProgress(title: "Getting")
        progress.total = files.count
        let showTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { window.progress = progress }
        }
        let task = Task { () -> [URL]? in
            var out: [URL] = []
            for (i, file) in files.enumerated() {
                progress.currentName = file.name
                do {
                    out.append(try await client.cacheCopy(file) { p in
                        Task { @MainActor in progress.bytes = p.bytes; progress.percent = p.percent }
                    })
                } catch {
                    if let e = error as? RemoteError, e != .cancelled { show(e, in: window) }
                    return nil
                }
                progress.completed = i + 1
            }
            return out
        }
        progress.cancelAction = { task.cancel() }
        let result = await task.value
        showTask.cancel()
        if window.progress === progress { window.progress = nil }
        return result
    }

    // MARK: Helpers

    static func show(_ error: RemoteError, in window: WindowModel) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Harbor couldn't get that from the server."
        alert.informativeText = error.message
        if let w = window.controller?.window { alert.beginSheetModal(for: w, completionHandler: nil) } else { alert.runModal() }
    }

    /// Folder or file? Taken from any open listing, else asked from the server.
    static func knownIsDirectory(_ location: RemoteLocation, in window: WindowModel) async throws -> Bool {
        for controller in AppModel.shared.controllers {
            if let item = controller.model.knownItem(location.url) { return item.isDirectory }
        }
        return try await client.isDirectory(location)
    }

    static func exists(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }

    static func isRealDirectory(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
    }
}
