#!/usr/bin/env bash
# One-time setup: creates a private, self-signed code-signing certificate named
# "Harbor Local Signing" in your login keychain. Signing every build with it
# keeps Harbor's identity stable, so macOS remembers folder permissions across
# rebuilds. It never leaves this Mac. To remove it later: Keychain Access ›
# login › My Certificates › "Harbor Local Signing" › Delete.
set -euo pipefail
NAME="Harbor Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "\"$NAME\" already exists."
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
# macOS's own LibreSSL writes a .p12 that the `security` tool can import.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
PASS=$(uuidgen)
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/cert.p12" -passout pass:"$PASS" -name "$NAME"
security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
echo "Imported \"$NAME\"."
