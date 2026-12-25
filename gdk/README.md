# Xbox GDK layer

This is the Xbox GDK / Microsoft Store runtime layer for running OnlineFix GDK
packages (PEAK, Minecraft Dungeons, Minecraft Dungeons II, etc.) through the
CrossOver / NotProton stack. It is part of the main macSteam repository and is
wired into normal macSteam installs; it does not modify the live Steam game
folder or prefix directly.

## Wired into the app

- The source and patches live in `gdk/`. The compiled runtime/shim DLLs live in
  `gdk/prebuilt/`, and `build.sh` stages them (with `scripts/make-fixture.py`
  and `scripts/patch-registry.py`) into the app payload at
  `NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/gdk/`.
- The app's install / repair step (`DeploymentContent`) deploys that `gdk/`
  payload to `~/Library/Application Support/notproton/gdk/` beside the
  NotProton support files.
- `payload/run` (the compatibility tool runner) detects a GDK OnlineFix package
  in a game folder when it sees `GDK_Helper.bat`, `wdapp.exe`, `xsapi.dll`,
  a 12-character `ProductId` in `OnlineFix.ini`, or a `.macsteam-gdk` marker.
  It copies the runtime and WinRT shims into that game's prefix
  `system32`, patches the WinRT activation registry entries, writes a minimal
  `MicrosoftGame.config` in the prefix (`GDK_SHIM_CONFIG` points the runtime and
  `gdk_shim.dll` at it when the game tree has none), writes the offline identity
  and signed Store receipt fixture (using the package's ProductId as the
  StoreId), exports the `XODUS_OFFLINE_*` and `GDK_SHIM_CONFIG` environment
  variables, and adds the
  `windows.applicationmodel=n;windows.data.json=n` DLL overrides.
- Opt out per game with `.macsteam-gdk-off` beside the OnlineFix DLLs, or force
  it with launch option `NOTPROTON_GDK_EXPERIMENT=1` (0 disables).
- The OnlineFix diagnosis no longer blocks GDK packages; it shows a notice that
  the GDK runtime layer will be staged.
- Opening a new macSteam build and letting its NotProton install/repair deploy
  the updated runner and `gdk/` payload is what activates the wiring for Steam
  launches.

## What works today

- **PEAK OnlineFix GDK package:** launched end-to-end through macSteam with the
  GDK layer enabled (not a fix-off test). The runtime loaded, offline identity
  and Store licence passed, Photon connected using PEAK's own Photon IDs (the
  Steam-auth route), and the game joined a Photon room.

Verified end-to-end by `tests/smoke.sh` in `/tmp/gdk-prefix`:

- A Nexus `xgameruntime.dll` (source commit
  `a3fc3e6f6bdd915446b574f3baef78fc49c8af99`) is built and can be loaded into
  a Wine process. `patches/nexus-xgameruntime-autoload-shim.patch` makes its
  `DllMain` load `gdk_shim.dll` as soon as the runtime enters the game process.
- `gdk_shim.dll` hooks the stock Wine `kernelbase.dll` package identity APIs
  (`GetCurrentPackageFullName`, `GetCurrentApplicationUserModelId`, etc.) and
  synthesises package identity from `AppxManifest.xml` /
  `MicrosoftGame.config` (walking up from the executable) plus the
  `layout_*.xml` package identifier. This makes `XPackageIsPackagedProcess`
  and package enumeration/current package calls return real data where stock
  CrossOver Wine returns `APPMODEL_ERROR_NO_PACKAGE` (`15700`).
- Native replacements for `windows.applicationmodel.dll` and
  `windows.data.json.dll` are loaded through WinRT activation. Without the
  JSON shim the runtime's config/endpoint parsing fails; without the
  ApplicationModel shim `Package.Current` returns `E_NOTIMPL`.
- The offline identity fixture
  (`%LOCALAPPDATA%\Xodus Nexus\offline-identity\<hash>\identity.txt` +
  endpoint JSON) lets `XUserAddAsync` sign in with a stable XUID, gamertag,
  and gamertags, even with no network.
- **Offline privilege check fixed** (`patches/nexus-xgameruntime-offline-fixtures.patch`):
  `XUserCheckPrivilege` now falls back to the cached/offline privilege set
  instead of returning `0x80072efd`, so multiplayer privilege checks pass
  offline.
- **Offline Store licence fixed** (same patch): the runtime reads a local
  signed receipt fixture (`%LOCALAPPDATA%\Xodus Nexus\offline-license`:
  `receipt.jwt`, `nonce.txt`, `cert.json`, `metadata.json`) and still performs
  real RS256 JWT + SHA-1 certificate thumbprint + nonce + product/SKU/expiry
  verification. `XStoreQueryGameLicenseAsync` now returns an active licence
  (`S_OK`) offline instead of `0x800700cb`.
- `tests/smoke.sh` output in `/tmp/gdk-prefix` confirms:
  - runtime `InitializeApiImplEx2` -> `S_OK`
  - `XPackageGetCurrentProcessPackageIdentifier`,
    `XPackageEnumeratePackages` -> `S_OK` with the synthetic package identity
  - offline `XUserAddAsync` -> `S_OK`, XUID `1234567890123456`
  - gamertag APIs -> `S_OK`
  - offline `XUserCheckPrivilege(multiplayer)` -> `S_OK`, `has=1`
  - `XStoreCreateContext` -> `S_OK`
  - `XStoreQueryGameLicenseAsync` -> `S_OK`, active SKU `9AAAAAAAAAAA/0001`
- **wdapp package registration fixed** (`scripts/patch-wdapp.py`,
  `tests/wdapp.sh`): Wine's `msxml6` cannot compile wdapp's embedded
  MicrosoftGame.config XSD (unsupported regex constructs). The patcher
  rewrites the four XSD patterns in place, keeping the file size, and redirects
  wdapp's `KERNEL32.dll` package-info imports to `gdk_shim.dll`. Together with
  the `AppxFactory` COM registration and the dummy
  `IAsyncOperationWithProgress` from the ApplicationModel shim,
  `wdapp_patched.exe register <game-folder>` exits 0, activates our
  `PackageManager`, and generates `AppxManifest.xml`. Run:

  ```bash
  python3 scripts/patch-wdapp.py /path/to/wdapp.exe out/wdapp_patched.exe --redirect-kernel32
  PREFIX=/tmp/gdk-prefix ./tests/wdapp.sh
  ```

## OnlineFix loader (Code 4) findings

The `Self-protection failed.\nError code: 4` failure was **not** caused by
Wine anti-debugging or ThreadHideFromDebugger. It is OnlineFix64's own host
integrity check:

1. The host executable must have an `RT_ICON` resource ID 1 whose
   `SizeofResource` matches the package-specific expected size.
   - PEAK package: expected `1128` bytes (a standard 16x16 32bpp icon).
   - Minecraft Dungeons (Win64) package: expected `761` bytes (its icon size).
   - Minecraft Dungeons II package: expected size differs; use the real game
     executable with its icon when testing.
   - Replacing the icon data with different bytes of the **same size** still
     passes; a missing icon, or a different size, triggers Code 4.
2. `OnlineFix.ini` must keep the package's original `[Hashes]` `0=...` value.
   Replacing that value with a hash of the game/probe executable triggers
   Code 4. On a successful launch OnlineFix64 appends its own `1337=...`
   entry to `OnlineFix.ini`; this is expected.
3. The proxy needs `WINEDLLOVERRIDES` `winmm=n,b;OnlineFix64=n`.
4. After passing, OnlineFix64 shows its one-time `MessageBoxTimeoutA`
   `Credits` notice (10 second timeout), loads `xgameruntime.dll`, and stays
   resident. Real game executables have the matching icon resource, so the
   shipped package's original `OnlineFix.ini` should not be edited.
5. Minecraft Dungeons II's `winmm.dll` also imports
   `XCurl.dll!curl_easy_cleanup`; without `XCurl.dll` it fails to load
   (error 126). `build.sh` builds an experimental `out/XCurl.dll` stub for
   loader bring-up only — real online play needs the game's real XCurl.dll.

## Real-game bring-up test (Minecraft Dungeons)

A copy-on-write clone of the Steam `Minecraft Dungeons` install (5.5 GB,
never touching the original) was launched under `/tmp/gdk-prefix` with the
Minecraft Dungeons OnlineFix package (original `OnlineFix.ini`, `winmm.dll`,
`OnlineFix64.dll`, `Custom.dll`, `dlllist.txt`):

- OnlineFix64 passed Code 4, showed the one-time Credits notice, loaded
  `xgameruntime.dll`, and appended the `1337=` entry to `OnlineFix.ini`.
- The Unreal Engine game started, initialized D3D11 through D3DMetal, and
  logged its normal network-notifier/GStreamer messages.
- The game then hit an Unreal `Unhandled exception` crash (`CrashReportClient`
  window). The **same crash happens with the unmodified Steam copy without
  OnlineFix**, so it is a baseline CrossOver/Wine issue with this title, not
  caused by the GDK layer. (Possibly related to launching outside Steam or
  the experimental prefix configuration.)

This is loader + engine-init evidence, not a full playable-launch proof.

## Testing manually in a disposable prefix

The app now wires the layer, but the standalone scripts remain useful for
isolated bring-up. Use a copy of the game, not the live Steam folder.

```bash
cd gdk
# copy the game (APFS clone; safe) and put the OnlineFix files in its Win64 folder
cp -cR "$HOME/Library/Application Support/Steam/steamapps/common/MinecraftDungeons" /tmp/gdk-game-mc
# ... copy OnlineFix64.dll, winmm.dll, Custom.dll, OnlineFix.ini, dlllist.txt into
#     /tmp/gdk-game-mc/Dungeons/Binaries/Win64
# put a MicrosoftGame.config with Identity/StoreId at /tmp/gdk-game-mc/
mkdir -p /tmp/gdk-prefix
# GDK_STORE_ID must match the game's StoreId (Dungeons: 9N8NJ74FZTG9)
GDK_STORE_ID=9N8NJ74FZTG9 ./scripts/install-layer.sh /tmp/gdk-prefix
GDK_DLL_OVERRIDES='mscoree,mshtml=;windows.applicationmodel=n;windows.data.json=n;winmm=n,b;OnlineFix64=n' \
  ./scripts/run-gdk.sh /tmp/gdk-prefix 'Z:\tmp\gdk-game-mc\Dungeons\Binaries\Win64\Dungeons-Win64-Shipping.exe'
```

`install-layer.sh` installs the bundled runtime/shim DLLs (it uses
`out/xgameruntime.dll` when present) and writes the offline fixtures; setting
`GDK_STORE_ID`/`GDK_SKU_ID` writes a receipt for that game's product instead of
the default smoke-test SKU.

## Remaining blockers / findings

1. **Other GDK titles** - PEAK is verified end-to-end. Minecraft Dungeons and
   Minecraft Dungeons II still need title-specific launch/sign-in testing (see
   the baseline crash and XCurl notes below).
2. **Flat `X*` exports** - the Nexus `xgameruntime.dll` exports only the 10
   bootstrap functions (`InitializeApiImpl*`, `QueryApiImpl`, etc.); the flat
   `X*` wrappers live in `libxgameruntime.a` and call through `QueryApiImpl`.
   Before testing a real GDK game, inspect its import table to see whether it
   imports `xgameruntime.dll` flat exports directly. If so, a flat-export
   proxy or static wrapper layer is required. OnlineFix64 itself only loads
   `xgameruntime.dll` in the probe and did not call its flat exports.
3. **Minecraft Dungeons baseline crash** - needs separate diagnosis; it
   reproduces without OnlineFix or GDK shims.
4. **XCurl** - the stub only satisfies load-time imports; any game that
   actually calls XCurl networking needs the real Xbox GDK XCurl.dll in its
   game folder.

## Layout

- `prebuilt/` - compiled runtime and shim DLLs staged into the app payload by
  `build.sh` (`xgameruntime.dll`, `gdk_shim.dll`, the ApplicationModel/JSON
  WinRT shims and the appmodel unlock shim).
- `src/gdk_shim.c` - kernelbase package identity hooks, manifest parsing,
  wdapp helper exports, and WinRT-free package path/ID logic.
- `src/windows.applicationmodel.c` - native `Windows.ApplicationModel.Package`
  and logging `Windows.Management.Deployment.PackageManager` stub.
- `src/windows.data.json.c` - native `Windows.Data.Json.*` parser used by the
  runtime's config/endpoint code via `RoGetActivationFactory`.
- `src/api-ms-win-appmodel-unlock.c` - `IsDeveloperModeEnabled` shim for wdapp.
- `src/xcurl_stub.c` - `XCurl.dll` load-time stub for Minecraft Dungeons II
  loader bring-up (not shipped in the app payload).
- `src/gdkprobe.c` - test harness that exercises runtime init, package
  identity, storage, offline sign-in, gamertags, privilege and store licence.
- `scripts/install-layer.sh` - copies the DLLs into a disposable prefix,
  patches WinRT activation classes in `system.reg`, and creates the offline
  identity/offline-licence fixtures. Used by the standalone test harness; the
  app runner performs the same staging itself.
- `scripts/run-gdk.sh` - launches an exe in the prepared prefix with the
  CrossOver Wine environment, DLL overrides and offline-identity variables.
- `scripts/make-fixture.py`, `scripts/patch-registry.py`,
  `scripts/patch-wdapp.py` - fixture, registry and wdapp helpers.
- `tests/smoke.sh` - end-to-end GDK runtime/offline smoke test.
- `tests/wdapp.sh` - wdapp registration regression test (needs a source
  `wdapp.exe`, default `/tmp/gdk-research/PEAK/wdapp.exe` or `WDAPP_SRC`).
- `patches/nexus-xgameruntime-autoload-shim.patch` - loads `gdk_shim.dll`
  during `DLL_PROCESS_ATTACH`.
- `patches/nexus-xgameruntime-offline-fixtures.patch` - offline privilege
  fallback and signed offline Store receipt fixture support.
- `patches/nexus-xgameruntime-gdk-config-env.patch` - lets the Nexus runtime
  read `MicrosoftGame.config` from `GDK_SHIM_CONFIG` when the game tree has no
  config of its own, so a Steam folder needs no added config file.

## Rebuilding the Nexus runtime

The runtime source used for this build was Nexus xgameruntime commit
`a3fc3e6f6bdd915446b574f3baef78fc49c8af99`, built with the pinned Wine tree and
CrossOver's x86_64 mingw toolchain. Apply all three patches in `patches/`, then
build the `xgameruntime` target and copy `build-x64/bin/xgameruntime.dll` into
`gdk/prebuilt/xgameruntime.dll`. The shim DLLs are built by `./build.sh` and
copied into `gdk/prebuilt/` the same way. `build.sh` in the repository root
always stages `gdk/prebuilt/` plus the two runtime Python helpers into the app
payload, so clean CI/release builds ship the layer without needing mingw.

Run verification:

```bash
cd gdk
./build.sh
PREFIX=/tmp/gdk-prefix ./tests/smoke.sh
PREFIX=/tmp/gdk-prefix ./tests/wdapp.sh
```
