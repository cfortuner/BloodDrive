#!/bin/bash
# Run from an unlocked Mac desktop. Briefly displays test panels.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--build-only) ;;
    *) echo "usage: bash qa/smoke.sh [--build-only]" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-smoke.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
# Smoke.m imports Input.m for test-only visibility of its Carbon registration.
xcrun --sdk macosx clang -DBD_TEST_HOST=1 -fobjc-arc -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0 \
    -Imac qa/Smoke.m qa/Offline.m mac/Host.m mac/Paint.m -framework AppKit -framework Carbon \
    -framework CoreText -framework CoreGraphics -framework QuartzCore -o "$work/smoke"
echo "PASS  Native smoke test compiled"
if [[ "${1:-}" != --build-only ]]; then "$work/smoke"; fi
