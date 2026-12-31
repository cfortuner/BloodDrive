#!/bin/bash
# Run from a checkout with Node 20+, zip and unzip. No network, devices or app launch.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -d design/node_modules/@kitlangton/knobs || ! -d design/node_modules/esbuild ]]; then
    echo "Install the design tools with npm ci --prefix design --ignore-scripts" >&2
    exit 1
fi
node scripts/design-tokens.mjs
node design/tools/build.mjs
node design/tools/check.mjs
