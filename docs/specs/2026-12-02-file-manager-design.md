# Harbor — a Finder-style file manager for macOS

*Design doc, 2026-12-02. "Harbor" is a working name (builder's call; easy to change).*

## Intent

A native macOS file manager that looks and feels as modern as Finder but fixes the things the user runs into every day:

1. **Split view** — two folders side by side instead of juggling two Finder windows.
2. **Tabs** — several tabs, in each pane.
3. **Paths** — seeing, copying and typing a path should be effortless.
4. **New File** — create files straight from the file manager (Finder can only make folders).
5. **Pinned folders** — a nicer, more organised way to keep important folders one click away.

It's a personal tool the user will install and use daily on their own Mac (macOS 26), alongside Finder — not a product for distribution.

## Goals (v1)

- Feels native: real file icons, standard sidebar, light/dark mode, Quick Look, drag and drop with other apps.
- Opening a folder is as fast as Finder, including folders with ~10,000 items.
- The five features above, done well.
- Everyday file operations so the user doesn't have to bounce back to Finder for basics (listed below).
- Remembers tabs, split layout and pins between launches.

## Non-goals (v1)

- Search (users keep Spotlight / Finder search), Finder tags, iCloud download status, network/SMB browsing, archives, themes/custom colour schemes, plugins, App Store distribution, being the system's default file browser, column view, gallery view.

## Anti-goals (failure even if it "works")

- **Losing data.** Delete always means Move to Trash; never permanent delete. Copy/move never silently overwrites — always ask on name conflicts.
- Feeling like a web page or a cross-platform toolkit.
- Being noticeably slower than Finder to open a folder or launch.

## Constraints

- Swift + SwiftUI, dropping to AppKit where SwiftUI falls short (file list performance, drag and drop, Quick Look, editing the path field).
- The Mac has Swift 6.3 Command Line Tools but **no Xcode**. Build with Swift Package Manager (`swift build`) plus a small script that wraps the binary into a `Harbor.app` bundle (Info.plist, icon) and signs it. No Xcode project.
- **Signing (user decision):** create a local self-signed code-signing certificate ("Harbor Local Signing") in the user's login Keychain once, and have the build script sign every build with it. This keeps the app's identity stable across rebuilds so macOS privacy permissions (Desktop/Documents/Downloads, Full Disk Access) are granted once and stick. The certificate is local only; the README explains how to remove it.
- **Targets macOS 26 only** (the user's Mac; nothing older can be tested here), so the UI can use the current Finder look (Liquid Glass toolbar/sidebar) and newest APIs without fallbacks. *(Builder-check call.)* Not sandboxed (personal tool, needs to browse anywhere). Folders macOS protects (Desktop, Documents, Downloads) trigger the normal one-time permission prompts; Full Disk Access is optional and explained in the README.

## Approaches considered

| Approach | Trade-off | Decision |
|---|---|---|
| **Swift + SwiftUI/AppKit** | Native look, icons, Quick Look and drag-drop for free; compiled and fast; works with what's installed. | **Chosen.** User initially suggested Rust "or whatever is good", then agreed to Swift. |
| Rust + Tauri (web UI) | Fast core, but UI is a web view; Finder-like feel and Quick Look/drag-out are hard; needs Rust installed. | Rejected — works against "looks like Finder". |
| Pure Rust GUI (iced/egui) | Fast, but non-native look; sidebar/icons/menus rebuilt by hand. | Rejected — most work, least Finder-like. |

Speed in a file manager is bound by disk and OS calls, not language, so Swift gives up nothing to Rust here.

## The design

### Window layout

```
┌ Sidebar ─────┬─ [Projects ×] [Downloads ×] + ─┬─ [Desktop ×] + ──────┐
│ ★ Work       │ ‹ › ~/Documents/Projects   ⧉   │ ‹ › ~/Desktop   ⧉    │
│   Projects   │  Name           Modified  Size │  Name       Modified │
│   Invoices   │  📁 app          Today     —   │  📄 notes.md  Today  │
│ ★ Personal   │  📁 website      Mon       —   │  🖼 shot.png  Mon    │
│   Photos     │  📄 todo.md      Mon     2 KB  │                      │
│ Locations    │                                │                      │
│   Macintosh… │                                │                      │
└──────────────┴────────────────────────────────┴──────────────────────┘
  Toolbar: back/forward · view mode (list/grid) · New File ▾ · New Folder · split toggle
```

- One window type. Multiple windows allowed (⌘N), each independent.
- **Sidebar** on the left (collapsible), then one or two **panes**.

### Split view

- Toggle with toolbar button or ⌘\. Splits left/right; draggable divider.
- Each pane is fully independent: own tabs, own path bar, own history, own view mode.
- One pane is **active** (subtle highlight on its path bar); click or Tab-key switches. Toolbar actions and the sidebar act on the active pane.
- Drag files from one pane to the other to move (same volume) or copy (different volume), with ⌥ to force copy — same rules as Finder.
- Keyboard: F5 copies selection to the other pane, F6 moves it (with confirmation sheet showing destination).
- Closing the split keeps the active pane's tabs; the other pane's tabs are discarded.

### Tabs

- Each pane has its own tab bar (shown even with one tab, so "+" is always reachable).
- ⌘T new tab (opens the current folder), ⌘W close tab (closing the last tab of the second pane closes the split; last tab of a single pane closes the window), ⌃Tab / ⌃⇧Tab cycle, ⌘1…9 are **not** used for tabs (reserved for pins, below).
- ⌘-click a folder or a pin opens it in a new tab. Tabs reorder by drag; dragging a tab between panes is a nice-to-have (builder's call).
- Tab title = folder name; hover shows full path.

### Path bar

- Shows the current folder as clickable breadcrumbs (`~ › Documents › Projects`). Clicking a crumb jumps there; right-clicking a crumb lists its subfolders.
- **Click empty space in the bar or press ⌘L** → turns into an editable text field with the full path selected. User can type or paste a path; `~` expands; Tab autocompletes folder names; Enter goes there; Esc cancels. Pasting a path to a *file* opens its folder and selects the file. Invalid path → field shakes and stays open.
- **Copy button (⧉)** at the right end copies the current folder's full path.
- **Copy path of files:** right-click → "Copy Path" (and "Copy Path as ~/…"), and ⌥⌘C. Multiple selected files → one path per line.
- Paths are copied as plain POSIX paths, spaces not escaped (builder may add a "Copy as Shell-Quoted" variant).

### New File

- Toolbar button **New File ▾**, the right-click menu on empty space, and ⌥⌘N (default type).
- Built-in types: Plain Text (`.txt`), Markdown (`.md`), Empty file (no extension), plus whatever is in the user's **templates folder** (`~/Library/Application Support/Harbor/Templates/`). Any file placed there shows up in the menu by its name and is copied when chosen — so the user can add e.g. a `.py` or `.html` starter. Menu has "Open Templates Folder…".
- The new file is created in the active pane's current folder, selected, and put straight into rename mode with the base name selected (`untitled.md` → `untitled` selected). Name clashes get `untitled 2.md`, etc.
- Default type for ⌥⌘N: Plain Text (changeable in Settings).

### Pinned folders (sidebar)

- Sidebar sections, top to bottom: **user pin groups**, then **Locations** (mounted volumes, automatic, not editable). No Recents section in v1.
- **Pin a folder:** drag it to the sidebar, right-click → "Pin to Sidebar", or ⌘D on a selected folder (current folder if nothing is selected).
- **Groups:** user-created, named, collapsible, reorderable (e.g. "Work", "Personal"). Pins drag between groups and reorder within them. First launch seeds one group "Favorites" with Home, Desktop, Documents, Downloads.
- **Per pin:** custom display name (defaults to folder name), icon (pick from a small set of SF Symbols) and colour (pick from ~8 system colours). Set via right-click → "Edit Pin…" popover.
- **Jump keys:** the first nine pins in sidebar order get ⌘1…⌘9, shown faintly next to the pin.
- If a pinned folder disappears (renamed/moved/unmounted), the pin shows greyed out with a "Locate…" option. Pins are stored as bookmark data so renames/moves are followed when possible.

### File list

- Two views per tab: **List** (Name, Date Modified, Size, Kind; sortable columns; folders can expand with disclosure triangles — builder's call, nice-to-have) and **Icons** (grid, size slider). ⌘1/⌘2 are taken by pins, so view mode switches via toolbar and ⌃⌘1 / ⌃⌘2.
- Real Finder icons and thumbnails (NSWorkspace / QuickLookThumbnailing).
- Hidden files hidden by default; ⇧⌘. toggles per window.
- The listing updates live when the folder changes on disk (FSEvents/dispatch source).
- Large folders must stay responsive: load metadata off the main thread, show names immediately, fill icons/sizes in as they arrive. Backed by NSTableView/NSCollectionView rather than pure SwiftUI lists.

### Everyday file operations (needed so the user isn't forced back to Finder)

- Open (double-click, ⌘O or ⌘↓; Enter renames, like Finder), Open With…, Reveal in Finder.
- Rename (Enter or click-pause-click), New Folder (⇧⌘N), Move to Trash (⌘⌫), Duplicate (⌘D is taken by Pin → Duplicate is ⇧⌘D).
- Copy / Cut-style move / Paste (⌘C, ⌘V, ⌥⌘V moves), drag and drop within the app and to/from other apps.
- Quick Look with Space.
- Get Info (⌘I) can simply open Finder's Get Info panel or show a small inspector — builder's call.
- Undo (⌘Z) for rename, move, and trash. Long copies/moves show progress with cancel.
- Name conflicts on copy/move: sheet with Replace / Keep Both / Skip (+ "Apply to all"); for folder-onto-folder conflicts also **Merge** (recurse, asking again per conflicting file). **Replace moves the existing item to the Trash first, then copies/moves the new one in**, so nothing is ever destroyed and Replace is undoable. *(Builder-check call, in line with the no-data-loss anti-goal.)*

### Persistence

- On quit, save per window: split on/off, divider position, each pane's tabs (paths) and active tab, view modes, sort order. Restore on launch.
- Pins, groups, and settings saved to `~/Library/Application Support/Harbor/` (JSON, plus bookmark data for pins).

### Settings (small, v1)

- Default New File type · show hidden files by default · open new windows in split view or not · default view mode.

## Left to the builder

- Internal architecture, file/module layout, how SwiftUI and AppKit are mixed.
- App icon (something simple), exact SF Symbol set for pins, exact visual styling within "looks like modern Finder".
- Tests: unit tests for path parsing/completion, New File naming, pin storage, conflict handling; manual checklist for UI.
- Items marked "builder's call" above.
