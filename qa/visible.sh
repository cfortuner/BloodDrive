#!/bin/bash
# Default: offline target self-test. Only --storefront and --device open UI.
set -euo pipefail
cd "$(dirname "$0")/.."
store=build/Storefront.app
target="$store/Contents/MacOS/Storefront"
if [[ "${1:-}" == --storefront || "${1:-}" == --device ]]; then
    [[ $# == 1 ]] || exit 2
    if [[ ! -x "$target" || ! -x build/VisibleSmoke ]]; then
        echo "Build first with bash qa/visible.sh --build-only" >&2
        exit 1
    fi
    codesign --verify --strict -R='identifier "local.qa.Storefront"' "$store"
    if [[ "$1" == --storefront ]]; then exec "$target"; fi
    codesign --verify --strict -R='identifier "local.qa.VisibleSmoke"' build/VisibleSmoke
    exec build/VisibleSmoke --device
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
    # Strip unused general-control paths. The smoke can post only to a PID.
    xcrun --sdk macosx clang "${mac[@]}" -I mac -Wl,-dead_strip qa/visible/Device.m \
        mac/{Control,Intervention,Marker}.m -framework AppKit -framework QuartzCore \
        -framework ApplicationServices -framework Carbon -o build/VisibleSmoke
    nm -u build/VisibleSmoke > "$work/imports"
    if grep -E '(AXUIElement|CGEventPost$|CGEventTap|CGWarp|CGWindow|CGRequest|CGDisplayCreateImage|SCStream|NSPasteboard|NSURLSession|connect|socket|curl)' "$work/imports"; then
        echo "Unexpected service import in device smoke." >&2
        exit 1
    fi
    grep -q '_CGEventPostToPid$' "$work/imports"
    codesign --force --sign - --timestamp=none "$store"
    codesign --force --sign - --timestamp=none -i local.qa.VisibleSmoke build/VisibleSmoke
    codesign --verify --strict -R='identifier "local.qa.Storefront"' "$store"
    codesign --verify --strict -R='identifier "local.qa.VisibleSmoke"' build/VisibleSmoke
    echo "Built VisibleFixture, Storefront.app and VisibleSmoke. No windows opened or input posted."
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
