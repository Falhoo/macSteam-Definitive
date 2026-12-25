#!/bin/bash
# Build the experimental GDK shim DLLs and probe.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${OUT:-$HERE/out}"
MINGW="${MINGW:-/opt/homebrew/bin/x86_64-w64-mingw32-gcc}"
[ -x "$MINGW" ] || MINGW="$(command -v x86_64-w64-mingw32-gcc)"
mkdir -p "$OUT"

CFLAGS=(-O2 -Wall -Wextra -Wno-attributes -Wno-cast-function-type -Wno-unused-function -Wno-unused-const-variable -shared)

echo "==> gdk_shim.dll"
"$MINGW" "${CFLAGS[@]}" -o "$OUT/gdk_shim.dll" "$HERE/src/gdk_shim.c" -lbcrypt
echo "==> windows.applicationmodel.dll"
"$MINGW" "${CFLAGS[@]}" -o "$OUT/windows.applicationmodel.dll" "$HERE/src/windows.applicationmodel.c" -lkernel32 -lole32 -lbcrypt
echo "==> windows.data.json.dll"
"$MINGW" "${CFLAGS[@]}" -o "$OUT/windows.data.json.dll" "$HERE/src/windows.data.json.c" -lkernel32
echo "==> api-ms-win-appmodel-unlock-l1-1-0.dll"
"$MINGW" "${CFLAGS[@]}" -o "$OUT/api-ms-win-appmodel-unlock-l1-1-0.dll" "$HERE/src/api-ms-win-appmodel-unlock.c" -lkernel32
echo "==> XCurl.dll (loader-bring-up stub)"
"$MINGW" "${CFLAGS[@]}" -o "$OUT/XCurl.dll" "$HERE/src/xcurl_stub.c" -lkernel32

NEXUS_BUILD="${NEXUS_BUILD:-/tmp/gdk-experiment/build-x64}"
NEXUS_SRC="${NEXUS_SRC:-/tmp/xodus-research/nexus-xgr}"
if [ -d "$NEXUS_BUILD/include" ] && [ -d "$NEXUS_SRC/include" ]; then
    echo "==> gdkprobe.exe"
    "$MINGW" -O2 -Wall -Wextra -D__WINESRC__ \
        -o "$OUT/gdkprobe.exe" "$HERE/src/gdkprobe.c" \
        -I"$NEXUS_BUILD/include" -I"$NEXUS_SRC/include"
else
    echo "note: skipping gdkprobe.exe (set NEXUS_BUILD and NEXUS_SRC to a Nexus build/source tree)"
fi

ls -lh "$OUT"
