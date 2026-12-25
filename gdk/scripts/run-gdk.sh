#!/bin/bash
# Run an executable inside a prefix prepared with install-layer.sh.
# Usage: run-gdk.sh <prefix-dir> <C:\path\to\game.exe | /path/under/prefix/drive_c/...> [args...]
set -euo pipefail

PREFIX="${1:-}"
EXE="${2:-}"
[ -n "$PREFIX" ] && [ -n "$EXE" ] || { echo "usage: run-gdk.sh <prefix-dir> <exe> [args...]" >&2; exit 2; }
shift 2
PREFIX="$(cd "$PREFIX" && pwd)"

CX_ROOT="${GDK_CROSSOVER_ROOT:-$HOME/Library/Application Support/notproton/runners/crossover-26.3.0.39832/CrossOver}"
CX_HOME="${GDK_CX_HOME:-/tmp/macsteam-gdk-cxhome}"
[ -d "$CX_ROOT" ] || { echo "CrossOver root not found: $CX_ROOT (set GDK_CROSSOVER_ROOT)" >&2; exit 2; }
mkdir -p "$CX_HOME"

# Accept either a Windows path or a unix path under drive_c.
case "$EXE" in
    [A-Za-z]:\\*) ;;
    *)
        case "$EXE" in
            "$PREFIX"/drive_c/*)
                EXE='C:\'"${EXE#"$PREFIX"/drive_c/}"
                EXE="${EXE//\//\\}"
                ;;
            *) echo "exe must be a Windows path or live under $PREFIX/drive_c" >&2; exit 2 ;;
        esac
        ;;
esac

OVERRIDES="${GDK_DLL_OVERRIDES:-mscoree,mshtml=;windows.applicationmodel=n;windows.data.json=n}"
if [ "${GDK_ONLINE:-0}" != "1" ]; then
    export XODUS_OFFLINE_IDENTITY=use
    export XODUS_FORCE_OFFLINE=1
    export XODUS_ACCOUNT_HASH="${GDK_ACCOUNT_HASH:-0123456789abcdef}"
    export XODUS_OFFLINE_LICENSE_DIR="${GDK_OFFLINE_LICENSE_DIR:-C:\\users\\crossover\\AppData\\Local\\Xodus Nexus\\offline-license}"
fi
export XODUS_SAVE_SYNC="${XODUS_SAVE_SYNC:-none}"

exec env \
    CX_ROOT="$CX_ROOT" CX_HOME="$CX_HOME" WINEPREFIX="$PREFIX" \
    WINELOADER="$CX_ROOT/lib/wine/x86_64-unix/wine" \
    WINESERVER="$CX_ROOT/bin/wineserver" \
    WINEDLLPATH="$CX_ROOT/lib/wine/x86_64-windows:$CX_ROOT/lib/wine/x86_64-unix" \
    WINEDLLOVERRIDES="$OVERRIDES" \
    WINEDEBUG="${GDK_WINEDEBUG:--all}" \
    "$CX_ROOT/lib/wine/x86_64-unix/wine" "$EXE" "$@"
