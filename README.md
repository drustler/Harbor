# Harbor

A dual-pane file manager for macOS 26 that works like Finder and adds what I missed for
daily work: split panes, a real path bar, a built-in terminal, SSH servers, and Git.
It's my personal tool and a work in progress.

![Harbor with the sidebar, a Git project in list view and its branch in the path bar](docs/images/harbor.png)

## Install

1. Download `Harbor-<version>.dmg` from [Releases](https://github.com/drustler/Harbor/releases),
   open it and drag Harbor onto **Applications**.
2. Harbor isn't notarized by Apple, so macOS blocks the first launch. Right-click Harbor in
   Applications and choose **Open**, or go to **System Settings › Privacy & Security** and
   click **Open Anyway**.

## Features

**Panes and navigation**
- Up to four panes side by side, each with its own tabs. One pane by default (⌘\ splits).
- A path bar you can click to type or paste a path (⌘L), with Tab completion. Copy paths as
  plain, `~/…` or shell-quoted paths.
- A filter bar (⌘I) that narrows the current folder while you type.
- Return opens, ⇧Return or F2 renames.

**Sidebar**
- Recents, pinned folders in your own groups (⌘1…⌘9 open the first nine), servers,
  iCloud Drive, iCloud Photos, drives and tags.

**Files**
- New File from the toolbar or right-click, with your own templates.
- Finder tags: colored dots, ⌃1…⌃7 for the seven colors, folders tinted in their tag
  color. Harbor and Finder share the same tags.
- Delete moves to the Trash, Replace moves the old item to the Trash first, and ⌘Z undoes
  rename, move, copy, trash and new file.

**Terminal**
- F4 opens a shell below the pane. It starts in the pane's folder and follows you as you
  navigate, and a `cd` in the shell moves the pane.

**Servers over SSH**
- Open folders on your servers in a pane, using your own `~/.ssh/config`, keys and agent.
- Download with F5 or by dragging (rsync, resumable). Update from Server fetches only new
  and changed files and never overwrites your local edits.
- Read-only: Harbor never changes anything on a server and never stores passwords.

**Git**
- Inside a repository the path bar shows the branch, with ↑/↓ for commits to push or pull.
- Names are colored like in a code editor: changed orange, new green, conflicts red,
  ignored dimmed.
- Click the branch to switch branches, create one, fetch, pull (fast-forward only) or push.

**iCloud Photos**
- Your Photos library in a pane, iCloud photos included. Open, export, copy or drag photos
  out. Harbor never changes the library.

## Using it

### Panes and tabs

Windows start with one pane. ⌘\ or the toolbar button splits in two and back. The split
icon in a pane's tab bar (⌥⌘\) adds a pane to its right, ⊠ (⇧⌘\) closes it, and dividers
can be dragged. Tab and ⇧Tab move between panes. F5 copies the selection to the next pane,
F6 moves it, and dragging between panes works too (⌥ forces a copy).

On most Mac keyboards F2, F4, F5 and F6 need the fn key, unless you turn on "Use F1, F2,
etc. keys as standard function keys" in System Settings › Keyboard.

### Sidebar

- **Pins:** drag a folder to the sidebar, right-click › Pin to Sidebar, or ⌘D. Right-click
  a pin to rename it or change its icon and color. For a new group, right-click the
  sidebar or choose File › New Sidebar Group.
- **Recents** lists documents you opened in the last 30 days, and each **tag** lists every
  file with that tag. Both come from Spotlight.
- **iCloud Drive** opens its folder. If iCloud Drive is off, Harbor tells you where to turn
  it on.
- **iCloud Photos** asks for access to your library once.

### Terminal

F4 shows the active pane's shell and puts the cursor in it; F4 again hides it. The shell
keeps running while hidden, and each pane has its own. Harbor types a `cd` into the shell
when you navigate, but only while the shell sits at its prompt, never into a running
program.

### Servers

Add servers with the **+** next to Servers in the sidebar (it suggests the hosts in
`~/.ssh/config`), or right-click a server folder › Add to Servers. ⌘K or ⌘L also takes
`host:/path` and `host:~/path`.

- **Browsing** is read-only. A server folder doesn't update by itself: press ⌘R.
- **Downloading** needs rsync 3 on your Mac (`brew install rsync`) and rsync on the
  server. F5, dragging into a local pane, or right-click › Download To… copy files and
  whole folders. Partly downloaded files wait in a hidden `.harbor-partial` folder, and
  the next download continues where it stopped.
- **Update from Server…** (⇧⌘U, or right-click a downloaded folder) first shows what would
  change. Nothing is copied until you click Update. Files you edited here stay as they
  are, and the server's version is saved next to them as `name (server).ext`. Files
  deleted on the server stay on your Mac.
- **Passwords and 2FA:** the pane shows Log In in Terminal. You type it in the F4 terminal,
  and Harbor reuses that connection for ten minutes.
- **Quick Look and opening** a server file downloads a copy to `~/Library/Caches/Harbor`.
  Changes to that copy are not sent back.

### Git

Harbor reads `git status` after every change in the folder. The branch menu runs only what
you click: switching is refused by git if it would lose changes, and pull only
fast-forwards, so nothing gets merged behind your back. Git never asks for a password in
Harbor; if it needs a login, run the command once in the F4 terminal. Harbor uses git
from Homebrew, the Command Line Tools or Xcode.

### Templates

Any file in `~/Library/Application Support/Harbor/Templates/` shows up under New File by
its name. Settings › Open Templates Folder… opens it.

### Shortcuts

| Action | Keys |
|---|---|
| Split view on/off | ⌘\ |
| Add pane / close pane | ⌥⌘\ / ⇧⌘\ |
| New tab / close tab | ⌘T / ⌘W |
| Next / previous tab | ⌃Tab / ⌃⇧Tab |
| Next / previous pane | Tab / ⇧Tab |
| Back / forward / enclosing folder | ⌘[ / ⌘] / ⌘↑ |
| Open | Return, ⌘O or ⌘↓ |
| Rename | ⇧Return or F2 |
| Edit path / connect to server | ⌘L / ⌘K |
| Filter this folder | ⌘I |
| Terminal | F4 |
| Copy (or download) / move to next pane | F5 / F6 |
| Refresh / update from server | ⌘R / ⇧⌘U |
| Copy path of selection | ⌥⌘C |
| New file (default type) / new folder | ⌥⌘N / ⇧⌘N |
| Pin folder / duplicate | ⌘D / ⇧⌘D |
| Open pin 1…9 | ⌘1…⌘9 |
| Tag Red, Orange, Yellow, Green, Blue, Purple, Gray | ⌃1…⌃7 |
| List / icon view | ⌃⌘1 / ⌃⌘2 |
| Show hidden files | ⇧⌘. |
| Quick Look / Get Info | Space / ⌥⌘I |
| Move to Trash | ⌘⌫ |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Copy / paste / paste as move | ⌘C / ⌘V / ⌥⌘V |

## Permissions and data

macOS asks once before Harbor can open Desktop, Documents, Downloads and Photos. To browse
protected places such as `~/Library/Mail`, give Harbor Full Disk Access in System Settings
› Privacy & Security › Full Disk Access.

Pins, servers, settings and open windows are saved in
`~/Library/Application Support/Harbor/`.

## Known limits

- Uploading to servers isn't supported yet.
- Cancel stops a copy between items, not half-way through a large file.
- Progress counts items, not bytes.
- No column or gallery view, network browsing or archives.

## Build it yourself

Needs macOS 26 and Swift 6.2 or later. The Command Line Tools are enough; you don't need
Xcode.

```bash
scripts/make-signing-cert.sh   # once: a private "Harbor Local Signing" certificate
scripts/build-app.sh           # builds and signs build/Harbor.app
scripts/make-dmg.sh            # optional: build/Harbor-<version>.dmg
scripts/test.sh                # runs the tests
```

The local certificate gives every build the same identity, so macOS remembers Harbor's
permissions across rebuilds. If `build-app.sh` warns that it signed ad-hoc, run
`scripts/finish-signing-setup.sh` once in Terminal (it asks for your Mac password) and
rebuild. To remove the certificate later: Keychain Access › login › My Certificates ›
"Harbor Local Signing" › Delete.

The design notes are in [docs/design](docs/design).

## License

MIT. See [LICENSE](LICENSE).
