#!/bin/bash
# Run the actual Blood scene loop against a deterministic clock and canvas.
# Defaults: 2x PNG snapshots of the tour. All artifacts stay in the output folder.
#   BACKDROP=light bash qa/render.sh           # light desktop contrast pass
#   MOVIE=1 SCALE=1 FPS=60 bash qa/render.sh   # H.264 MP4 (requires ffmpeg with libx264)
#   SEQUENCE=1 FPS=30 bash qa/render.sh        # all frames as PNG
#   VERIFY_REUSE=1 bash qa/render.sh           # compare reused desktop pixels
#   OUTPUT_DIR=/path/to/results bash qa/render.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd -P)"
compiler="${BLOOD:-$root/.blood/toolchain/blood}"
if [[ -z "${BLOOD:-}" && ! -x "$compiler" ]]; then compiler="$(command -v blood || true)"; fi
if [[ ! -x "$compiler" ]]; then
    echo "Blood 0.0.28 is required. See Build.command or set BLOOD to its executable." >&2
    exit 1
fi
compiler="$(readlink -f "$compiler")"

export SCALE="${SCALE:-2}" FPS="${FPS:-30}" MOVIE="${MOVIE:-0}" SEQUENCE="${SEQUENCE:-0}"
export BACKDROP="${BACKDROP:-dark}"
case "$BACKDROP" in
    dark) default_out="$root/build/renderqa" ;;
    light) default_out="$root/build/renderqa/light" ;;
    *) echo "Use BACKDROP=dark or light." >&2; exit 1 ;;
esac
if ! [[ "$SCALE" =~ ^[12]$ && "$FPS" =~ ^(24|25|30|50|60)$ && "$MOVIE" =~ ^[01]$ && "$SEQUENCE" =~ ^[01]$ ]]; then
    echo "Use SCALE=1 or 2, FPS=24/25/30/50/60, MOVIE=0 or 1, SEQUENCE=0 or 1." >&2
    exit 1
fi
out="${OUTPUT_DIR:-$default_out}"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
stage="$(mktemp -d "$out/.render.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export BLOOD_OFFLINE=1 BLOOD_CPU=generic CLANG_MODULE_CACHE_PATH="$stage/clang"
if [[ -z "${XDG_CACHE_HOME:-}" && ! -w "$HOME/.cache" ]]; then
    export XDG_CACHE_HOME="$out/.cache"
    mkdir -p "$XDG_CACHE_HOME"
fi

# Link the normal painter but never initialize the Mac desktop or its inputs.
cd "$stage"
mkdir build
cp -R "$root/src" .
cp "$root/package.blood" .
xcrun --sdk macosx clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -fmodules -O2 -Wall \
    -I"$root/mac" -c "$root/mac/Paint.m" "$root/qa/Render.m" "$root/qa/Offline.m"
xcrun --sdk macosx libtool -static -o build/libbdhost.a Paint.o Render.o Offline.o
"$compiler" build --release --offline -o build/tour
mkdir frames
cd frames
if [[ "$MOVIE" == 1 ]]; then
    command -v ffmpeg >/dev/null || { echo "Movie export requires ffmpeg with libx264." >&2; exit 1; }
    ../build/tour | ffmpeg -nostdin -loglevel error -f rawvideo -pixel_format bgra \
        -video_size "$((1352 * SCALE))x$((878 * SCALE))" -framerate "$FPS" -i pipe:0 \
        -an -c:v libx264 -preset veryfast -threads 4 -crf 15 -pix_fmt yuv420p -movflags +faststart tour.mp4
else
    ../build/tour
fi
for file in *.png *.mp4; do
    if [[ -f "$file" ]]; then mv "$file" "$out/"; fi
done
printf 'Rendered %s× tour at %s fps on %s in %s\n' "$SCALE" "$FPS" "$BACKDROP" "$out"
