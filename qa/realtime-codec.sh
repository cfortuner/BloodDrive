#!/bin/bash
# Synthetic JSON, JPEG and PCM only. No transport, microphone, playback or credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--build-only) ;;
    *) echo "usage: bash qa/realtime-codec.sh [--build-only]" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-rtcodec.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun --sdk macosx clang -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror \
    qa/RealtimeCodecQA.m mac/RealtimeCodec.m -framework Foundation -framework ImageIO -framework CoreGraphics -o "$work/codec"
xcrun nm -u "$work/codec" > "$work/imports"
if grep -Eq 'NSURLSession|NSURLConnection|AVAudio|AudioQueue|[[:space:]]_(connect|socket)$' "$work/imports"; then
    echo "FAIL  Unexpected network or audio device binding in codec test." >&2
    exit 1
fi
if [[ "${1:-}" != --build-only ]]; then "$work/codec"; fi
