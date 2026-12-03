#!/usr/bin/env bash
# Builds Harbor.app and packs it into build/Harbor-<version>.dmg with the usual
# "drag Harbor onto Applications" layout. Uses only tools that ship with macOS.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-app.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
DMG="build/Harbor-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

cp -R build/Harbor.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -quiet -volname "Harbor $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

# Sign the disk image with the same local identity when it's available.
codesign --force --sign "Harbor Local Signing" "$DMG" 2>/dev/null || true

echo "Built $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
