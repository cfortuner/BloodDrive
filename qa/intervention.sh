#!/bin/bash
# Check the production binding, then test only against fake HID and AppKit ports.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-intervention.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Intervention.m
xcrun --sdk macosx clang "${flags[@]}" qa/InterventionQA.m -framework Foundation -o "$work/intervention"
xcrun nm -u "$work/intervention" > "$work/imports"
if grep -E '_(AX|CGEvent|CGWarp|CGWindow|CGPreflight|CGRequest|NSApp|OBJC_CLASS_[$]_NS(Event|Window|Application|Workspace))' "$work/imports"; then
    echo "Unexpected system input API in offline intervention test. Refusing to run." >&2
    exit 1
fi
"$work/intervention"
