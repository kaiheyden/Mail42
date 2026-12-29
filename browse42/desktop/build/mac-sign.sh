#!/bin/bash
# Feste Signatur für die Mac-Testversion, ohne Apple-Entwicklerkonto (wie bei Mail42, siehe dort signing.sh).
# Ein gleichbleibendes eigenes Zertifikat sorgt dafür, dass der Schlüsselbund Browse42 nach Updates wiedererkennt.
# Es entsteht beim ersten Lauf und liegt danach nur im Zwischenspeicher von GitHub Actions, nie im Repository.
# Aufruf: mac-sign.sh <Ordner für das Zertifikat> <App> [<App> …]
set -euo pipefail
dir="$1"; shift
mkdir -p "$dir"
p12="$dir/browse42-mac.p12"; pass="browse42-test"; name="Browse42 Testversion"; ssl=/usr/bin/openssl
if [ ! -f "$p12" ]; then
  tmp="$(mktemp -d)"
  printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=%s\n[ext]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' "$name" > "$tmp/c.cnf"
  "$ssl" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/c.cnf" -keyout "$tmp/key.pem" -out "$tmp/cert.pem"
  "$ssl" pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -name "$name" -out "$p12" -passout "pass:$pass"
  rm -rf "$tmp"
fi
keychain="$RUNNER_TEMP/browse42-signing.keychain-db"
security delete-keychain "$keychain" 2>/dev/null || true
security create-keychain -p "$pass" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "$pass" "$keychain"
security import "$p12" -k "$keychain" -P "$pass" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
identity="$(security find-identity -p codesigning "$keychain" | awk -v n="$name" '$0 ~ n {print $2; exit}')"
[ -n "$identity" ] || { echo "::warning::Kein Zertifikat gefunden, ad hoc signiert."; identity="-"; }
for app in "$@"; do
  codesign --force --deep --timestamp=none --sign "$identity" "$app"
  codesign --verify --deep --strict --verbose=1 "$app"
done
