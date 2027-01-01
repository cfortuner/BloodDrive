#!/bin/bash
# Exercise the real installer and setup CLI against disposable paths only.
# The app must already be built. The two client commands below are fixtures.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
setup="$root/Setup.command"
[[ -x "$root/build/products.noindex/BloodDrive.app/Contents/MacOS/BloodDrive" ]] ||
    { echo 'Run ./Build.command first.' >&2; exit 1; }
stage="$(mktemp -d "$root/build/.Setup QA.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/bin" "$stage/project" "$stage/home"
cd "$stage/project"
dest="$stage/Agent's Applications"
app="$dest/BloodDrive.app"
binary="$app/Contents/MacOS/BloodDrive"
export EXPECT_BINARY="$binary" EXPECT_CWD="$PWD" TEST_LOG="$stage/calls"

cat > "$stage/bin/codex" <<'FIXTURE'
#!/bin/bash
set -euo pipefail
client="$(basename "$0")"
[[ "$PWD" == "$EXPECT_CWD" && "$1" == mcp ]]
echo "$client $2" >> "$TEST_LOG"
case "$2" in
    get)
        [[ $# == 3 && "$3" == blooddrive ]]
        case "$TEST_STATE" in
            absent)
                if [[ "$client" == codex ]]; then echo "Error: No MCP server named 'blooddrive' found." >&2
                else echo 'No MCP server found with name: blooddrive' >&2; fi
                exit 1 ;;
            exists) echo 'fixture-private-client-output'; exit 0 ;;
            unknown) echo 'fixture-private-client-output' >&2; exit 1 ;;
        esac ;;
    add)
        [[ "$TEST_STATE" == absent ]]
        shift 2
        if [[ "$client" == claude ]]; then
            [[ "$1 $2 $3 $4" == '--scope local --transport stdio' ]]
            shift 4
        fi
        [[ $# == 4 && "$1" == blooddrive && "$2" == -- && "$3" == "$EXPECT_BINARY" && "$4" == --mcp ]]
        echo 'fixture-private-client-output' ;;
    *) exit 8 ;;
esac
FIXTURE
chmod +x "$stage/bin/codex"
cp "$stage/bin/codex" "$stage/bin/claude"
# Resolve only the fixtures and macOS tools. Never inherit CLI config or functions.
run() {
    /usr/bin/env -i HOME="$stage/home" PATH="$stage/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
        TEST_STATE="${TEST_STATE:-absent}" TEST_LOG="$TEST_LOG" EXPECT_BINARY="$binary" EXPECT_CWD="$PWD" \
        "$setup" --destination "$dest" "$@" > "$stage/result" 2>&1
}
refuse() {
    if run "$@"; then echo "Expected refusal for $*" >&2; exit 1; fi
}
run
refuse --connect --client opencode
refuse --check --download-blood
refuse --plan --install
[[ ! -e "$dest" && ! -e "$TEST_LOG" ]]
bash "$root/scripts/install-app.sh" --destination "$dest" >/dev/null
[[ ! -e "$dest" ]]
legacy="$dest/BloodDrive Studio.app"
mkdir -p "$legacy"
if bash "$root/scripts/install-app.sh" --destination "$dest" --apply >"$stage/result" 2>&1; then exit 1; fi
grep -Fq 'BloodDrive Studio' "$stage/result"
[[ -d "$legacy" && ! -e "$app" ]]
rmdir "$legacy"
echo 'PASS  Refused to install alongside the old Studio name'
bash "$root/scripts/install-app.sh" --destination "$dest" --apply >/dev/null
before="$(stat -f%i "$binary")"
bash "$root/scripts/install-app.sh" --destination "$dest" --apply >/dev/null
[[ "$before" == "$(stat -f%i "$binary")" ]]
echo 'PASS  Read-only plan, explicit copy and identical reinstall'
for client in codex claude opencode generic; do
    run --check --client "$client"
    grep -Fq -- '--mcp' "$stage/result"
done
[[ ! -e "$TEST_LOG" ]]
echo 'PASS  Four client previews, no registration or vendor CLI invocation'
for client in codex claude; do
    for state in exists unknown; do
        : > "$TEST_LOG"
        TEST_STATE="$state" refuse --connect --client "$client"
        [[ "$(cat "$TEST_LOG")" == "$client get" ]]
        ! grep -q fixture-private-client-output "$stage/result" || exit 1
    done
    : > "$TEST_LOG"
    run --connect --client "$client"
    [[ "$(cat "$TEST_LOG")" == "$(printf '%s get\n%s add' "$client" "$client")" ]]
    ! grep -q fixture-private-client-output "$stage/result" || exit 1
done
echo 'PASS  Mock registration, exact arguments, project directory, conflict and failure handling'
printf 'changed\n' >> "$app/Contents/Resources/BloodDrive-LICENSE.txt"
: > "$TEST_LOG"
refuse --connect --client codex
[[ ! -s "$TEST_LOG" ]]
if bash "$root/scripts/install-app.sh" --destination "$dest" --apply >/dev/null 2>&1; then exit 1; fi
grep -q '^changed$' "$app/Contents/Resources/BloodDrive-LICENSE.txt"
echo 'PASS  Modified app rejected before client setup or replacement'
