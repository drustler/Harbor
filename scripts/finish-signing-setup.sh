#!/usr/bin/env bash
# Run this yourself, once, in Terminal (it asks for your Mac login password):
#   scripts/finish-signing-setup.sh
# It lets the "Harbor Local Signing" certificate (created by
# make-signing-cert.sh) be used by codesign without a prompt, and marks it
# trusted for code signing. After this, every build keeps the same identity
# and macOS remembers Harbor's folder permissions across rebuilds.
set -euo pipefail
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
echo "1/2 Allowing codesign to use the Harbor signing key (enter your login password):"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -D "Harbor Local Signing" "$KEYCHAIN" >/dev/null
echo "2/2 Trusting the certificate for code signing (macOS will ask for your password):"
security find-certificate -c "Harbor Local Signing" -p "$KEYCHAIN" > "$TMP/cert.pem"
security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"
echo "Done. Rebuild with scripts/build-app.sh"
