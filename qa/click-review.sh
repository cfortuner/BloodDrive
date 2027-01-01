#!/bin/bash
# Compile the AppKit panel, then exercise its policy and offscreen drag path.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    ""|--build-only) ;;
    *) echo "usage: bash qa/click-review.sh [--build-only]" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-click-review.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -c mac/ClickReview.m -o "$work/ClickReview.o"
xcrun --sdk macosx clang "${flags[@]}" qa/ClickReviewQA.m -framework Foundation -framework CoreGraphics \
    -framework ImageIO -o "$work/review"
xcrun nm -u "$work/review" > "$work/imports"
if grep -E '_(AX|CGEvent|CGWarp|CGWindow|CGDisplay|CGPreflight|CGRequest|NSApp|OBJC_CLASS_[$]_NS(Event|Window|Panel|Application|Workspace))' "$work/imports"; then
    echo "Unexpected desktop API in offline click review test. Refusing to run." >&2
    exit 1
fi
if [[ "${1:-}" != --build-only ]]; then "$work/review"; fi
