#!/bin/bash
# Standalone target self-test. No Studio linkage, provider, UI or device access.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-visible.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-std=c99 -Wall -Wextra -Werror -pedantic -O2)
cc "${flags[@]}" qa/visible/{Shop,Replay}.c -o "$work/replay"
nm -u "$work/replay" > "$work/imports"
if grep -E '(_bd_|AXUIElement|CGEvent|OBJC_CLASS|connect|socket|curl|popen|system|execve|posix_spawn)' "$work/imports"; then
    echo "Unexpected service import in fixture." >&2
    exit 1
fi
"$work/replay" "$@"
