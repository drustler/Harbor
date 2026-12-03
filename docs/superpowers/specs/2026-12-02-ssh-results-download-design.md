# Harbor: pulling results down from servers over SSH

*Design doc, 2026-12-02. Builds on the existing Harbor app (see `docs/specs/2026-12-02-file-manager-design.md`).*

## Intent

The user runs jobs on remote servers and moves the **results down to the Mac**, usually
**whole result folders** that keep growing while a job runs (e.g. `runs/exp42/` with
checkpoints, logs and plots). Today that means `scp`/`rsync` in a terminal. Harbor should let
them open a server folder in a pane next to a local one and pull folders down with the same
gestures as local copying, and later pull again to fetch **only what is new or changed**.

## Goals (v1)

1. Browse a server folder in a Harbor pane: name, size, date modified, kind (from extension), folders first like local panes, sortable.
2. Download files and folders from a server pane into a local folder (F5, drag into a local pane, or right-click › Download To…).
3. **Update from Server** on a local folder that was downloaded earlier: fetch new and changed files only, resumably.
4. Quick Look / open a remote file (downloads it to a cache first).
5. Use the user's own SSH setup unchanged: `~/.ssh/config` (they already use ControlMaster), keys, ssh-agent, jump hosts.

## Non-goals (v1)

Uploading; renaming, deleting, creating or moving anything on the server; editing remote files in place;
any scheduled, automatic or background sync (Harbor copies only when the user asks); storing passwords; live updates of a remote listing (FSEvents can't
watch a server); servers without `rsync`; Windows servers; a terminal opened on the server from a remote pane.

## Anti-goals (failure even if it "works")

- **Changing anything on the server.** v1 is strictly read-only there.
- Silently overwriting or losing local files. Local rules stay: conflicts ask; a replaced local file goes to the Trash first.
- Half-downloaded files sitting under their real names (they look complete).
- The UI hanging when a connection is slow or drops.
- Harbor asking for or storing the user's password.

## Constraints

- Reuse the system `/usr/bin/ssh`. For transfers Harbor needs **rsync 3.x** on the Mac. macOS only ships
  openrsync (`/usr/bin/rsync`, 2.6.9-compatible), which lacks `--info=progress2`, `--partial-dir` and the backup
  options. *(Builder-check call:)* Harbor looks for rsync 3.x in `/opt/homebrew/bin`, `/usr/local/bin` and then
  `PATH`, checks `--version`, and if none is found shows "Downloading needs rsync 3: `brew install rsync`".
  Browsing works without it. No bundled rsync in v1. The server needs any rsync ≥ 3.0.
- The user's two configured hosts already use `ControlMaster`; Harbor must work with that and also with hosts that don't.
- Harbor never types or stores secrets. If a host needs a password or a 2FA prompt, the user answers it themselves (see Connecting).
- Existing architecture: `HarborCore` (UI-free, unit-tested) + `Harbor` app. Tabs store their location as a `URL` (`TabState.url`) and persist in `session.json`.
- macOS 26 only, as before.

## Approaches considered

| Approach | Trade-off | Decision |
|---|---|---|
| **System `ssh` + `rsync`** | Uses the user's ssh config/keys/ControlMaster as-is; rsync does "only new/changed" and resume natively. Needs rsync on the server; Harbor parses command output. | **Chosen by the user.** |
| Built-in SFTP library (e.g. Citadel) | No server-side requirements, but re-implements auth and config handling; whole-file transfers; "update" would need hand-written comparison. | Rejected. |
| Mount with macFUSE + sshfs | Little Harbor code, but needs a third-party install and system approval; mounts hang on drops; re-copying moves everything again. | Rejected. |

## The design

### Remote locations

- A remote folder is identified by **host alias + absolute path**, written `host:/path` (like scp/rsync). Internally a tab URL like `ssh://host/path` so tabs, history, split panes and session restore keep working.
- **Sidebar section "Servers"** (between pin groups and Locations) lists the `Host` entries from `~/.ssh/config`, skipping wildcard patterns. Clicking one opens the server's home folder in the active pane. Remote folders can also be pinned.
- **⌘L path field** accepts `host:/path` and `host:~/path`. **⌘K "Connect to Server…"** (as in Finder) opens the same field.

### Connecting

- Harbor runs `ssh` with `BatchMode=yes`, `ConnectTimeout=10` and `ServerAliveInterval=15`, so it never hangs on a prompt or a dead link.
- If the host has no ControlMaster of its own, Harbor adds `ControlMaster=auto`, `ControlPath=<Harbor support folder>/ssh-%C` and `ControlPersist=10m`, so one connection serves listing, downloads and Quick Look.
- **If the login needs a password or 2FA** (BatchMode fails with an auth error), the pane shows "This server needs you to log in" with a **Log In in Terminal** button. It opens the F4 terminal running `ssh` with the same ControlPath. The user answers the prompt there, the master connection stays up, and Harbor retries the listing automatically.
- Other errors (host unknown, timeout, no permission, folder missing, no rsync on server) show a clear message in the pane, like today's "Harbor can't read this folder".

### Browsing

- Listing runs one ssh command per folder that prints type, size, mtime and name per entry, NUL-separated, so odd names survive. Builder detects GNU `find -printf` vs BSD `stat` once per host.
- Hidden files follow the window's ⇧⌘. setting. Symlinks show the badge and are followed for browsing.
- No live watching: **⌘R / a refresh button** reloads, and the listing also refreshes when the pane becomes active again after a while.
- Remote panes get the filter bar (⌘I), sorting, list and icon view (icons from the file extension, no thumbnails).
- **Read-only:** rename, Move to Trash, New File/Folder, F6 (move), paste and drop into a remote pane are disabled. Copy Path gives `host:/path`.

### Downloading

- **F5** with a remote selection copies into the other pane's local folder (after the existing confirmation), likewise **drag** from a remote pane into a local one, and right-click › **Download To…** (folder picker).
- Harbor runs `rsync -a --partial-dir=.harbor-partial --info=progress2` over the same connection. Progress shows **bytes** and the current file, with Cancel. Cancel stops rsync. Partial data stays in the hidden partial folder, never under a real name, and the next attempt resumes.
- **Name conflicts** at the destination use the existing Keep Both / Replace / Skip / Merge sheet. Replace moves the local item to the Trash first. **Merge** on a folder is the same as Update.
- *(Builder-check call:)* A download into a **new** name (no conflict, or Keep Both) goes into Harbor's undo history:
  undo moves what was downloaded to the Trash. **Merge and Update are not undoable** with ⌘Z. They never delete
  anything local: Update only overwrites files the user hasn't edited (the server still has them), and keeps
  edited ones (see Update).
- *(Builder-check call:)* **Symlinks** inside downloaded folders are kept as links (`rsync -a`). Links within the
  folder (e.g. `latest → ckpt_100.pt`) keep working; links to elsewhere on the server show up broken, with the usual
  badge. Harbor does not follow them, so it never pulls in data from outside the folder.
- Each downloaded folder **remembers its source** (`host:/path`) so it can be updated later.

### Update from Server

**Nothing is ever copied without the user saying so** (user decision): no automatic or background
transfers, and Update always shows a preview first.

- Right-click a local folder that came from a server › **Update from Server…** (also a toolbar/menu command when
  such a folder is selected or open).
- **Preview first:** Harbor runs rsync as a dry run against the remembered source and shows a sheet listing what
  would happen, grouped: *New* (on the server, not here), *Changed on the server*, *Edited here* (see below),
  *May still be changing* (server mtime under 60 s old). Only **Update** in that sheet starts the transfer; Cancel
  copies nothing.
- Harbor keeps a small record per downloaded folder (relative path, size, mtime of each file as downloaded), next
  to the remembered source.
- **Changed on the server, untouched here** (local size and mtime still match the record): overwritten with the
  server version. Nothing goes to the Trash, since the server still holds that content. This keeps the Trash from
  filling with old copies of growing logs and checkpoints.
- **Edited here** (local file differs from the record): the local version stays as it is. The server version is
  saved next to it as `name (server).ext`, and the summary says how many were kept.
- Transfers only new and changed files, resumable, with the same progress and Cancel as downloads.
- **Files deleted on the server are kept locally.** No `--delete`. Local-only files are never touched.
- A summary at the end, e.g. "12 new, 3 updated, 1 kept locally, 0 errors".
- *(Builder-check call:)* **Files still being written on the server** (server mtime under 60 s old when the
  transfer starts) are downloaded but flagged in the summary as "may still be changing, update again later".

### Quick Look and opening remote files

Space / double-click on a remote file downloads it to `~/Library/Caches/Harbor/<host>/…` (with progress for large files), then opens Quick Look or the default app. A notice makes clear it is a copy: edits aren't sent back in v1.

## Left to the builder

- The exact listing command and its fallbacks, output parsing, and how to detect the server type.
- How the remote location is represented internally (URL scheme vs a location enum) and how remote listing plugs into `TabModel` next to `DirectoryLister`.
- Where "remembers its source" is stored: an extended attribute on the folder, or a JSON map in Harbor's support folder. It must survive renaming/moving the folder locally.
- How rsync progress output is parsed. Timeouts and retry policy within the limits above.
- Icons, wording, and where Update from Server sits in the toolbar.
- Tests: parsing of listing and rsync output, `host:/path` parsing, conflict handling, and Update. The rsync steps can be tested local-to-local (rsync works the same between two local folders) without a server.
