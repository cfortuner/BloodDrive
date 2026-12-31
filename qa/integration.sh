#!/bin/bash
# Exercise drive.main with in-process input on an unlocked Mac.
#   bash qa/integration.sh               # briefly displays the app
#   bash qa/integration.sh --headless    # stdio MCP audit, UI entry disabled
#   bash qa/integration.sh --export      # also save test-view PNGs under build/
#   bash qa/integration.sh --build-only  # compile without opening windows
set -euo pipefail
case "${1:-}" in
    ""|--build-only|--headless|--export) ;;
    *) echo "usage: bash qa/integration.sh [--build-only|--headless|--export]" >&2; exit 2 ;;
esac
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
if [[ ! -x "$compiler" ]]; then
    echo "Use Blood 0.0.28. Set BLOOD to its executable or see Build.command." >&2
    exit 1
fi
compiler="$(readlink -f "$compiler")"
mkdir -p "$root/build"
stage="$(mktemp -d "$root/build/.Integration Test.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/modules"
export XDG_CACHE_HOME="$stage/cache"
mkdir -p "$stage/cache" "$stage/checkout/build"
cd "$stage/checkout"
cp -R "$root/src" "$root/package.blood" .

# Link the production Blood sources against the instrumented native host.
# The observer forwards every label to the normal painter.
opts=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror -I"$root/mac")
if [[ "${1:-}" == --headless ]]; then opts+=(-DBD_AUDIT_HEADLESS=1); fi
xcrun --sdk macosx clang "${opts[@]}" -Dbd_label=paint_label -c "$root/mac/Paint.m" -o Paint.o
xcrun --sdk macosx clang "${opts[@]}" -DBD_TEST_HOST=1 -c "$root/qa/Integration.m" -o Integration.o
xcrun --sdk macosx clang "${opts[@]}" -DBD_SCRIPTED_VOICE=1 \
    -Dbd_app_open=offline_app_open -Dbd_app_state=offline_app_state \
    -Dbd_app_close=offline_app_close -Dbd_app_reset=offline_app_reset \
    -Dbd_web_open=offline_web_open -Dbd_web_search=offline_web_search \
    -Dbd_web_state=offline_web_state -Dbd_web_reset=offline_web_reset \
    -Dbd_provider=offline_provider -Dbd_confirm=offline_confirm \
    -c "$root/qa/Offline.m" -o Offline.o
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o Integration.o Offline.o
"$compiler" build --release --offline -o build/Integration
if [[ "${1:-}" == --build-only ]]; then exit 0; fi
if [[ "${1:-}" == --headless ]]; then
    mkdir "$stage/home"
    /usr/bin/env -i HOME="$stage/home" PATH=/usr/bin:/bin /usr/bin/perl \
        "$root/qa/audit/headless.pl" mac "$stage/checkout/build/Integration"
    exit 0
fi
if [[ "${1:-}" == --export ]]; then
    out="$(mktemp -d "$root/build/integration.XXXXXXXX")"
    echo "Saving test view PNGs to $out"
    cd "$out"
    export BD_INTEGRATION_EXPORT=1
else
    unset BD_INTEGRATION_EXPORT
fi
# Exercise both startup modes and both steering paths. No real app launcher,
# browser, provider, client, speech, control or capture implementation is linked.
unset BD_QA_CONNECTED BD_QA_STEERING
BD_QA_STEERING=typed "$stage/checkout/build/Integration"
BD_QA_STEERING=voice "$stage/checkout/build/Integration"
"$stage/checkout/build/Integration"
BD_QA_CONNECTED=1 "$stage/checkout/build/Integration"
