#!/bin/bash
# Drive the production Blood loop through synthetic approvals, JPEGs, provider
# replies and reviewed input. The only production Mac object linked is Paint.o.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
[[ -x "$compiler" ]] || { echo 'Set BLOOD to Blood 0.0.28.' >&2; exit 1; }
compiler="$(readlink -f "$compiler")"
mkdir -p "$root/build"
stage="$(mktemp -d "$root/build/.Control QA.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/modules" XDG_CACHE_HOME="$stage/cache"
mkdir -p "$stage/cache" "$stage/checkout/build" "$stage/home"
cd "$stage/checkout"
cp -R "$root/src" "$root/package.blood" .

opts=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror -I"$root/mac")
xcrun --sdk macosx clang "${opts[@]}" -Dbd_label=paint_label -c "$root/mac/Paint.m" -o Paint.o
xcrun --sdk macosx clang "${opts[@]}" -c "$root/qa/ControlLoop.m" -o ControlLoop.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o ControlLoop.o
"$compiler" build --release --offline -o build/ControlLoop
# Reject accidental linkage to real app switching, input, capture, permission or network APIs.
xcrun nm -u build/ControlLoop > "$stage/imports"
if grep -E '_CG(Event|Preflight|RequestScreen|WindowList)|_AX(UIElement|IsProcessTrusted)|_OBJC_CLASS_[$]_(NSEvent|NSWorkspace|NSRunningApplication|SCStream|SCShareableContent|SCScreenshotManager|NSURLSession|SFSpeechRecognizer|AVAudioEngine)' "$stage/imports"; then
    echo "Unexpected desktop or network symbol in offline controller test." >&2
    exit 1
fi
if [[ "${1:-}" == --build-only ]]; then exit 0; fi

# Each case starts a new process. Drop inherited credentials and settings.
if [[ $# == 0 ]]; then
    set -- success default-text after-denial partial partial-stop partial-stale \
             no-provider text-gateway missing-model unknown-model lost-provider no-access deny-capture restricted blocked \
             invalid unsupplied stop-http stale-capture stale-done unchanged-done \
             focus-http takeover-http focus-review takeover-review quit-http \
             settle-fast settle-burst settle-busy settle-unknown \
             tab-once tab-double tab-reuse tab-decline tab-stale tab-expired \
             tab-stop tab-stop-after tab-target single-auto single-review single-nav-switch \
             loading loading-limit loading-stop late-http late-image \
             human-ready credentials steer-review voice-stop voice-revise \
             decline stale-review stop-review stale-plan stale-approval expired unchanged transient limit \
             single-switch cross-auto cross-review cross-navigate cross-deny cross-empty cross-invalid-list \
             cross-unknown cross-self cross-name cross-stop-preview cross-stale-pin cross-wrong-focus \
             cross-expired cross-pin-fail cross-stop cross-decline cross-limit cross-switch cross-epoch-http cross-epoch-pin \
             fresh-zero fresh-nonfinite fresh-display fresh-auto fresh-epoch fresh-slow-check fresh-no-review \
             fresh-marker fresh-stop-moving fresh-takeover fresh-revoke fresh-swap-plan fresh-swap-review \
             fresh-swap-motion fresh-stale fresh-duplicate fresh-padding fresh-substring fresh-repeat \
             fresh-cycle fresh-no-receipt fresh-partial-focus fresh-thumbnail-once fresh-thumbnail-twice \
             fresh-screen-guide fresh-screen-answer fresh-measuring fresh-measure-timeout fresh-measure-lost \
             drag-success drag-stop drag-swap drag-decline drag-unsolicited drag-reversed \
             proof-type proof-check proof-uncheck proof-unavailable proof-mismatch proof-swap \
             return-proof-match return-proof-unavailable return-proof-mismatch \
             bedrock-success bedrock-fresh-screen-guide bedrock-fresh-screen-answer bedrock-deny-capture \
             bedrock-stop-http bedrock-cross-epoch-http
fi
failed=0
for trial in "$@"; do
    if ! /usr/bin/env -i HOME="$stage/home" CASE="$trial" PATH=/usr/bin:/bin build/ControlLoop; then
        failed=$((failed+1))
    fi
done
echo "Control QA: $(($# - failed))/$# passed"
[[ "$failed" == 0 ]]
