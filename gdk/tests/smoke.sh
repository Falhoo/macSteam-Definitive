#!/bin/bash
# End-to-end smoke test in a disposable prefix.
# Usage: PREFIX=/tmp/gdk-prefix tests/smoke.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
PREFIX="${PREFIX:-/tmp/gdk-prefix}"
OUT="${OUT:-$HERE/out}"
HASH="${GDK_ACCOUNT_HASH:-0123456789abcdef}"

[ -x "$OUT/gdkprobe.exe" ] || { echo "run build.sh first (gdkprobe.exe missing)" >&2; exit 2; }
[ -d "$PREFIX/drive_c" ] || { echo "prefix not found: $PREFIX" >&2; exit 2; }

"$HERE/scripts/install-layer.sh" "$PREFIX"

TESTDIR="$PREFIX/drive_c/gdktest"
mkdir -p "$TESTDIR" "$PREFIX/drive_c/ofpeek_out"
cp "$OUT/gdkprobe.exe" "$TESTDIR/gdkprobe.exe"
cp "$OUT/gdk_shim.dll" "$TESTDIR/gdk_shim.dll"

cat > "$TESTDIR/AppxManifest.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10" xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10">
  <Identity Name="Probe.App" Publisher="CN=NexusProbe" Version="1.2.3.4" ProcessorArchitecture="x64" />
  <Properties><DisplayName>Probe App</DisplayName><PublisherDisplayName>Nexus</PublisherDisplayName><Description>Probe</Description></Properties>
  <Applications><Application Id="App" Executable="gdkprobe.exe" EntryPoint="Windows.FullTrustApplication" /></Applications>
</Package>
XML

cat > "$TESTDIR/MicrosoftGame.config" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Game configVersion="1">
  <Identity Name="Probe.App" Publisher="CN=NexusProbe" Version="1.2.3.4"/>
  <StoreId>9AAAAAAAAAAA</StoreId>
  <TitleId>00001234</TitleId>
  <MSAAppId>0000000000000000</MSAAppId>
  <ShellVisuals DefaultDisplayName="Probe App" PublisherDisplayName="Nexus" Description="Probe"/>
</Game>
XML

echo '<Package/>' > "$TESTDIR/layout_01234567-89ab-cdef-0123-456789abcdef.xml"

rm -f "$TESTDIR/shim.log"
LOG="$OUT/smoke.log"
if ! GDK_ACCOUNT_HASH="$HASH" GDK_SHIM_LOG='C:\gdktest\shim.log' \
    "$HERE/scripts/run-gdk.sh" "$PREFIX" 'C:\gdktest\gdkprobe.exe' > "$LOG" 2>&1; then
    echo "probe failed; output:" >&2
    cat "$LOG" >&2
    exit 1
fi

grep -q 'initialize hr=00000000' "$LOG" || { echo "runtime init failed" >&2; cat "$LOG" >&2; exit 1; }
grep -q 'current-id hr=00000000 id=' "$LOG" || { echo "package identity failed" >&2; cat "$LOG" >&2; exit 1; }
grep -q 'user-add-result hr=00000000' "$LOG" || { echo "offline sign-in failed" >&2; cat "$LOG" >&2; exit 1; }
grep -q 'gamertag-classic hr=00000000' "$LOG" || { echo "gamertag failed" >&2; cat "$LOG" >&2; exit 1; }
grep -q 'priv-multiplayer hr=00000000 has=1' "$LOG" || { echo "offline privilege failed" >&2; cat "$LOG" >&2; exit 1; }
grep -q 'store-license-result hr=00000000 sku=9AAAAAAAAAAA/' "$LOG" || { echo "offline store license failed" >&2; cat "$LOG" >&2; exit 1; }

echo "smoke test passed"
grep -E 'initialize hr=|current-id hr=|enumerate hr=|user-add-result hr=|user-getid hr=|gamertag-classic hr=|store-context hr=|store-license-result hr=|priv-multiplayer hr=' "$LOG"
