#!/bin/bash
# Exercise the production native stepper with a synthetic Dock and shop.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-visible-native.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
# Inspect the production object too. A cursor read or warp hidden behind
# the test seams would be absent from the fixture executable.
xcrun --sdk macosx clang "${flags[@]}" -c mac/Visible.m -o "$work/visible.o"
xcrun nm -u "$work/visible.o" > "$work/production-imports"
if grep -E '_(CGEvent|CGWarp|CGCursor|CGAssociateMouse|OBJC_CLASS_[$]_NSEvent)' "$work/production-imports"; then
    echo "The native stepper must use the agent cursor and guarded input primitives." >&2
    exit 1
fi
xcrun --sdk macosx clang "${flags[@]}" -I mac qa/VisibleNativeQA.m qa/visible/Shop.c \
    -framework Foundation -framework CoreGraphics -o "$work/visible-native"
xcrun nm -u "$work/visible-native" > "$work/imports"
if grep -E '_(AX|CGEvent|CGWarp|CGWindow|CGDisplay|CGPreflight|CGRequest|CGCursor|IsSecureEventInput|NSApp|NSWorkspace|LSOpen|OBJC_CLASS_[$]_NS(Workspace|Application|RunningApplication|Window|Panel|Pasteboard|Event|Screen|URLSession|URLConnection))' "$work/imports"; then
    echo "Unexpected live API in offline native visible-step test. Refusing to run." >&2
    exit 1
fi
"$work/visible-native"
