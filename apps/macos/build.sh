#!/usr/bin/env bash
# Baut die Mac-App und packt sie in eine einzige Datei: apps/macos/dist/Mail42.dmg
#   1. Rust-Kern für Apple-Silicon und Intel, zusammengefügt zu einer Bibliothek
#   2. Swift-Brücke zum Kern erzeugen
#   3. SwiftUI-App bauen (ebenfalls für beide Prozessoren)
#   4. Mail42.app zusammenstellen (Symbol, Schriften, Info.plist), ad hoc signieren
#   5. Mail42.dmg mit Verknüpfung zum Programme-Ordner
# Läuft nur auf einem Mac (Xcode-Werkzeuge und Rust nötig).
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
mac="$root/apps/macos"
dist="$mac/dist"

# 0.9.<Laufnummer des Baus> (Kai, 13.12.2026; 1.0 zum Start bei den Kollegen). Die Update-Prüfung vergleicht mit dieser Nummer.
build="${GITHUB_RUN_NUMBER:-1}"
version="${MAIL42_VERSION:-0.9.$build}"

echo "== Kern bauen"
rustup target add aarch64-apple-darwin x86_64-apple-darwin >/dev/null
export MACOSX_DEPLOYMENT_TARGET=13.0
cargo build -p mail42-core --release --target aarch64-apple-darwin
cargo build -p mail42-core --release --target x86_64-apple-darwin
mkdir -p target/mac
lipo -create -output target/mac/libmail42_core.a \
  target/aarch64-apple-darwin/release/libmail42_core.a \
  target/x86_64-apple-darwin/release/libmail42_core.a

echo "== Swift-Brücke"
apps/macos/generate-bindings.sh "target/aarch64-apple-darwin/release/libmail42_core.dylib"

echo "== App bauen"
cd "$mac"
swift build -c release --arch arm64 --arch x86_64
bin="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Mail42"
cd "$root"

echo "== Mail42.app zusammenstellen"
rm -rf "$dist"
app="$dist/Mail42.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Fonts"
cp "$bin" "$app/Contents/MacOS/Mail42"
sed -e "s/__VERSION__/$version/" -e "s/__BUILD__/$build/" "$mac/Packaging/Info.plist" > "$app/Contents/Info.plist"
cp apps/windows/Mail42.App/Assets/Fonts/*.ttf apps/windows/Mail42.App/Assets/Fonts/*.txt "$app/Contents/Resources/Fonts/"

# Programmsymbol (Kai, 05.12.2026): blauer Grund, oranger Ring mit Punkt, schlichter Brief; Quelle Packaging/Mail42-icon.svg
iconset="$(mktemp -d)/Mail42.iconset"
mkdir -p "$iconset"
src=apps/macos/Packaging/Mail42.png
for size in 16 32 128 256 512; do
  sips -z $size $size "$src" --out "$iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$src" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/Mail42.icns"

# Ohne Apple-Entwicklerkonto. Mit dem festen eigenen Zertifikat (apps/macos/signing.sh) erkennt der
# Schlüsselbund die App nach einem Update wieder. Fehlt es, wird ad hoc signiert: Das ist nötig,
# damit die App auf Apple-Silicon-Macs überhaupt startet, der Schlüsselbund fragt dann aber nach jedem Update neu.
signed=no
if [ -n "${MAC_SIGN_IDENTITY:-}" ]; then
  if codesign --force --deep --sign "$MAC_SIGN_IDENTITY" --keychain "$MAC_SIGN_KEYCHAIN" \
      --identifier de.klug.mail42 --timestamp=none "$app"; then
    signed=yes
  else
    echo "::warning::Signieren mit dem festen Zertifikat ging nicht, die App wird ad hoc signiert."
  fi
fi
if [ "$signed" = no ]; then
  codesign --force --deep --sign - --timestamp=none "$app"
fi
codesign --verify --verbose "$app"
# Woran der Schlüsselbund die App wiedererkennt (muss von Bau zu Bau gleich bleiben).
echo "M42SIGN $(codesign -d -r- "$app" 2>&1 | grep designated || true)"

echo "== Mail42.dmg"
stage="$(mktemp -d)"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Programme"
# hdiutil meldet auf den GitHub-Rechnern ab und zu „Resource busy“: dann kurz warten und noch einmal.
# Die Größe selbst vorgeben: hdiutil schätzt sie bei großen Apps manchmal zu knapp, dann bricht es mit
# „No space left on device“ ab (16.12.2026, zweimal).
size_mb=$(( $(du -sm "$stage" | cut -f1) * 2 + 60 ))
for try in 1 2 3 4 5; do
  if hdiutil create -volname "Mail42" -srcfolder "$stage" -size "${size_mb}m" -fs HFS+ -ov -format UDZO "$dist/Mail42.dmg"; then break; fi
  if [ "$try" = 5 ]; then exit 1; fi
  echo "hdiutil: neuer Versuch in $((try * 5)) s"
  sleep $((try * 5))
done
ls -la "$dist"
echo "Fertig: $dist/Mail42.dmg"
