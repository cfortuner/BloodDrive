#!/bin/bash
# Build, test and sign a local app. No network access or installer is needed.
set -euo pipefail

fail() { echo "BloodDrive: $*" >&2; exit 1; }
if (( $# > 0 )); then
    [[ $# == 1 && "$1" == --compile-only ]] || fail "Usage: ./Build.command [--compile-only]"
fi
root="$(cd "$(dirname "$0")" && pwd -P)"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] ||
    fail "Run on an Apple Silicon Mac in a native terminal."
[[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ]] ||
    fail "macOS 15 or newer is required."
xcode-select -p >/dev/null 2>&1 && xcrun --find clang >/dev/null 2>&1 ||
    fail "Apple's Command Line Tools are required."

# An ad hoc signature identifies a particular build. For repeat installs a
# developer can explicitly pin an existing local signing certificate. Never
# silently substitute another identity if that certificate is unavailable.
identity="-"
if [[ -n "${BLOODDRIVE_SIGNING_IDENTITY+x}" ]]; then
    identity="$BLOODDRIVE_SIGNING_IDENTITY"
    [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] ||
        fail "BLOODDRIVE_SIGNING_IDENTITY must be the 40-digit fingerprint of a code signing identity."
    identities="$(/usr/bin/security find-identity -v -p codesigning)" ||
        fail "Could not list valid signing identities."
    printf '%s\n' "$identities" | awk -v id="$identity" '
        $1 ~ /^[0-9]+[)]$/ && toupper($2) == toupper(id) { found=1 }
        END { exit !found }
    ' || fail "Selected signing identity is unavailable. No build was replaced."
fi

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

# Keep temporary and finished development bundles out of Spotlight.
[[ ! -L build && ! -L build/products.noindex ]] || fail "Refusing a linked build directory."
mkdir -p build/products.noindex
stage="$(mktemp -d "$root/build/products.noindex/.stage.XXXXXXXX")"
app="$stage/BloodDrive.app"
output="$root/build/products.noindex/BloodDrive.app"
resources="$app/Contents/Resources"
binary="$app/Contents/MacOS/BloodDrive"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$resources/Blood" "$app/Contents/MacOS"

echo "1/3  Compiling the macOS bindings"
objects=()
for source in mac/*.m; do
    name="${source##*/}"
    object="$stage/${name%.m}.o"
    xcrun --sdk macosx clang -arch arm64 -mmacosx-version-min=15.0 \
        -fobjc-arc -fmodules -O2 -Wall -c "$source" -o "$object"
    objects+=("$object")
done
xcrun --sdk macosx libtool -static -o "$stage/libbdhost.a" "${objects[@]}"
mv -f "$stage/libbdhost.a" build/libbdhost.a

echo "2/3  Checking and linking with $version"
"$compiler" check --offline
if [[ "${1:-}" == --compile-only ]]; then
    echo "Compile-only build. Skipping the offline test suite."
else
    "$compiler" test --offline
fi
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
if [[ "$identity" == "-" ]]; then
    echo "Ad hoc signing. macOS may require fresh permissions after a rebuild."
fi
codesign --force --sign "$identity" --timestamp=none "$app"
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
