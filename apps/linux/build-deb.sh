#!/bin/bash
# Packt Mail42 als .deb für Zorin OS 18 / Ubuntu 24.04 (und neuer).
#   build-deb.sh <pfad/zu/mail42> <version> <ziel.deb>
set -euo pipefail
BIN=$1; VERSION=$2; OUT=$3
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(mktemp -d)
install -Dm755 "$BIN" "$ROOT/usr/bin/mail42"
install -Dm644 "$HERE/packaging/de.klug.Mail42.desktop" "$ROOT/usr/share/applications/de.klug.Mail42.desktop"
install -Dm644 "$HERE/packaging/de.klug.Mail42.svg" "$ROOT/usr/share/icons/hicolor/scalable/apps/de.klug.Mail42.svg"
install -Dm644 "$HERE/packaging/de.klug.Mail42.metainfo.xml" "$ROOT/usr/share/metainfo/de.klug.Mail42.metainfo.xml"
mkdir -p "$ROOT/DEBIAN"
SIZE=$(du -sk "$ROOT/usr" | cut -f1)
cat > "$ROOT/DEBIAN/control" <<CTRL
Package: mail42
Version: $VERSION
Section: mail
Priority: optional
Architecture: amd64
Installed-Size: $SIZE
Depends: libgtk-4-1 (>= 4.14), libadwaita-1-0 (>= 1.5), libwebkitgtk-6.0-4, libdbus-1-3, gnome-keyring | libsecret-1-0, fonts-inter
Maintainer: Mail42 <noreply@github.com>
Homepage: https://github.com/kaiheyden/mail42
Description: Mail42 – Mails, Kalender und Deep Thought
 Mailprogramm mit Kalender und eingebauter KI, das Outlook und Thunderbird ersetzt.
CTRL
dpkg-deb --root-owner-group --build "$ROOT" "$OUT"
rm -rf "$ROOT"
ls -la "$OUT"
