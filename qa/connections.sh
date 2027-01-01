#!/bin/bash
# Requires a logged-in Mac for offscreen AppKit controls. No system clipboard,
# network, real credentials, agent configuration or screen capture.
set -euo pipefail
case "${1:-}" in
    ""|--build-only) ;;
    *) echo "usage: bash qa/connections.sh [--build-only]" >&2; exit 2 ;;
esac
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
[[ -x "$compiler" ]] || { echo "Set BLOOD to the Blood 0.0.28 executable." >&2; exit 1; }
compiler="$(readlink -f "$compiler")"
mkdir -p "$root/build"
work="$(mktemp -d "$root/build/.Connections QA.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$work/modules" XDG_CACHE_HOME="$work/cache"
mkdir -p "$work/cache" "$work/test/src" "$work/test/build"
cd "$work/test"
cp "$root/package.blood" .
cp "$root/src/connect.blood" "$root/src/wire.blood" src/
# Run the real path formatter without a desktop event loop or HTTP transport.
cat > src/main.blood <<'BLOOD'
namespace drive
extern service Host {
    fn path_length() -> i32 = "bd_path_length"
    fn path_byte(i:i32) -> i32 = "bd_path_byte"
    fn snippet(choice:i32,text:[u8]) = "bd_snippet"
    fn verify() = "bd_verify"
}
pub fn main() { provide { Host } { prepare_connections(); Host.verify() } }
BLOOD
xcrun --sdk macosx clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -Wall -Wextra -Werror \
    -O2 -c "$root/qa/ConnectionsQA.m" -o QA.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a QA.o
"$compiler" build --release --offline -o "build/Connections QA"
# The fixture uses Security's constants, but storage must remain in memory.
xcrun nm -u "build/Connections QA" > "$work/imports"
if grep -E '_SecItem' "$work/imports"; then
    echo "Unexpected Keychain access in Settings fixture. Refusing to run." >&2
    exit 1
fi
if [[ "${1:-}" != --build-only ]]; then "build/Connections QA"; fi
