#!/bin/bash
# Install the experimental GDK layer into a disposable Wine/CrossOver prefix.
# Refuses live prefixes unless GDK_ALLOW_LIVE_PREFIX=1 is set.
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$HERE/out}"
PREFIX="${1:-${WINEPREFIX:-}}"
[ -n "$PREFIX" ] || { echo "usage: install-layer.sh <prefix-dir>" >&2; exit 2; }
PREFIX="$(cd "$PREFIX" && pwd)"

case "$PREFIX" in
    /tmp/*|/private/tmp/*|/var/folders/*) ;;
    *)
        if [ "${GDK_ALLOW_LIVE_PREFIX:-0}" != "1" ]; then
            echo "refusing to modify non-temporary prefix: $PREFIX" >&2
            echo "set GDK_ALLOW_LIVE_PREFIX=1 only for a prefix you intend to experiment on" >&2
            exit 2
        fi
        ;;
esac

SYS32="$PREFIX/drive_c/windows/system32"
[ -d "$SYS32" ] || { echo "not a Wine prefix (missing drive_c/windows/system32): $PREFIX" >&2; exit 2; }
for f in gdk_shim.dll windows.applicationmodel.dll windows.data.json.dll; do
    [ -f "$OUT/$f" ] || { echo "missing $OUT/$f (run build.sh first)" >&2; exit 2; }
done

echo "==> installing native shim DLLs into $SYS32"
install -m 0755 "$OUT/gdk_shim.dll" "$SYS32/gdk_shim.dll"
install -m 0755 "$OUT/windows.applicationmodel.dll" "$SYS32/windows.applicationmodel.dll"
install -m 0755 "$OUT/windows.data.json.dll" "$SYS32/windows.data.json.dll"
if [ -f "$OUT/api-ms-win-appmodel-unlock-l1-1-0.dll" ]; then
    install -m 0755 "$OUT/api-ms-win-appmodel-unlock-l1-1-0.dll" "$SYS32/api-ms-win-appmodel-unlock-l1-1-0.dll"
fi
RUNTIME="${GDK_XGAMERUNTIME:-}"
if [ -z "$RUNTIME" ]; then
    for candidate in "$OUT/xgameruntime.dll" "/tmp/gdk-experiment/build-x64/bin/xgameruntime.dll"; do
        [ -f "$candidate" ] && { RUNTIME="$candidate"; break; }
    done
fi
if [ -n "$RUNTIME" ] && [ -f "$RUNTIME" ]; then
    echo "==> installing Nexus xgameruntime.dll into $SYS32"
    install -m 0755 "$RUNTIME" "$SYS32/xgameruntime.dll"
else
    echo "warning: xgameruntime.dll not found (set GDK_XGAMERUNTIME or build Nexus runtime)" >&2
fi

echo "==> updating WinRT activation registry in system.reg"
python3 "$HERE/scripts/patch-registry.py" "$PREFIX"

HASH="${GDK_ACCOUNT_HASH:-0123456789abcdef}"
echo "==> writing offline identity fixture (hash=$HASH)"
python3 "$HERE/scripts/make-fixture.py" "$PREFIX" "$HASH" "${GDK_XUID:-1234567890123456}" "${GDK_GAMERTAG:-OfflineProbe}" "${GDK_STORE_ID:-9AAAAAAAAAAA}" "${GDK_SKU_ID:-0001}"

echo "==> GDK layer installed into $PREFIX"
