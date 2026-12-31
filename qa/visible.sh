#!/bin/bash
# Standalone target self-test. No Studio linkage, provider, UI or device access.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-visible.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
if [[ "${1:-}" == --build-only ]]; then
    mkdir -p build
    xcrun --sdk macosx clang -Wall -Wextra -Werror -fobjc-arc -fno-modules -O2 \
        -mmacosx-version-min=15.0 qa/visible/{Shop.c,Composer.c,Fixture.m} \
        -framework AppKit -framework Foundation -o build/VisibleFixture
    nm -u build/VisibleFixture > "$work/imports"
    if grep -E '(_bd_|AXUIElement|CGEvent|NSPasteboard|NSURLSession|connect|socket|curl)' "$work/imports"; then
        echo "Unexpected service import in manual target." >&2
        exit 1
    fi
    exit 0
fi
flags=(-std=c99 -Wall -Wextra -Werror -pedantic -O2)
cc "${flags[@]}" qa/visible/{Shop,Composer,Replay}.c -o "$work/replay"
nm -u "$work/replay" > "$work/imports"
if grep -E '(_bd_|AXUIElement|CGEvent|OBJC_CLASS|connect|socket|curl|popen|system|execve|posix_spawn)' "$work/imports"; then
    echo "Unexpected service import in fixture." >&2
    exit 1
fi
"$work/replay" "$@"
if [[ $# == 0 ]]; then
    if command -v node >/dev/null; then
        node qa/visible/BrowserReplay.cjs
    else
        echo "Skipped synthetic DOM checks. Node 20 or newer is needed." >&2
    fi
fi
