#!/usr/bin/env bash
# Erzeugt die Swift-Brücke zum Rust-Kern für die Mac-App.
# Ergebnis (nicht eingecheckt, wird bei jedem Bauen frisch erzeugt):
#   apps/macos/Sources/Mail42/Generated/Mail42Core.swift
#   apps/macos/Sources/Mail42CoreFFI/Mail42CoreFFI.h (+ module.modulemap liegt fest im Repo)
# Aufruf: apps/macos/generate-bindings.sh [Pfad zur gebauten Kern-Bibliothek]
set -euo pipefail
cd "$(dirname "$0")/../.."

lib="${1:-}"
if [ -z "$lib" ]; then
  cargo build -p mail42-core
  case "$(uname -s)" in
    Darwin) lib=target/debug/libmail42_core.dylib ;;
    *) lib=target/debug/libmail42_core.so ;;
  esac
fi

cargo build --release --manifest-path apps/macos/tools/uniffi-bindgen/Cargo.toml
bindgen=apps/macos/tools/uniffi-bindgen/target/release/uniffi-bindgen

tmp="$(mktemp -d)"
"$bindgen" generate --library "$lib" --language swift --config core/uniffi.toml --out-dir "$tmp" 2>&1 | grep -v -i "swiftformat" || true
test -s "$tmp/Mail42Core.swift"

mkdir -p apps/macos/Sources/Mail42/Generated
cp "$tmp/Mail42Core.swift" apps/macos/Sources/Mail42/Generated/Mail42Core.swift
cp "$tmp/Mail42CoreFFI.h" apps/macos/Sources/Mail42CoreFFI/Mail42CoreFFI.h
rm -rf "$tmp"
echo "Swift-Brücke aktualisiert."
