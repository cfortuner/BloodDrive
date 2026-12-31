#!/bin/bash
# Run drive.main offline with mock input, consent, stills, speech, SSE and HTTP.
# Simulated mode and input events include a Return in the same chat after
# declining Screen, verifying that explicit screen access is one turn only.
# This host has no credentials, desktop clients, audio input or native windows.
# A simulated clock drives stream sampling, turn-taking, timeouts and suspension.
# TRACE_LABELS=1 prints labels from the last frame of each active scenario.
# PNGs show Blood's renderer. Speech stays off the overlay and out of the
# native editor. The mic sends only the final question in a text-only request.
# No app launch, key, screen permission, or active desktop is required.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
if [[ ! -x "$compiler" ]]; then
    echo "Use Blood 0.0.28. Set BLOOD to its executable or see Build.command." >&2
    exit 1
fi
compiler="$(readlink -f "$compiler")"
out="${OUTPUT_DIR:-$root/build/assistant}"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
stage="$(mktemp -d "$out/.assistant.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/modules"
export XDG_CACHE_HOME="$stage/cache"
mkdir -p "$stage/cache" "$stage/checkout/build"
cd "$stage/checkout"
cp -R "$root/src" "$root/package.blood" .

# Only the production painter is linked. Observe its labels before forwarding.
opts=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror -I"$root/mac")
xcrun --sdk macosx clang "${opts[@]}" -Dbd_label=paint_label -c "$root/mac/Paint.m" -o Paint.o
xcrun --sdk macosx clang "${opts[@]}" -c "$root/qa/Assistant.m" -o Assistant.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o Assistant.o
"$compiler" build --release --offline -o build/Assistant
build/Assistant
cp idle.png connected.png offline.png thinking.png text.png vision.png \
    listening.png dictation.png plan1.png plan2.png live.png conversation.png voice-screen.png "$out/"
echo "Synthetic assistant previews in $out"
