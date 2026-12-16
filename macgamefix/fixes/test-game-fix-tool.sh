#!/bin/bash
# Offline regression checks for the tool that may load a game's fix.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
export MGVF_STEAM_ROOT="$fixture/Steam"
mkdir -p "$MGVF_STEAM_ROOT/config" "$fixture/601150/pfx"
. "$HERE/game-fix-row.sh"
GFR_APPID=601150
GFR_PFX="$fixture/601150/pfx"
NP_SHARED_TEMPLATE="$HERE/np-plugin-shared.conf"

record() { printf '%s\n%s\n' "$1" "$2" > "$fixture/601150/notproton-build"; }
mapping() {
    printf '"CompatToolMapping" { "%s" { "name" "%s" } }\n' \
        "$1" "$2" > "$MGVF_STEAM_ROOT/config/config.vdf"
}
accept() { gfr_rosetta || { echo "FAIL: $1"; exit 1; }; echo "ok: $1"; }
reject() { if gfr_rosetta; then echo "FAIL: $1"; exit 1; fi; echo "ok: $1"; }

record 26.3.0.39832 'CrossOver 26.3'
accept 'stable NotProton prefix without a Steam mapping supports Game fix'
GFR_ROW=NOTPROTON_MGF_ENGINE
reject 'stable prefix still respects rows restricted to newer Rosetta tools'
GFR_ROW=NOTPROTON_MGF_GAME_FIX
mapping 601150 notproton-fex-41303
reject 'explicit FEX mapping overrides the stable prefix record'
mapping 0 notproton-fex-41303
reject 'default FEX mapping overrides the stable prefix record'
mapping 601150 notproton-26.3
record 27.0.0.41303-fex 'CrossOver Preview 27.0.0.41303 - FEX'
accept 'explicit stable mapping overrides a stale FEX prefix record'
rm "$MGVF_STEAM_ROOT/config/config.vdf"
reject 'FEX prefix without a mapping is unsupported'
record 27.0.0.41303-fex 'CrossOver Preview 27.0.0.41303 - Rosetta'
accept 'Rosetta prefix without a mapping remains supported'
rm "$fixture/601150/notproton-build"
reject 'missing mapping and prefix record cannot identify a supported tool'
[[ "$(gfr_tool_said)" == 'under an unidentified compatibility tool' ]]
echo 'All game fix tool checks passed.'
