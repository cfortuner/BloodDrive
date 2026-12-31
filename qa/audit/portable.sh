#!/bin/bash
# The Linux headless module is portable. Build it in isolation on this host,
# preserving any existing Linux build and never opening an X11 display.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd -P)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/bd-port-audit.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
if [[ -z "${BLOOD:-}" && -x "$root/.blood/toolchain/blood" ]]; then
    export BLOOD="$root/.blood/toolchain/blood"
fi
mkdir -p "$stage/scripts" "$stage/home"
cp "$root/scripts/build-linux.sh" "$stage/scripts/"
cp -R "$root/src" "$root/linux" "$stage/"
echo "Testing the headless protocol on $(uname -sm)"
bash "$stage/scripts/build-linux.sh" --headless
/usr/bin/env -i HOME="$stage/home" PATH=/usr/bin:/bin /usr/bin/perl \
    "$root/qa/audit/headless.pl" portable "$stage/build/linux/blooddrive"
