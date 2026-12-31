#!/bin/bash
# Compile against the system libraries. Run only the separately linked fake.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--build-only) ;;
    *) echo "usage: bash qa/discovery.sh [--build-only]" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-discovery.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
sdk="$(xcrun --sdk macosx --show-sdk-path)"
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0
       -isystem "$sdk/usr/include/libxml2" mac/SearchForm.m -lxml2 -framework Foundation)
xcrun --sdk macosx clang "${flags[@]}" -bundle mac/Discovery.m -lcurl -o "$work/production.bundle"
xcrun --sdk macosx clang "${flags[@]}" qa/DiscoveryQA.m -o "$work/discovery"
xcrun nm -u "$work/discovery" > "$work/imports"
if grep -E '_(curl_|getaddrinfo|getifaddrs|socket|connect|AX|CGEvent|NSApp|OBJC_CLASS_[$]_(NSURLSession|NSURLConnection|NSWorkspace))' "$work/imports"; then
    echo "FAIL  Unexpected network or desktop access in the offline discovery test" >&2
    exit 1
fi
echo "PASS  Production discovery linked, synthetic transport isolated"
if [[ "${1:-}" != --build-only ]]; then "$work/discovery"; fi
