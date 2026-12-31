#!/bin/bash
# Exercise the Blood session and renderer using only scripted Realtime events.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
[[ -x "$compiler" ]] || { echo 'Set BLOOD to Blood 0.0.28.' >&2; exit 1; }
compiler="$(readlink -f "$compiler")"
mkdir -p "$root/build"
stage="$(mktemp -d "$root/build/.Realtime QA.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/modules" XDG_CACHE_HOME="$stage/cache"
mkdir -p "$stage/cache" "$stage/checkout/build" "$stage/home"
cd "$stage/checkout"
cp -R "$root/src" "$root/package.blood" .

opts=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror -I"$root/mac")
xcrun --sdk macosx clang "${opts[@]}" -Dbd_label=paint_label -Dbd_box=paint_box -c "$root/mac/Paint.m" -o Paint.o
stubs=(-DBD_QA_REALTIME)
for port in provider voice_start voice_state voice_cancel stream_screen_start stream_screen_stop \
            still_start still_state still_delta still_length still_byte still_accept still_cancel; do
    stubs+=("-Dbd_${port}=offline_${port}")
done
xcrun --sdk macosx clang "${opts[@]}" "${stubs[@]}" -c "$root/qa/Offline.m" -o Offline.o
xcrun --sdk macosx clang "${opts[@]}" -c "$root/qa/RealtimeLoop.m" -o RealtimeLoop.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o Offline.o RealtimeLoop.o
"$compiler" build --release --offline -o build/RealtimeLoop

# Reject accidental linkage to physical input, accounts, capture, UI or network APIs.
xcrun nm -u build/RealtimeLoop > "$stage/imports"
if grep -E '_CG(EventPost|EventCreate|Preflight|RequestScreen|WindowList)|_AX(UIElement|IsProcessTrusted)|_SecItem|_(socket|connect)$|_OBJC_CLASS_[$]_(NSWorkspace|NSRunningApplication|NSApplication|NSWindow|NSAlert|SCStream|SCShareableContent|SCScreenshotManager|NSURLSession|NSURLConnection|SFSpeechRecognizer|AVAudio|AVCapture)' "$stage/imports"; then
    echo 'Unexpected live service in offline Realtime loop.' >&2
    exit 1
fi
if [[ "${1:-}" == --build-only ]]; then exit 0; fi

for trial in flow local-to-live fast-interrupt no-transcript oversize declined denied stop-opening meter-click stop-click \
             screen-flow screen-unchanged screen-display screen-stop-opening screen-revoked screen-rejected \
             screen-ready-stop screen-ready-provider screen-ready-display screen-ready-revoke screen-ready-expire \
             stop toggle clear suspend quit network provider-change deadline focus-loss; do
    /usr/bin/env -i HOME="$stage/home" CASE="$trial" PATH=/usr/bin:/bin build/RealtimeLoop
done
