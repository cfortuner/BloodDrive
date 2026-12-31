#!/bin/bash
# Build, test and sign a local app. No network access or installer is needed.
set -euo pipefail

fail() { echo "BloodDrive Studio: $*" >&2; exit 1; }
root="$(cd "$(dirname "$0")" && pwd -P)"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] ||
    fail "Run on an Apple Silicon Mac in a native terminal."
[[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ]] ||
    fail "macOS 15 or newer is required."
xcode-select -p >/dev/null 2>&1 && xcrun --find clang >/dev/null 2>&1 ||
    fail "Apple's Command Line Tools are required."

# Blood reads every .blood source in the tree except in hidden directories.
# Keep the compiler's own migration and example sources out of that scan.
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then
    compiler="$(command -v blood || true)"
fi
[[ -x "$compiler" ]] ||
    fail "Set BLOOD to the Blood 0.0.28 executable, or run bash scripts/fetch-blood.sh in the project first."
compiler="$(readlink -f "$compiler")"
toolchain="$(dirname "$compiler")"
cd "$root"
export BLOOD_OFFLINE=1 BLOOD_CPU=generic
export CLANG_MODULE_CACHE_PATH="$root/build/modules"
if [[ -z "${XDG_CACHE_HOME:-}" && ! -w "$HOME/.cache" && -n "${TMPDIR:-}" ]]; then
    export XDG_CACHE_HOME="${TMPDIR%/}/app.blooddrive.studio"
    mkdir -p "$XDG_CACHE_HOME"
fi
version="$("$compiler" version)"
[[ "$version" == "blood 0.0.28 "* ]] || fail "Expected Blood 0.0.28. Found $version."

mkdir -p build
stage="$(mktemp -d "$root/build/stage.XXXXXXXX")"
app="$stage/BloodDrive Studio.app"
output="$root/build/BloodDrive Studio.app"
resources="$app/Contents/Resources"
binary="$app/Contents/MacOS/BloodDrive"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$resources/Blood" "$app/Contents/MacOS"

echo "1/3  Compiling the macOS bindings"
objects=()
xmlinclude="$(xcrun --sdk macosx --show-sdk-path)/usr/include/libxml2"
for source in mac/*.m; do
    name="${source##*/}"
    object="$stage/${name%.m}.o"
    xcrun --sdk macosx clang -arch arm64 -mmacosx-version-min=15.0 \
        -fobjc-arc -fmodules -O2 -Wall -I"$xmlinclude" -c "$source" -o "$object"
    objects+=("$object")
done
xcrun --sdk macosx libtool -static -o "$stage/libbdhost.a" "${objects[@]}"
mv -f "$stage/libbdhost.a" build/libbdhost.a

echo "2/3  Checking, testing and linking with $version"
"$compiler" check --offline
"$compiler" test --offline
"$compiler" build --release --offline -o "$binary"

echo "3/3  Signing and verifying the local app"
cp -X Info.plist "$app/Contents/"
cp -X LICENSE "$resources/BloodDrive-LICENSE.txt"
if [[ -f Resources/AppIcon.icns ]]; then
    cp -X Resources/AppIcon.icns "$resources/"
    plutil -insert CFBundleIconFile -string AppIcon.icns "$app/Contents/Info.plist"
fi
for notice in LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do
    [[ -f "$toolchain/$notice" ]] || fail "Missing $notice beside the Blood compiler. Use the full release archive."
    cp -X "$toolchain/$notice" "$resources/Blood/"
done
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"

# Stage separately so a failed check or link leaves the last build intact.
if [[ -e "$output" ]]; then
    [[ ! -L "$output" && "$(plutil -extract CFBundleIdentifier raw "$output/Contents/Info.plist")" == app.blooddrive.studio ]] ||
        fail "An unrelated bundle already exists at $output."
    mv "$output" "$stage/previous.app"
fi
if ! mv "$app" "$output"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$output"; fi
    fail "Could not move the app to $output."
fi
echo "Verified $output"
