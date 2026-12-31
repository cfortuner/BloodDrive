#!/bin/bash
# Compile the actual SDK boundary. Link only the fake devices and socket in QA.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--build-only) ;;
    *) echo "usage: bash qa/realtime.sh [--build-only]" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-realtime.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Realtime.m
xcrun --sdk macosx clang "${flags[@]}" qa/RealtimeQA.m mac/RealtimeCodec.m \
    -framework Foundation -framework ImageIO -framework CoreGraphics -o "$work/realtime"
xcrun nm -u "$work/realtime" > "$work/imports"
if grep -Eq '_OBJC_CLASS_\$_(NSURLSession|NSURLSessionWebSocketTask|NSURLConnection|NSAlert|NSScreen|SCStream|SCScreenshotManager|AVAudioEngine|AVCaptureDevice)$|[[:space:]]_(connect|socket|AudioUnitInitialize|CGDisplayIsActive|CGDisplayCreateImage|CGWindowListCreateImage)$' "$work/imports"; then
    echo "FAIL  Realtime fixture unexpectedly links network, UI, capture or audio." >&2
    exit 1
fi
echo "PASS  Realtime transport compiled with in-process socket and audio fixtures"
if [[ "${1:-}" != --build-only ]]; then "$work/realtime"; fi
