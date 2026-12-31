#!/bin/bash
# Synthetic only. Never link desktop windows, HID, Accessibility or live capture.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
if [[ ! -x "$compiler" ]]; then echo 'Set BLOOD to the Blood 0.0.28 executable.' >&2; exit 1; fi
compiler="$(readlink -f "$compiler")"
out="${OUTPUT_DIR:-$root/build/marker}"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
stage="$(mktemp -d "$out/.marker.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/modules" XDG_CACHE_HOME="$stage/cache"
mkdir "$stage/checkout" "$stage/cache" "$stage/home"
cd "$stage/checkout"
mkdir build
cp -R "$root/src" .
cp "$root/qa/MarkerPreview.blood" src/
cp "$root/package.blood" .
# Replace only the executable entry point. Session.render remains intact.
sed '/^pub fn main()/,$d' "$root/src/main.blood" > src/main.blood
args=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -fno-modules -O2 -Wall -Wextra -Werror -I"$root/mac")
xcrun --sdk macosx clang "${args[@]}" -fsyntax-only "$root/mac/Marker.m" "$root/mac/Input.m"
xcrun --sdk macosx clang "${args[@]}" -c "$root/mac/Paint.m" "$root/qa/MarkerQA.m" "$root/qa/Offline.m"
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o MarkerQA.o Offline.o
"$compiler" build --release --offline -o build/marker
xcrun nm -u build/marker > imports
if grep -E '_(AX|CGEvent|CGWarp|CGWindowList|CGDisplay|CGPreflight|CGRequest|IsSecureEventInput|NSApp|OBJC_CLASS_[$]_(NSWindow|NSPanel|NSScreen|NSWorkspace|NSRunningApplication|SCStream|AVAudioEngine))' imports; then
    echo "Unexpected desktop import in marker previews." >&2
    exit 1
fi
/usr/bin/env -i HOME="$stage/home" PATH=/usr/bin:/bin build/marker
cp ./*.png "$out/"
echo "Synthetic marker previews in $out"
