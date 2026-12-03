import AppKit
import HarborCore
import Observation

/// Live contents of one tab's folder: listing, selection, errors, inline rename.
@MainActor @Observable
final class TabModel {
    let id: UUID
    @ObservationIgnored weak var window: WindowModel?

    private(set) var loadedURL: URL?
    private(set) var rawItems: [FileItem] = []
    /// What the file views show: the sorted listing, narrowed by `filterText`.
    private(set) var items: [FileItem] = []
    @ObservationIgnored private var sortedItems: [FileItem] = []
    /// ⌘I filter bar: shown while true; `filterText` narrows `items`.
    var isFiltering = false
    var filterText = "" {
        didSet { if filterText != oldValue { items = filterItems(sortedItems, matching: filterText) } }
    }
    /// Bumped to put keyboard focus in the filter field.
    var filterFocusToken = 0
    private(set) var error: ListingError?
    /// Why a server folder couldn't be listed.
    private(set) var remoteError: RemoteError?
    @ObservationIgnored private var lastRemoteLoad: Date?
    var isRemote: Bool { loadedURL?.isRemote == true }
    /// Showing a sidebar tag's Spotlight results, not a folder.
    var isSearchResults: Bool { loadedURL?.isSearchResults == true }
    private(set) var isLoading = false
    /// Branch and file statuses when the folder is inside a Git repository (read-only).
    private(set) var git: GitSnapshot?
    @ObservationIgnored private var gitTask: Task<Void, Never>?
    var selection: Set<URL> = []
    /// Item whose name is being edited inline.
    var renamingURL: URL?
    /// Select this item once it appears in the listing (after New File, paste…).
    @ObservationIgnored var pendingSelection: [URL] = []
    @ObservationIgnored var pendingRename: URL?

    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var reloadScheduled = false
    @ObservationIgnored private var sort = HarborCore.SortOrder()
    @ObservationIgnored private var showHidden = false

    init(id: UUID, window: WindowModel) {
        self.id = id
        self.window = window
    }

    var selectedItems: [FileItem] { items.filter { selection.contains($0.url) } }
    var selectedURLs: [URL] { selectedItems.map(\.url) }

    /// Loads `url` if it differs from what's shown, or if forced.
    func load(_ url: URL, showHidden: Bool, sort: HarborCore.SortOrder, force: Bool = false) {
        let changedFolder = loadedURL?.standardizedFileURL != url.standardizedFileURL
        let changedHidden = showHidden != self.showHidden
        let changedSort = sort != self.sort
        self.sort = sort
        self.showHidden = showHidden
        guard force || changedFolder || changedHidden || loadedURL == nil else {
            // Window state changes for many reasons (divider drags, other panes);
            // only re-sort when the sort itself changed.
            if changedSort { setSorted(sortItems(rawItems, by: sort)) }
            return
        }
        if changedFolder {
            git = nil
            gitTask?.cancel()
            error = nil
            remoteError = nil
            selection = []
            renamingURL = nil
            rawItems = []
            setSorted([])
            filterText = ""
            isFiltering = false
            restartWatcherIfVisible(url)
        }
        loadedURL = url
        isLoading = true
        loadTask?.cancel()
        if url.isRemote { loadRemote(url, showHidden: showHidden); return }
        if url.isSearchResults { loadSpotlight(url); return }
        if url.isPhotoLibrary { isLoading = false; return }   // PhotoGridView shows the library itself
        loadTask = Task { [weak self] in
            do {
                let listed = try await DirectoryLister().list(url, showHidden: showHidden)
                guard let self, !Task.isCancelled, self.loadedURL == url else { return }
                self.apply(listed)
                self.refreshGit(url)
            } catch {
                guard let self, !Task.isCancelled, self.loadedURL == url else { return }
                self.isLoading = false
                self.rawItems = []
                self.setSorted([])
                let listingError = (error as? ListingError) ?? .other(error.localizedDescription)
                if listingError == .notFound || listingError == .notADirectory {
                    // The folder vanished: go to the closest folder that still exists.
                    self.window?.navigate(tab: self.id, to: nearestExistingAncestor(of: url))
                } else {
                    self.error = listingError
                }
            }
        }
    }

    /// Lists a server folder. Cancelling (navigating away) stops the ssh process.
    private func loadRemote(_ url: URL, showHidden: Bool) {
        guard let location = RemoteLocation(url: url) else { return }
        loadTask = Task { [weak self] in
            do {
                let (resolved, listed) = try await AppModel.shared.remote.list(location, showHidden: showHidden)
                guard let self, !Task.isCancelled, self.loadedURL == url else { return }
                self.lastRemoteLoad = Date()
                if resolved != location {
                    // A server's "~" became its real path: show that, without a history entry.
                    self.loadedURL = resolved.url
                    self.window?.updateTab(self.id) { $0.replaceURL(resolved.url) }
                }
                self.apply(listed)
            } catch {
                guard let self, !Task.isCancelled, self.loadedURL == url else { return }
                self.isLoading = false
                self.rawItems = []
                self.setSorted([])
                self.remoteError = (error as? RemoteError) ?? .failed(error.localizedDescription)
            }
        }
    }

    /// Recents or every file with a tag, from Spotlight. Re-run when the tab comes back or tags change.
    private func loadSpotlight(_ url: URL) {
        guard let search = SpotlightPane(url: url) else { return }
        loadTask = Task { [weak self] in
            do {
                let found = try await search.search()
                guard let self, !Task.isCancelled, self.loadedURL == url else { return }
                self.apply(found)
            } catch {
                guard let self, !Task.isCancelled, self.loadedURL == url else { return }
                self.isLoading = false
                self.error = (error as? ListingError) ?? .other(error.localizedDescription)
            }
        }
    }

    /// Re-reads `git status` after each listing (and so after every change the watcher sees).
    private func refreshGit(_ url: URL) {
        gitTask?.cancel()
        gitTask = Task { [weak self] in
            let snapshot = await GitSnapshot.read(for: url)
            guard let self, !Task.isCancelled, self.loadedURL == url, self.git != snapshot else { return }
            self.git = snapshot
        }
    }

    func gitStatus(_ item: FileItem) -> GitFileStatus? {
        git?.status(of: item.url, isDirectory: item.isDirectory)
    }

    private func apply(_ listed: [FileItem]) {
        error = nil
        remoteError = nil
        isLoading = false
        rawItems = listed
        setSorted(sortItems(listed, by: sort))
        // Keep the selection, mapped onto the listing's own URLs (folder URLs may
        // differ only by a trailing slash).
        let wanted = Set(selection.map(\.standardizedFileURL.path))
        selection = Set(listed.filter { wanted.contains($0.url.standardizedFileURL.path) }.map(\.url))
        if !pendingSelection.isEmpty {
            let wanted = Set(pendingSelection.map(\.standardizedFileURL.path))
            let found = listed.filter { wanted.contains($0.url.standardizedFileURL.path) }.map(\.url)
            if !found.isEmpty {
                selection = Set(found)
                pendingSelection = []
            }
        }
        if let rename = pendingRename, let match = listed.first(where: { $0.url.standardizedFileURL.path == rename.standardizedFileURL.path }) {
            renamingURL = match.url
            pendingRename = nil
        }
    }

    private func setSorted(_ sorted: [FileItem]) {
        sortedItems = sorted
        items = filterItems(sorted, matching: filterText)
    }

    /// Number of items in the folder before filtering (for the status bar).
    var totalCount: Int { sortedItems.count }

    func showFilter() {
        isFiltering = true
        filterFocusToken += 1
    }

    func hideFilter() {
        filterText = ""
        isFiltering = false
        window?.focusToken += 1
    }

    func reload() {
        guard let url = loadedURL else { return }
        load(url, showHidden: showHidden, sort: sort, force: true)
    }

    /// Watch the folder only while this tab is on screen.
    var isVisible = false {
        didSet {
            guard isVisible != oldValue else { return }
            guard isVisible, let url = loadedURL else { stopWatching(); return }
            // Servers can't be watched: re-list when the tab comes back after a while.
            if url.isSearchResults { reload(); return }
            if url.isRemote {
                if remoteError != nil || Date().timeIntervalSince(lastRemoteLoad ?? .distantPast) > 60 { reload() }
                return
            }
            restartWatcherIfVisible(url)
            reload()
        }
    }

    private func restartWatcherIfVisible(_ url: URL) {
        stopWatching()
        guard isVisible, !url.isRemote, !url.isVirtualPane else { return }
        let w = DirectoryWatcher(url: url) { [weak self] in
            Task { @MainActor in self?.scheduleReload() }
        }
        w.start()
        watcher = w
    }

    private func stopWatching() {
        watcher?.stop()
        watcher = nil
    }

    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            reloadScheduled = false
            reload()
        }
    }

    func close() {
        loadTask?.cancel()
        stopWatching()
    }
}
