#!/bin/bash
# Compile the production boundary. Only execute the synthetic Foundation fixture.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-audio.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0 -Imac)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/RealtimeAudio.m
xcrun --sdk macosx clang "${flags[@]}" qa/RealtimeAudioQA.m -framework Foundation -o "$work/test"
xcrun nm -u "$work/test" > "$work/imports"
if grep -E '_AVMediaTypeAudio|_AVAudio|_OBJC_CLASS_[$]_(AV|SF|NSAlert|NSApplication)' "$work/imports"; then
    echo 'Unexpected device or UI dependency. Refusing to run.' >&2
    exit 1
fi
if [[ "${1:-}" != --build-only ]]; then "$work/test"; fi
