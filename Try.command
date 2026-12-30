#!/bin/bash
# Double-click to rebuild this checkout and launch its offline preview.
set -euo pipefail
cd "$(dirname "$0")"
bash ./Build.command
if [[ "${CI:-}" != true ]]; then
    echo "Opening BloodDrive Studio. Look for the droplet in your menu bar."
    open "$PWD/build/BloodDrive Studio.app"
fi
