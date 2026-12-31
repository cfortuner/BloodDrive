#!/bin/bash
# Measure local Blood decisions in a fresh release build without desktop bindings.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
[[ -x "$compiler" ]] || { echo 'Set BLOOD to Blood 0.0.28.' >&2; exit 1; }
compiler="$(readlink -f "$compiler")"

stage="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-latency.XXXXXXXX")"
stage="$(cd "$stage" && pwd -P)"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic BLOOD_NO_VERDICT_CACHE=1
export XDG_CACHE_HOME="$stage/cache" TMPDIR="$stage/tmp"
mkdir -p "$XDG_CACHE_HOME" "$TMPDIR" "$stage/check/src"
cd "$stage/check"
version="$("$compiler" version)"
[[ "$version" == "blood 0.0.28 "* ]] || { echo "Expected Blood 0.0.28. Found $version." >&2; exit 1; }

printf '%s\n' 'Package { name: "drive", entry: "drive.main", src: "src", caps: [.Stdio] }' > package.blood
cp "$root"/src/{live_contracts,action,destination,intent,perception}.blood src/
cp "$root/qa/bench/latency.blood.in" src/latency.blood
"$compiler" test --offline --engine vm
"$compiler" build --offline --release -o "$stage/latency"
echo "Local decisions | $version | release | $(uname -sm) | CPU=$BLOOD_CPU"
echo "Elapsed microseconds including timer overhead. Synthetic inputs, no real waits, devices, app actions or model calls."
/usr/bin/env -i PATH=/usr/bin:/bin "$stage/latency"
