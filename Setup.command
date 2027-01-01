#!/bin/bash
# Source-based setup for a user or a local coding agent. No writes by default.
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd -P)"
usage() {
    cat <<'HELP'
BloodDrive setup for macOS

  ./Setup.command                                          Show a plan only
  ./Setup.command --install [--download-blood]              Build, verify, install and open
  ./Setup.command --check [--client NAME]                   Check installed tools, preview setup
  ./Setup.command --connect --client codex|claude           Register the verified app

Use --destination /absolute/folder to replace the default /Applications folder.
Use --client codex, claude, opencode or generic to preview configuration.
Run Claude registration in the project where you want to use BloodDrive.
Manual JSON setup is supported for OpenCode v2 and generic MCP clients.
No action requests screen access, enters a key, signs you in or starts a model.
HELP
}
fail() { printf 'BloodDrive setup: %s\n' "$*" >&2; exit 1; }
action=plan
explicit=0
download=0
client=""
dest="/Applications"
while (( $# )); do
    case "$1" in
        --plan|--install|--check|--connect)
            (( !explicit )) || fail "Select just one action."
            explicit=1
            action="${1#--}" ;;
        --download-blood) download=1 ;;
        --destination|--client)
            [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || fail "Missing value for $1."
            if [[ "$1" == --client ]]; then client="$2"; else dest="$2"; fi
            shift ;;
        -h|--help) usage; exit 0 ;;
        *) fail "Unknown option. Use --help." ;;
    esac
    shift
done
case "$client" in ""|codex|claude|opencode|generic) ;; *) fail "Unknown client. Use --help." ;; esac
if [[ "$action" == connect && "$client" != codex && "$client" != claude ]]; then
    fail "Use --connect with --client codex or --client claude. Other clients use --check and manual JSON."
fi
if (( download )) && [[ "$action" != install ]]; then fail "Only --install can download a compiler."; fi
[[ "$dest" == /* && "$dest" != *[[:cntrl:]]* ]] || fail "Choose an absolute folder path without control characters."
dest="${dest%/}"
[[ -n "$dest" && "$dest/" != *'//'* && "$dest/" != *'/../'* && "$dest/" != *'/./'* ]] ||
    fail "Choose a normalized absolute path to a folder other than the filesystem root."
app="$dest/BloodDrive.app"
exe="$app/Contents/MacOS/BloodDrive"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
platform="$(uname -s) $(uname -m)"
check_mac() {
    [[ "$platform" == 'Darwin arm64' ]] || fail "Use an Apple Silicon Mac."
    [[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ]] || fail "Use macOS 15 or later."
}
if [[ "$action" == plan ]]; then
    printf 'BloodDrive  ·  plan only\nHost        %s\nApp         %s\n' "$platform" "$app"
    if [[ "$platform" == Darwin* ]]; then
        source_version="$(plutil -extract CFBundleShortVersionString raw "$root/Info.plist")"
        source_build="$(plutil -extract CFBundleVersion raw "$root/Info.plist")"
        printf 'Source      %s (build %s)\n' "$source_version" "$source_build"
    fi
    if [[ -e "$app" || -L "$app" ]]; then echo "Destination exists. Setup never overwrites another build."; fi
    if [[ -x "$compiler" ]]; then echo "Blood       Found a compiler. The build will check for 0.0.28."
    else echo "Blood       Missing. --download-blood opts in to the pinned project-local compiler."; fi
    if xcode-select -p >/dev/null 2>&1; then echo "Apple tools Found a developer directory."
    else echo "Apple tools Missing. Install Command Line Tools separately before building."; fi
    [[ -z "$client" ]] || printf 'Client      %s (registration is a separate action)\n' "$client"
    echo "No download, install or configuration change was made."
    echo
    usage
    exit 0
fi
check_mac
check_pipe() { BLOODDRIVE_BIN="$1" bash "$root/qa/mcp.sh"; }
if [[ "$action" == install ]]; then
    xcode-select -p >/dev/null 2>&1 || fail "Apple Command Line Tools are required."
    if [[ ! -x "$compiler" ]]; then
        [[ -z "${BLOOD:-}" ]] || fail "BLOOD does not point to an executable."
        (( download )) || fail "Provide Blood 0.0.28 or explicitly use --install --download-blood."
        bash "$root/scripts/fetch-blood.sh"
    fi
    bash "$root/Build.command"
    check_pipe "$root/build/products.noindex/BloodDrive.app/Contents/MacOS/BloodDrive"
    bash "$root/scripts/install-app.sh" --destination "$dest" --apply
fi
# Never run a client configuration command until the installed bundle checks out.
[[ -d "$app" && ! -L "$app" && -f "$exe" && -x "$exe" && ! -L "$exe" ]] || fail "Missing or invalid app. Run --install first."
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == app.blooddrive.studio &&
   "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" == BloodDrive ]] || fail "Unexpected app identity."
version="$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[1-9][0-9]*$ && "$version" -ge 3 ]] || fail "Use a BloodDrive build that supports agent setup (0.2.1 or later)."
codesign --verify --deep --strict -R='identifier "app.blooddrive.studio"' "$app"
digest="$(shasum -a 256 < "$exe" | cut -d' ' -f1)"
printf 'Checked build %s\nExecutable SHA-256  %s\n' "$version" "$digest"
check_pipe "$exe"
printf 'Verified local MCP tools in %s\n' "$app"
if [[ "$action" == install ]]; then
    /usr/bin/open "$app"
    echo "Opening $app"
fi
if [[ -n "$client" ]]; then
    args=(--client "$client" --executable "$exe")
    if [[ "$action" == connect ]]; then args+=(--apply); fi
    bash "$root/scripts/connect-agent.sh" "${args[@]}"
else
    if [[ "$action" != install ]]; then
        echo "Open $app to complete any desktop permission steps."
    fi
    echo "Click the bar to type or the microphone to start listening. Right-click the bar for Settings."
    echo "Use Stop or the shortcut shown in the droplet menu to end listening and active work."
    echo "For optional MCP setup, run ./Setup.command --check --client NAME."
fi
