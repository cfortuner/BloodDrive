#!/bin/bash
# Test Consent.m in isolation with fake Mac windows and synthetic configuration.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--build-only) ;;
    *) echo "usage: bash qa/consent.sh [--build-only]" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-consent.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0 -Imac)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Consent.m
xcrun --sdk macosx clang "${flags[@]}" qa/ConsentQA.m -framework Foundation -o "$work/consent"
xcrun nm -u "$work/consent" > "$work/imports"
if grep -E '_(AX|CGEvent|CGDisplay|CGWindow|CGRequest|CGPreflight|NSApp|OBJC_CLASS_[$]_(AV|SF|SCStream|NS(Alert|Application|Workspace|RunningApplication|Screen|Window|Button|View|URLSession)))' "$work/imports"; then
    echo 'Unexpected live UI, input, capture or network dependency in consent test.' >&2
    exit 1
fi
echo "PASS  Consent production syntax and isolated test build"
if [[ "${1:-}" != --build-only ]]; then "$work/consent"; fi
