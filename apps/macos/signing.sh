#!/bin/bash
# Feste Signatur für die Mac-Testversion, ohne Apple-Entwicklerkonto.
#
# Warum: Eine „ad hoc“ signierte App sieht für den Mac nach jedem Bau wie ein neues Programm aus.
# Der Schlüsselbund fragt dann nach jedem Update wieder für jedes Passwort, und „Immer erlauben“
# hält nur bis zum nächsten Update. Mit einem gleichbleibenden eigenen Zertifikat erkennt der
# Schlüsselbund Mail42 wieder, „Immer erlauben“ gilt dann auch für spätere Versionen.
#
# Das Zertifikat entsteht beim ersten Lauf und liegt danach im Zwischenspeicher von GitHub Actions
# (Ordner $1), nie im Repository. Geht der Zwischenspeicher verloren, entsteht ein neues, und der
# Schlüsselbund fragt einmal neu. Für die Freigabe an Kollegen gehört es später in ein Repository-Secret.
#
# Aufruf: signing.sh <ordner>   schreibt MAC_SIGN_IDENTITY und MAC_SIGN_KEYCHAIN nach $GITHUB_ENV.
set -euo pipefail
dir="$1"
mkdir -p "$dir"
p12="$dir/mail42-mac.p12"
pass="mail42-test"
ssl=/usr/bin/openssl

if [ ! -f "$p12" ]; then
  echo "== Neues Signaturzertifikat (einmalig)"
  tmp="$(mktemp -d)"
  cat > "$tmp/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Mail42 Testversion
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
  "$ssl" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/cert.cnf" \
    -keyout "$tmp/key.pem" -out "$tmp/cert.pem"
  "$ssl" pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -name "Mail42 Testversion" \
    -out "$p12" -passout "pass:$pass"
  rm -rf "$tmp"
fi

keychain="$RUNNER_TEMP/mail42-signing.keychain-db"
security delete-keychain "$keychain" 2>/dev/null || true
security create-keychain -p "$pass" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "$pass" "$keychain"
security import "$p12" -k "$keychain" -P "$pass" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$keychain" >/dev/null
# Den eigenen Schlüsselbund zusätzlich in die Suchliste, damit codesign ihn findet.
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')

# Ein selbst ausgestelltes Zertifikat gilt nicht als „gültig“, deshalb ohne -v suchen.
identity="$(security find-identity -p codesigning "$keychain" | awk '/Mail42 Testversion/ {print $2; exit}')"
if [ -z "$identity" ]; then
  echo "::warning::Kein Signaturzertifikat gefunden, die App wird ad hoc signiert."
  exit 0
fi
echo "Signatur: $identity"
echo "MAC_SIGN_IDENTITY=$identity" >> "$GITHUB_ENV"
echo "MAC_SIGN_KEYCHAIN=$keychain" >> "$GITHUB_ENV"
