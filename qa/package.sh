#!/bin/bash
# Exercise packaging with a disposable copy of the signed app. No rebuild or install.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
name="BloodDrive.app"
[[ -d "$root/build/products.noindex/$name" && ! -L "$root/build/products.noindex/$name" ]] ||
    { echo "Run ./Build.command first." >&2; exit 1; }
stage="$(mktemp -d "$root/build/.Package QA.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
cd "$stage"
mkdir -p scripts build/products.noindex
cp "$root"/{Info.plist,LICENSE} .
cp "$root/scripts/package-zip.sh" scripts/
app="build/products.noindex/$name"
ditto "$root/build/products.noindex/$name" "$app"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
build="$(plutil -extract CFBundleVersion raw Info.plist)"
digest="$(shasum -a 256 < "$app/Contents/MacOS/BloodDrive" | cut -d' ' -f1)"
for run in 1 2; do
    bash scripts/package-zip.sh --no-build > "log$run"
    grep -Fqx "Executable SHA-256  $digest" "log$run"
    zip="$(tail -2 "log$run" | head -1)"
    [[ -s "$zip" && -s "$zip.sha256" &&
       "$zip" == "$stage"/build/release.*/BloodDrive-"$version"-build"$build"-macos-arm64-*.zip ]]
    if [[ "$run" == 1 ]]; then first="$zip"; else [[ "${first##*/}" != "${zip##*/}" ]]; fi
done
for archive in "$first" "$zip"; do
    (cd "$(dirname "$archive")" && shasum -a 256 -c "${archive##*/}.sha256")
done
ditto -x -k "$first" extracted
diff -qr "$app" "extracted/$name"
codesign --verify --deep --strict "extracted/$name"
echo "PASS  Repeat packaging preserves both ZIPs, checksums and exact signed content"

# Treat the extracted app as a read-only destination. Never pass --apply.
bash "$root/scripts/install-app.sh" --destination "$stage/extracted" > existing
grep -Fqx "Executable SHA-256  $digest" existing
grep -Fq "This exact build is already installed" existing
bash "$root/scripts/install-app.sh" --destination "$stage/new" > preview
grep -Fqx "Executable SHA-256  $digest" preview
[[ ! -e "$stage/new" ]]
echo "PASS  Installer previews identify the same executable and leave destinations alone"

reject_package() {
    if bash scripts/package-zip.sh --no-build > refusal 2>&1; then
        echo "Unexpectedly accepted $1." >&2
        exit 1
    fi
    grep -Fq "$2" refusal || { cat refusal >&2; exit 1; }
}
plutil -replace CFBundleVersion -string "${build}0" Info.plist
reject_package "wrong build" "Expected BloodDrive"
cp "$root/Info.plist" .
notice="$app/Contents/Resources/Blood/THIRD-PARTY-NOTICES.md"
mv "$notice" saved
reject_package "missing notice" "Missing Blood notice"
mv saved "$notice"
ln -s /dev/null "$app/Contents/Resources/link"
reject_package "symlink" "Unexpected file"
unlink "$app/Contents/Resources/link"
printf '\nmodified\n' >> "$notice"
if bash scripts/package-zip.sh --no-build > refusal 2>&1; then
    echo "Accepted an invalid signature." >&2
    exit 1
fi
releases=(build/release.*)
[[ ${#releases[@]} == 2 ]]
echo "PASS  Wrong build, missing notice, symlink and tampered resource refused"
