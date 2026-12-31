#!/bin/bash
# The test imports Browser.m with fake Launch Services, discovery and AX.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-browser.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Browser.m
xcrun --sdk macosx clang "${flags[@]}" qa/BrowserQA.m -framework Foundation -o "$work/browser"
xcrun nm -u "$work/browser" > "$work/imports"
if grep -E '_(AX|CGEvent|CGPreflight|CGRequest|NSApp|OBJC_CLASS_[$]_NS(Workspace|RunningApplication|URLSession|URLConnection))' "$work/imports"; then
    echo "Unexpected desktop or network API in offline browser test. Refusing to run." >&2
    exit 1
fi
"$work/browser"
