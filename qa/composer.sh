#!/bin/bash
# Exercise real composer logic against a synthetic app, AX tree and clipboard.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-composer.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Composer.m
xcrun --sdk macosx clang "${flags[@]}" qa/ComposerQA.m -framework Foundation -o "$work/composer"
xcrun nm -u "$work/composer" > "$work/imports"
if grep -E '_(AX|CGEvent|CGPreflight|CGRequest|IsSecureEventInput|NSApp|NSWorkspace|NSPasteboard|OBJC_CLASS_[$]_NS(Workspace|RunningApplication|Pasteboard|OpenPanel|Window|Panel|URLSession))' "$work/imports"; then
    echo "Unexpected desktop API in offline composer test. Refusing to run." >&2
    exit 1
fi
"$work/composer" "$work"
