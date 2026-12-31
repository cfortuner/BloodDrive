#!/usr/bin/env bash
# Build only explicitly selected portable modules. No bootstrap or downloads.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
mode="${1:---x11}"
if [[ $# -gt 1 || ( "$mode" != --headless && "$mode" != --x11 ) ]]; then
    echo 'Usage: ./scripts/build-linux.sh [--headless | --x11]' >&2
    exit 2
fi
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
if [[ ! -x "$compiler" || "$("$compiler" version)" != "blood 0.0.28 "* ]]; then
    echo 'Set BLOOD to the absolute path of the native Blood 0.0.28 compiler.' >&2
    exit 1
fi
compiler="$(readlink -f "$compiler")"
out="$root/build/linux"
mkdir -p "$out"
stage="$(mktemp -d "$out/work.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic BLOOD_NO_VERDICT_CACHE=1
export XDG_CACHE_HOME="$stage/cache" TMPDIR="$stage/tmp"
mkdir -p "$XDG_CACHE_HOME" "$TMPDIR" "$stage/drive/src"
cd "$stage/drive"
cp "$root"/src/{contracts,tools,rpc,wire}.blood "$root/linux/protocol.blood" src/
if [[ "$mode" == --headless ]]; then
    cp "$root/linux/headless.blood" src/
    echo 'Package { name:"drive", entry:"drive.main", src:"src", caps:[], ffi:Ffi{ symbols:[] } }' > package.blood
else
    [[ "$(uname -s)" == Linux ]] || { echo 'Build --x11 on Linux.' >&2; exit 1; }
    cp "$root/linux/x11.blood" src/
    pkg-config --print-errors --exists cairo-xlib x11 xext xrender xi libjpeg
    read -r -a cflags <<<"$(pkg-config --cflags cairo-xlib x11 xext xrender xi libjpeg)"
    "${CC:-cc}" -std=gnu11 -O2 -Wall -Wextra "${cflags[@]}" -c "$root/linux/overlay.c" -o overlay.o
    "${CC:-cc}" -std=gnu11 -O2 -Wall -Wextra "${cflags[@]}" -c "$root/linux/capture.c" -o capture.o
    "${AR:-ar}" rcs libbdlinux.a overlay.o capture.o
    cat > package.blood <<'PACKAGE'
Package {
    name:"drive", entry:"drive.main", src:"src", caps:[]
    ffi:Ffi {
        symbols:[
            "bd_linux_open","bd_linux_poll","bd_linux_draw","bd_linux_width","bd_linux_height","bd_linux_close",
            "bd_linux_capture_supported","bd_linux_capture_begin","bd_linux_capture_poll",
            "bd_linux_capture_size","bd_linux_capture_copy","bd_linux_capture_cancel"
        ]
        linux: Link { libs:["bdlinux","cairo","Xrender","Xext","Xi","X11","jpeg","m"], lib_dirs:["."] }
    }
}
PACKAGE
fi
"$compiler" check --offline
"$compiler" test --offline --engine vm
"$compiler" test --offline --release --guard
"$compiler" build --offline --release -o blooddrive
# Exercise the built executable without opening a display, even for --x11.
smoke="$(./blooddrive --mcp-headless <<'RPC'
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":1,"method":"tools/list"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"screen_capture"}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"draw_ring","arguments":{"x":0.25,"y":0.75}}}
RPC
)"
if [[ "$(wc -l <<<"$smoke")" -ne 3 || "$smoke" != *'"name":"screen_info"'* ||
      "$smoke" == *'"name":"screen_capture"'* || "$smoke" != *'"isError":true'* ||
      "$smoke" != *'Validated on a simulated display.'* ]]; then
    echo 'Headless MCP smoke test failed.' >&2
    exit 1
fi
mv blooddrive "$out/blooddrive"
echo "Built $out/blooddrive ($mode)"
