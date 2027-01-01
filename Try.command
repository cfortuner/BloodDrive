#!/bin/bash
# Double-click to build from source and open the floating question bar.
set -euo pipefail
cd "$(dirname "$0")"
bash ./Build.command
if [[ "${CI:-}" != true ]]; then
    echo "Opening BloodDrive. Look for the droplet in your menu bar."
    open "$PWD/build/products.noindex/BloodDrive.app"
fi
