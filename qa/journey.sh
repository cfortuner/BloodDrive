#!/bin/bash
# Run the actual Blood main loop, renderer and planner. Only the painter is
# linked from mac/. All device, app, speech and provider ports are synthetic.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
metrics=0
exec 3>&1
if [[ "${1:-}" == --metrics ]]; then
    shift
    metrics=1
    exec 3>&2 # reserve stdout for the tab-separated measurements
fi
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
[[ -x "$compiler" ]] || { echo 'Set BLOOD to Blood 0.0.28.' >&2; exit 1; }
compiler="$(readlink -f "$compiler")"
mkdir -p "$root/build"
stage="$(mktemp -d "$root/build/.Journey.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/modules" XDG_CACHE_HOME="$stage/cache"
mkdir -p "$stage/cache" "$stage/checkout/build" "$stage/home"
cd "$stage/checkout"
cp -R "$root/src" "$root/package.blood" .

opts=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror -I"$root/mac")
xcrun --sdk macosx clang "${opts[@]}" -Dbd_label=paint_label -Dbd_line=paint_line -c "$root/mac/Paint.m" -o Paint.o
xcrun --sdk macosx clang "${opts[@]}" -c "$root/qa/Journey.m" -o Journey.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o Journey.o
"$compiler" build --release --offline -o build/Journey >&3
xcrun nm -u build/Journey > "$stage/imports"
if grep -E '_CG(EventPost|EventCreate|Preflight|RequestScreen|WindowList)|_AX(UIElement|IsProcessTrusted)|_OBJC_CLASS_[$]_(NSWorkspace|NSRunningApplication|SCStream|SCShareableContent|SCScreenshotManager|NSURLSession|SFSpeechRecognizer|AVAudioEngine)' "$stage/imports"; then
    echo "Unexpected desktop or network symbol in offline journey test." >&2
    exit 1
fi
if [[ "${1:-}" == --build-only ]]; then exit 0; fi

# A clean process per scenario, with no inherited account or provider settings.
if [[ $# == 0 ]]; then
    set -- visible-stop-launch visible-stop-pending visible-resume live-typed \
           stop-square stop-voice stale-reply intent-typed intent-voice transfer stop-transfer control-ready \
           no-planner direct-notes model-act model-stop model-invented model-superseded \
           model-control model-unverified model-takeover-first replace-takeover replace-wait \
           session-takeover session-stop session-epoch session-gate \
           session-stale session-model-stop session-model-epoch session-fast-final \
           session-continuation-before session-continuation-after \
           session-settings-typed session-settings-voice session-settings-same session-settings-cancel \
           session-settings-decline session-settings-stop session-settings-drift session-settings-expire \
           bedrock-model-act bedrock-model-stop bedrock-model-invented bedrock-model-superseded \
           bedrock-model-control bedrock-intent-voice bedrock-stop-square bedrock-control-ready \
           bedrock-auth bedrock-mismatch
fi
if ((metrics)); then
    printf 'trial\tinput\ttick_ms\taction_ms\tverified_ms\tstop_check_ms\tactions\tchecks\tposts\tstale\ttrace\n'
fi
failed=0
score_id=0
for trial in "$@"; do
    if [[ ${JOURNEY_SCORE:-0} == 1 ]]; then score_id=$((score_id+1)); fi
    if ! /usr/bin/env -i HOME="$stage/home" CASE="$trial" JOURNEY_METRICS="$metrics" \
        JOURNEY_SCORE="$score_id" PATH=/usr/bin:/bin build/Journey; then
        failed=$((failed+1))
    fi
done
echo "Journey QA: $(($# - failed))/$# passed" >&3
[[ "$failed" == 0 ]]
