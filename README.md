# Harbor

A Finder-style file manager for macOS 26 with split panes, tabs, an editable path bar,
New File from templates, and grouped pinned folders.

## Build and run

```bash
scripts/make-signing-cert.sh   # once: creates the private "Harbor Local Signing" certificate
scripts/build-app.sh           # builds and signs build/Harbor.app
open build/Harbor.app
```

To install, copy `build/Harbor.app` into `/Applications`.

If `build-app.sh` warns that it signed **ad-hoc**, run `scripts/finish-signing-setup.sh`
once yourself in Terminal (it asks for your Mac password) and rebuild. A stable signature
means macOS remembers Harbor's folder permissions across rebuilds.

Run the tests with `scripts/test.sh` (plain `swift test` can't find the test library
without Xcode).

## Using it

- **Split view:** ⌘\ or the toolbar button. Tab switches the active pane. F5 copies the
  selection to the other pane, F6 moves it. Drag between panes works too (⌥ forces copy).
- **Paths:** click empty space in the path bar or press ⌘L, then type or paste a path
  (`~`, relative paths and Tab completion work). The ⧉ button copies the folder's path;
  right-click a file for Copy Path, Copy Path as ~/…, or Copy as Shell-Quoted Path.
- **New File:** toolbar New File menu, right-click empty space, or ⌥⌘N for the default type
  (set in Settings). The new file goes straight into rename.
- **Pins:** drag a folder to the sidebar, right-click → Pin to Sidebar, or ⌘D. Right-click a
  pin to rename it or change its icon and colour. The first nine pins open with ⌘1…⌘9.
- **Safety:** delete always moves to the Trash. Replace on a name conflict moves the old item
  to the Trash first. ⌘Z undoes rename, move, copy, trash and new file.

### Templates

Any file you put in `~/Library/Application Support/Harbor/Templates/` shows up under
New File by its name, and choosing it copies that file. Settings › Open Templates Folder…
opens it.

### Shortcuts

| Action | Keys |
|---|---|
| Split view on/off | ⌘\ |
| New tab / close tab | ⌘T / ⌘W |
| Next / previous tab | ⌃Tab / ⌃⇧Tab |
| Switch pane | Tab |
| Edit path | ⌘L |
| Copy path of selection | ⌥⌘C |
| New file (default type) / new folder | ⌥⌘N / ⇧⌘N |
| Pin folder / duplicate | ⌘D / ⇧⌘D |
| Open pin 1…9 | ⌘1…⌘9 |
| List / icon view | ⌃⌘1 / ⌃⌘2 |
| Show hidden files | ⇧⌘. |
| Copy / move to other pane | F5 / F6 |
| Move to Trash | ⌘⌫ |
| Open / enclosing folder | ⌘O or ⌘↓ / ⌘↑ |
| Back / forward | ⌘[ / ⌘] |
| Rename | Return |
| Quick Look / Get Info | Space / ⌘I |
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
