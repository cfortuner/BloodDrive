#!/bin/bash
# Link only Foundation and a local sleep fixture. No client sign-in or GUI.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-client-quit.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0 -Imac)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/ClientHost.m
xcrun --sdk macosx clang "${flags[@]}" qa/ClientQuit.m -framework Foundation -o "$work/client-quit"
"$work/client-quit"
