#!/bin/bash
# Synthetic transfer state machine. Link Foundation only, no UI or live files.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-transfer.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0 -Imac)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Transfer.m
xcrun --sdk macosx clang "${flags[@]}" qa/TransferQA.m -framework Foundation -o "$work/transfer"
xcrun nm -u "$work/transfer" > "$work/imports"
if grep -E '_(AX|CGEvent|CGDisplay|CGWindow|NSApp|OBJC_CLASS_[$]_(NS(Application|Workspace|RunningApplication|OpenPanel|Window|Panel|Pasteboard|URLSession)))' "$work/imports"; then
    echo 'Unexpected UI, input or network dependency in transfer test.' >&2
    exit 1
fi
"$work/transfer" "$work"
