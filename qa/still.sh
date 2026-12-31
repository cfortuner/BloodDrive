#!/bin/bash
# Exercise stills, local change detection and continuous sharing without a desktop.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-still.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT

flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
# Check the production bindings against the SDK separately. The test executable
# uses fixtures for every ScreenCaptureKit object and never links that framework.
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Still.m
xcrun --sdk macosx clang "${flags[@]}" qa/StillQA.m \
    -framework Foundation -framework CoreGraphics -framework ImageIO \
    -framework CoreMedia -framework CoreVideo -o "$work/still"
xcrun nm -u "$work/still" > "$work/imports"
xcrun otool -L "$work/still" > "$work/frameworks"
if grep -Fq "ScreenCaptureKit.framework" "$work/frameworks" ||
   grep -E '_CG(PreflightScreenCaptureAccess|RequestScreenCaptureAccess|Display|WindowList)|_OBJC_CLASS_[$]_(SC|NSWorkspace|NSRunningApplication|NSPasteboard|NSURLSession|NSURLConnection)| U _(connect|socket)$' "$work/imports"; then
    echo "Unexpected screen, clipboard or network API linked into the offline test. Refusing to run." >&2
    exit 1
fi
"$work/still"
