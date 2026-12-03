# Harbor

Harbor is the file manager I use on my Mac. It works like Finder and adds a few things I
wanted for daily use. It's a work in progress and I've only tested it on macOS 26.

![Harbor with two panes: a list view of a Projects folder and an icon view of a Design folder](docs/images/harbor.png)

## Features

- Split view with up to four panes, each with its own tabs. One pane by default.
- A path bar you can click to type or paste a path (⌘L). Tab completes folder names.
- Copy paths as plain paths, `~/…` paths or shell-quoted paths.
- New File from the toolbar or the right-click menu, with your own templates.
- Pinned folders in named groups, with custom icons and colours. ⌘1 to ⌘9 open the first nine.
- A terminal inside the window. F4 opens a shell below the folder view. It starts in the
  folder you're looking at and follows you when you navigate, and a `cd` in the terminal
  moves the view along.
- Return opens, ⇧Return (or F2) renames. In Finder, Return starts renaming and opening needs ⌘↓.
- A filter bar. ⌘I narrows down the current folder while you type. Finder's search field
  starts a search, by default across the whole Mac.
- Servers over SSH. Open a folder on a server in a pane and pull results down with F5 or
  by dragging. Update from Server later fetches only new and changed files. Harbor only
  reads from servers and never changes anything there.
- Finder tags. Colored dots next to names, right-click › Tags, ⌃1 to ⌃7 for the seven
  colors, folders tinted in their tag color, and a Tags section in the sidebar that lists
  every file with a tag (via Spotlight).
  Harbor uses the same tags as Finder, so they show up in both.
- Git. Inside a repository the path bar shows the branch (with ↑/↓ for commits not yet
  pushed or pulled), and names are colored like in code editors: changed orange, new
  green, conflicts red, ignored dimmed. Folders take the color of what's inside. Click the
  branch to switch branches, create one, fetch, pull or push. Pull only fast-forwards and
  git refuses a switch that would lose changes, so nothing gets merged or overwritten
  behind your back. Git never asks for a password here: if it needs a login, run the
  command once in the terminal (F4).
- A sidebar like Finder's: Recents (documents you opened in the last 30 days, via
  Spotlight), Favorites with Applications, iCloud Drive, and iCloud Photos.
- iCloud Photos shows your Photos library in a pane, iCloud photos included. Double-click
  opens a copy; right-click exports copies to Downloads, the other pane or any folder, or
  copies them for pasting; you can also drag photos out. Harbor asks for access to Photos
  once and never changes the library.

Harbor is written in Swift (AppKit and SwiftUI) and builds with Swift Package Manager.
You don't need Xcode.

### How it treats your files

Delete moves items to the Trash. Replace moves the old item to the Trash before copying
the new one in. ⌘Z undoes rename, move, copy, trash and new file. Expect bugs anyway and
keep backups.

## Install from the disk image

1. Download `Harbor-<version>.dmg` from the Releases page, open it, and drag Harbor onto
   **Applications**.
2. Harbor isn't notarized by Apple, so the first launch is blocked. Open
   **System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to
   the Harbor message. You can also right-click Harbor in Applications and choose Open.

## Build it yourself

Needs macOS 26 and Swift 6.2 or later (the Command Line Tools are enough).

```bash
scripts/make-signing-cert.sh   # once: creates a private "Harbor Local Signing" certificate
scripts/build-app.sh           # builds and signs build/Harbor.app
open build/Harbor.app
scripts/make-dmg.sh            # optional: builds build/Harbor-<version>.dmg
```

The local certificate gives every build the same identity, so macOS remembers Harbor's
folder permissions across rebuilds. If `build-app.sh` warns that it signed **ad-hoc**, run
`scripts/finish-signing-setup.sh` once yourself in Terminal (it asks for your Mac password)
and rebuild.

Run the tests with `scripts/test.sh` (plain `swift test` can't find the test library
without Xcode).

## Status and known limits

- Cancel stops a copy between items. It can't stop a single large folder half-way.
- Progress counts items, not bytes.
- Arrow keys in the icon view estimate the row width.
- No search, tags, column or gallery view, network browsing or archives yet.

## Using it

- **Terminal:** F4 shows the active pane's shell and puts the cursor in it. Press F4 again to
  hide it. The shell keeps running while hidden, and each pane has its own. Drag the line
  above it to change its height. When you navigate, Harbor types a `cd` into the shell, but
  only while the shell sits at its prompt. It never types into a running program.
- **Function keys:** on most Mac keyboards F2, F4, F5 and F6 need the fn key, unless you
  turn on "Use F1, F2, etc. keys as standard function keys" in System Settings › Keyboard.
- **Filter:** ⌘I opens the filter bar. Every word you type must appear in the name, and
  case and accents don't matter. ↓ or Return moves to the list. Esc clears and closes it.

- **Split view (optional):** windows start with one pane. ⌘\ or the toolbar button splits
  in two and back. Up to four panes: the split icon in a pane's tab bar (or ⌥⌘\) adds one to
  its right, the ⊠ icon (or ⇧⌘\) closes it, and dividers can be dragged. Tab / ⇧Tab move between
  panes. F5 copies the selection to the next pane, F6 moves it (the menus name the target
  folder). Drag between panes works too (⌥ forces copy).
- **Paths:** click empty space in the path bar or press ⌘L, then type or paste a path
  (`~`, relative paths and Tab completion work). The ⧉ button copies the folder's path;
  right-click a file for Copy Path, Copy Path as ~/…, or Copy as Shell-Quoted Path.
- **New File:** toolbar New File menu, right-click empty space, or ⌥⌘N for the default type
  (you can change it in Settings). The new file goes straight into rename.
- **Panes:** the pane you're working in shows its path bar normally; the others are dimmed.
- **Pins:** drag a folder to the sidebar, right-click → Pin to Sidebar, or ⌘D. Right-click a
  pin to rename it or change its icon and colour. The first nine pins open with ⌘1…⌘9.
  For a new group, right-click the sidebar or choose File › New Sidebar Group.
- **Safety:** delete always moves to the Trash. Replace on a name conflict moves the old item
  to the Trash first. ⌘Z undoes rename, move, copy, trash and new file.

### Servers

Harbor uses your own `ssh` setup: `~/.ssh/config`, your keys and ssh-agent. Add servers to
the sidebar yourself with the + next to Servers (it suggests the hosts in `~/.ssh/config`), or
right-click in a server folder and choose Add to Servers. You can also press ⌘K (or ⌘L) and
type `host:/path` or `host:~/path`.

- **Browsing** is read-only. You can't rename, delete or create anything on a server, and
  you can't copy files onto one. A server folder doesn't update by itself: press ⌘R.
- **Downloading** needs rsync 3 on your Mac (`brew install rsync`); macOS's own rsync is too
  old. The server needs rsync too. F5, dragging into a local pane, or right-click ›
  Download To… copy files and whole folders. Partly downloaded files wait in a hidden
  `.harbor-partial` folder and the next download picks up where it stopped.
- **Update from Server…** (⇧⌘U, or right-click a downloaded folder) first shows what would
  change: new files, files changed on the server, files you edited here, and files that
  changed on the server in the last minute. Nothing is copied until you click Update.
  Files you edited here stay as they are, and the server's version is saved next to them
  as `name (server).ext`. Files deleted on the server stay on your Mac. Nothing syncs on
  its own.
- **Passwords:** Harbor never asks for or stores one. If a server needs a password or a
  2FA code, the pane shows Log In in Terminal. You type it in the F4 terminal, and Harbor
  reuses that connection for ten minutes.
- **Quick Look and opening** a server file downloads a copy to `~/Library/Caches/Harbor`.
  Changes to that copy are not sent back.

### Templates

Any file you put in `~/Library/Application Support/Harbor/Templates/` shows up under
New File by its name, and choosing it copies that file. Settings › Open Templates Folder…
opens it.

### Shortcuts

| Action | Keys |
|---|---|
| Split view on/off | ⌘\ |
| Add pane / close pane | ⌥⌘\ / ⇧⌘\ |
| New tab / close tab | ⌘T / ⌘W |
| Next / previous tab | ⌃Tab / ⌃⇧Tab |
| Next / previous pane | Tab / ⇧Tab |
| Edit path | ⌘L |
| Connect to server | ⌘K |
| Refresh | ⌘R |
| Update from server | ⇧⌘U |
| Filter this folder | ⌘I |
| Terminal | F4 |
| Copy path of selection | ⌥⌘C |
| New file (default type) / new folder | ⌥⌘N / ⇧⌘N |
| Pin folder / duplicate | ⌘D / ⇧⌘D |
| Open pin 1…9 | ⌘1…⌘9 |
| List / icon view | ⌃⌘1 / ⌃⌘2 |
| Show hidden files | ⇧⌘. |
| Copy (or download) / move to next pane | F5 / F6 |
| Move to Trash | ⌘⌫ |
| Open / enclosing folder | Return, ⌘O or ⌘↓ / ⌘↑ |
| Back / forward | ⌘[ / ⌘] |
| Open | Return |
| Rename | ⇧Return or F2 |
| Tag Red, Orange, Yellow, Green, Blue, Purple, Gray | ⌃1…⌃7 |
| Quick Look / Get Info | Space / ⌥⌘I |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Copy / paste / paste as move | ⌘C / ⌘V / ⌥⌘V |

## Permissions

macOS asks once before Harbor can open Desktop, Documents and Downloads. To browse
protected places such as `~/Library/Mail`, give Harbor Full Disk Access:
System Settings › Privacy & Security › Full Disk Access › **+** › Harbor.

## Your data

Pins, settings and open windows are saved in `~/Library/Application Support/Harbor/`.

## Removing the certificate

Keychain Access › login › My Certificates › "Harbor Local Signing" › Delete.

## License

MIT. See [LICENSE](LICENSE).
