#!/bin/bash
# Only the real binding is syntax-checked. The executable uses fake OS services.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/blooddrive-apps.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-fobjc-arc -fno-modules -Wall -Wextra -Werror -O2 -mmacosx-version-min=15.0)
xcrun --sdk macosx clang "${flags[@]}" -fsyntax-only mac/Applications.m
xcrun --sdk macosx clang "${flags[@]}" qa/ApplicationsQA.m -framework Foundation -o "$work/apps"
xcrun nm -u "$work/apps" > "$work/imports"
if grep -E '_(AX|CGEvent|IsSecureEventInput|NSApp|NSWorkspace|OBJC_CLASS_[$]_NS(Workspace|RunningApplication|Panel))' "$work/imports"; then
    echo "Unexpected system application API in offline app test. Refusing to run." >&2
    exit 1
fi
# The discovery fixture has an empty file in place of an executable.
for label in Plain Hidden; do
    bundle="$work/$label Editor.app/Contents"
    mkdir -p "$bundle/MacOS"
    touch "$bundle/MacOS/Editor"
    chmod +x "$bundle/MacOS/Editor"
    agent=false
    if [[ "$label" == Hidden ]]; then agent=true; fi
    cat > "$bundle/Info.plist" <<EOF
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>test.offline.$label</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>Editor</string>
<key>LSUIElement</key><$agent/>
</dict></plist>
EOF
done
ln -s "Plain Editor.app" "$work/Alias Editor.app"
"$work/apps" "$(cd "$work" && pwd -P)"
