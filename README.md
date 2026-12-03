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

## Permissions

macOS asks once before Harbor can open Desktop, Documents and Downloads. To browse
protected places such as `~/Library/Mail`, give Harbor Full Disk Access:
System Settings › Privacy & Security › Full Disk Access › **+** › Harbor.

## Removing the certificate

Keychain Access › login › My Certificates › "Harbor Local Signing" › Delete.
