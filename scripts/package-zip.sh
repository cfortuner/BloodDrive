#!/bin/bash
# Build a local, ad-hoc signed ZIP and its matching SHA-256 file.
# Run from the project root with bash scripts/package-zip.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
bash ./Build.command

cd build
app="BloodDrive Studio.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || { echo "Invalid app version." >&2; exit 1; }
archive="BloodDrive-Studio-$version-macos-arm64.zip"
stage="$(mktemp -d "$PWD/package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT

# Ship the freshly signed bundle alone. Exclude filesystem metadata and fail
# if Finder files, hidden files or links slipped into the bundle.
unexpected="$(find "$app" \( -type l -o -name '.*' -o -name __MACOSX \) -print -quit)"
if [[ -n "$unexpected" ]]; then
    echo "Unexpected file in the app bundle. Inspect the build before packaging." >&2
    exit 1
fi
ditto -c -k --keepParent --norsrc --noextattr --noacl "$app" "$stage/$archive"
# ditto still adds the local UID and GID to ZIP headers. Strip those fields
# while preserving executable modes before testing the final archive.
/usr/bin/zip -Xqr "$stage/$archive" "$app"
ditto -x -k "$stage/$archive" "$stage/check"
unpacked="$stage/check/$app"
codesign --verify --deep --strict "$unpacked"
executable="$(plutil -extract CFBundleExecutable raw "$unpacked/Contents/Info.plist")"
[[ "$executable" == BloodDrive && -x "$unpacked/Contents/MacOS/$executable" ]] ||
    { echo "Missing or invalid executable in the extracted app." >&2; exit 1; }
cmp "$app/Contents/MacOS/$executable" "$unpacked/Contents/MacOS/$executable"

(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256" && shasum -a 256 -c "$archive.sha256")
mv -f "$stage/$archive" "$stage/$archive.sha256" .
printf 'Local, unnotarized build\n%s\n%s\n' "$PWD/$archive" "$PWD/$archive.sha256"
