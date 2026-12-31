#!/bin/bash
# Build and exercise the HTTPS bridge using deterministic in-process fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--build-only) ;;
    *) echo "usage: bash qa/transport.sh [--build-only]" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-transport.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
# Check real SDK signatures separately. The executable links only the fake session.
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Transport.m
xcrun --sdk macosx clang "${flags[@]}" qa/TransportQA.m -framework Foundation -o "$work/transport"
xcrun nm -u "$work/transport" > "$work/imports"
if grep -Eq '_OBJC_CLASS_\$_(NSURLSession|NSURLConnection)$|[[:space:]]_(connect|socket)$' "$work/imports"; then
    echo "FAIL  Offline transport test unexpectedly links a network client." >&2
    exit 1
fi
echo "PASS  Transport compiled with offline session isolation"
if [[ "${1:-}" != --build-only ]]; then "$work/transport"; fi
