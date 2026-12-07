#!/usr/bin/env bash
# Baut den Rust-Kern für das iPhone und legt ihn als Mail42CoreFFI.xcframework neben das Xcode-Projekt.
# Dazu die Swift-Brücke (Mail42/Generated/Mail42Core.swift). Läuft auf einem Mac mit Xcode
# (in GitHub Actions: .github/workflows/ios.yml).
#   apps/ios/build-core.sh            Gerät (arm64) und Simulator (arm64)
#   apps/ios/build-core.sh sim        nur Simulator (schneller, für Bildschirmfotos)
set -euo pipefail
cd "$(dirname "$0")/../.."
which="${1:-all}"

export IPHONEOS_DEPLOYMENT_TARGET=16.0
# Der Simulator läuft in der Bauart des Rechners (Apple-Chip oder Intel).
sim=aarch64-apple-ios-sim
[ "$(uname -m)" = "x86_64" ] && sim=x86_64-apple-ios
targets=()
case "$which" in
  sim) targets=("$sim") ;;
  device) targets=(aarch64-apple-ios) ;;
  *) targets=(aarch64-apple-ios "$sim") ;;
esac
for t in "${targets[@]}"; do
  cargo build --release -p mail42-core --target "$t"
done

# Swift-Brücke aus der fertigen Bibliothek (Gerät oder Simulator, egal: dieselbe Schnittstelle).
cargo build --release --manifest-path apps/macos/tools/uniffi-bindgen/Cargo.toml
bindgen=apps/macos/tools/uniffi-bindgen/target/release/uniffi-bindgen
tmp="$(mktemp -d)"
"$bindgen" generate --library "target/${targets[0]}/release/libmail42_core.dylib" --language swift \
  --config core/uniffi.toml --out-dir "$tmp" 2>&1 | grep -v -i swiftformat || true
test -s "$tmp/Mail42Core.swift"
mkdir -p apps/ios/Mail42/Generated "$tmp/include"
cp "$tmp/Mail42Core.swift" apps/ios/Mail42/Generated/Mail42Core.swift
cp "$tmp/Mail42CoreFFI.h" "$tmp/include/"
cat > "$tmp/include/module.modulemap" <<'MAP'
module Mail42CoreFFI {
    header "Mail42CoreFFI.h"
    export *
}
MAP

out=apps/ios/Mail42CoreFFI.xcframework
rm -rf "$out"
args=()
for t in "${targets[@]}"; do
  args+=(-library "target/$t/release/libmail42_core.a" -headers "$tmp/include")
done
xcodebuild -create-xcframework "${args[@]}" -output "$out"
rm -rf "$tmp"
echo "Kern für das iPhone fertig: $out"
