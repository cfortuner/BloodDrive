#!/bin/bash
# No speech, audio or UI framework is linked to the test executable.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-voice.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0 -Imac)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Voice.m
xcrun --sdk macosx clang "${flags[@]}" qa/VoiceQA.m -framework Foundation -o "$work/voice"
xcrun nm -u "$work/voice" > "$work/imports"
if grep -E '_AVMediaTypeAudio|_OBJC_CLASS_[$]_(AV|SF|NSAlert|NSApplication)' "$work/imports"; then
    echo 'Unexpected audio, speech or modal dependency. Refusing to run.' >&2
    exit 1
fi
/usr/bin/env -i HOME="$work" PATH=/usr/bin:/bin "$work/voice"
