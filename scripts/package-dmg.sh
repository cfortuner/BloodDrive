#!/bin/bash
# Package the tested build without re-signing or installing it.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")/.."
[[ $# == 0 && ! -L build && ! -L Info.plist ]] || exit 1
name="BloodDrive"
app="$name.app"
source_app="$PWD/build/products.noindex/$app"
stage="$(mktemp -d "$PWD/build/disk.XXXXXXXX")"
mountpoint="$stage/check"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]]; then
        hdiutil detach "$mountpoint" -quiet || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

# The installer's dry run validates the project version, bundle and signature.
bash scripts/install-app.sh --destination "$stage/unused" >/dev/null
[[ "$(xcrun lipo -archs "$source_app/Contents/MacOS/BloodDrive")" == arm64 ]]
[[ -z "$(find "$source_app" -name '.*' -print -quit)" ]]
mkdir "$mountpoint"
xcrun --sdk macosx clang -fobjc-arc -Wall -Wextra -Werror scripts/installer-background.m \
    -framework AppKit -o "$stage/paint"
image="$name.dmg"
python3 -I -B scripts/dmg-layout.py build "$stage/$image"
hdiutil verify "$stage/$image"
hdiutil attach -nobrowse -noautoopen -readonly -mountpoint "$mountpoint" "$stage/$image"
mounted=true
[[ "$(readlink "$mountpoint/Applications")" == /Applications ]]
python3 -I -B scripts/dmg-layout.py verify "$mountpoint"
codesign --verify --deep --strict -R='identifier "app.blooddrive.studio"' "$mountpoint/$app"
diff -qr "$source_app" "$mountpoint/$app"
shasum -a 256 "$mountpoint/$app/Contents/MacOS/BloodDrive"
hdiutil detach -quiet "$mountpoint"
mounted=false

release="$PWD/build/installer.${stage##*.}"
mkdir "$release"
mv "$stage/$image" "$release/"
echo "Verified local, unnotarized disk image and Applications shortcut"
echo "$release/$image"
