#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/setup-preview
mkdir -p "$out"
flags=(-fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Setup.m
xcrun --sdk macosx clang "${flags[@]}" qa/SetupQA.m -framework AppKit -framework QuartzCore \
    -framework CoreGraphics -o "$out/SetupQA"
if xcrun nm -u "$out/SetupQA" | grep -E '(_AXIsProcessTrusted|_CGWindowList|_CGPreflight|_CGRequest|_SecItem|_OBJC_CLASS_\$_(AVCaptureDevice|AVAudioEngine|SFSpeechRecognizer|NSURLSession))'; then
    echo 'Live service linked into setup test' >&2
    exit 1
fi
"$out/SetupQA" "$out"
