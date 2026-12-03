#!/usr/bin/env bash
# Builds build/Harbor.app (release) and signs it.
# Signs with "Harbor Local Signing" when that identity is usable (see
# make-signing-cert.sh and finish-signing-setup.sh); otherwise falls back to
# ad-hoc signing and warns, because macOS may then re-ask folder permissions
# after each rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release 2>&1 | tail -1
APP=build/Harbor.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Harbor" "$APP/Contents/MacOS/Harbor"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if codesign --force --sign "Harbor Local Signing" --options runtime --entitlements Resources/Harbor.entitlements "$APP" 2>/dev/null; then
  echo "Signed with Harbor Local Signing."
else
  codesign --force --sign - --entitlements Resources/Harbor.entitlements "$APP"
  echo "WARNING: signed ad-hoc. Run scripts/finish-signing-setup.sh once for a stable identity."
fi
echo "Built $APP"
