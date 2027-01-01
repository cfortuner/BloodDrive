#!/bin/bash
# Default: offline build and pure report tests. The live flag sends up to six generated JPEGs
# and fixed synthetic prompts through the installed Codex app server. It may
# consume subscription usage. No capture, input dispatch or real desktop.
set -euo pipefail
umask 077
live=0
if (( $# )); then
    if [[ $1 != --live-codex-images ]] ||
       { (( $# != 1 )) && [[ $# != 3 || $2 != --model || $3 != gpt-6.1-terra ]]; }; then
        echo 'Usage: bash qa/model-benchmark.sh [--live-codex-images [--model gpt-6.1-terra]]' >&2
        exit 64
    fi
    live=1
fi
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
[[ -x "$compiler" ]] || { echo 'Set BLOOD to Blood 0.0.28.' >&2; exit 1; }
compiler="$(readlink -f "$compiler")"

stage="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-model.XXXXXXXX")"
stage="$(cd "$stage" && pwd -P)"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic BLOOD_NO_VERDICT_CACHE=1
export CLANG_MODULE_CACHE_PATH="$stage/modules" XDG_CACHE_HOME="$stage/cache" TMPDIR="$stage/tmp"
mkdir -p "$XDG_CACHE_HOME" "$TMPDIR" "$stage/app/src" "$stage/app/build" "$stage/run"
cd "$stage/app"
[[ "$("$compiler" version)" == "blood 0.0.28 "* ]] || { echo 'Expected Blood 0.0.28.' >&2; exit 1; }

# Use only the production wire, client, prompt and decoding modules. The
# regular entry point, controller, renderer, capture and input are absent.
cp "$root"/src/{live_contracts,action,capabilities,child,claude,clients,codex,contracts,intent,browser_scope,plan,proposal,provider,registry,rpc,tools,transfer}.blood src/
cp "$root/qa/bench/model.blood.in" src/model.blood
cat > package.blood <<'BLOOD'
Package {
    name: "drive", entry: "drive.main", src: "src", caps: [.Stdio]
    ffi: Ffi {
        symbols: ["bd_*"]
        macos: Link {
            libs: ["bdmodel"], lib_dirs: ["build"]
            frameworks: ["AppKit", "CoreGraphics", "CoreText", "ImageIO", "Security"]
        }
    }
}
BLOOD

# Connections supplies the same validated executable lookup as Studio.
# No window, app event loop, account file reader, or API transport is started.
opts=(-arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 -Wall -Wextra -Werror -I"$root/mac")
xcrun --sdk macosx clang "${opts[@]}" -c "$root/qa/bench/model.m" "$root/mac/Connections.m" "$root/mac/ClientHost.m"
xcrun --sdk macosx libtool -static -o build/libbdmodel.a model.o Connections.o ClientHost.o
"$compiler" build --offline --release -o "$stage/model" > /dev/null
if (( ! live )); then
    "$compiler" test --offline --engine vm -k 'generated benchmark'
    echo 'PASS  Offline benchmark build. No client started or images submitted.'
    exit 0
fi
cd "$stage/run"
# The binary independently requires the same exact flag. Pass neither API
# variables nor arbitrary environment settings. All client stderr is discarded.
/usr/bin/env -i HOME="$HOME" TMPDIR="$TMPDIR" PATH=/usr/bin:/bin "$stage/model" "$@" 2>/dev/null
