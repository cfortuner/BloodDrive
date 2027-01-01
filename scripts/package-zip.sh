#!/bin/bash
# Build and package locally, or archive an already tested bundle unchanged.
set -euo pipefail
fail() { printf 'BloodDrive package: %s\n' "$*" >&2; exit 1; }
cd "$(dirname "$0")/.."
[[ ! -L build && ! -L build/products.noindex && ! -L Info.plist ]] || fail "Refusing linked build inputs."
if (( $# == 0 )); then
    bash ./Build.command
elif [[ $# != 1 || "$1" != --no-build ]]; then
    fail "Usage: bash scripts/package-zip.sh [--no-build]"
fi

version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
build="$(plutil -extract CFBundleVersion raw Info.plist)"
[[ "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ && "$build" =~ ^[1-9][0-9]*$ ]] ||
    fail "Invalid project version."
root="$PWD"
cd build/products.noindex
app="BloodDrive.app"
plist="$app/Contents/Info.plist"
binary="Contents/MacOS/BloodDrive"
[[ -d "$app" && ! -L "$app" ]] || fail "Run ./Build.command first."
unexpected="$(find "$app" \( \( ! -type f ! -type d \) -o -name '.*' -o -name __MACOSX \) -print -quit)"
[[ -z "$unexpected" ]] || fail "Unexpected file in the app bundle."
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == app.blooddrive.studio &&
   "$(plutil -extract CFBundleExecutable raw "$plist")" == BloodDrive &&
   "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" &&
   "$(plutil -extract CFBundleVersion raw "$plist")" == "$build" ]] ||
    fail "Expected BloodDrive $version ($build)."
[[ -x "$app/$binary" && "$(xcrun lipo -archs "$app/$binary")" == arm64 ]] ||
    fail "Expected an executable for Apple Silicon."
cmp "$root/LICENSE" "$app/Contents/Resources/BloodDrive-LICENSE.txt"
for notice in LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do
    [[ -s "$app/Contents/Resources/Blood/$notice" ]] || fail "Missing Blood notice: $notice"
done
codesign --verify --deep --strict -R='identifier "app.blooddrive.studio"' "$app"
digest="$(shasum -a 256 < "$app/$binary" | cut -d' ' -f1)"

# The suffix distinguishes repeated builds even if copied into one folder.
stage="$(mktemp -d "$PWD/package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
token="${stage##*.}"
archive="BloodDrive-$version-build$build-macos-arm64-$token.zip"
release="$root/build/release.$token"

# Strip local UID/GID fields and omit resource forks and extended attributes.
unset ZIPOPT
/usr/bin/zip -Xqr "$stage/$archive" "$app"
ditto -x -k "$stage/$archive" "$stage/check"
unpacked="$stage/check/$app"
codesign --verify --deep --strict -R='identifier "app.blooddrive.studio"' "$unpacked"
[[ -x "$unpacked/$binary" ]] || fail "Missing executable in extracted app."
diff -qr "$app" "$unpacked"
[[ "$(shasum -a 256 < "$unpacked/$binary" | cut -d' ' -f1)" == "$digest" ]] ||
    fail "The executable changed during packaging."

(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256" && shasum -a 256 -c "$archive.sha256")
printf 'Executable SHA-256  %s\n' "$digest"
# Reserve the pair together. An existing run must never be overwritten.
mkdir "$release"
mv "$stage/$archive" "$stage/$archive.sha256" "$release/"
printf 'Local, unnotarized build\n%s\n%s\n' "$release/$archive" "$release/$archive.sha256"
