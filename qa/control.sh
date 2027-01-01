#!/bin/bash
# Production syntax check plus a headless build with all OS input APIs replaced.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-control.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Control.m
xcrun --sdk macosx clang "${flags[@]}" qa/ControlQA.m qa/ControlReview.m \
    -framework Foundation -framework CoreGraphics -o "$work/control"
xcrun nm -u "$work/control" > "$work/imports"
if grep -E '_(AX|CGEvent|CGWarp|CGWindowList|CGDisplay|CGPreflight|CGRequest|IsSecureEventInput|NSApp|NSWorkspace|OBJC_CLASS_[$]_NS(Workspace|RunningApplication))' "$work/imports"; then
    echo "Unexpected system input API in offline control test. Refusing to run." >&2
    exit 1
fi
"$work/control"
