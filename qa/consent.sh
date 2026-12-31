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
xcrun --sdk macosx clang -fobjc-arc -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0 \
    -Imac qa/ConsentQA.m -framework AppKit -o "$work/consent"
echo "PASS  Consent test compiled"
if [[ "${1:-}" != --build-only ]]; then "$work/consent"; fi
