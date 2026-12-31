#!/bin/bash
# Exercise a synthetic Dock without requesting Accessibility or reading the desktop.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-grounding.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Grounding.m
xcrun --sdk macosx clang "${flags[@]}" qa/GroundingQA.m -framework Foundation -framework CoreGraphics -o "$work/grounding"
xcrun nm -u "$work/grounding" > "$work/imports"
if grep -E '_(AX|CGDisplay|CGWindowList|CGEvent|NSApp|OBJC_CLASS_[$]_NS(Workspace|RunningApplication))' "$work/imports"; then
    echo "Unexpected desktop service linked into Dock fixture. Refusing to run." >&2
    exit 1
fi
"$work/grounding"
