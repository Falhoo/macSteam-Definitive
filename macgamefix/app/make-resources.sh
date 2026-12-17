#!/usr/bin/env bash
# Use upstream's resource pipeline, rather than maintaining a second catalog builder.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
MGF_RESOURCES_ONLY=1 exec bash "$HERE/build-app.sh"
