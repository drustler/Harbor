# Harbor File Manager Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A native macOS 26 file manager ("Harbor") with split panes, per-pane tabs, an editable/copyable path bar, New File from templates, and grouped, customizable pinned folders.

**Architecture:** A Swift package with two targets. `HarborCore` is a UI-free library holding all logic that can be unit-tested (path parsing, naming, pins, window/tab state, directory listing, the copy/move/trash engine with undo records). `Harbor` is an executable using an **AppKit app lifecycle** (`main.swift` + `NSApplicationDelegate`, one `NSWindowController` per window, native `NSToolbar`) that hosts SwiftUI views; the file list and grid are `NSTableView` / `NSCollectionView` wrapped in `NSViewRepresentable` for performance and drag-and-drop. AppKit lifecycle (not SwiftUI `WindowGroup`) is chosen so window restore, F5/F6/Tab key handling, and the toolbar are fully under our control.

**Tech Stack:** Swift 6.3 (Command Line Tools, no Xcode), SwiftPM (`swift-tools-version: 6.2`), SwiftUI + AppKit, QuickLookUI, QuickLookThumbnailing, CoreServices FSEvents, Swift Testing.

**Spec:** `docs/specs/2026-12-02-file-manager-design.md`

## Global Constraints

- Platform: `.macOS(.v26)` only; no availability fallbacks.
- No Xcode: build with `swift build`; tests run only through `scripts/test.sh` (it adds the Command Line Tools `Testing.framework` search/rpath flags — plain `swift test` fails with "no such module 'Testing'").
- App bundle: `build/Harbor.app`, bundle id `com.local.harbor`, not sandboxed, signed with the local identity **"Harbor Local Signing"** (never ad-hoc once Task 2 is done).
- Support folder: `~/Library/Application Support/Harbor/` containing `Templates/`, `pins.json`, `session.json`, `settings.json`.
- Delete always = Move to Trash. No code path calls `FileManager.removeItem` on user files (grep check in Task 15). Undoing a copy/create trashes the item.
- Copy/move never overwrites silently; "Replace" trashes the existing item first.
- Copied paths are plain POSIX paths, one per line, no escaping (variants: `~/…` and shell-quoted).
- New untitled names: `untitled.<ext>`, then `untitled 2.<ext>`, `untitled 3.<ext>`…; folders `untitled folder`, `untitled folder 2`; duplicates `name copy.ext`, `name copy 2.ext`.
- Shortcuts (fixed): ⌘\ split · ⌘T/⌘W tabs · ⌃Tab/⌃⇧Tab cycle tabs · Tab switch pane · ⌘L edit path · ⌥⌘C copy path · ⌥⌘N new file (default type) · ⇧⌘N new folder · ⌘D pin · ⇧⌘D duplicate · ⌘1…⌘9 pins · ⌃⌘1 list / ⌃⌘2 icons · ⇧⌘. hidden files · F5 copy to other pane · F6 move to other pane · ⌘⌫ trash · ⌘O/⌘↓ open · ⌘↑ parent · ⌘[ / ⌘] back/forward · Space Quick Look · ⌘I Get Info · ⌘Z/⇧⌘Z undo/redo · ⌘C/⌘V copy/paste, ⌥⌘V move.
- Must open a 10,000-item folder without blocking the main thread.

## Review Focus

1. **Odd file names** (spaces, emoji, decomposed Unicode `é`, leading dot, 255-byte names, `:` in names, `/` typed in rename) — rename/new-file must reject `/`, empty, `.`/`..`, >255 UTF-8 bytes, and otherwise work; path copy must output them unaltered. *Test: Task 4 `validatesNames`, Task 8 `renameWithUnicodeAndColon`.*
2. **The open folder disappears** (deleted, renamed elsewhere, drive ejected) — the tab moves to the nearest existing ancestor instead of showing a stale list or crashing; same on session restore. *Test: Task 6 `nearestExistingAncestor…`, Task 7 `listingMissingFolderThrowsNotFound`.*
3. **Folders without permission** (`~/Library/Mail`, another user's home) — show a "Harbor can't read this folder" message with a Full Disk Access hint, never an empty list. *Test: Task 7 `listingUnreadableFolderThrowsPermissionDenied`.*
4. **Copying/moving onto itself** — into its own subfolder → refused with `destinationInsideSource`; copy into its current folder → behaves like Duplicate; move into its current folder → no-op. *Test: Task 8 `refusesCopyIntoOwnSubfolder`, `copyIntoSameFolderDuplicates`, `moveIntoSameFolderIsNoop`.*
5. **Symlinks** (valid and broken) — listed with an arrow badge; broken ones listed, not crashing; copy copies the link, not the target. *Test: Task 7 `listsBrokenSymlink`, Task 8 `copiesSymlinkAsLink`.*

---

## File Structure

```
Package.swift
scripts/test.sh                  # swift test with CLT Testing.framework flags
scripts/make-signing-cert.sh     # one-time: create "Harbor Local Signing" in login keychain
scripts/build-app.sh             # swift build -c release → build/Harbor.app → codesign
Resources/Info.plist, Resources/AppIcon.icns
README.md
Sources/HarborCore/
  AppPaths.swift                 # support folder locations
  Paths/PathInput.swift          # expand/resolve/complete typed paths
  Paths/PathFormatting.swift     # copy-path strings, breadcrumbs, nearest ancestor
  Files/FileNaming.swift         # name validation, unique names
  Files/Templates.swift          # New File templates
  Pins/PinModels.swift, Pins/PinStore.swift
  Workspace/TabState.swift, Workspace/WindowState.swift, Workspace/SessionStore.swift, Workspace/AppSettings.swift
  Listing/FileItem.swift, Listing/DirectoryLister.swift, Listing/DirectoryWatcher.swift
  Operations/FileOperations.swift, Operations/OperationRecord.swift, Operations/Trasher.swift
Sources/Harbor/
  main.swift, AppDelegate.swift, AppModel.swift, MainMenu.swift
  Window/MainWindowController.swift, Window/WindowModel.swift, Window/MainWindowView.swift, Window/Toolbar.swift
  Pane/PaneView.swift, Pane/TabBarView.swift, Pane/TabModel.swift
  PathBar/PathBarView.swift, PathBar/PathField.swift
  FileList/FileTableView.swift, FileList/FileGridView.swift, FileList/IconCache.swift, FileList/ContextMenus.swift
  Sidebar/SidebarView.swift, Sidebar/EditPinPopover.swift
  Actions/FileActions.swift, Actions/ConflictSheet.swift, Actions/ProgressView.swift, Actions/QuickLook.swift
  Settings/SettingsView.swift
Tests/HarborCoreTests/           # one test file per core source file
```

---

### Task 1: Package scaffold and test runner

**Files:**
- Create: `Package.swift`, `scripts/test.sh`, `Sources/HarborCore/AppPaths.swift`, `Sources/Harbor/main.swift`, `Sources/Harbor/AppDelegate.swift`, `Tests/HarborCoreTests/AppPathsTests.swift`, `.gitignore` (`.build/`, `build/`)

**Interfaces:**
- Produces: `public enum AppPaths { static func supportFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL /* creates if missing */; static func templates(...) throws -> URL; static func pinsFile(...) throws -> URL; static func sessionFile(...) throws -> URL; static func settingsFile(...) throws -> URL }`

- [ ] **Step 1:** `git init`, add `.gitignore`. `Package.swift`: tools 6.2, platforms `.macOS(.v26)`, targets `HarborCore` (library), `Harbor` (executable, depends on HarborCore), `HarborCoreTests`.
- [ ] **Step 2:** `scripts/test.sh` runs:
```bash
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
swift test -Xswiftc -F -Xswiftc $F -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L "$@"
```
- [ ] **Step 3: Failing test** `supportFolderIsCreatedUnderHome`: with a temp dir as `home`, `try AppPaths.supportFolder(home:)` == `home/Library/Application Support/Harbor` and exists; `templates` ends with `Harbor/Templates` and exists; `pinsFile` ends with `Harbor/pins.json`.
- [ ] **Step 4:** `scripts/test.sh` → FAIL (AppPaths undefined). Implement. → PASS.
- [ ] **Step 5:** `main.swift` starts `NSApplication` with `AppDelegate` that opens one empty 1000×650 window titled "Harbor". `swift build` succeeds; `swift run Harbor` shows the window.
- [ ] **Step 6: Commit** `chore: scaffold Harbor package and test runner`

### Task 2: App bundle and stable signing

**Files:**
- Create: `scripts/make-signing-cert.sh`, `scripts/build-app.sh`, `Resources/Info.plist`, `Resources/AppIcon.icns` (simple generated icon), `README.md`

- [ ] **Step 1:** `make-signing-cert.sh`: if `security find-certificate -c "Harbor Local Signing"` already succeeds, exit 0. Otherwise use `/usr/bin/openssl` (not the conda one on PATH) to make a 10-year self-signed RSA-2048 cert with `keyUsage=critical,digitalSignature` and `extendedKeyUsage=critical,codeSigning`, CN "Harbor Local Signing"; bundle as `.p12`; `security import … -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign`; then `security add-trusted-cert -p codeSign -k login.keychain-db cert.pem` (this shows one macOS password prompt — the user types it; tell them before running). Delete temp key files.
- [ ] **Step 2:** Run it. Verify: `security find-identity -p codesigning -v` lists `"Harbor Local Signing"`.
- [ ] **Step 3:** `build-app.sh`: `swift build -c release`; assemble `build/Harbor.app/Contents/{MacOS/Harbor, Info.plist, Resources/AppIcon.icns}`; `codesign --force --sign "Harbor Local Signing" --options runtime build/Harbor.app`. Info.plist: `CFBundleIdentifier com.local.harbor`, `CFBundleName Harbor`, `CFBundleExecutable Harbor`, `LSMinimumSystemVersion 26.0`, `CFBundleIconFile AppIcon`, `NSPrincipalClass NSApplication`, usage strings for Desktop/Documents/Downloads/removable/network folders.
- [ ] **Step 4: Verify identity is stable:** build twice; `codesign -d -r- build/Harbor.app` both times prints a designated requirement containing `certificate leaf = H"…"` (same hash) and **not** `cdhash`. `open build/Harbor.app` shows the window.
- [ ] **Step 5:** README: build/run commands, Full Disk Access (System Settings › Privacy & Security › Full Disk Access › add Harbor), how to remove the certificate (Keychain Access › login › "Harbor Local Signing" › Delete).
- [ ] **Step 6: Commit** `build: app bundle script with local code-signing identity`

### Task 3: Typed paths — expand, resolve, complete

**Files:** Create `Sources/HarborCore/Paths/PathInput.swift`, Test `Tests/HarborCoreTests/PathInputTests.swift`

**Interfaces:**
- Produces:
  - `public enum PathResolution: Equatable { case directory(URL), file(URL), invalid }`
  - `public struct PathInput { init(home: URL, fileManager: FileManager = .default); func expand(_ text: String, relativeTo base: URL) -> URL; func resolve(_ text: String, relativeTo base: URL) -> PathResolution; func completions(for text: String, relativeTo base: URL, showHidden: Bool) -> [String] }`

- [ ] **Step 1: Failing tests** (temp dir as home, containing `Documents/Projects/`, `Documents/Photos/`, `Documents/.secret/`, `Documents/notes.md`, `My Folder/`):
  - `expandsTilde`: `expand("~", …)` == home; `expand("~/Documents", …)` == home/Documents.
  - `expandsRelativeToBase`: `expand("Projects", relativeTo: home/Documents)` == home/Documents/Projects; `"../My Folder"` from Documents == home/My Folder (standardized).
  - `trimsWhitespaceQuotesAndEscapes`: `"  '~/My Folder'  "`, `"\"~/My Folder\""`, `"~/My\\ Folder"` all expand to home/My Folder; `"file:///…/My%20Folder"` too.
  - `resolvesKinds`: `"~/Documents"` → `.directory`, `"~/Documents/notes.md"` → `.file`, `"~/nope"` → `.invalid`, `""` → `.invalid`.
  - `completesFolderNames`: `completions(for: "~/Documents/P", …, showHidden: false)` == `["~/Documents/Photos/", "~/Documents/Projects/"]` (directories only, case-insensitive prefix, sorted with `localizedStandardCompare`, keeps the user's `~` form); `"~/Documents/."` with `showHidden: false` == `[]`, with `true` == `["~/Documents/.secret/"]`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5: Commit** `feat(core): path expansion, resolution and completion`

### Task 4: Path formatting, breadcrumbs, names, templates

**Files:** Create `Sources/HarborCore/Paths/PathFormatting.swift`, `Sources/HarborCore/Files/FileNaming.swift`, `Sources/HarborCore/Files/Templates.swift`; Tests `PathFormattingTests.swift`, `FileNamingTests.swift`, `TemplatesTests.swift`

**Interfaces:**
- Produces:
  - `public enum PathFormat { case absolute, tilde, shellQuoted }`
  - `public func formatPaths(_ urls: [URL], as format: PathFormat, home: URL) -> String`
  - `public struct Breadcrumb: Equatable { let title: String; let url: URL }` and `public func breadcrumbs(for url: URL, home: URL) -> [Breadcrumb]`
  - `public func nearestExistingAncestor(of url: URL, fileManager: FileManager = .default) -> URL`
  - `public enum FileNameProblem: Equatable { case empty, containsSlash, reserved, tooLong }` and `public func validateFileName(_ name: String) -> FileNameProblem?`
  - `public func uniqueName(base: String, ext: String, in folder: URL, fileManager: FileManager = .default) -> String`
  - `public func duplicateName(for name: String, in folder: URL, fileManager: FileManager = .default) -> String`
  - `public struct FileTemplate: Equatable, Identifiable { let id: String; let displayName: String; let fileExtension: String; let sourceURL: URL? }` with built-ins `FileTemplate.plainText` (id `"plain-text"`, "Plain Text", `txt`), `.markdown` (`"markdown"`, "Markdown", `md`), `.empty` (`"empty"`, "Empty File", `""`)
  - `public struct TemplateLibrary { init(folder: URL); func templates() -> [FileTemplate] /* built-ins, then folder files sorted, hidden files skipped; id "user:<filename>", displayName = filename without extension */; func createFile(from: FileTemplate, in folder: URL) throws -> URL }`

- [ ] **Step 1: Failing tests:**
  - `formatsPaths`: two URLs `/Users/x/My Folder/a.txt`, `/tmp/b` with home `/Users/x`: `.absolute` == `"/Users/x/My Folder/a.txt\n/tmp/b"`; `.tilde` == `"~/My Folder/a.txt\n/tmp/b"`; `.shellQuoted` == `"'/Users/x/My Folder/a.txt'\n'/tmp/b'"`; a name containing `'` is quoted as `'it'\''s'`.
  - `breadcrumbsUnderHome`: `/Users/x/Documents/Projects` → titles `["~", "Documents", "Projects"]`; outside home `/Applications` → first title is the boot volume's localized name, then `"Applications"`.
  - `nearestExistingAncestorWalksUp`: `tmp/a/b/c` where only `tmp/a` exists → `tmp/a`; an existing path returns itself.
  - `validatesNames`: `""`, `"   "` → `.empty`; `"a/b"` → `.containsSlash`; `"."`, `".."` → `.reserved`; 256 × `"a"` → `.tooLong`; 85 × `"é"` (170 bytes) → nil; `"report: final"`, `".env"`, `"🙂 notes"` → nil.
  - `uniqueNames`: empty folder → `"untitled.md"`; with `untitled.md` → `"untitled 2.md"`; with also `untitled 2.md` → `"untitled 3.md"`; `ext: ""` → `"untitled"`, `"untitled 2"`.
  - `duplicateNames`: `"report.pdf"` → `"report copy.pdf"`, then `"report copy 2.pdf"`; folder `"app"` → `"app copy"`.
  - `templatesListBuiltinsThenUserFiles`: folder with `starter.py`, `.DS_Store`, `page.html` → ids `["plain-text","markdown","empty","user:page.html","user:starter.py"]`.
  - `createsFromTemplate`: `.markdown` into empty dir → file `untitled.md`, 0 bytes; user `starter.py` with contents `"print()"` → `untitled.py` with the same contents; second call → `untitled 2.py`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5: Commit** `feat(core): path formatting, naming rules and file templates`

### Task 5: Pins and pin groups

**Files:** Create `Sources/HarborCore/Pins/PinModels.swift`, `Sources/HarborCore/Pins/PinStore.swift`; Test `PinStoreTests.swift`

**Interfaces:**
- Produces:
  - `public enum PinColor: String, Codable, CaseIterable { case blue, purple, pink, red, orange, yellow, green, gray }`
  - `public enum PinSymbols { static let all = ["folder","star","briefcase","house","desktopcomputer","doc","arrow.down.circle","photo","music.note","film","hammer","book","cloud","tray"] }`
  - `public struct Pin: Codable, Identifiable, Equatable { let id: UUID; var displayName: String; var symbol: String; var color: PinColor; var bookmark: Data; var lastKnownPath: String }`
  - `public struct PinGroup: Codable, Identifiable, Equatable { let id: UUID; var name: String; var isCollapsed: Bool; var pins: [Pin] }`
  - `public enum PinResolution: Equatable { case available(URL), missing }`
  - `@MainActor @Observable public final class PinStore { init(fileURL: URL, home: URL); private(set) var groups: [PinGroup]; func save() throws; func addGroup(name: String) -> UUID; func renameGroup(_ id: UUID, to: String); func removeGroup(_ id: UUID); func moveGroups(from: IndexSet, to: Int); func setCollapsed(_ id: UUID, _ collapsed: Bool); @discardableResult func pin(_ url: URL, toGroup: UUID? = nil, at index: Int? = nil) throws -> Pin; func unpin(_ id: UUID); func movePin(_ id: UUID, toGroup: UUID, at index: Int); func updatePin(_ id: UUID, displayName: String?, symbol: String?, color: PinColor?); func resolve(_ pin: Pin) -> PinResolution; func relocate(_ id: UUID, to url: URL) throws; var shortcutPins: [Pin] { get } }`

Bookmarks are regular (non-security-scoped) `URL.bookmarkData()`; resolving a stale bookmark refreshes `bookmark` and `lastKnownPath` and saves. `pin(_:toGroup: nil)` uses the first group (creating "Favorites" if none). Pinning a path that's already pinned returns the existing pin unchanged. Loading a missing or corrupt `pins.json` seeds defaults (corrupt file is renamed to `pins.json.bak` first — never lose it).

- [ ] **Step 1: Failing tests** (temp home and temp `pins.json`):
  - `seedsFavorites`: new store → one group `"Favorites"` with displayNames `["Home","Desktop","Documents","Downloads"]`, symbols `["house","desktopcomputer","doc","arrow.down.circle"]`, colors all `.blue`.
  - `persistsAcrossReload`: add group "Work", pin `home/Projects` into it, rename pin "Code", color `.orange`, save; new `PinStore` on same file has identical `groups`.
  - `pinningTwiceReturnsExisting`: pin same URL twice → same `id`, count unchanged.
  - `followsRenamedFolder`: pin `home/Old`, rename on disk to `home/New`; `resolve` → `.available(home/New)`, `lastKnownPath` updated.
  - `missingFolderResolvesMissing`: pin, then delete folder → `.missing`; `relocate(id, to: other)` → `.available(other)`.
  - `shortcutPinsAreFirstNineInOrder`: 2 groups with 6 + 5 pins → `shortcutPins.count == 9`, order = group order then pin order, includes collapsed groups.
  - `corruptFileIsBackedUp`: write `"{garbage"` to pins.json → store seeds defaults and `pins.json.bak` contains `"{garbage"`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5: Commit** `feat(core): pin groups with bookmark-backed pins`

### Task 6: Tabs, panes, windows, session and settings state

**Files:** Create `Sources/HarborCore/Workspace/{TabState,WindowState,SessionStore,AppSettings}.swift`; Tests `TabStateTests.swift`, `WindowStateTests.swift`, `SessionStoreTests.swift`

**Interfaces:**
- Consumes: `nearestExistingAncestor(of:)` (Task 4).
- Produces:
  - `public enum ViewMode: String, Codable { case list, icons }`; `public enum SortKey: String, Codable { case name, modified, size, kind }`; `public struct SortOrder: Codable, Equatable { var key: SortKey = .name; var ascending = true }`
  - `public struct TabState: Codable, Identifiable, Equatable { let id: UUID; private(set) var url: URL; private(set) var back: [URL]; private(set) var forward: [URL]; var viewMode: ViewMode; var sort: SortOrder; init(url: URL, viewMode: ViewMode = .list); mutating func navigate(to: URL); mutating func goBack() -> Bool; mutating func goForward() -> Bool; var canGoBack: Bool; var canGoForward: Bool; mutating func repairIfMissing(fileManager:) }` — history capped at 50 each.
  - `public struct PaneState: Codable, Equatable { var tabs: [TabState]; var activeTabID: UUID; var activeTab: TabState; mutating func addTab(url: URL, viewMode: ViewMode) -> UUID /* inserted right after active, becomes active */; mutating func closeTab(_ id: UUID) -> Bool /* false if it was the only tab; nothing changes */; mutating func selectTab(offset: Int) /* wraps */; mutating func moveTab(from: Int, to: Int); mutating func updateActiveTab(_ f: (inout TabState) -> Void) }`
  - `public enum CloseTabResult: Equatable { case tabClosed, splitClosed, windowShouldClose }`
  - `public struct WindowState: Codable, Equatable { var panes: [PaneState]; var activePaneIndex: Int; var dividerFraction: Double; var showHidden: Bool; init(url: URL, settings: AppSettings); var isSplit: Bool; mutating func toggleSplit(); mutating func switchPane(); mutating func closeTab(_ id: UUID, inPane: Int) -> CloseTabResult; mutating func setDividerFraction(_ f: Double) /* clamped 0.2...0.8 */ }`
  - `public struct SessionStore { init(fileURL: URL); func load() -> [WindowState] /* repairs missing folders */; func save(_ windows: [WindowState]) throws }`
  - `public struct AppSettings: Codable, Equatable { var defaultNewFileTemplateID = "plain-text"; var showHiddenByDefault = false; var openNewWindowsSplit = false; var defaultViewMode: ViewMode = .list; static func load(from: URL) -> AppSettings; func save(to: URL) throws }`

- [ ] **Step 1: Failing tests:**
  - `navigateBackForward`: A→B→C, back → B (forward [C]), back → A, forward → B; navigate to D clears forward; `goBack()` at start returns false.
  - `addAndCloseTabs`: pane with tab A; `addTab(B)` → tabs [A,B], active B; add C while A active → [A,C,B]; `closeTab` on the only tab → false and unchanged; closing active tab activates its right neighbour (or left if last).
  - `selectTabWraps`: 3 tabs, active last, `selectTab(offset: 1)` → first.
  - `toggleSplitOpensSecondPaneAtActiveFolder`: single pane on `/tmp/x` → after toggle 2 panes, pane 1 has one tab at `/tmp/x`, `activePaneIndex` unchanged; toggle again while pane 1 active → only pane 1's tabs remain, `activePaneIndex == 0`.
  - `closeTabResults`: last tab in pane 1 of split → `.splitClosed`; last tab with no split → `.windowShouldClose`; otherwise `.tabClosed`.
  - `dividerClamped`: set 0.05 → 0.2; 0.95 → 0.8.
  - `sessionRoundTripAndRepair`: two windows (one split with 3 tabs), save, load → equal; then delete one tab's folder `tmp/a/b` on disk → reload puts that tab at `tmp/a`.
  - `settingsDefaultsWhenMissing`: `AppSettings.load(from: missing)` == `AppSettings()`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5: Commit** `feat(core): tab, pane, window and session state`

### Task 7: Directory listing and live watching

**Files:** Create `Sources/HarborCore/Listing/{FileItem,DirectoryLister,DirectoryWatcher}.swift`; Tests `DirectoryListerTests.swift`, `DirectoryWatcherTests.swift`

**Interfaces:**
- Consumes: `SortOrder` (Task 6).
- Produces:
  - `public struct FileItem: Identifiable, Hashable, Sendable { var id: URL { url }; let url: URL; let name: String; let isDirectory: Bool; let isPackage: Bool; let isHidden: Bool; let isSymlink: Bool; let isBrokenSymlink: Bool; let size: Int64?; let modified: Date?; let kind: String }` — `isDirectory` is true for symlinks to folders; packages (`.app`) are `isPackage` and open rather than navigate.
  - `public enum ListingError: Error, Equatable { case notFound, permissionDenied, notADirectory, other(String) }`
  - `public struct DirectoryLister: Sendable { init(); func list(_ url: URL, showHidden: Bool) async throws(ListingError) -> [FileItem] }` — runs off the main actor; uses `contentsOfDirectory(at:includingPropertiesForKeys:)` with all needed keys prefetched.
  - `public func sortItems(_ items: [FileItem], by order: SortOrder) -> [FileItem]` — name uses `localizedStandardCompare`; size treats folders as -1; ties broken by name ascending.
  - `public final class DirectoryWatcher: @unchecked Sendable { init(url: URL, onChange: @escaping @Sendable () -> Void); func start(); func stop() }` — FSEvents stream on the folder, latency 0.1 s, `kFSEventStreamCreateFlagWatchRoot` so removal/rename of the folder itself also fires.

- [ ] **Step 1: Failing tests:**
  - `listsWithMetadata`: dir with `b.txt` (3 bytes), `A/`, `.hidden`, `app.app/` → `showHidden: false` names `{"A","app.app","b.txt"}`; `b.txt.size == 3`; `A.isDirectory`; `app.app.isPackage`; with `showHidden: true` count 4.
  - `listsBrokenSymlink`: symlink `dangling → missing` → present, `isSymlink && isBrokenSymlink`; symlink `link → A/` → `isDirectory`.
  - `listingMissingFolderThrowsNotFound`, `listingFileThrowsNotADirectory`.
  - `listingUnreadableFolderThrowsPermissionDenied`: temp dir chmod `000` → `.permissionDenied` (restore 755 in cleanup).
  - `sortsNaturally`: names `["file10","file2","File1"]` by name asc → `["File1","file2","file10"]`; by size desc puts largest file first and folders last.
  - `lists10kQuickly`: 10,000 empty files; `list` completes in < 1.0 s (release or debug; measure with `ContinuousClock`).
  - `watcherFiresOnCreateAndOnFolderRemoval`: start watcher, create a file → `onChange` within 2 s; remove the watched folder → `onChange` within 2 s (use `confirmation`/async polling).
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5: Commit** `feat(core): async directory listing, sorting and FSEvents watcher`

### Task 8: File operations engine with conflicts and undo

**Files:** Create `Sources/HarborCore/Operations/{FileOperations,OperationRecord,Trasher}.swift`; Test `FileOperationsTests.swift`

**Interfaces:**
- Consumes: `validateFileName`, `uniqueName`, `duplicateName` (Task 4).
- Produces:
  - `public protocol Trasher: Sendable { func trash(_ url: URL) throws -> URL /* returns location in Trash */ }`; `public struct SystemTrasher: Trasher` (uses `FileManager.trashItem(at:resultingItemURL:)`). Tests use a `TestTrasher` that moves into a temp "Trash" dir.
  - `public enum UndoStep: Sendable, Equatable { case created(URL), moved(from: URL, to: URL), trashed(original: URL, trashedAt: URL), renamed(from: URL, to: URL) }`; `public struct OperationRecord: Sendable, Equatable { var steps: [UndoStep]; var isEmpty: Bool }`
  - `public enum TransferMode: Sendable { case copy, move }`; `public func defaultDragMode(sources: [URL], destination: URL) -> TransferMode` (move if same volume via `.volumeIdentifierKey`, else copy)
  - `public enum ConflictChoice: Sendable, Equatable { case replace, keepBoth, skip, merge }`; `public struct Conflict: Sendable, Equatable { let source: URL; let existing: URL; let bothDirectories: Bool }`; `public protocol ConflictResolver: Sendable { func resolve(_ conflict: Conflict) async -> (choice: ConflictChoice, applyToAll: Bool)? /* nil = cancel */ }`
  - `public struct TransferProgress: Sendable { let completedItems: Int; let totalItems: Int; let currentName: String }`
  - `public enum FileOpError: Error, Equatable { case invalidName(FileNameProblem), nameTaken, destinationInsideSource, failed(path: String, reason: String) }`
  - `public actor FileOperations { init(fileManager: FileManager = .default, trasher: Trasher = SystemTrasher()); func transfer(_ sources: [URL], to destination: URL, mode: TransferMode, resolver: ConflictResolver, progress: @escaping @Sendable (TransferProgress) -> Void = { _ in }, isCancelled: @escaping @Sendable () -> Bool = { false }) async throws -> OperationRecord; func trash(_ urls: [URL]) throws -> OperationRecord; func rename(_ url: URL, to newName: String) throws -> (URL, OperationRecord); func duplicate(_ urls: [URL]) throws -> ([URL], OperationRecord); func createFolder(in folder: URL) throws -> (URL, OperationRecord); func undo(_ record: OperationRecord) throws -> OperationRecord /* returns the redo record */ }`

Rules: Replace = trash existing (record `.trashed`), then copy/move. Merge = recurse into both folders, asking per conflicting child; `applyToAll` applies only to conflicts of the same kind (file/file vs folder/folder). Cross-volume move = copy, then trash source. Cancelling (resolver returns nil, or `isCancelled()` becomes true between items) stops before the next item and **returns** the partial record of completed steps, so undo still works; it does not throw. Undo of `.created` trashes; of `.moved` moves back; of `.trashed` moves back from Trash; of `.renamed` renames back; steps undone in reverse order.

- [ ] **Step 1: Failing tests** (temp dirs, `TestTrasher`, scripted `ConflictResolver`):
  - `copiesFilesAndFolders` and `movesFiles`: contents and record steps (`.created` / `.moved`) correct.
  - `replaceTrashesExistingFirst`: dest has `a.txt` "old", copy `a.txt` "new" with `.replace` → dest `a.txt` == "new", Trash contains "old"; `undo` → dest `a.txt` == "old" and the new copy is in Trash.
  - `keepBothRenames`: → `a 2.txt`. `skipLeavesExisting`. `applyToAllAsksOnce`: 3 conflicts, resolver called once.
  - `mergeFolders`: `src/F/{x,y}` into `dst/F/{y,z}`, choose `.merge` then `.keepBoth` for `y` → `dst/F/{x,y,y 2,z}`.
  - `cancelFromResolverStopsAndKeepsPartialRecord`: resolver returns nil on 2nd of 3 items → 1st copied, record has 1 step, undo removes it to Trash.
  - `refusesCopyIntoOwnSubfolder`: copy `A` into `A/sub` → throws `.destinationInsideSource`.
  - `copyIntoSameFolderDuplicates`: copy `r.pdf` into its own folder → `r copy.pdf`, no resolver call. `moveIntoSameFolderIsNoop`: empty record.
  - `copiesSymlinkAsLink`: copied item is a symlink with the same destination.
  - `trashAndUndo`, `duplicateAndUndo` (`r copy.pdf`, undo trashes it), `createFolderNames` (`untitled folder`, `untitled folder 2`).
  - `renameRules`: `"a/b"` → `.invalidName(.containsSlash)`; to an existing name → `.nameTaken`; case-only rename `a.txt`→`A.txt` succeeds; `renameWithUnicodeAndColon`: `"résumé: v2.txt"` succeeds and file exists with that exact name; undo restores.
  - `neverCallsRemoveItem`: (static) covered by Task 15 grep.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5: Commit** `feat(core): copy/move/trash engine with safe replace, merge and undo`

### Task 9: Main window — single pane with tabs and file list

UI tasks have no automated tests (no XCUITest without Xcode). Each ends with a manual check: build with `scripts/build-app.sh`, `open build/Harbor.app`, and verify the listed behaviours (screenshots via computer use are fine).

**Files:** Create `Sources/Harbor/AppModel.swift`, `MainMenu.swift`, `Window/{MainWindowController,WindowModel,MainWindowView,Toolbar}.swift`, `Pane/{PaneView,TabBarView,TabModel}.swift`, `FileList/{FileTableView,IconCache}.swift`

**Interfaces:**
- Consumes: `WindowState`, `PaneState`, `TabState`, `DirectoryLister`, `DirectoryWatcher`, `sortItems`, `nearestExistingAncestor`, `AppSettings`, `AppPaths`.
- Produces:
  - `@MainActor @Observable final class AppModel { static let shared; let pins: PinStore; var settings: AppSettings; let templates: TemplateLibrary; let operations: FileOperations; var windows: [MainWindowController]; func newWindow(state: WindowState?); func saveSession() }`
  - `@MainActor @Observable final class WindowModel { var state: WindowState; func tabModel(for id: UUID) -> TabModel; var activeTabModel: TabModel; func open(_ url: URL, inNewTab: Bool) }`
  - `@MainActor @Observable final class TabModel { let id: UUID; var items: [FileItem]; var error: ListingError?; var selection: Set<URL>; func reload(); func open(_ item: FileItem) /* folder → navigate; package/file → NSWorkspace.open */ }` — one live watcher per *visible* tab only.
  - `FileTableView: NSViewRepresentable` bound to a `TabModel`.
- [ ] **Step 1:** Window: `NSSplitViewController`-style layout via SwiftUI `NavigationSplitView` (sidebar placeholder) + `PaneView`; native unified `NSToolbar` with back/forward, view-mode, (placeholders for New File, New Folder, split toggle).
- [ ] **Step 2:** `TabBarView`: tabs with close buttons, "+", drag to reorder, hover tooltip = full path; ⌘T, ⌘W, ⌃Tab, ⌃⇧Tab wired through `MainMenu`.
- [ ] **Step 3:** `FileTableView` (view-based `NSTableView`): columns Name (icon + name, symlink arrow badge), Date Modified, Size (`ByteCountFormatter`, "—" for folders), Kind; sortable column headers update `TabState.sort`; double-click / ⌘O / ⌘↓ open (⌘-double-click a folder opens it in a new tab); ⌘↑ parent; ⌘[ ⌘] history. Icons from `IconCache` (`NSWorkspace.shared.icon(forFile:)`, cached by path, generated off-main then reloaded per row).
- [ ] **Step 4:** Listing loads asynchronously; error states render a centered message: `.permissionDenied` → "Harbor can't read this folder." + "Open Privacy Settings…" button (`x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`); `.notFound` (or watcher fires and folder is gone) → navigate tab to `nearestExistingAncestor`.
- [ ] **Step 5: Manual check:** open Harbor; browse Home → Documents and back; tabs open/close/reorder; sort by each column; open a 10k-item folder (create one in /tmp) — window stays responsive while loading; delete the open folder in Terminal → tab jumps to its parent; open `~/Library/Mail` without Full Disk Access → message shown.
- [ ] **Step 6: Commit** `feat(ui): main window with tabs and file list`

### Task 10: Split view

**Files:** Modify `Window/MainWindowView.swift`, `Window/WindowModel.swift`, `Window/Toolbar.swift`, `MainMenu.swift`, `FileList/FileTableView.swift`; Create `Actions/FileActions.swift` (transfer entry point)

**Interfaces:**
- Consumes: `WindowState.toggleSplit/switchPane/closeTab/setDividerFraction`, `FileOperations.transfer`, `defaultDragMode`.
- Produces: `@MainActor enum FileActions { static func transfer(_ urls: [URL], to folder: URL, mode: TransferMode, in window: WindowModel) async }` — registers the returned record with the window's `UndoManager` (used by Tasks 12–13).
- [ ] **Step 1:** Two `PaneView`s side by side with a draggable divider bound to `dividerFraction`; active pane's path bar area gets an accent highlight; clicking anywhere in a pane activates it; Tab key (when the file list has focus and the window is split) switches pane.
- [ ] **Step 2:** ⌘\ and toolbar button toggle split; closing the last tab of pane 2 closes the split (`CloseTabResult`).
- [ ] **Step 3:** Drag and drop: rows are `NSPasteboardWriting` file URLs; dropping on the other pane's list (or on a folder row) calls `FileActions.transfer` with `defaultDragMode`, ⌥ forces copy; dragging out to other apps and in from Finder works.
- [ ] **Step 4:** F5 / F6: confirmation alert "Copy 3 items to ‘Desktop’?" / "Move …" → `FileActions.transfer` to the other pane's current folder. No-op beep when not split.
- [ ] **Step 5: Manual check:** split, browse each pane independently, drag a file pane→pane (moves on same disk, copies to a USB/disk image), F5/F6 with confirmation, Tab switches panes, ⌘\ closes keeping the active pane.
- [ ] **Step 6: Commit** `feat(ui): split view with drag, F5/F6 transfer between panes`

### Task 11: Path bar and copy path

**Files:** Create `PathBar/{PathBarView,PathField}.swift`, `FileList/ContextMenus.swift`; Modify `PaneView.swift`, `MainMenu.swift`

**Interfaces:**
- Consumes: `breadcrumbs(for:home:)`, `PathInput.resolve/completions`, `formatPaths`.
- Produces: `ContextMenus.fileMenu(for: [FileItem], in: TabModel) -> NSMenu` and `ContextMenus.backgroundMenu(in: TabModel) -> NSMenu` (extended by Task 12).
- [ ] **Step 1:** Breadcrumbs per pane above the list; click → navigate; right-click a crumb → menu of its subfolders; ⌘-click → new tab.
- [ ] **Step 2:** Click empty bar area or ⌘L → `PathField` (NSTextField subclass) with full path selected. Tab → if one completion, fill it; if several, fill the common prefix and show a completion list. Enter → `resolve`: `.directory` navigate, `.file` navigate to parent and select it, `.invalid` → shake animation, keep editing. Esc → cancel.
- [ ] **Step 3:** Copy button (⧉) at bar end copies the folder path (brief "Copied" tooltip). Context menu on files: "Copy Path", "Copy Path as ~/…", "Copy as Shell-Quoted Path" (multi-select → one per line); ⌥⌘C = Copy Path of selection, or current folder if nothing selected.
- [ ] **Step 4: Manual check:** paste `~/Desktop` and `/Users/<you>/Downloads/somefile.pdf` into ⌘L; Tab completion; invalid path shakes; copy paths of 2 files and paste into TextEdit → 2 lines; names with spaces copy unescaped.
- [ ] **Step 5: Commit** `feat(ui): editable path bar with completion and copy path`

### Task 12: New File and everyday file actions

**Files:** Modify `Actions/FileActions.swift`, `FileList/ContextMenus.swift`, `FileList/FileTableView.swift`, `MainMenu.swift`, `Window/Toolbar.swift`; Create `Actions/{ConflictSheet,ProgressView,QuickLook}.swift`

**Interfaces:**
- Consumes: `TemplateLibrary`, `FileOperations` (all methods), `formatPaths`.
- Produces: `struct SheetConflictResolver: ConflictResolver` (presents `ConflictSheet` on the window: Replace / Keep Both / Skip / [Merge only if `bothDirectories`] / Stop, + "Apply to all"); `FileActions.newFile(template:in:)`, `newFolder`, `rename`, `trash`, `duplicate`, `paste(move:)`, `undo/redo` via window `UndoManager`.
- [ ] **Step 1:** **New File ▾** toolbar menu, background context menu "New File ▸", ⌥⌘N (settings default): creates via `TemplateLibrary.createFile`, selects it, enters inline rename with the base name selected. Menu footer: "Open Templates Folder…".
- [ ] **Step 2:** Inline rename (Enter, or click-pause-click); invalid names show an alert with the `FileNameProblem` reason and stay in edit mode. ⇧⌘N new folder → rename mode. ⌘⌫ trash. ⇧⌘D duplicate.
- [ ] **Step 3:** ⌘C writes file URLs to the pasteboard; ⌘V copies into current folder; ⌥⌘V moves (Edit menu shows "Move Item Here" when ⌥ held). Transfers >0.5 s show `ProgressView` (count, current name, Cancel).
- [ ] **Step 4:** Space toggles Quick Look (`QLPreviewPanel` with the selection, arrow keys move selection). "Open With ▸" (from `NSWorkspace.urlsForApplications(toOpen:)`), "Reveal in Finder", ⌘I shows a small inspector popover (name, kind, size — folder size computed in the background, created, modified, full path with copy button).
- [ ] **Step 5:** Every op registers its `OperationRecord` with the window's `UndoManager` with action names ("Undo Rename", "Undo Move to Trash", "Undo Copy"); ⌘Z / ⇧⌘Z work across all ops.
- [ ] **Step 6: Manual check:** New File each type + a user template; rename to `a/b` refused; trash + undo restores; copy file onto existing name → sheet, Replace → old file in Trash; folder onto folder offers Merge; Quick Look a PDF and image; long copy (a few GB) shows progress and cancels cleanly.
- [ ] **Step 7: Commit** `feat(ui): new file from templates and everyday file actions with undo`

### Task 13: Pinned folders sidebar

**Files:** Create `Sidebar/{SidebarView,EditPinPopover}.swift`; Modify `Window/MainWindowView.swift`, `MainMenu.swift`

**Interfaces:**
- Consumes: `PinStore` (all), `PinSymbols`, `PinColor`, `WindowModel.open(_:inNewTab:)`.
- [ ] **Step 1:** Native source-list sidebar: one collapsible section per `PinGroup` (header context menu: Rename, New Group, Delete Group with confirmation), each pin row shows colored SF Symbol + display name + faint "⌘N" for `shortcutPins`; then **Locations** section listing mounted volumes (`FileManager.mountedVolumeURLs(… , options: .skipHiddenVolumes)`, refreshed on `NSWorkspace.didMount/didUnmount`).
- [ ] **Step 2:** Click pin → open in active pane's tab; ⌘-click → new tab; ⌘1…⌘9 → that pin. Missing pins grey out; clicking shows "Folder not found" with "Locate…" (`NSOpenPanel` → `relocate`) and "Remove Pin".
- [ ] **Step 3:** Pin via drag folder onto sidebar (drop position chooses group/index), context menu "Pin to Sidebar", ⌘D. Drag pins to reorder and between groups; drag groups to reorder.
- [ ] **Step 4:** Right-click pin → "Edit Pin…" popover: name field, symbol grid (`PinSymbols.all`), color swatches (`PinColor`); "Unpin". Changes save immediately.
- [ ] **Step 5: Manual check:** first launch shows Favorites with 4 pins; create "Work" group, drag 3 folders in, recolor/re-icon/rename, ⌘1–⌘9 jump, rename a pinned folder in Finder → pin still works, delete one → greyed + Locate; quit and relaunch → all kept.
- [ ] **Step 6: Commit** `feat(ui): grouped, customizable pinned-folder sidebar`

### Task 14: Icon view, hidden files, settings and session restore

**Files:** Create `FileList/FileGridView.swift`, `Settings/SettingsView.swift`; Modify `AppDelegate.swift`, `AppModel.swift`, `Window/Toolbar.swift`, `MainMenu.swift`

**Interfaces:**
- Consumes: `SessionStore`, `AppSettings`, `ViewMode`, `WindowState.showHidden`.
- [ ] **Step 1:** `FileGridView` (`NSCollectionView`) with thumbnails via `QLThumbnailGenerator` (fallback to `IconCache`), size slider in the view's bottom bar (48–256 pt, saved per tab); same selection/open/drag/context-menu behaviour as the list. ⌃⌘1 / ⌃⌘2 and toolbar segmented control switch.
- [ ] **Step 2:** ⇧⌘. toggles `showHidden` for the window (all tabs reload).
- [ ] **Step 3:** Settings window (⌘,): default New File type (picker over `TemplateLibrary.templates()`), show hidden files by default, open new windows in split view, default view mode.
- [ ] **Step 4:** Save session on quit and every 30 s while running (`SessionStore.save`); on launch restore all windows (frames via `NSWindow.setFrameAutosaveName` per window index); with no session open one window at Home. ⌘N new window.
- [ ] **Step 5: Manual check:** icon view thumbnails for images/PDFs; hidden toggle; change settings and confirm effect; set up 2 windows with splits and tabs, quit, relaunch → identical; delete a restored tab's folder before relaunch → that tab opens its parent.
- [ ] **Step 6: Commit** `feat(ui): icon view, settings and session restore`

### Task 15: Final verification

- [ ] **Step 1:** `scripts/test.sh` → all tests pass.
- [ ] **Step 2:** `grep -rn "removeItem" Sources/` → only hits are on Harbor's own temp/support files (none on user file paths). Any other hit is a bug.
- [ ] **Step 3:** `scripts/build-app.sh` twice; `codesign -d -r- build/Harbor.app` shows the stable `certificate leaf` requirement; grant Desktop access once, rebuild, relaunch → no second prompt.
- [ ] **Step 4:** Walk the Review Focus list (all five) in the running app.
- [ ] **Step 5:** README up to date (build, install by copying `build/Harbor.app` to `/Applications`, shortcuts table, templates folder, Full Disk Access, removing the certificate).
- [ ] **Step 6: Commit** `docs: README and final verification`
