#!/bin/bash
# Exercise the production voice bridge, streaming adapter, codec and visible
# stepper together. No live settings, devices, network, desktop or events.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-voice-bridge.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0 -Imac)
xcrun --sdk macosx clang "${flags[@]}" -DBD_VOICE_BRIDGE_QA qa/VoiceQA.m qa/RealtimeQA.m \
    qa/VisibleNativeQA.m qa/visible/Shop.c mac/RealtimeCodec.m \
    -framework Foundation -framework CoreGraphics -o "$work/bridge"
xcrun nm -u "$work/bridge" > "$work/imports"
if grep -E '_(AX|CGEvent|CGWarp|CGWindow|CGDisplay|CGPreflight|CGRequest|CGCursor|AudioUnit|AVMediaTypeAudio|NSApp|NSWorkspace|LSOpen|SecItem)|_OBJC_CLASS_[$]_(AV|SF|SCStream|SCScreenshot|NS(Workspace|Alert|Application|RunningApplication|Window|Panel|Pasteboard|Event|Screen|URLSession$|URLSessionWebSocket|URLSessionTask|URLConnection))|[[:space:]]_(socket|connect)$' "$work/imports"; then
    echo 'Unexpected live dependency in offline voice bridge. Refusing to run.' >&2
    exit 1
fi
/usr/bin/env -i HOME="$work" PATH=/usr/bin:/bin "$work/bridge"
