#!/bin/bash
# Signiert Browse42 mit dem Apple-Entwicklerkonto und lässt es von Apple prüfen (Notarisierung).
# Danach öffnet der Mac die App ohne Warnung. Alle Zugangsdaten kommen aus GitHub-Secrets, nie aus dem Repository:
#   MAC_CERT_P12, MAC_CERT_PASSWORD   Zertifikat „Developer ID Application“ (p12, base64) und sein Passwort
#   APPLE_API_KEY, APPLE_API_KEY_ID, APPLE_API_ISSUER   Schlüssel aus App Store Connect (p8, base64)
#   MAC_PROFILE   freiwillig: Developer-ID-Profil für de.klug.browse42 (base64), schaltet Passkeys mit Touch ID frei
# Aufruf: mac-apple.sh <App> [<App> …]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
pass="$(uuidgen)"; keychain="$RUNNER_TEMP/browse42-apple.keychain-db"
printf %s "$MAC_CERT_P12" | base64 -D > "$work/cert.p12"
printf %s "$APPLE_API_KEY" | base64 -D > "$work/key.p8"
security delete-keychain "$keychain" 2>/dev/null || true
security create-keychain -p "$pass" "$keychain"; security set-keychain-settings "$keychain"; security unlock-keychain -p "$pass" "$keychain"
security import "$work/cert.p12" -k "$keychain" -P "$MAC_CERT_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
line="$(security find-identity -v -p codesigning "$keychain" | grep "Developer ID Application" | head -1 || true)"
[ -n "$line" ] || { echo "::error::Im Zertifikat steckt kein gültiges „Developer ID Application“ mit Schlüssel."; exit 1; }
identity="$(awk '{print $2}' <<<"$line")"; team="$(sed -E 's/.*\(([A-Z0-9]{10})\)".*/\1/' <<<"$line")"
cp "$here/mac.entitlements" "$work/app.plist"
if [ -n "${MAC_PROFILE:-}" ]; then
  printf %s "$MAC_PROFILE" | base64 -D > "$work/profile"
  pb() { /usr/libexec/PlistBuddy -c "$1" "$work/app.plist"; }
  pb "Add :com.apple.application-identifier string $team.de.klug.browse42"; pb "Add :com.apple.developer.team-identifier string $team"
  pb "Add :keychain-access-groups array"; pb "Add :keychain-access-groups:0 string $team.de.klug.browse42.webauthn"
fi
sign() { codesign --force --timestamp --options runtime --sign "$identity" "$@"; }
for app in "$@"; do
  # Von innen nach außen: erst Bibliotheken, dann Hilfsprogramme, zuletzt die App selbst.
  find "$app/Contents" -type f \( -name '*.dylib' -o -name '*.node' -o -name '*.so' -o -name chrome_crashpad_handler -o -name ShipIt \) -print0 | while IFS= read -r -d '' f; do sign "$f"; done
  find "$app/Contents/Frameworks" -maxdepth 1 -name '*.framework' -print0 | while IFS= read -r -d '' f; do sign "$f"; done
  find "$app/Contents/Frameworks" -maxdepth 1 -name '*.app' -print0 | while IFS= read -r -d '' f; do sign --entitlements "$here/mac.entitlements" "$f"; done
  [ -f "$work/profile" ] && cp "$work/profile" "$app/Contents/embedded.provisionprofile"
  sign --entitlements "$work/app.plist" "$app"
  codesign --verify --deep --strict --verbose=1 "$app"
  ditto -c -k --keepParent "$app" "$work/app.zip"
  xcrun notarytool submit "$work/app.zip" --key "$work/key.p8" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER" --wait --timeout 20m --output-format json | tee "$work/r.json"
  if ! grep -q '"status" *: *"Accepted"' "$work/r.json"; then
    id="$(sed -E 's/.*"id" *: *"([^"]+)".*/\1/' "$work/r.json" | head -1)"
    xcrun notarytool log "$id" --key "$work/key.p8" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER" || true
    echo "::error::Apple hat die App nicht angenommen."; exit 1
  fi
  xcrun stapler staple "$app"; spctl --assess --type execute --verbose=2 "$app"
done
