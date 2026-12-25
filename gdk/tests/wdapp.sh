#!/bin/bash
# Regression test for wdapp.exe package registration.
# Usage: PREFIX=/tmp/gdk-prefix [WDAPP_SRC=/path/to/wdapp.exe] tests/wdapp.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
PREFIX="${PREFIX:-/tmp/gdk-prefix}"
OUT="${OUT:-$HERE/out}"
SRC="${WDAPP_SRC:-/tmp/gdk-research/PEAK/wdapp.exe}"

[ -f "$SRC" ] || { echo "wdapp.exe source not found: $SRC (set WDAPP_SRC)" >&2; exit 2; }
[ -d "$PREFIX/drive_c" ] || { echo "prefix not found: $PREFIX" >&2; exit 2; }

"$HERE/scripts/install-layer.sh" "$PREFIX"
TESTDIR="$PREFIX/drive_c/gdktest"
mkdir -p "$TESTDIR"

python3 "$HERE/scripts/patch-wdapp.py" "$SRC" "$TESTDIR/wdapp_patched.exe" --redirect-kernel32

cat > "$TESTDIR/MicrosoftGame.config" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Game configVersion="1">
  <Identity Name="Probe.App" Publisher="CN=NexusProbe" Version="1.2.3.4"/>
  <ExecutableList>
    <Executable Name="gdkprobe.exe" Id="App" TargetPlatform="Desktop" />
  </ExecutableList>
  <StoreId>9AAAAAAAAAAA</StoreId>
  <TitleId>00001234</TitleId>
  <MSAAppId>0000000000000000</MSAAppId>
  <ShellVisuals DefaultDisplayName="Probe App" PublisherDisplayName="Nexus" Description="Probe"
    Square150x150Logo="Square150x150Logo.png" Square44x44Logo="Square44x44Logo.png"
    StoreLogo="StoreLogo.png" Square480x480Logo="Square480x480Logo.png" SplashScreenImage="SplashScreenImage.png"/>
</Game>
XML
rm -f "$TESTDIR/AppxManifest.xml" "$TESTDIR/shim.log"

LOG="$TESTDIR/wdapp_run.log"
if ! GDK_SHIM_LOG='C:\gdktest\shim.log' \
    GDK_DLL_OVERRIDES='mscoree,mshtml=;windows.applicationmodel=n' \
    "$HERE/scripts/run-gdk.sh" "$PREFIX" 'C:\gdktest\wdapp_patched.exe' register 'C:\gdktest' > "$LOG" 2>&1; then
    echo "wdapp registration failed; output:" >&2
    cat "$LOG" >&2
    exit 1
fi

grep -q 'The operation completed successfully' "$LOG" || { echo "wdapp did not report success" >&2; cat "$LOG" >&2; exit 1; }
[ -f "$TESTDIR/AppxManifest.xml" ] || { echo "wdapp did not generate AppxManifest.xml" >&2; exit 1; }
grep -q 'PackageManager act' "$TESTDIR/shim.log" 2>/dev/null || grep -q 'PM ActivateInstance' "$TESTDIR/shim.log" || {
    echo "PackageManager shim was not activated" >&2; cat "$TESTDIR/shim.log" >&2; exit 1; }

echo "wdapp registration test passed"
grep -E 'Registered |operation completed' "$LOG"
