#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-search-form.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun --sdk macosx clang "${flags[@]}" -I"$sdk/usr/include/libxml2" mac/SearchForm.m qa/SearchFormQA.m \
    -framework Foundation -lxml2 -o "$work/search-form"
xcrun nm -u "$work/search-form" > "$work/imports"
if grep -E '_(AX|CGEvent|NSApp|OBJC_CLASS_[$]_(NSWorkspace|NSURLSession|NSURLConnection|WKWebView))' "$work/imports"; then
    echo "Live browser or networking API in offline search form test" >&2
    exit 1
fi
"$work/search-form"
