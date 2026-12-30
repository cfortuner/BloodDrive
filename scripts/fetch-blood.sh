#!/bin/bash
# Explicit, optional bootstrap. No PATH, system or shell-profile changes.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] ||
    { echo "This package targets Apple Silicon Macs." >&2; exit 1; }
if [[ -e .blood/toolchain || -L .blood/toolchain ]]; then
    echo ".blood/toolchain already exists. Leave it in place or choose another compiler with BLOOD." >&2
    exit 1
fi

mkdir -p .blood
stage="$(mktemp -d "$PWD/.blood/fetch.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
archive=blood-0.0.28-macos-arm64.tar.gz
digest=67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1
url="https://github.com/anomalyco/blood/releases/download/v0.0.28/$archive"
echo "Downloading $archive from the official Blood release"
curl --fail --show-error --location --proto '=https' --proto-redir '=https' \
    --retry 2 "$url" -o "$stage/$archive"
(cd "$stage" && printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -)
mkdir "$stage/compiler"
tar -xzf "$stage/$archive" -C "$stage/compiler"
codesign --verify --strict "$stage/compiler/blood"
mv "$stage/compiler" .blood/toolchain
echo "Verified the project-local compiler. Run ./Try.command to build and launch."
