#!/bin/bash
# Install a previously built app. Never replace a bundle.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

usage() {
    echo 'Usage: bash scripts/install-app.sh [--destination /absolute/directory] [--apply]'
    echo 'The default is a dry run for /Applications. Pass --apply to install.'
}
fail() { printf 'BloodDrive: %s\n' "$*" >&2; exit 1; }
apply=false
destination="/Applications"
while (( $# )); do
    case "$1" in
        --destination)
            [[ $# -gt 1 && -n "$2" && "$2" != --* ]] || fail "Expected a directory after --destination."
            destination="$2"; shift 2 ;;
        --apply) apply=true; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

[[ "$(uname -s)" == Darwin ]] || fail "Run this installer on macOS."
root="$(cd "$(dirname "$0")/.." && pwd -P)"
name="BloodDrive.app"
source_app="$root/build/products.noindex/$name"
[[ ! -L "$root/build" && ! -L "$root/build/products.noindex" && ! -L "$root/Info.plist" ]] || fail "Refusing linked build inputs."
version="$(plutil -extract CFBundleShortVersionString raw "$root/Info.plist")"
build="$(plutil -extract CFBundleVersion raw "$root/Info.plist")"
[[ "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ && "$build" =~ ^[0-9]+$ ]] || fail "Invalid project version."

verify_app() {
    local app="$1" plist="$1/Contents/Info.plist" binary="$1/Contents/MacOS/BloodDrive" invalid
    [[ -d "$app" && ! -L "$app" ]] || fail "Expected a real app bundle at $app."
    invalid="$(find "$app" ! -type d ! -type f -print -quit)"
    [[ -z "$invalid" ]] || fail "Refusing symlink or special file at $invalid."
    [[ -f "$plist" && -f "$binary" && -x "$binary" ]] || fail "Missing app metadata or executable in $app."
    [[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == app.blooddrive.studio &&
       "$(plutil -extract CFBundleDisplayName raw "$plist")" == BloodDrive &&
       "$(plutil -extract CFBundleName raw "$plist")" == BloodDrive &&
       "$(plutil -extract CFBundleExecutable raw "$plist")" == BloodDrive &&
       "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" &&
       "$(plutil -extract CFBundleVersion raw "$plist")" == "$build" ]] ||
        fail "Unexpected identity or version at $app. Expected BloodDrive $version ($build)."
    codesign --verify --deep --strict -R='identifier "app.blooddrive.studio"' "$app" ||
        fail "Could not verify the signature at $app."
}
verify_app "$source_app"
digest="$(shasum -a 256 < "$source_app/Contents/MacOS/BloodDrive" | cut -d' ' -f1)"

# Validate each directory before creating anything. Reject ambiguous plans.
[[ "$destination" == /* && "$destination" != *[[:cntrl:]]* ]] ||
    fail "Choose an absolute destination without control characters."
IFS=/ read -r -a parts <<< "$destination"
destination=""
for part in "${parts[@]}"; do
    case "$part" in
        ""|.) continue ;;
        ..) fail "Use an absolute path without .. components." ;;
        *.[aA][pP][pP]) fail "Cannot install inside an app." ;;
    esac
    destination="$destination/$part"
    [[ ! -L "$destination" ]] || fail "Refusing linked directory $destination."
    [[ ! -e "$destination" || -d "$destination" ]] || fail "Expected a directory at $destination."
done
[[ -n "$destination" ]] || fail "Choose a destination other than the filesystem root."
target="$destination/$name"
printf 'BloodDrive %s (%s)\nFrom  %s\nTo    %s\n' "$version" "$build" "$source_app" "$target"
printf 'Executable SHA-256  %s\n' "$digest"
if [[ -e "$target" || -L "$target" ]]; then
    verify_app "$target"
    diff -qr "$source_app" "$target" >/dev/null || fail "A different build already exists. Nothing was replaced."
    echo "This exact build is already installed. No changes made."
    exit 0
fi
if [[ "$apply" != true ]]; then
    echo "Dry run. Pass --apply to copy the verified app. No changes made."
    exit 0
fi
if [[ -d "$destination/BloodDrive Studio.app" ]]; then
    fail "An older BloodDrive Studio app is still here. Archive it before installing BloodDrive."
fi

# Publish on the same filesystem with an atomic no-replace rename. Plain mv can
# move a directory inside a destination that appeared while copying.
xcode-select -p >/dev/null 2>&1 || fail "Apple's Command Line Tools are required for installation."
mkdir -p "$destination"
cd -P "$destination"
[[ "$PWD" == "$destination" ]] || fail "The destination changed while installing."
stage="$(mktemp -d .blooddrive-install.XXXXXXXX)"
trap 'rm -rf -- "$stage"' EXIT
ditto "$source_app" "$stage/$name"
verify_app "$stage/$name"
diff -qr "$source_app" "$stage/$name" >/dev/null || fail "The staged copy differs from the build."
[[ "$(shasum -a 256 < "$stage/$name/Contents/MacOS/BloodDrive" | cut -d' ' -f1)" == "$digest" ]] ||
    fail "The executable changed during the copy. Nothing was installed."
xcrun --sdk macosx clang -x c -o "$stage/commit" - <<'C'
#include <stdio.h>
int main(int argc, char **argv) {
    if (argc != 3) return 2;
    if (!renamex_np(argv[1], argv[2], RENAME_EXCL | RENAME_NOFOLLOW_ANY)) return 0;
    perror("Cannot install BloodDrive");
    return 1;
}
C
"$stage/commit" "$stage/$name" "$name"
verify_app "$target"
[[ "$(shasum -a 256 < "$target/Contents/MacOS/BloodDrive" | cut -d' ' -f1)" == "$digest" ]] ||
    fail "The installed executable changed. Keep the previous bundle and check the destination."
printf 'Installed and verified %s\n' "$target"
