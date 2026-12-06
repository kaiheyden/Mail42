#!/usr/bin/env bash
# Erzeugt die Kotlin-Brücke zum Rust-Kern für die Android-App.
# Ergebnis (nicht eingecheckt, wird bei jedem Bauen frisch erzeugt):
#   apps/android/app/src/main/java/de/klug/mail42/core/mail42_core.kt
# Aufruf: apps/android/generate-bindings.sh [Pfad zur gebauten Kern-Bibliothek für diesen Rechner]
set -euo pipefail
cd "$(dirname "$0")/../.."

lib="${1:-}"
if [ -z "$lib" ]; then
  cargo build -p mail42-core
  lib=target/debug/libmail42_core.so
fi

cargo build --release --manifest-path apps/android/tools/uniffi-bindgen/Cargo.toml
bindgen=apps/android/tools/uniffi-bindgen/target/release/uniffi-bindgen

tmp="$(mktemp -d)"
"$bindgen" generate --library "$lib" --language kotlin --config apps/android/uniffi.toml --out-dir "$tmp" 2>&1 | grep -v -i "ktlint" || true
test -s "$tmp/de/klug/mail42/core/mail42_core.kt"

out=apps/android/app/src/main/java/de/klug/mail42/core
mkdir -p "$out"
cp "$tmp/de/klug/mail42/core/mail42_core.kt" "$out/mail42_core.kt"
rm -rf "$tmp"
echo "Kotlin-Brücke aktualisiert."
