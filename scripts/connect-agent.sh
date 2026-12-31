#!/bin/bash
# Preview a single MCP entry. Only an explicit --apply invokes a client.
# Stay in the caller's project directory for Claude Code's local scope.
set -euo pipefail

usage() {
    printf '%s\n' \
        'Usage: connect-agent.sh --client codex|claude|opencode|generic --executable ABSOLUTE_PATH [--apply]' \
        'The default prints a preview. Only Codex (global) and Claude Code (current project) support --apply.'
}
fail() { printf 'BloodDrive Studio: %s\n' "$1" >&2; exit 1; }
bad_args() { usage >&2; exit 2; }

client=
exe=
apply=0
while (( $# )); do
    case "$1" in
        --client) [[ $# -ge 2 && -z "$client" && -n "$2" ]] || bad_args
            client="$2"; shift 2 ;;
        --executable) [[ $# -ge 2 && -z "$exe" && -n "$2" ]] || bad_args
            exe="$2"; shift 2 ;;
        --apply) [[ "$apply" == 0 ]] || bad_args
            apply=1; shift ;;
        --help|-h) usage; exit 0 ;;
        *) bad_args ;;
    esac
done

case "$client" in
    codex) undo='codex mcp remove blooddrive' ;;
    claude) undo='claude mcp remove --scope local blooddrive' ;;
    opencode|generic)
        [[ "$apply" == 0 ]] || fail 'This client requires a manual JSON merge. Run without --apply.'
        ;;
    *) bad_args ;;
esac

# Accept only a verified Studio bundle. The signed app owns all path quoting
# and JSON generation. Treat its preview as display text, never as shell input.
[[ "$exe" == /*.app/Contents/MacOS/BloodDrive && "$exe" != *[[:cntrl:]]* &&
   -f "$exe" && -x "$exe" && ! -L "$exe" ]] ||
    fail 'Pass the absolute path to BloodDrive inside BloodDrive Studio.app.'
app="${exe%/Contents/MacOS/BloodDrive}"
info="$app/Contents/Info.plist"
[[ ! -L "$app" && ! -L "$app/Contents" && ! -L "$app/Contents/MacOS" &&
   -f "$info" && ! -L "$info" &&
   "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$info" 2>/dev/null)" == app.blooddrive.studio &&
   "$(/usr/bin/plutil -extract CFBundleExecutable raw "$info" 2>/dev/null)" == BloodDrive ]] ||
    fail 'Expected the BloodDrive Studio application bundle.'
# Older versions ignore --print-setup and open the GUI.
build="$(/usr/bin/plutil -extract CFBundleVersion raw "$info" 2>/dev/null || true)"
[[ "$build" =~ ^[0-9]{1,9}$ ]] && (( 10#$build >= 3 )) ||
    fail 'Setup requires BloodDrive Studio 0.2.1 (build 3) or later. Rebuild or update the app.'
/usr/bin/codesign --verify --deep --strict "$app" >/dev/null 2>&1 ||
    fail 'The Studio app failed signature verification. Rebuild it before setup.'
preview="$("$exe" --print-setup "$client" "$exe")" ||
    fail 'Studio could not generate a setup preview.'
[[ -n "$preview" ]] || fail 'Studio returned an empty setup preview.'

if [[ "$apply" == 0 ]]; then
    printf '%s\n' "$preview"
    case "$client" in
        opencode) echo 'Merge only mcp.servers.blooddrive into OpenCode. Remove that entry to undo.' >&2 ;;
        generic) echo 'Merge only mcpServers.blooddrive into your client. Remove that entry to undo.' >&2 ;;
        *) printf 'Preview only. To undo after adding, run %s\n' "$undo" >&2 ;;
    esac
    exit 0
fi

cli="$(type -P "$client" || true)"
[[ "$cli" == /* && -x "$cli" ]] || fail "The $client CLI is unavailable on PATH."

# The CLI may return private configuration. Stream directly into a classifier
# that emits nothing, retaining only the two exit codes. A generic error,
# unrelated diagnostic, or unknown CLI version must never trigger an add.
status=(0 0)
NO_COLOR=1 "$cli" mcp get blooddrive </dev/null 2>&1 |
    LC_ALL=C /usr/bin/awk -v client="$client" '
        NR == 1 {
            sub(/\r$/, "")
            sub(/^Error: /, "")
            if (client == "codex") {
                absent = ($0 == "No MCP server named \047blooddrive\047 found.")
            } else {
                absent = /^No MCP server found with name: ("blooddrive"|blooddrive)(\.|\. No MCP servers configured\.)?$/
                if (sub(/^No MCP server found with name: "blooddrive"\. Configured servers: /, "")) {
                    absent = (length($0) > 0 && $0 !~ /blooddrive/)
                }
            }
        }
        END { exit !(NR == 1 && absent) }
    ' 2>/dev/null || status=("${PIPESTATUS[@]}")
[[ "${status[0]}" != 0 ]] || fail "The $client CLI already has a blooddrive server. No change made."
[[ "${status[0]}" == 1 && "${status[1]}" == 0 ]] ||
    fail "Could not confirm that blooddrive is absent in $client. No change made."

args=(mcp add)
if [[ "$client" == claude ]]; then args+=(--scope local --transport stdio); fi
"$cli" "${args[@]}" blooddrive -- "$exe" --mcp </dev/null >/dev/null 2>&1 ||
    fail "The $client CLI did not confirm setup. Check its MCP settings before retrying."
printf 'The %s CLI accepted blooddrive. To undo, run %s\n' "$client" "$undo" >&2
