#!/usr/bin/env bash
# Erzeugt die C#-Brücke zum Rust-Kern neu (apps/windows/Mail42.Bindings/Generated/mail42_core.cs).
# Nötig, wenn sich die öffentliche Schnittstelle des Kerns ändert.
# Voraussetzung: cargo install uniffi-bindgen-cs --git https://github.com/NordSecurity/uniffi-bindgen-cs --tag v0.9.2+v0.28.3
set -euo pipefail
cd "$(dirname "$0")/.."

cargo build -p mail42-core
case "$(uname -s)" in
  Darwin) lib=target/debug/libmail42_core.dylib ;;
  MINGW*|MSYS*|CYGWIN*) lib=target/debug/mail42_core.dll ;;
  *) lib=target/debug/libmail42_core.so ;;
esac

out=apps/windows/Mail42.Bindings/Generated
mkdir -p "$out"
uniffi-bindgen-cs --library "$lib" --config core/uniffi.toml --out-dir "$out" 2>&1 | grep -v -i "csharpier\|backtrace\|^ *[0-9]*:\|^ *at " || true
test -s "$out/mail42_core.cs"
echo "C#-Brücke aktualisiert: $out/mail42_core.cs"
