#!/bin/bash
# Run from a checkout with Node 20+, zip and unzip. No network, devices or app launch.
set -euo pipefail
cd "$(dirname "$0")/.."
node scripts/design-tokens.mjs
node design/tools/build.mjs
node design/tools/check.mjs
