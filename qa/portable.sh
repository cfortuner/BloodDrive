#!/bin/bash
# Exercise the protocol, planner and safety checks without linking a desktop host.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
stage="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-portable.XXXXXXXX")"
stage="$(cd "$stage" && pwd -P)"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic BLOOD_NO_VERDICT_CACHE=1
export XDG_CACHE_HOME="$stage/cache" TMPDIR="$stage/tmp"
mkdir -p "$XDG_CACHE_HOME" "$TMPDIR" "$stage/check/src"
if [[ ! -x "$compiler" || "$("$compiler" version)" != "blood 0.0.28 "* ]]; then
    echo "Set BLOOD to a native Blood 0.0.28 compiler for this platform." >&2
    exit 1
fi
compiler="$(readlink -f "$compiler")"
cd "$stage/check"

# A library needs no entry point, native bindings, dependencies, or capabilities.
printf '%s\n' 'Package { name: "drive", src: "src", caps: [] }' > package.blood
cp "$root"/src/{contracts,tools,rpc,wire,provider,context,follow,sse,plan,action,intent,destination,transfer,proposal,perception,steering,searchroute}.blood src/
"$compiler" check --offline
"$compiler" lint
"$compiler" test --offline --engine vm
"$compiler" test --offline --release --guard
echo "PASS  Protocol, tools, actions, routing, destinations, transfers, providers and stdio (VM and guarded native)"
