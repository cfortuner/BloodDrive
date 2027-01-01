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
cp "$root"/src/{live_contracts,contracts,tools,rpc,wire,provider,capabilities,gateway,context,follow,sse,plan,action,intent,destination,transfer,proposal,registry,utterance,perception,steering,target,verification}.blood src/
# Exercise the Linux protocol itself on either OS. There is no X11 or
# AppKit binding in the portable build and no entry point for real input.
cp "$root/linux/protocol.blood" src/
cat > src/port_boundary.blood <<'BLOOD'
namespace drive

test "MCP cannot dispatch input, inspect a reviewed control or start a microphone" {
    let request = r#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"TOOL"}}"#
    let display = LinuxDisplay {simulated:false,can_capture:true}
    for name in ["visible", "bd_visible", "click", "type", "voice_start", "voice_gate", "bd_voice_gate",
                 "microphone", "drag", "drag_review", "drag_apply", "control_proof",
                 "bd_drag_review", "bd_drag_apply", "bd_control_proof"] {
        let message = request.replace("TOOL",name)
        let parsed = rpc_parse(message)
        assert parsed.name.is_empty() && parsed.reply.contains("-32602")
        let denied = display.dispatch(message,false)
        assert denied.capture.is_empty() && denied.guide.kind == 0
    }
}
BLOOD
"$compiler" check --offline
"$compiler" lint
"$compiler" test --offline --engine vm
"$compiler" test --offline --release --guard
echo "PASS  Protocol, tools, actions, routing, destinations, transfers, providers and stdio (VM and guarded native)"
