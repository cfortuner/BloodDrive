#!/bin/bash
# Default: offline target self-test. Only --storefront opens a window.
set -euo pipefail
cd "$(dirname "$0")/.."
store=build/Storefront.app
target="$store/Contents/MacOS/Storefront"
if [[ "${1:-}" == --storefront ]]; then
    [[ $# == 1 ]] || exit 2
    if [[ ! -x "$target" ]]; then
        echo "Build first with bash qa/visible.sh --build-only" >&2
        exit 1
    fi
    codesign --verify --strict -R='identifier "local.qa.Storefront"' "$store"
    exec "$target"
fi
if [[ $# != 0 && "${1:-}" != --build-only && "${1:-}" != --trace ]]; then
    echo "Usage: bash qa/visible.sh [--build-only | --storefront | --trace SEED]" >&2
    exit 2
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-visible.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
if [[ "${1:-}" == --build-only ]]; then
    [[ $# == 1 ]] || exit 2
    mkdir -p "$store/Contents/MacOS"
    mac=(-Wall -Wextra -Werror -fobjc-arc -fno-modules -O2 -mmacosx-version-min=15.0)
    xcrun --sdk macosx clang "${mac[@]}" qa/visible/{Shop.c,Composer.c,Fixture.m} \
        -framework AppKit -framework Foundation -o build/VisibleFixture
    nm -u build/VisibleFixture > "$work/imports"
    if grep -E '(_bd_|AXUIElement|CGEvent|NSPasteboard|NSURLSession|connect|socket|curl)' "$work/imports"; then
        echo "Unexpected service import in manual target." >&2
        exit 1
    fi
    cp qa/visible/Storefront.plist "$store/Contents/Info.plist"
    xcrun --sdk macosx clang "${mac[@]}" qa/visible/{Storefront.m,Receipt.c} \
        -framework AppKit -framework QuartzCore -framework CoreGraphics -o "$target"
    nm -u "$target" > "$work/imports"
    if grep -Ev '^_CGEventGetIntegerValueField$' "$work/imports" |
        grep -E '(_bd_|AXUIElement|CGEvent|CGWarp|CGWindow|CGRequest|NSPasteboard|NSURLSession|NSTask|connect|socket|curl)'; then
        echo "Unexpected service import in Storefront." >&2
        exit 1
    fi
    codesign --force --sign - --timestamp=none "$store"
    codesign --verify --strict -R='identifier "local.qa.Storefront"' "$store"
    echo "Built VisibleFixture and Storefront.app. No windows opened or input posted."
    exit 0
fi
flags=(-std=c99 -Wall -Wextra -Werror -pedantic -O2)
cc "${flags[@]}" qa/visible/{Shop,Composer,Receipt,Replay}.c -o "$work/replay"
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
