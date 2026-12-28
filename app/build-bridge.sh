#!/bin/sh
# Baut die Rust-Brücke und legt die Bibliothek nach build/lib/<Konfiguration>.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
if [ "${CONFIGURATION:-Debug}" = "Release" ]; then flag=--release; dir=release; else flag=; dir=debug; fi
export CARGO_TARGET_DIR="$root/build/target" MACOSX_DEPLOYMENT_TARGET=26.0
# Keine Pfade des Bau-Rechners im Programm; \037 trennt die Flags, auch bei Leerzeichen.
CARGO_ENCODED_RUSTFLAGS="$(printf -- '--remap-path-prefix=%s=/home\037--remap-path-prefix=%s=/brimsy' "$HOME" "$root")"
export CARGO_ENCODED_RUSTFLAGS
cd "$root/bridge"
# GitHubs Mac-Images haben cargo nicht in ~/.cargo/bin, sondern im PATH.
cargo="$HOME/.cargo/bin/cargo"
[ -x "$cargo" ] || cargo="$(command -v cargo)"
nice -n 15 "$cargo" build -j4 --locked $flag
mkdir -p "$root/build/lib/${CONFIGURATION:-Debug}"
# App und Tests rufen dieses Skript: erst daneben, dann in einem Schritt tauschen.
lib="$root/build/lib/${CONFIGURATION:-Debug}/libbrimsy_bridge.a"
cp -p "$CARGO_TARGET_DIR/$dir/libbrimsy_bridge.a" "$lib.$$"
mv -f "$lib.$$" "$lib"
