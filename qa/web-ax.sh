#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-web-ax.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/WebAX.m
xcrun --sdk macosx clang "${flags[@]}" qa/WebAXQA.m -framework Foundation -framework CoreGraphics -o "$work/web-ax"
xcrun nm -u "$work/web-ax" > "$work/imports"
if grep -E '_(AX|CGEvent|CGPreflight|CGRequest|IsSecureEventInput|NSApp|NSWorkspace|OBJC_CLASS_[$]_NS(Workspace|RunningApplication))' "$work/imports"; then
    echo "Live input API in offline AX test" >&2
    exit 1
fi
"$work/web-ax"
