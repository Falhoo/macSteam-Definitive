# How macSteam Definitive Works

**Version covered:** 0.8.65 (`main`)
**Last reviewed:** 2 January 2027
**Scope:** the native companion app, the libraries it injects into Steam, and the embedded NotProton, OnlineFix, MacGameFix and CloudRedirect components.

This is the “everything in one place” explanation. It covers what each feature looks like in the app, what happens behind the scenes, where files live, and where the sharp edges are.

> **Important distinction:** macSteam is a local Steam-client modification. It makes Steam on this Mac believe configured games are owned and gives Steam the manifests, keys and hooks it needs to download and run them. It does **not** grant ownership on Valve’s servers, does not add games to another PC, and does not make server-side checks or anti-cheat accept a game. Anything OnlineFix does is also local and experimental. Use it with the same account and legal/ToS judgement you would for any other client modification.

---

## Contents

1. [The big picture](#1-the-big-picture)
2. [What the app window contains](#2-what-the-app-window-contains)
3. [Installing, pinning, repairing and uninstalling](#3-installing-pinning-repairing-and-uninstalling)
4. [Configuration and live activation](#4-configuration-and-live-activation)
5. [The native library and hooks](#5-the-native-library-and-hooks)
6. [Store, manifests, depot keys and imports](#6-store-manifests-depot-keys-and-imports)
7. [Games, Your Games and local library state](#7-games-your-games-and-local-library-state)
8. [Achievements](#8-achievements)
9. [Steam Families bypass](#9-steam-families-bypass)
10. [OnlineFix](#10-onlinefix)
11. [NotProton, CrossOver and Bridge Play](#11-notproton-crossover-and-bridge-play)
12. [MacGameFix](#12-macgamefix)
13. [Cloud saves and CloudRedirect](#13-cloud-saves-and-cloudredirect)
14. [Steam UI patches and launch options](#14-steam-ui-patches-and-launch-options)
15. [Updates](#15-updates)
16. [Data paths](#16-data-paths)
17. [Command line, tests and building](#17-command-line-tests-and-building)
18. [Limits, risks and current caveats](#18-limits-risks-and-current-caveats)
19. [Where to read more](#19-where-to-read-more)

---

## 1. The big picture

macSteam Definitive is two programs working together:

```text
macSteam.app  (Swift 6.2 / SwiftUI companion)
  │
  ├─ writes config and manifest files
  ├─ deploys and signs dylibs inside Steam.app
  ├─ hosts NotProton / OnlineFix / MacGameFix / CloudRedirect pages
  ├─ runs the Store, library browser and Steam store bridge
  └─ installs updates and repairs Steam
  │
  ▼
Steam.app  (Valve's client, started normally from Finder or Dock)
  │
  ├─ LSEnvironment:DYLD_INSERT_LIBRARIES =
  │     macsteam.dylib : cloud_redirect.dylib : notproton.dylib
  │
  ├─ macsteam.dylib
  │     ├─ native macSteam hooks (ownership, licenses, packages, depots, DLC, tickets, stats)
  │     ├─ achievements cache builder and Steam UI patches
  │     ├─ Steam Families packet filter
  │     ├─ launch-options shell shim and relaunch/Touch-bar handling
  │     └─ OnlineFix runtime (integrated: 480 routing, Photon/ticket support, env patches)
  │
  ├─ cloud_redirect.dylib
  │     └─ Steam Cloud / stats redirection to the provider chosen in Cloud Saves
  │
  └─ notproton.dylib
        └─ Steam Play compatibility tool for Windows games through CrossOver
```

The companion app is the control surface and installer. The actual library changing happens inside Steam once `macsteam.dylib` is injected. `cloud_redirect.dylib` and `notproton.dylib` are separate modules deployed alongside it.

OnlineFix’s active runtime is **inside `macsteam.dylib`**. A separate `onlinefix.dylib` may still be deployed and have profiles written for compatibility with older plumbing, but it is deliberately **not** in the injection list: as a separate library its `SpawnProcess` hook installed too late and never routed games. The integrated OnlineFix hooks are installed with the rest of macSteam’s hooks.

---

## 2. What the app window contains

The app is a Liquid Glass `NavigationSplitView` shell with a fixed sidebar. The sidebar has these sections in 0.8.65:

| Section | Pages |
|---|---|
| **Library** | **Store**, **Games** |
| **macSteam** | **Install**, **Repair Steam**, **Settings**, **Cloud Saves** |
| **NotProton** | **Status**, **Prefixes**, **Prefix Backups**, **Bridge Play** |
| **MacGameFix** | **Game Fixes**, **Improvements**, **Recomp**, **Game Feel** |

The retired hidden pages and dead OnlineFix manager sidebar were removed in 0.8.58, and the current sidebar keeps those four sections. OnlineFix actions live on Store/Game detail cards and in a configured game’s **Properties** window; LuaTools fix actions live on Store detail, Games detail, Properties and the injected Steam store card; import actions are reached from the Store/File menu.

### InstallGate

On launch, `InstallGate` checks whether a usable `macsteam.dylib` is deployed inside Steam. If it is not installed or is outdated, only the macSteam section of the sidebar is shown and the app opens on **Install**. The Library, NotProton and MacGameFix pages appear once the dylib is in Steam.

### Store

- Searches/trends the **Steam storefront** directly for game metadata, artwork, descriptions, tags, screenshots and prices, with prices converted from USD into the currency selected in Settings.
- Adds games using the selected **Lua source**: LuaTools (Discord sign-in) or Hubcap (`smm_…` API key).
- Game detail page has the Steam metadata, a DRM warning when external DRM/anti-cheat is detected, aging/resolution details, screenshots, **Add to Library** or **In Library** actions, **Open in Steam**, **Remove**, an **OnlineFix** card, a **LuaTools fixes** card (OnlineFix-tagged LuaTools fixes are filtered out of that card and belong to the OnlineFix card) and a **MacGameFix** card when applicable. The LuaTools card hides Windows fixes for a native Mac build; the injected Steam store card keeps them behind an opt-in checkbox for the Windows build under NotProton.
- Shows a one-time welcome sheet explaining that the Store is a shortcut and that the native Steam client can also add games/fixes.
- Has an import action (`File → Import Zip…` or the Store’s import button) for `.lua`, `.zip` and folders.
- Can inject a macSteam card into Steam’s own store pages through the local store bridge.

### Games

The single Games page has three tabs:

- **All** — macSteam-only configured games first, then the Steam library list, de-duplicated by App ID. Family-shared overlaps keep their Steam Family entry.
- **Your Games** — the real Steam library for the account signed in on this Mac: genuinely owned games plus Steam Families-shared copies (marked with a Family badge). Games only configured in macSteam are filtered out because macSteam’s ownership hooks make them look owned to Steam’s UI.
- **macSteam Games** — the configured `Apps` list, including DLC nested under parents.

Each tab has search by name or App ID, install-state pills, Play/Install buttons, detail pages and right-click actions. The macSteam detail page shows the header art, DLC list, Play/Open in Library/Properties/Remove actions, an **Achievements** card, an **OnlineFix** card, a **LuaTools Fixes** card, and a **MacGameFix** card if the game has a matching fix/recomp. Steam-owned and Steam Family shared game detail pages include the **Achievements** card, **OnlineFix** card and **LuaTools Fixes** card, so achievements and both kinds of fix can be managed from **Your Games** as well as from the Store. The LuaTools card lists the game’s fixes, shows Applied/Changed pills and **Install manifest**, **Install fix**/**Reinstall fix** and **Uninstall** buttons, and refreshes the game/store state after a change.

### Settings

- **Lua Source** — choose the provider for adding games/fixes (LuaTools or Hubcap), sign in/out of LuaTools with Discord, and connect/save/remove a Hubcap API key (with a **Get API key…** link). LuaTools fix downloads use this same Discord session.
- **Store** — choose the currency used for converted prices.
- **Steam Library** — **Load from Steam** / **Refresh from Steam** updates the local library snapshot used by **Your Games**.
- **General** — toggle **Hide What’s New shelf** and **Hide Steam Cloud errors** (the Cloud toggle is presentation only).
- **macSteam Updates** — automatic check/download toggles, update status and the **Check for Updates…** / **Restart to Update…** button.
- No Steam username or SteamDB sign-in is used; the library comes from the signed-in local Steam client. There is no MacGameFix section in the macSteam Settings sidebar; MacGameFix’s embedded module has its own Settings screen but macSteam surfaces only Game Fixes, Improvements, Recomp and Game Feel.

### Other content

- **Install** — state, Install/Update/Reinstall, Uninstall, Open Steam, explicit CrossOver install/activation, and the install permission preflight for App Management / Full Disk Access (§3).
- **Repair Steam** — downloads a clean Valve Steam bundle and pins it back to the supported build.
- **Cloud Saves** — CloudRedirect runtime install/update/remove, provider picker, folder picker, and opening the full CloudRedirect window.
- **NotProton pages** — Status, Prefixes, Prefix Backups, Bridge Play.
- **MacGameFix pages** — Game Fixes, Improvements, Recomp, Game Feel.
- Per-game **Properties** window — LuaTools fixes, OnlineFix install/uninstall, and NotProton compatibility rows.
- Sparkle update badge in the window toolbar.

---

## 3. Installing, pinning, repairing and uninstalling

### First launch and maintenance

`AppDelegate` starts several things before/while the window appears:

1. Enforces a single normal app instance (helper processes such as `--mgf-agent` and `--hubcap-store-bridge` are excluded from that check).
2. Loads config and pushes the OnlineFix manager’s routing into `config.yaml`.
3. Registers the headless Hubcap store bridge helper.
4. Starts the Sparkle updater.
5. Asynchronously re-activates CrossOver if it is present but unactivated (`CrossOverCrack.activateIfNeeded`).
6. Protects Bridgeplay’s separate support folder from an older migration (`BridgeplayFiles.protectAtLaunch`).
7. Starts NotProton logging/state (`NotProtonEmbed.start`).
8. Calls `MacGameFixEmbed.startBackground()`. Inside macSteam this always forces MacGameFix’s menu-bar agent off (`macGameFixAgentOff`), removes any old LaunchAgent, and makes an old `--mgf-agent` job exit immediately.
9. Starts a detached `SteamReleaseCoordinator.synchronize()` and refreshes `InstallGate` when it finishes. If Steam replaced itself and macOS will not let the app write, it shows the App Management alert; other failures show a Steam setup warning. `LaunchOptionsRepair.run()` runs behind synchronization (and after a failed sync) to clear stale Windows-only launch options.
10. Ensures NotProton’s generated compatibility runner and Wine’s `lsteamclient` bridge exist (`CompatibilityRunner.ensure`, `SteamInstaller.ensureClientBridge`).
11. Builds the menu, registers the Fixes and OnlineFix install handoff observers, creates the window, warms up the shared MacGameFix model and shows the one-time first-run Lua-source sign-in prompt (`FirstRunSignIn.askIfNeeded`).

### The pinned Steam build

macSteam is written against one Steam client build:

```text
1794536281
```

That manifest is stored in `PinnedManifest.swift`. `SteamInstaller.install` refuses to install onto another build, and the startup coordinator/Repair flow can downgrade or upgrade Steam to the supported build.

The pinning process (`MacCrab.repair`) does roughly this:

1. Stops Steam.
2. Ensures Steam’s outer bootstrapper is the native universal one, not Valve’s older Intel-only bootstrapper. Otherwise Steam starts under Rosetta and many macSteam-added games show as unowned/“Purchase”.
3. Writes only the launch-time update inhibit first.
4. Stages the pinned Valve client packages and runs a local package server on `127.0.0.1:1666`.
5. Runs the Valve updater with:

   ```text
   -forcesteamupdate -forcepackagedownload
   -overridepackageurl http://localhost:1666 -exitsteam
   ```

6. Verifies the installed manifest reports `1794536281` and that the client binary actually changed when coming from another build.
7. Restores the full update block and signs/registers the bundle.

### The update block

The app writes all three keys to both the root and inner `steam.cfg`:

```ini
BootStrapperInhibitAll=enable
BootStrapperInhibitUpdateOnLaunch=enable
BootStrapperForceSelfUpdate=disable
```

During a forced repair, it temporarily writes only `BootStrapperInhibitUpdateOnLaunch=enable`, because `BootStrapperInhibitAll` would prevent the forced update from running. The full block is restored even if repair fails.

### The Install button

Before any stage starts, clicking **Install** calls `InstallPermissionCheck.confirmBeforeInstall()` (`InstallPermissions.swift`):

- **App Management** is checked with `SteamInstaller.ensureModifiable()`, which tries to write a `.macsteam-write-probe` file in Steam.app. If Steam.app is not present yet, this probe also reports App Management as missing.
- **Full Disk Access** is checked by opening `/Library/Application Support/com.apple.TCC/TCC.db` read-only. If that probe path does not exist, it is treated as available.
- If either permission is missing, an alert lists each missing permission and what it is for. Its buttons are **Open App Management…** / **Open Full Disk Access…** (for the missing ones), **Install Anyway** and **Cancel**. The Open buttons use the modern System Settings URLs (`x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AppBundles` and `...?Privacy_AllFiles`) and return without starting the install. **Install Anyway** continues; **Cancel** stops.
- The alert also tells the user to turn macSteam off and back on (or remove it and add it again) when it is already listed and on, because macOS can keep an old ad-hoc build’s permission decision, and to reopen macSteam if macOS offers after a permission change.

Once the preflight passes (or the user chooses Install Anyway), the Install page runs the stages in this order:

1. **CrossOver** — NotProton needs it. If CrossOver is missing, the app asks before downloading it; if it is present but unactivated, the app attempts activation. If CrossOver cannot be fixed, the user can choose to install macSteam without the Windows tool.
2. **NotProton** — installs NotProton’s dylib, compatibility tool, runner support, signatures and related Steam changes.
3. **macSteam** — deploys `macsteam.dylib`, signatures, CloudRedirect and OnlineFix support files.
4. **NotProton plugins** — MacGameFix’s plugin set is installed. The installer checks which plugins are already in place first through `MacGameFixEmbed.installAllNotProtonPlugins`; if all are current it returns quickly instead of doing a long install.
5. **Display strings** — the progress lines describe the actual stage rather than only saying “installing NotProton plugins”.

`SteamInstaller.install` itself:

- Checks Steam’s pinned build.
- Ensures the Steam client bridge and checks write access with `ensureModifiable()`. If App Management denies direct writing, it runs the same file/plist/sign operations through an authorized elevated shell (`installElevated`, using an administrator password prompt).
- Stops Steam and updates the native bootstrapper.
- Restores NotProton’s dylib if needed.
- Copies `macsteam.dylib` into `/Applications/Steam.app/Contents/MacOS/` and writes `dylib.version`.
- Deploys signature databases into `~/Library/Application Support/macsteam/signatures`.
- Installs CloudRedirect and deploys OnlineFix’s optional legacy dylib/profiles and environment keys.
- Writes `LSEnvironment:DYLD_INSERT_LIBRARIES` with, in order:

  ```text
  .../macsteam.dylib:.../cloud_redirect.dylib:.../notproton.dylib
  ```

  plus any other existing custom entries except `onlinefix.dylib`.
- Re-signs the injected dylib, the Steam executable, and the outer Steam bundle inner-to-outer.
- Writes the update block and re-registers Steam with Launch Services.

### Repair and uninstall

- **Repair Steam** (`repairToStock`): stops Steam, downloads a clean Valve Steam bundle, runs the forced pin to build `1794536281`, and clears the integration markers (`dylib.version`, `steam-release.version`) so launch-time synchronization does not immediately re-inject macSteam. The user then runs Install again if wanted.
- **Uninstall** (`uninstallToStock`): stops Steam, replaces it with a clean Valve bundle, removes the update block and integration markers. NotProton prefixes and the CrossOver tool stay on disk. Gateway/support data like NotProton’s plugin folder can remain depending on NotProton’s own removal rules.

The **Repair Steam** sidebar page is the same clean-Valve replacement flow without the explicit “Uninstall” wording.

---

## 4. Configuration and live activation

### `config.yaml`

The runtime config is:

```text
~/Library/Application Support/macsteam/config.yaml
```

It is read by the injected dylib and written by the companion app. A typical file looks like:

```yaml
HideWhatsNew: no
HideCloudErrors: no

Apps:
  - 3241660  # R.E.P.O.
  - 739630   # Phasmophobia
  - 2644470  # PICO PARK 2

OnlineFix:
  3241660:
    KeepRealAppID: no
    StartupAppID: yes
    OverlayAppID: yes
    InputAppID: yes
    StatsAppID: yes

PackageIds:
  - 20200

DepotKeys:
  3241660:
    3241661: 0123456789abcdef...
    3241662: fedcba9876543210...
```

Details:

- `Apps` is the ownership list. App names and DLC parent relationships are stored as comments in the `- <id>  # Name @parent` form.
- `PackageIds` defaults to `20200`. Package records are used by license and package spoofing.
- `DepotKeys` is grouped by app, then depot ID, then a 64-hex-character key. Grouping is for editing/removal; lookup at runtime is by depot ID across all groups.
- `OnlineFix` carries the per-game OnlineFix toggles:
  - `KeepRealAppID` — keep the real AppID for Steam client/session/relay purposes (default off).
  - `StartupAppID`, `OverlayAppID`, `InputAppID`, `StatsAppID` — control which of OnlineFix’s universal AppID-480 patches are enabled for that game (default on).
- `HideWhatsNew` and `HideCloudErrors` are top-level presentation switches.
- There is no stored family-bypass flag: the family packet filter and ownership rules run for configured apps automatically (see §9).
- The app’s parser is intentionally lenient and never executes anything; it reads the C config subset.

### Atomic writes, backups and conflicts

`ConfigStore`:

- Loads the file and tracks a SHA-256 hash plus modification date/size stamp.
- Writes atomically.
- Backs up the previous file into `backups/config.yaml.<timestamp>.bak`, keeping the newest 10.
- Before mutating, re-reads the file if an external edit changed its hash, so a manual edit is not silently overwritten by a stale in-memory copy.
- Serializes the fixed key set in the exact layout the C parser expects.

### What wakes Steam up

`ConfigStore` computes an **activation key** from:

- `Apps`
- `PackageIds`
- all `DepotKeys`

Only a change to one of those calls `notifySteam()`. Changing purely presentational settings or names does not force a library refresh.

`notifySteam()` does two things:

1. Writes a UUID to `~/Library/Application Support/macsteam/hubcap-refresh.request`.
2. Posts a Darwin notification named `com.macsteam.hubcap.refresh`.

Inside Steam, `reconcile.c` watches that notification and the request file:

- Reloads `config.yaml` into a fresh config, keeping the active config if reload fails.
- Records which App IDs are newly added.
- Syncs achievement caches for those apps before arming a library refresh, so a newly added game appears with its achievement card.
- Marks the configured apps dirty and calls Steam’s native app-manager refresh functions (`MarkAppDirty`, the library refresh pair, and the ownership/subscription hooks) to recompute and emit the library change.
- Writes `hubcap-refresh.ack` with the request UUID and `hubcap-runtime.apps` with the Steam PID and active app IDs. `SteamLibraryActivation` uses those files to confirm activation and to know whether an app is active in the running client.

The companion app also waits for `hubcap-refresh.ack` after an add when Steam is running. If Steam is closed, the config write is the add; the client reads it on next start.

### Package-cache repair

Steam caches parsed package records. `loader.c`/`reconcile.c` force package `20200` to be re-parsed:

- On startup, the loader removes `.crash`/`.forceupdate` and corrupts the cached package record for `20200` in `packageinfo.vdf` so Steam reparses it.
- Once login is observed, reconcile verifies the package-cache class, clears the cache map, and re-reads it from disk, causing `PkgParse` to fire and inject the configured apps/depots.
- This avoids staying stuck on an old cached package or skipping the package hook.

---

## 5. The native library and hooks

### Loader and signature resolution

`macsteam.dylib` is a native ARM64 C17 dylib (with an x86_64 stub that does nothing, because the real client runs natively).

Its constructor:

1. Waits for `steamclient.dylib` to be mapped into Steam.
2. Removes `.crash` / `.forceupdate` markers.
3. Removes/repairs the package cache entry described above.
4. Loads `config.yaml` into a static config object.
5. Loads the signature database and resolves function addresses.
6. Installs hooks through Dobby and applies UI patches.
7. Starts reconciliation and the achievement watcher.
8. Installs the integrated OnlineFix runtime (`of_install_resolved`), launch-options hook and relaunch hook.

Signature resolution is profile-based:

- AOB byte patterns in the Mach-O `__TEXT` segment and a disk fallback.
- “Anchor” resolution that re-derives a target from nearby stable code if the AOB is stale.
- A development `reference_va` fallback that is not update-safe.
- Logs count resolved/unresolved hooks and writes detailed logs to `~/Library/Application Support/macsteam/macsteam.log`.

Debug switches:

- `MACSTEAM_DISABLE` — comma-separated hook names to skip.
- `MACSTEAM_PASSTHROUGH` — bypass selected hooks while leaving them installed.
- `MACSTEAM_DISABLE`/`ONLINEFIX_DISABLE` also disable the OnlineFix runtime.

### Hook modules

The main hook modules are registered in `src/hooks/hooks.c`:

| Module | Main targets | What it does |
|---|---|---|
| **apps** | `CUser::CheckAppOwnership`, `BIsAppOwnedForDepot`, `GetSubscribedApps`, `BIsSubscribedApp` | Adds configured AppIDs to the subscription list and reports them owned/subscribed. |
| **depot** | `GetDepotDecryptionKey` | Injects the configured 32-byte depot key into the `CUtlBuffer` Steam decrypts with. |
| **dlc** | `BGetDLCDataByIndex`, `IsAppDlcInstalled`, `IsUserSubscribedAppInTicket` | Marks DLC available/installed/subscribed for configured parent apps. |
| **package** | `CPackageInfo::BParseFromBuffer` | After parsing a package record, appends configured apps and their depots. |
| **license** | license list handling (`EMsg 780`, `HandleLicenseList`) | Clones a template `License_t` for every configured package. |
| **manifest** | `CAppInfo::GetManifestRequestCode` | Fetches the manifest request code for configured apps from `manifest.manifestdex.com`. |
| **stats** | `CAPIJob::sendAndRecv` | Resolves an achievement schema via an owning account without adopting their progress. |
| **ticket** | `GetAppOwnershipTicketExtendedData` | Serves real tickets first, remaps OnlineFix sessions to 480, falls back to Spacewar/forged tickets. |

Additional hooks/patches not in that table include the Steam Families packet filter, launch-options parser, relaunch rewriting, What’s New CSS interpose, Cloud error bundle patching, library-sharing row hiding, and achievement UI patching.

### Ownership spoofing

For each configured AppID:

- `GetSubscribedApps` injects the AppID into Steam’s subscription response (and grows the response when needed).
- `BIsSubscribedApp` returns true even if Steam’s original answer was false.
- `BIsAppOwnedForDepot` returns true for depots belonging to a configured app.
- `CheckAppOwnership` rewrites `CAppOwnershipInfo`:
  - **Normal added app:** owner becomes the logged-in account (fallback `1`), `familyShared = 0`, `subId` becomes the first configured `PackageIds` entry (or `0`), `purchaseTime` becomes the fake purchase time, `licensePermanent = 1`, `freeLicense = 0`.
  - **Family-shared app (`familyShared` already set):** keeps Steam’s borrowed `owner`, `familyShared`, `subId` and `purchaseTime` provenance, but sets `licensePermanent = 0`, `freeLicense = 1` and `ownsLicense = 1`.
  - **Both:** `releaseState` becomes released, `ownsLicense = 1`, `expireTime = 0`, and `licenseExpired`, `recurring`, `canceled`, `lowViolence`, `regionRestricted`, `trialTime` and `fromFreeWeekend` are cleared. Unrelated native fields (`retailLicense`, `autoGrant`, `pendingGift`, `siteLicense`) are left untouched.
- The ownership rewrite runs even when Steam already said the app was owned, and a missing ownership pointer does not crash. An AppID not in `Apps` keeps Steam’s answer.

For a family-shared app the borrowed provenance is deliberately kept so Steam’s client still knows it is a family copy, while the license/expiry fields that drive the client’s stop timer are neutralized. That works with the family packet filter in §9.

Ownership spoofing arms only after the subscription list has been populated; late injection calls `sx_apps_force_ready()` so a game added mid-session is still unlocked.

### License injection

`license.c` intercepts the client license list:

- `EMsg 780` (`ClientLicenseList`) and `HandleLicenseList` are both handled because they are different paths into the same LicenseList.
- It clones an existing `License_t` as a template, sets the clone’s package ID and safe fields (no arena ownership, empty country string, fake purchase/payment/type metadata, owner = account ID or fallback), and appends it if that package is not already licensed.
- The repeated-pointer array is grown when capacity is too small, and the reported current/total sizes are kept consistent so Steam’s own next grow cannot write out of bounds.

### Tickets

`src/feats/ticket.c` handles `GetAppOwnershipTicketExtendedData`:

1. **Real ticket first** — ask Steam’s original implementation for the requested AppID. If Steam signs it, return it. This is what servers/Photon/EOS can actually verify.
2. **OnlineFix session** — if an OnlineFix session is active and `KeepRealAppID` is off, the requested AppID is changed to Spacewar (`480`) before asking Steam. OnlineFix’s Photon apps are registered against 480, and Steam will sign a 480 ticket for every account.
3. **Spacewar fallback** — if Steam will not sign the requested AppID, try requesting a real 480 ticket.
4. **Forged fallback** — only for configured apps, copy a real source ticket (default 480) and splice the target AppID into its body. Steam’s signature no longer matches that field, so this is a last resort and is not accepted by systems that verify the signature.

The ticket helper also maps `StartupAppID`/`OverlayAppID`/`InputAppID`/`StatsAppID` through OnlineFix’s session state.

### Packages, depots and DLC

- **Package** — when Steam parses `CPackageInfo`, `package.c` appends every configured AppID and all depot IDs in that App’s `DepotKeys` group to the package’s app/depot vectors (using Steam’s own vector append helper). This is what makes Steam associate added games with package `20200`.
- **Depot key** — when Steam asks for a depot’s decryption key, macSteam looks up the depot ID across all `DepotKeys` groups, hex-decodes the 32-byte key, seeks the output `CUtlBuffer`, writes the key, and returns success. A missing key falls through to Steam (the common “content still encrypted” failure). Repeated injection for one depot is counted and logged after eight attempts as a possible wrong key.
- **DLC** — for a configured parent AppID:
  - `IsAppDlcInstalled` returns true.
  - `BGetDLCDataByIndex` sets the “available” flag.
  - `IsUserSubscribedAppInTicket` reports subscribed.
  DLC AppIDs are also added to `Apps` by the importer, because ownership checks are against the flat Apps list.

### Manifest request codes

When Steam needs a manifest request code for a configured app, `hook_manifest.c` calls:

```text
https://manifest.manifestdex.com/<manifest_id>
```

with `User-Agent: ManifestDeX/1.0`, parses the decimal response as a 64-bit integer, and returns it. If the request fails, it falls back to Steam’s original function. This is how Steam is allowed to download depots for a game it does not own.

### Stats and schema owner lookup

The stats hook exists mainly for achievements:

- When Steam requests stats/schema for a configured app the account does not own, Steam’s request usually fails.
- macSteam first tries the last preferred owner SteamID for that app, then discovers candidate owners from public Steam reviews (`IUserReviewsService/GetAppReviews/v1`), then sends the stats request with that owner’s SteamID.
- A successful reply carries the game’s achievement schema. macSteam **clears the owner’s stats and achievement blocks** from the reply, so only the schema/list is used and the client does not adopt someone else’s unlocks.
- Owners that fail are blacklisted; successful ones are remembered. Failed lookups respect a total timeout budget and fall back to Steam’s original request.
- No owner found means passthrough; local schema/querycache files are still used by the achievements cache builder.
- The hook also passively captures cloud RPC requests/replies for debugging (without altering them) when the request is outside the stats path.

### Steam UI patches

See §14 for What’s New, Cloud errors, library sharing, achievements, launch options and relaunch. Most patches either operate at read time (CSS interpose) or preserve the file’s byte length/recovery copy because Steam verifies its own JS bundles.

---

## 6. Store, manifests, depot keys and imports

### Metadata versus provider

The Store has two separate concerns:

- **Steam metadata** — trending lists, search, app details, screenshots, prices, genres/tags, developer/publisher, Metacritic and DRM notices come from Steam’s storefront APIs, independent of the Lua provider.
- **Lua/manifests** — the files that let Steam download an added game come from the selected provider:
  - **LuaTools** — Discord OAuth with PKCE on loopback port `53789`, token refresh, token stored mode `0600` in `lua-tools-auth.json`. The client checks game sources and has a daily download limit (25).
  - **Hubcap** — API key matching `^smm_[0-9a-f]{96}$`, validated against Hubcap’s stats endpoint and stored in the macOS Keychain. Provides Lua text and manifest archives.

The Store follows the provider chosen in Settings immediately. First launch asks which sign-in to use; “Later” is remembered and the prompt does not return.

### The add transaction

Both providers end up in `HubcapStoreInstaller.install`:

1. Refuse if a game is already installed on disk (including “Update Required” copies and family copies in `common/`).
2. Refuse if Steam already owns the game or shares it through Steam Families, unless it is already configured by macSteam. This avoids duplicate library entries.
3. If not configured or the receipt is missing, download:
   - **LuaTools**: source selection, game lookup, manifest download, `LuaToolsManifestInstaller`.
   - **Hubcap**: Lua text + manifest ZIP downloaded concurrently.
4. Validate before writing:
   - Hubcap Lua must be for the requested AppID.
   - App/depot IDs must be positive and within range.
   - Depot keys must be 64 hex characters.
   - Manifest IDs must parse and be non-zero.
5. Unpack manifests safely:
   - ZIP listing size/entry limits (max 4096 entries, 64 MB per file, 512 MB total).
   - Reject absolute paths, backslashes, `..`, duplicate names, and unexpected names.
   - Verify each manifest starts with the Steam depot manifest magic `d0 17 f6 71` and expected size.
6. Copy manifest files into `~/Library/Application Support/Steam/depotcache/` as `<depotID>_<manifestGID>.manifest`.
7. Write a receipt/lua copy:
   - Hubcap Lua receipt in `macsteam/hubcap-lua/<appid>.lua`.
   - LuaTools Lua in `macsteam/lua/<appid>.lua`, plus an empty receipt in `hubcap-lua/<appid>.lua` to prevent a failed activation retry from spending another download.
8. Merge the parsed Lua into `config.yaml` atomically:
   - main AppID and DLC AppIDs into `Apps`,
   - package `20200` into `PackageIds`,
   - app names and parent relationships,
   - depot keys grouped under their owning app,
   - Lua manifests/keys are not executed.
9. Activate:
   - Steam closed: the config write is enough.
   - Steam running: post the live refresh request, query the app subscription through the UI bridge, and wait for `hubcap-refresh.ack` + `hubcap-runtime.apps`.

If activation fails after the files were saved, the receipt lets a retry reuse the download. The config write is the commit point for the merge.

### Lua parsing

`LuaManifest.swift` is a parser, not an executor. It reads:

- `addappid(<id>[, <flag>[, "<64-hex key>"]] )`
- `setManifestid(<depot>, "<manifest gid>"[, ...])`
- `-- <Name> (AppID: N)` headings and trailing comments.

It determines:

- First `addappid` entry is the main AppID.
- Entries with a key are depots and belong to the current app/DLC group.
- Entries without a key other than the main app are DLC apps.
- Names/parents are inferred from comments/headings and filled into config.

### Importing `.lua`, `.zip` and folders

The import flow (`ZipImporter`) supports:

- A bare `.lua` file (no manifests).
- A ZIP or folder with a top-level `.lua` and manifests.
- Multi-game archives where each subfolder has its own `.lua`.

It extracts to a temporary `macsteam-import-*` directory safely, builds a review list, and on Import:

- Copies all manifest files into `depotcache` (removing them again if the config save fails).
- Merges each plan into config.
- Cleans up temp extraction directories; stale temp dirs are swept when no batch is live.

The import flow supports drag/drop, file picker, per-item review, keyboard navigation and removal, and is reached from the Store/File menu rather than a visible sidebar entry.

### LuaTools fixes

`LuaToolsFixesClient` and `HubcapStoreFixes` implement LuaTools’ per-game fixes:

- Listings/details come from LuaTools’ public fix service for the AppID.
- Downloading a fix or its manifest requires the Discord session created in **Settings → Lua Source** (`LuaToolsAuth`; PKCE loopback on port `53789`, token stored mode `0600` in `lua-tools-auth.json`). The API returns a short-lived signed R2 URL; LuaTools enforces its own daily download limit (25, reported as “daily download limit reached”).
- **Fix download limit:** `LuaToolsFixesClient.maxDownloadBytes` is **1 GiB** (`1024 * 1024 * 1024`). The old 256 MiB guard rejected fixes such as Persona 5 Royal’s 268,598,862-byte archive; the client logs the downloaded byte count before checking the cap. The separate manifest ZIP download used by the Add flow still has a 256 MiB cap.
- A fix can carry a manifest, game files, or both. A row shows an **OnlineFix** pill when the fix is OnlineFix-tagged (ID starts with `online-fix:` or a tag slug/name is “Online Fix”); the Store detail LuaTools card filters those out because the OnlineFix card owns them.
- `HubcapStoreFixes` handles `fix-manifest`, `fix-install`, `fix-undo` and `fix-open`; the store bridge maps `fix-permissions` to `HubcapStoreFixes.openPrivacyPane`:
  - **`fix-manifest` / Install manifest** — downloads the fix’s manifest ZIP (or Lua) and installs it through `LuaToolsManifestInstaller`: writes the Lua to `macsteam/lua/<appid>.lua`, copies manifests into `depotcache`, merges the plan into `config.yaml`, and removes copied files again if the config write fails. The button then shows **Manifest installed**.
  - **`fix-install` / Install fix** — checks write access to the game folder first (`SteamFixInstaller.ensureWritable`), downloads the ZIP, extracts with `/usr/bin/unzip` and applies transactionally. Replaced files are backed up under `<game folder>/.macsteam-fix/<fix key>/` with `record.json` and `.bak` copies; a failed install rolls back touched files. If the fix’s files drifted after a game update, the card offers **Reinstall fix**.
  - **`fix-undo` / Uninstall** — restores originals or removes added files; if files drifted, it reverts only files that still match the fix and leaves changed files as the game has them.
  - **`fix-open`** — hands off to macSteam on the game in Games. **`fix-permissions`** opens the macOS privacy pane requested by the card.
- Write failures return an error; permission failures also carry the macOS privacy pane and the card shows **Open <pane>**.
- Natively built Mac games hide Windows LuaTools fixes in the native card with a message that the Mac build launches instead. The injected Steam store card keeps them behind an opt-in checkbox for the Windows build under NotProton. Installing a game-file fix still requires the game to be installed in Steam.
- If a card action finds no LuaTools session, `HubcapStoreFixes` calls `FixesHandoff.open(appID:)` (opens/activates macSteam on the game in **Games**) and returns “Discord is not connected…”. Sign in from **Settings → Lua Source**, then press Install fix again.
- Fixes appear on **Store detail**, **Games detail** (`LuaToolsLibraryCard` on both macSteam and Steam-owned games), **Properties → LuaTools**, and the injected Steam store card. The old visible Fixes catalog page is retired; `FixesPage.swift` remains as a legacy/hidden model used by the handoff.

### Steam storefront bridge

The app can also augment Steam’s own Store pages:

- A local CEF DevTools bridge (`HubcapStoreBridge`) listens on port `8080` and injects `hubcap-store.js` into `store.steampowered.com` pages. It validates the page host and AppID.
- A headless helper (`MacsteamApp --hubcap-store-bridge`) owns the bridge; stale helper PIDs/start times are cleaned up.
- The injected card shows macSteam status and actions: Add to library, Remove, OnlineFix probe/route/status/install/uninstall/keep-real-AppID, LuaTools fixes, and MacGameFix fix/recomp controls.
- Installing OnlineFix from the store card runs in the headless helper, so it hands the actual work to the windowed app through `OnlineFixInstallHandoff`: request/progress/response files under `~/Library/Application Support/macsteam/onlinefix-install/` plus a Distributed Notification, with progress relayed back to the card. For LuaTools fix sign-in/location issues the helper uses `FixesHandoff` (`fixes-request.json` + notification) to bring macSteam to the game in Games.
- The injected OnlineFix card has no Microsoft/Xbox sign-in warning; it shows the free-game confirmation and LuaTools-conflict warning only. GDK fixes install through the normal OnlineFix flow and the bundled GDK layer stages at launch.

---

## 7. Games, Your Games and local library state

### Local Steam library snapshot

`SteamLibraryBrowser` reads the games from the **already signed-in local Steam client** using the same local UI/CEF bridge as other Steam UI actions:

- `SteamUICompat.steamLibrarySnapshot()` runs JS in the Steam client and returns compact JSON:

  ```json
  {"accountName":"…","personaName":"…","steamID64":"…","games":[[appid,"Name",borrowed],…]}
  ```

- `SteamLocalLibraryParser` validates/deduplicates/sorts it.
- The snapshot is cached in `~/Library/Application Support/macsteam/steam-library.json`, so the Games page paints immediately on next open and then refreshes from Steam.
- No username entry, profile link or SteamDB request is involved. Settings has a **Load/Refresh from Steam** button.

`Your Games` is built as follows:

- Steam’s appStore reports configured macSteam apps as owned because of macSteam’s ownership hooks, so non-family App IDs present in macSteam’s `Apps` or `appParents` are filtered out of the Steam library list.
- Genuinely owned Steam games are kept.
- `borrowed == true` (Steam Families-shared copies) are kept and marked with a Family badge; configured family-shared IDs stay in Your Games.
- `macSteam Games` always shows the configured list separately (including configured games that Steam reports as owned).
- `All` combines macSteam-only configured entries first, then the filtered Steam library, deduplicated by AppID; family-shared overlaps prefer the Steam Family entry.

### Install state and Play/Install

`SteamLibrary` scans Steam libraries:

- Reads `steamapps/libraryfolders.vdf` (under Steam config/steamapps).
- Reads each library’s `appmanifest_<appid>.acf` `StateFlags`, `installdir` and size.
- Checks the install folder under `steamapps/common`.

It reports states such as:

- Installed / playable.
- Update required/pending.
- Incomplete/not fully installed.
- Library drive offline.
- Not installed.

Important edge cases:

- “Update Required” (state flag 2) still counts as installed because the game files are on disk.
- A family-shared copy in `common/` without its own manifest still counts as installed.
- A manifest saying uninstalled or actively updating takes precedence over a same-named folder elsewhere.

A background cache updates state without hammering the Steam UI. Play/Install uses Steam URLs:

- `steam://run/<appid>` for Play.
- `steam://install/<appid>` for Install.

Opening a game in Steam uses `SteamRestarter.openLibrary`, which can reopen Steam at the game’s library page. Some actions (like achievement cache sync or onlinefix/launch option changes) may restart Steam when necessary.

### Games detail cards

A macSteam game detail page contains:

- Header art and app name, with a **View on Steam** link.
- Included DLC list, with Properties/Remove per DLC.
- The library action card: Play/Install, Open in Library, Properties, Remove from Library.
- **OnlineFix** card (`OnlineFixLibraryCard`): current state, install/reinstall/uninstall, progress and messages, native-Mac note.
- **LuaTools Fixes** card (`LuaToolsLibraryCard`): lists the game’s LuaTools fixes (including an OnlineFix pill for OnlineFix-tagged rows), Install manifest / Manifest installed, Install fix / Reinstall fix, Uninstall, Open permission pane, native-Mac message and status. A successful manifest/fix action refreshes the Store, config, apps and library state.
- **Achievements** card (`AchievementLibraryCard`), above OnlineFix, for editing local unlocks and (when Steam-licensed) uploading to the Steam profile.
- **MacGameFix** card when the catalog has a fix or recomp for that AppID.

A Steam-owned or Steam Family shared game detail page contains Play/Install, Open in Steam, View on Steam, family-shared badge when applicable, refresh, a note that the library comes directly from the local Steam client, the **Achievements** card (uploads allowed for owned and Steam Family shared games), an **OnlineFix** card with install/reinstall/uninstall and progress, and a **LuaTools Fixes** card with the same fix/manifest/uninstall controls. If a Steam game is also present in macSteam’s config, its DLC/config management cards remain available below the Steam library card.

---

## 8. Achievements

Achievements are the most involved local reconstruction in macSteam. The goal is that a game Steam does not own still shows its achievement list, progress, unlock counts and “View all achievements” page, without showing another account’s unlocks.

### The problem

Steam normally gets a game’s achievement schema and the player’s stats from the stats service. For an unowned app:

- the stats exchange fails,
- the library cache entry often has `nTotal: 0`,
- Steam’s achievement components bail out on `nTotal == 0`,
- `GetMyAchievementsForApp` returns `EResult 2` and the achievements page says “Failed to load achievement data”,
- Steam does not write the schema/stats cache files because that normally only happens after a successful stats exchange.

### Schema sources

The cache builder (`src/feats/achiev_cache.c`) uses both on-disk sources:

1. **Querycache schema** — Steam’s cached gzipped JSON:
   `userdata/<account>/querycache/achievements/achievements_<appid>_schema-<hash>.cmsg`
   It is complete (including DLC groups) and needs no owner lookup, so it is used to reconstruct missing appcache schema/stats files.
2. **Appcache BKV schema** —
   `appcache/stats/UserGameStatsSchema_<appid>.bin`
   Older format, may drop DLC groups and only exists after some stats path touched the app. It is read first when present because it has the internal stat/bit keys.

If the querycache exists but the appcache schema/stats files do not, macSteam writes:

- `appcache/stats/UserGameStatsSchema_<appid>.bin`
- `appcache/stats/UserGameStats_<account>_<appid>.bin` (achievements initially at zero)

so Steam has something to load.

For a game not owned, the schema can also be obtained from the stats hook’s owner-schema lookup described in §5. The owner’s progress is stripped from that reply.

### Local stats and unlock data

`sx_stats_cache_load` parses the local BKV stats blob for the current account:

- `UserGameStats_<account>_<appid>.bin` under `appcache/stats`.
- It extracts each stat value and achievement bit unlock times.

The local stats file wins over stale cached replies: if a game was played here and earned achievements, those unlocks are kept. For shared/borrowed games, macSteam purges borrowed progress from:

- the stats blob,
- the querycache user-achievements entry,
- the library cache achievement entry.

That stops the owner’s achievements appearing as the borrower’s.

### Library cache files

For each account, the builder writes:

- `userdata/<account>/config/librarycache/<appid>.json` — the library’s achievement entry is an `achievements` object (version 2) with the achievement list, icons, names, descriptions, hidden flags, unlock state/time, and counts. Both the full list and the shown/highlight subset are written because the library card and the full achievements page use different parts.
- `userdata/<account>/config/librarycache/achievement_progress.json` — the small grid badge/progress cache used by Steam’s tile.
- The live React Query state in the Steam UI is also updated from the cache, including `summary`, `byStatus` and local-user achievement maps, so the card updates without a full reload.

### UI patches

`hook_achievui.c` applies **fixed-size** patches to Steam’s minified `sp.js`:

- Accepts the cache entry where Stock Steam checks `vecHighlight === undefined` or `nTotal === 0` in the library achievement component/request path.
- Patches the “View all achievements” data path so it falls back to the cached `vecAll` list instead of failing when `GetMyAchievementsForApp` returns an error.
- Patches library-sharing rows (see §14).

The patches preserve byte length and keep recovery copies/hashes so a Steam bundle update cannot be “patched” with an old backup, and a stock bundle can be restored.

### Keeping it live

- `sx_achiev_cache_watch` watches schema/stats files and new librarycache entries. When stats change (for example after an unlock), it refreshes the library cache and the live UI marker without waiting for another stats IPC round trip.
- When a newly added game has no schema yet, it goes into a retry queue. The watcher retries once Steam fetches/stores its schema.
- When config adds apps, reconcile syncs their achievement caches before arming the library refresh.
- If an owner schema lookup fails, the hook logs a passthrough and the client behaves normally; the local querycache/appcache path can still supply the list.

### What this does and does not mean

- It reconstructs the **client-side achievement UI and local stats cache** from schema/local stats for games that Steam does not license locally.
- Unlocks you earn locally are stored in the client stats files and can be synced by CloudRedirect/stats redirection like other local stats.
- A game that does not reveal a schema in querycache/appcache or through an owner lookup will show no achievement list until Steam fetches one.

### Achievement editor and Steam profile upload

The Games page achievement card opens an editor that works for any game in the library:

- Local editing rewrites `appcache/stats/UserGameStats_<account>_<appid>.bin` through the BKV wrapper, creates the `achiev-cleared/<appid>` protection marker, and calls the native achievement cache sync so Steam’s library card, progress cache and live UI update.
- For Steam-licensed games (owned or shared through Steam Families) the sheet shows the **Upload to Steam profile (owned games only)** switch. Turning it on saves locally and then launches the same executable with `--achievement-upload`, which loads Steam’s own arm64 `libsteam_api.dylib` and uses Steamworks `ISteamUserStats` to set/clear achievements and `StoreStats()`.
- The uploader initializes Steamworks manual dispatch and waits for the real `UserStatsStored_t` callback (result 1 = OK), then reads back every achievement with `GetAchievement` to verify the selected IDs are unlocked and the unselected IDs are locked. A mismatch retries once; rejections and timeouts are reported instead of false success. This is what makes locking/unlocking on the Steam profile persistent and reversible.
- The helper accepts a game when `BIsSubscribedApp` is true or `BIsSubscribedFromFamilySharing` is true, so Steam Family shared games can upload to their own Steam profile too. MacSteam-only configured games remain local-only in the editor.
- Owned and family-shared games keep their own local progress when edited; the native borrowed-progress purge path is only used for unowned macSteam-only entries.

---

## 9. Steam Families bypass

Steam Families gives a shared game one running copy across the family group. When a member who borrows a game starts it, Steam can:

- show a “will close in N minutes” countdown,
- start its 180-second borrowed-licence timer with `CMsgClientSharedLibraryStopPlaying` (`EMsg 9406`),
- stop the borrower’s game when the owner starts the same title,
- tell the group that a shared copy is running with `FamilyGroupsClient.NotifyRunningApps#1`.

macSteam implements the SLSsteam approach in two runtime layers, plus related local UI/achievement behavior. There is no `FamilyBypass` config key or per-game switch in current builds: both layers run inside `macsteam.dylib` whenever it is injected. The old sharing-log/manifest discovery code was removed.

### 1. Drop the family network messages

`src/feats/family.c`, called from the `CCMInterface::RecvPkt` hook, checks raw `CNetPacket` bodies **before protobuf decoding**:

- The packet must have a body, `8 < size <= 1 MiB`, and the protobuf flag (`0x80000000`) set.
- The EMsg is the low 31 bits of the type word.
- It drops `EMsg 9406` (`CMsgClientSharedLibraryStopPlaying`). This is the server’s borrowed-licence timer: dropping it removes both the two-minute warning and the termination when the owner starts the game too.
- For protobuf `EMSG_SERVICE_METHOD` packets it scans up to 4096 bytes after the 8-byte network header for the exact method string `FamilyGroupsClient.NotifyRunningApps#1` and drops that packet. Other messages, and the same text in a different EMsg, are left alone.

The filter runs on the receive path while the hook is active; it is not restricted to configured AppIDs. Because the method name is only resolved after protobuf parsing, the raw scan is specific enough that a false positive would drop only one notification. `tests/family_probe.c` (`make test-family`) covers matching, non-family EMsgs, non-protobuf traffic, undersized/missing packets, and the 9406 timer.

### 2. Unlock ownership fields

`src/feats/apps.c` (`sx_apps_spoof_ownership`) rewrites the ownership record for every configured AppID, including family-shared games and apps Steam already reports as owned:

- **Non-family-shared app:** owner becomes the logged-in account (fallback `1`), `familyShared = 0`, `subId` becomes the first configured `PackageIds` entry (or `0`), `purchaseTime` becomes the fake purchase time, `licensePermanent = 1`, `freeLicense = 0`.
- **Family-shared app (`familyShared` already set):** keeps Steam’s borrowed `owner`, `familyShared`, `subId` and `purchaseTime` provenance, but sets `licensePermanent = 0`, `freeLicense = 1` and `ownsLicense = 1`.
- **Both:** `releaseState` becomes released, `ownsLicense = 1`, `expireTime = 0`, and `licenseExpired`, `recurring`, `canceled`, `lowViolence`, `regionRestricted`, `trialTime` and `fromFreeWeekend` are cleared. Unrelated native fields (`retailLicense`, `autoGrant`, `pendingGift`, `siteLicense`) are left untouched.
- A missing record pointer does not crash; the helper still reports unlocked. An AppID not in `Apps` keeps Steam’s original answer.

`GetSubscribedApps` injects configured AppIDs into the subscription response and turns ownership spoofing on (`sx_apps_force_ready()` when needed); `BIsSubscribedApp` and `BIsAppOwnedForDepot` also report configured apps/depots. That makes a borrowed game appear owned in the client while keeping its family-shared provenance. The matching local UI patch hides the shared-library owner row and the legacy-sharing notice (see §14), and borrowed progress is purged from achievements/caches (§8).

### What this means in practice

The packet drop and ownership rewrite let borrower and owner play the same shared game concurrently without the two-minute warning or termination; this has been tested end-to-end. It is still a local client modification:

- Valve’s servers still record the real family licence and ownership; nothing is granted server-side.
- Valve can change the family protocol or detect a modified client in a future update.
- If a configured game is still warned about or stopped, confirm its AppID is in `config.yaml` `Apps`; if it was just added, let the live refresh pick it up or restart Steam after manually editing the config.

---

## 10. OnlineFix

OnlineFix combines a fix-download/install pipeline, an OnlineFix runtime inside Steam, Photon multiplayer patching, and per-game routing to AppID 480 (Spacewar).

### Where OnlineFix appears

- **Store detail** — OnlineFix card: probe whether online-fix.me has a fix, install/reinstall/uninstall, progress, keep-real-AppID/route toggle, and notices for native-Mac builds. No Microsoft/GDK sign-in warning is shown.
- **Games detail** — native `OnlineFixLibraryCard` with status, install/reinstall/uninstall, progress, and explanation, on both macSteam game pages and Steam-owned game pages. A `LuaToolsLibraryCard` sits alongside it for LuaTools fixes.
- **Properties → OnlineFix** — same install/uninstall controls plus status and Photon issue warnings.
- **Steam storefront card** — injected into Steam’s own store page, with the actual install handed off to the windowed app; no Microsoft/GDK sign-in warning.
- **OnlineFix manager** — the standalone manager screens were retired in 0.8.58; its headless model still keeps routing entries and `games.json`, synchronized into `config.yaml` on launch and whenever they change.

### Fix source and probing

`FixSource` talks to online-fix.me’s upload server:

```text
https://uploads.online-fix.me:2053/uploads/<Game name>/
```

with a `Fix Repair/` subfolder holding the small fix archive. Full-game archives beside it are never downloaded intentionally; archive size checks reject something that looks like the full game. Default archive password is `online-fix.me`; bundled `7zz` extracts ZIP/RAR/7z, including multi-part archives.

Probing reports:

- exact/available fix,
- GDK package (installable; the bundled Xbox GDK runtime layer handles it),
- no upload folder,
- ambiguous matching names (asks the user),
- explicit check failure (network/auth/rate limit) — a non-404 failure is never treated as “no fix”.

Before anything is downloaded, `FixCompatibility.check` gives a verdict from the installed game files:

- no game folder → `unsupported` (“Install the game in Steam first”),
- native Mac bundle → `works` when the bundle can be patched natively (the patch goes into the Mac bundle), otherwise `unsupported` with instructions to force the Windows version in Steam,
- anti-cheat files (Easy Anti-Cheat/BattlEye) → `risky` with a confirmation,
- GDK files (`xgameruntime.dll`, `wdapp.exe`, `xsapi.dll`, etc.) → `works` (“OnlineFix should work”; bundled GDK layer handles them),
- Photon assemblies (Photon Realtime/Unity/Voice/Chat) → `risky` with a “runs on Photon” heads-up confirmation,
- otherwise → `works` (“The game is a Windows build and nothing in its files blocks the fix”).

### Installing a fix

`FixService.install` does the work in stages:

1. Ensure NotProton’s compatibility runner is current.
2. Find the game folder in Steam and confirm it is actually installed.
3. Extract the fix archive to a temp directory.
4. Read the package (`FixPackage`): files, payload markers, `OnlineFix.ini` values, Photon integration flags, GDK flags, API DLLs.
5. Scan the game (`GameScan`): engine, 32/64-bit, .NET, Unity version, API DLL location, Photon presence, Steam networking, anti-cheat, GDK, Mac bundle.
6. Run diagnosis (`FixDiagnosis`) producing coded findings (`OF001`–`OF113`; retired codes such as `OF114` remain decodable from old recipes), for example:
   - `OF002` Mac build,
   - `OF003` Microsoft Store/GDK build with the bundled GDK layer — **notice**, not blocking; the layer stages at launch,
   - `OF004` unsupported anti-cheat,
   - `OF030`/`OF031` Steam relay vs Spacewar routing,
   - `OF040` missing VC++ runtime,
   - `OF056`/`OF061` 32-bit .NET loader issue,
   - `OF070`/`OF071`/`OF073` Photon log/auth failures,
   - `OF080` Microsoft Store fix with GDK layer — **notice**, not blocking; allowed and staged at launch (PEAK’s case).
7. Build a plan (`FixPlan`):
   - copy payload/loader/proxy/API DLLs,
   - restore files that must stay the game’s own,
   - edit `OnlineFix.ini` (`RealAppId`, `FakeAppId`, `PhotonIntegration` on/off),
   - edit `dlllist.txt` entries/prune overlay line,
   - edit `steam_appid.txt`,
   - stub out an overlay DLL that cannot load,
   - remove files that must be moved aside (Unity crash handler, DRM stub, etc.),
   - collect Wine DLL overrides.
8. Apply (`FixApply`) transactionally:
   - Copy to a staging file first, then move into place.
   - Keep the game’s original inside the hidden fix pack (`.macsteam-onlinefix/originals/...`) rather than leaving `.onlinefix-backup` files beside game files.
   - Keep removed files as `<name>.onlinefix-removed`.
   - Record every change.
   - If a Wine prefix already exists, write the required DLL overrides into the prefix registry.
9. Re-read the game and run a **consistency audit** (`FixAudit`) up to **six rounds**:
   - loader/API placement and bitness/imports,
   - missing files,
   - INI/dlllist edits,
   - Photon chain presence,
   - proxy exports,
   - writes repairs with the same backups.
   Each repair is merged into the installed view so a later round does not think a repaired file is missing.

### Native Mac builds

If Steam installed a native Mac bundle, Windows DLLs cannot load into it:

- `OF002` explains this and says whether the Mac build can be patched natively.
- `FixService.installNativeMac` (and the install path when a Mac bundle is detected):
  - Applies the original **SomeAppOnlineFix** patch when the game has one (`PICO PARK 2` AppID `2644470` has a native Mac implementation; Phasmophobia `739630`, R.E.P.O. `3241660` and Terraria `105600` have their own original patches for their supported layouts).
  - Otherwise uses the generic `MacBundlePatch` to replace the Photon app ID/profile code inside the Mac bundle and re-sign it.
- A Mac build that cannot be patched shows a warning/confirmation and can be switched to the Windows build via Steam Properties → Compatibility → NotProton, then the fix installed there.

### Fix pack and lifecycle

Every installed fix writes:

```text
<game folder>/.macsteam-onlinefix/recipe.json
<game folder>/.macsteam-onlinefix/payload/...
<game folder>/.macsteam-onlinefix/originals/...
```

The recipe records:

- app ID/name, install time, package name,
- findings/notes,
- files written/restored/removed,
- Wine DLL overrides,
- Photon route, auth mode, swapped IDs, patched files/backups,
- `keepRealAppID`, `photonSwap`, `picoPark2`, `macBuild`.

This enables:

- **Verify** — compare current game files against the recipe/checksums and expected files.
- **Repair** — re-apply from the pack without downloading the archive; works after Steam “Verify integrity” puts stock files back.
- **Uninstall** — restore the original files from the hidden pack (legacy `.onlinefix-backup` copies are still honoured), delete files that were created, restore `.onlinefix-removed` files, undo Photon/auth backups, remove routing and launch options for that game.

`--uninstall-onlinefix` (whole OnlineFix removal) removes the manager state/config section, legacy dylib/environment keys, game fix files and Photon patches, Wine overrides and Steam launch options, while keeping macSteam, NotProton, CloudRedirect and prefixes. `--keep-gamefiles` leaves game files so another attempt needs no re-download.

### OnlineFix runtime inside `macsteam.dylib`

`src/onlinefix/onlinefix.c` installs seven hooks:

- `CUser::SpawnProcess` (instrumented)
- `CUser::BuildSpawnEnvBlock` (overlay env)
- `CSteamController::OptedInMask` (input)
- `CSteamEngine::SetAppIDForCurrentPipe`
- `IClientUtils::__ipc_server_dispatch` (identity)
- `IClientNetworkingSocketsSerialized::__ipc_server_dispatch`
- `CSteamEngine::PostCallbackToPipe` (stats)

All targets must resolve and hook successfully before `of_ready` is published. If any required hook fails, all installed OnlineFix hooks remain in passthrough mode. This all-or-nothing approach is why the separate dylib was retired: as a separate injection its launch hook installed after Steam had already taken the path and never routed anything.

At launch, a **single routed session** is started from `SpawnProcess`’s game path and environment. `CSteamEngine::SetAppIDForCurrentPipe` changes the pipe AppID to `480` unless `KeepRealAppID` is on. `BuildSpawnEnvBlock` rewrites the copied `SteamGameId`/`SteamAppId`/`SteamOverlayGameId` values for the child environment, with the overlay toggle deciding whether the overlay ID returns to the real game or stays 480. `IClientUtils` makes `GetAppID` report 480 while `StartupAppID` keeps the real ID briefly at launch, before Steam networking is touched. `KeepRealAppID` is about Steam’s client-side pipe/relay/appinfo/playtime behavior; the game-facing identity still uses OnlineFix’s 480 route where needed.

`onlinefix.c` reads config per launch (`of_config_game`), so editing `config.yaml` immediately changes behavior on the next launch.

### Routing and the Apps list

`OnlineFixRoutingBridge` synchronizes the manager’s routing entries into `config.yaml`:

- Every routed game gets an `OnlineFix` options entry.
- A game is added to `Apps` if it is not already there, unless Steam already owns/shares it (checked through the live UI subscription query). If Steam cannot be asked, new apps are held back and retried rather than risking a duplicate Family copy.
- Existing App names are filled in when blank.
- A separate `routing.json` file is kept in step for legacy/standalone readers.

`StoreRouteAsSpacewar` adds a game to My Games and routes it as 480 even without a fix. `StoreKeepRealAppID` opts a game out of the remap for games that use Steam’s own networking/relay and hang waiting for relay config under 480.

### Launch options: `WINEDLLOVERRIDES`

OnlineFix’s proxy DLLs only load when Wine prefers the copies beside the game. The prefix registry alone is insufficient because NotProton passes its own `WINEDLLOVERRIDES` in the child environment. macSteam therefore merges the fix’s required DLL overrides into the game’s Steam launch options as `NAME=value` assignments before `%command%`.

`OnlineFixLaunchOptions`:

- Reads and merges assignments without deleting the user’s other launch options.
- Prefers Steam’s live `SteamClient.Apps.SetAppLaunchOptions` while Steam runs, then writes the local file as well.
- If Steam refuses the live change and no game is running, restarts Steam around the file write.
- On uninstall, removes only the OnlineFix assignments, preserving the player’s own options.
- `LaunchOptionsRepair` runs at app launch to clear stale `WINEDLLOVERRIDES`/NotProton-only options when a game has gone back to native Mac launch (otherwise macOS Steam reports `OS error 260`).

### Xbox GDK layer

OnlineFix Microsoft Store packages (PEAK and similar GDK titles) are handled by the Xbox GDK runtime layer in `gdk/`:

- `gdk/src/` holds the C shims for package identity (`gdk_shim.dll`), `Windows.ApplicationModel`, `Windows.Data.Json`, the appmodel unlock shim and the probe helper; `gdk/patches/` holds the Nexus `xgameruntime.dll` patches; `gdk/scripts/` and `gdk/tests/` hold the fixture, registry, wdapp and smoke helpers.
- `gdk/prebuilt/` ships the compiled runtime/shims. The repository `build.sh` stages them plus `make-fixture.py` and `patch-registry.py` into the app payload `payload/gdk/`.
- Installing or repairing NotProton in the app copies that payload to `~/Library/Application Support/notproton/gdk/` (`DeploymentContent`).
- At launch, the NotProton runner detects a GDK OnlineFix package (`.macsteam-gdk`, `GDK_Helper.bat`, `wdapp.exe`, `xsapi.dll` or a 12-character `ProductId`), copies the runtime/shims into the game prefix `system32`, patches the WinRT activation registry entries and writes offline identity/Store licence fixtures plus a prefix `MicrosoftGame.config`. It exports `XODUS_OFFLINE_*` and `GDK_SHIM_CONFIG` and adds the `windows.applicationmodel=n;windows.data.json=n` overrides.
- `NOTPROTON_GDK_EXPERIMENT=1` forces the layer for a launch, `0` disables it; `.macsteam-gdk-off` opts a game out. PEAK uses its own Photon IDs and Steam-auth route with the layer enabled.
- The OnlineFix/store UI deliberately shows no Microsoft/Xbox sign-in warning for GDK packages. Titles that genuinely require a Microsoft account sign-in still cannot sign in through the offline fixtures; PEAK does not need one because it authenticates through Steam/Photon.

### Photon: route, IDs, auth and chain

Photon is handled as evidence-based routing rather than a single marker:

- `PhotonRoute` scans game files for Photon app IDs (GUID and Quantum formats), the game’s own vs OnlineFix’s shared IDs, managed IL evidence of a Steam ticket request, Steam networking usage, package Photon/Custom.dll/BepInEx chain evidence, a vendor OnlineFix loader beside the game, and the game’s last Photon log.
- It chooses one of:
  - `notPhoton`
  - `steamAuth` — game’s own Photon app checked with a Steam ticket
  - `onlineFix` — OnlineFix shared Photon app + chain/custom auth + 480
  - `nativeCustom` — game’s own app with no ticket/patch evidence
  - `customUnlicensed` — no licence, use OnlineFix app with custom auth
  - `ambiguous`
- `PhotonPatch` replaces a game’s own Photon app IDs with OnlineFix’s shared IDs where the route calls for it, keeping `.onlinefix-photon-backup` files.
- `PhotonAuth` inspects managed `Photon.Realtime.AuthenticationValues.AuthType` getter/setter IL and rewrites the getter to return `Custom`, `Steam`, or strips auth (`None`) without moving other IL. It keeps `.onlinefix-photonauth-backup` copies. Custom auth is what lets an unlicensed game connect to OnlineFix’s Photon apps without a Steam ticket.
- `PhotonMaster` points Photon at `photonmaster.online-fix.me:5058` where needed. OnlineFix’s master hosts its own two apps and rejects other app IDs with `InvalidRegion`, so the app IDs and server must match.
- `PhotonChain`/`PhotonFix` handles the Windows `winmm`/`winhttp`/`version` → `BepInEx`/doorstop → `Custom.dll` chain and verifies its files.
- Original SomeAppOnlineFix patches exist for specific games:
  - **PICO PARK 2** (`2644470`) — native Mac metadata endpoint ID + `GameAssembly` auth instruction; the native Mac patch is implemented in C and works on the Mach-O bundle.
  - **Phasmophobia** (`739630`) — `resources.assets` Photon ID + `GameAssembly` auth flag.
  - **R.E.P.O.** (`3241660`) — `Assembly-CSharp.dll` realtime/voice Photon IDs + auth IL.
  - **Terraria** (`105600`) — dedicated server launcher environment patch.
- `PhotonLog` parses the game’s own log to identify refusal codes (for example `32755` error response from Steam), ticket requests, whether it ran as 480, and the auth type it sent. Diagnosis uses this to decide whether to keep the real AppID, patch auth, or swap to OnlineFix’s app.

Current practical caveats:

- PEAK’s OnlineFix is a Microsoft Store/GDK package. The bundled Xbox GDK layer handles its runtime and lets it launch; PEAK itself signs in through Steam/Photon and does not require a Microsoft account. The old Microsoft sign-in warning was removed entirely, so GDK games (PEAK, Minecraft Dungeons, etc.) show no sign-in notice.
- R.E.P.O. has a known working setup on 9 Dec with the original SomeApp patch/routing, but online behavior still depends on the game build and Photon state.
- Native Mac PICO PARK 2 has dedicated SomeApp patch support, but live online-lobby connectivity is not something the code can guarantee for every Steam/Photon change.
- Many other games work through the generic Photon/wine chain or routing; the `OFnnn` findings and logs are the source of truth for a specific failure.

---

## 11. NotProton, CrossOver and Bridge Play

### NotProton’s job

NotProton provides the Steam Play compatibility tool that runs Windows games on Apple Silicon through CrossOver’s Wine engine. macSteam installs and hosts it, and adds per-game compatibility rows and plugin management.

Components:

- `notproton.dylib` injected into Steam.
- A CrossOver-derived compatibility tool/runner inside Steam’s compatibility tools.
- Prefix management templates and runner copies under NotProton’s support folder.
- A plugin host and plugin `.conf` + library files. MacGameFix and other packages add rows/plugins that can set environment variables or load libraries for matching games.
- `lsteamclient`/client bridge so Wine games can talk to Steam.
- The update block and Steam repair integration.

### Install and CrossOver activation

- `CrossOverCrack` checks for a CrossOver install, preferring a usable `CrossOver Preview.app` ahead of stable `CrossOver.app` just like NotProton's runner preference. If present and unactivated, it activates it by writing the required files; the app also re-applies this at launch when available.
- If CrossOver is missing, the Install page asks before downloading CrossOver. After the purchase notice, the Install page and NotProton's Status page ask whether to install **CrossOver Preview** or **Normal CrossOver**: the prompt states that Preview requires a CodeWeavers sign-in, while Normal installs the latest stable release without one. The bundled installer resolves the newest stable release from CodeWeavers (change log, falling back to the Sparkle appcast) instead of pinning 26.3, and for Preview tries the newest build supported by NotProton (`--preview YYYYMMDD`). Preview Center downloads are gated behind a CodeWeavers account with a licence, so macSteam opens an in-app WKWebView sign-in window for `codeweavers.com/preview/download`; the signed-in session cookies persist in the app. Once the Preview Center lists its archives, the installer picks the newest matching Preview date, preferring the ARM64/FEX archive that includes Rosetta support, and downloads it with those cookies; closing the sign-in window falls back to the latest stable release. Normal passes `--stable` and skips Preview and sign-in entirely. A `crossover-preview*.zip` already in Downloads/Desktop/Documents/`~/cracks`, or one passed with `--preview-zip`, is used automatically without sign-in when Preview is chosen. CodeWeavers site requests resolve through the origin behind `www1.codeweavers.com` to avoid Cloudflare challenges. If the version lookup still fails, the installer falls back to the stable build NotProton pins in `SupportedRunners` (passed as `--fallback-version`, currently 26.3.0) and downloads it from the media server. Preview keeps its official bundle name `/Applications/CrossOver Preview.app` beside stable CrossOver; the chosen app is activated by the sealed script.
- Activation/download is explicit in the UI. The README and app warn that this is experimental and not a substitute for buying CrossOver.
- NotProton installation refuses without an activated CrossOver compatibility tool unless the user chooses to install macSteam without it.

### Status page

Shows:

- Steam presence/build and NotProton deployment state.
- CrossOver state and available supported CrossOver versions/runners.
- Update-block switch with an explanation of the tradeoff.
- Offers to set up/update compatibility tools, replace a damaged Steam with Valve’s bundle, remove a downloaded runner copy, and remove everything NotProton created.
- The update block confirmation and “Remove Everything” confirmation are explicit destructive dialogs.

“Remove Everything” restores Steam itself and removes NotProton’s components/compat tool, but leaves Windows games, prefixes, and optionally plugins/variants as designed by NotProton’s removal rules.

### Prefixes

A Wine prefix is created the first time a Windows game runs through NotProton. Prefixes live under Steam’s `steamapps/compatdata/<appid>/pfx` plus NotProton templates/runner state.

The Prefixes page lists each prefix with:

- game title/AppID, library, last used time,
- which compatibility tool last built/ran it (and whether it is stale),
- size on disk,
- selection and multi-select.

Actions:

- Open Wine tools (registry editor, control panel, explorer, command prompt, etc.) in the prefix.
- Reveal in Finder.
- Run a Windows executable in that prefix.
- Winetricks verbs in that prefix.
- Quit all running applications in the prefix (on its prefix drive).
- Delete prefix (Steam recreates it on next launch).
- Rebuild prefix with the chosen installed tool, optionally keeping a backup beside the game’s prefix.
- Back up prefix.

Prefix Backups page lists backups, sizes and dates, and lets you reveal or delete them (rebuild backups are kept beside the game’s prefix).

### Plugins and per-game options

- NotProton plugin files declare metadata like `name`, `label`, `group`, `apps`, `requires`. The plugin host loads libraries for matching games.
- Plugins can be toggled/removed from NotProton’s Plugins page internally; in macSteam there is no standalone Plugins sidebar page. The visible plugin workflow is the Install page’s automatic plugin install — which checks already-installed plugins first and reports descriptive per-plugin progress — plus MacGameFix’s Improvements → NotProton plugins rows and per-game rows.
- Per-game launch options use `NOTPROTON_ENV_<NAME>=value` rows. `NotProtonCompatibility` exposes those rows in a game’s Properties → Compatibility tab, editing Steam’s launch options live or scheduling a save when Steam is unavailable/open.
- MacGameFix creates many of these rows for game fixes, performance counts, frame caps, ray tracing, NVIDIA driver version, controller modules, video/codec fixes, pipeline cache and fan control.

### Bridge Play

Bridge Play is a separate optional app by Raymond Chin (`bridgeplay.dev`) that forks NotProton and brings its own free Wine engine, so users without CrossOver can still play Windows games.

The page:

- Downloads `Bridgeplay.app` from its official release, verifies its signature, and installs it to Applications.
- Opens Bridgeplay for its Setup Assistant (downloads the engine, sets up Rosetta/Metal, installs itself into Steam).
- Shows which engine Steam is currently using (`NotProton`, `Bridgeplay`, or neither).
- Can switch Steam between NotProton and Bridgeplay while preserving macSteam, CloudRedirect and other injected libraries.
- Keeps NotProton and Bridgeplay support folders apart and writes a migration marker before Bridgeplay can move a legacy “notproton” folder.
- Warns that MacGameFix plugin fixes work only with NotProton, and that both engines share the same per-game prefix path, so a switch may prompt a prefix rebuild.

---

## 12. MacGameFix

MacGameFix is Mathias Kowoll’s catalog of fixes for Windows games on Mac, embedded as a package and pages in macSteam.

### Discovery

It scans:

- macOS Steam libraries (games run through NotProton),
- CrossOver bottles and libraries only CrossOver sees,
- folders the user adds.

Only supported catalog games are listed. A game is listed once; if both Steam clients see it, it is normally a NotProton game unless explicitly moved to CrossOver for a fix that can go beside the game.

### Game Fixes page

For each supported game the row shows:

- symptom/why the fix is needed,
- what the fix requires (graphics backend D3DMetal/DXMT, version thresholds for some games),
- where files/registry keys go (game folder, NotProton prefix, both, or app bundle),
- state (installed / not installed / waiting for first launch / needs attention / plays without fix / blocked),
- whether it is a NotProton plugin fix, a folder fix, a registry fix, or a fix that changes a Mac app,
- Keep switch and install/remove/update actions, plus per-row menu and report actions.

Features:

- Filter by All / Fixed / Not fixed / All fixes, search, Needs you.
- Install or remove one game or several (CrossOver tab/Keep).
- `It Works…` and `Works Without the Fix…` reports.
- Per-game prefix selection when multiple places exist; removal can clean them.
- Quit game before install/remove.
- NotProton plugin fixes are delivered via NotProton plugin rows; fixes without a plugin form can be placed beside the game.
- Cyberpunk 2077 is a special macOS app fix that changes a few bytes in its own executable and requires M3+.
- Some registry/DLL fixes are for Forza Horizon 5/6, Kingdom Hearts, NieR, NINJA GAIDEN 3 and Phantom Blade Zero.

### Improvements

This is the part that changes CrossOver/NotProton/runtime modules, not the game folder:

- **DualSense controllers** — patched Wine modules for haptics (cable and Bluetooth), Bluetooth pad as wired, XInput, trigger effects, pad audio through SetupAPI/XAudio2, Edge/pad emulation, etc., for supported CrossOver Preview builds / NotProton runners.
- **NotProton plugins** — installs/repairs MacGameFix’s plugin set; the Install page uses the same logic (`MacGameFixEmbed.installAllNotProtonPlugins`) and checks already-installed state first.
- **Fans** — optional privileged LaunchDaemon helper that runs the Mac’s fans at maximum while a NotProton/recomp game is running, and returns them to macOS when no game runs. Per-game “Leave the fans to macOS” row/`MGF_FANS=0`. Only for Macs with fans.
- **Bluetooth controller** — optional privileged helper for DualSense/DualSense Edge that keeps the controller’s Bluetooth link out of macOS’s power-saving mode; see the subsection below.
- **Shaders** — per-game compiled shader cache handling / pipeline cache modules and Metal HUD/shader options for recomp ports.
- Other runtime rows: Unreal video NV12 fix, D3DMetal freeze fix, D3DMetal video crash fix, Red Dead Online TCP_NOOPT, DualSense controller library, pipeline cache.
- Update buttons for CrossOver/runners/apps when maintained versions are available; unsupported older CrossOver/Preview builds are marked as no longer kept up with options to take out earlier files.

### Bluetooth controller helper

`BTLink.swift` backs the **Improvements → Bluetooth controller** section. It targets paired DualSense and DualSense Edge controllers (by USB product ID) and is off by default. macOS normally puts a controller’s Bluetooth link into sniff/power-saving mode after each transfer, leaving roughly 5 KB/s: rumble costs frames, haptics are choppy, and input pauses for about 73 ms every 3 seconds. `bluetoothd` leaves a device remembered as “Car Kit” awake, so the helper gives the pad that device-list name while leaving its HID identity as a DualSense.

How it works:

- **Install:** switching it on runs the bundled helper with `--install` through macOS’s administrator password prompt (`osascript`); a game must not be running, because the install restarts Bluetooth and drops the controller for a few seconds. Switching it off runs `--remove`, which restores the pads’ own names first (using the installed helper, which already has access) and then removes the daemon.
- **Files:** helper binary `/Library/PrivilegedHelperTools/io.github.macgamefix.btlink`, LaunchDaemon `/Library/LaunchDaemons/io.github.macgamefix.btlink.plist` (`--pass` at load, every 60 seconds, watching the Bluetooth device list and `pads` file), and state folder `/Library/Application Support/MacGameFix/btlink/` (`pads`, `status`, `renamed`, `restarts`, `devices-before.plist`, `asked`).
- **Helper version 6:** reads/writes `/Library/Bluetooth/Library/Preferences/com.apple.MobileBluetooth.devices.plist`; renames only pads it renamed itself and remembers their original names; waits while a game runs before restarting Bluetooth; restarts `bluetoothd` at most three times per hour (otherwise writes `state=held` until the hour passes); saves a `devices-before.plist` copy; never renames a real car kit. It records `status` with `state=no-access|awake|asleep|no-pad|no-list|waiting-game|held|error|off`, counts, version and a note.
- **macSteam attribution:** in the standalone MacGameFix build the helper’s embedded `Info.plist` names `identifier "io.github.macgamefix" and anchor apple generic and certificate leaf[subject.OU] = "8S57F2XC5G"` as its `SMAuthorizedClients`. `build.sh` rebuilds the copy bundled in macSteam with `-DBTLINK_APP_NAME='"macSteam"'` and an embedded `Info.plist` whose `SMAuthorizedClients` is just `identifier "com.macsteam.app"`, signs it ad hoc as `io.github.macgamefix.btlink`, and signs the outer app with the stable designated requirement `identifier "com.macsteam.app"`. macOS therefore files the helper’s protected-file access under macSteam, and **macSteam’s** Full Disk Access grant is the one that applies. The UI reads the host app name from `CFBundleDisplayName`/`CFBundleName` (`BTLink.hostName`).
- **Full Disk Access flow:** the device list is protected even from root, so the helper writes `state=no-access` until macSteam has Full Disk Access. The Bluetooth section then shows five numbered steps plus a draggable macSteam icon, **Show in Finder**, **Open Full Disk Access…** (opens Privacy & Security → Full Disk Access) and **Check Again** buttons: drag the macSteam icon into the list or use `+` → Applications → macSteam, check that the switch is on and toggle off/on if it is stale, accept “Later” if macOS offers to restart the app, and return to Improvements. While the message is shown the UI polls helper status every 5 seconds; the helper itself looks again every minute, so the message clears once access is seen. If the installed helper is older than the bundled version, the section shows “This macSteam carries a newer helper” with an **Update…** button before showing the Full Disk Access steps.
- **Result:** the pad reports about 600 reports/second instead of about 60; Wine games receive 250/second as on a cable, adjustable in Game Feel’s Bluetooth input rate. Battery life may be shorter with the link kept awake.

### Recomp

The **Recomp** tab installs and manages native Apple Silicon static recompilations built from the player’s owned game copy, with no Wine:

- **Built from sources** — e.g. Batman: Arkham Asylum and BioShock Infinite (32-bit Intel Mac versions macOS no longer runs). MacGameFix fetches the port sources, runs the port’s build, reports progress and starts it.
- **Installer ports** — NightSightProductions’ DOOM (2016), DOOM Eternal, Wolfenstein games, and Ori WotW/Ori DE recomps. MacGameFix downloads the installer named by its signed catalog, verifies GitHub’s listed size/SHA-256, mounts the DMG, and opens the installer. Installers take minutes to an hour and may offer to register the port as a Steam Play tool (`nsr_proton`) so Steam starts it and Cloud can sync saves.
- **Add to Steam** — adds a port’s app as a non-Steam shortcut only with Steam closed, preserving the rest of `shortcuts.vdf` byte for byte and keeping a backup.
- **Play** — starts through Steam if added, otherwise opens the app.
- **Recomp options** — Metal HUD, HUD contents, Metal shader cache (`RT_METAL_CACHE`) and per-game fan rows.

The catalog (`fixes/native-installers.json` / fixes catalog) is signed and updated independently of macSteam releases. Downloads are checked against the catalog/GitHub metadata.

### Game Feel

DualSense configuration:

- Global and per-game pad settings: haptics/rumble, trigger effects, pad emulation, Bluetooth/wired behavior, etc.
- Shows what the modules observed for each game.
- Applies to the supported NotProton/CrossOver module paths; on FEX it uses the `mgf-winedevice-fex.exe` variant so the pad drivers load in the right architecture.

### Report and Settings

MacGameFix’s module also contains Report and Settings screens (used inside its own UI and available through the embedded module; the macSteam sidebar surfaces the four pages above):

- **Report** — report a game that doesn’t work (with diagnostics/catalog data where available).
- **Settings** — background agent switch (always off in macSteam), fix-update mode/interval, extra search folders, catalog version, log access.

In embedded macSteam:

- MacGameFix’s menu-bar background agent is **always disabled**. `MacGameFixEmbed.startBackground()` sets the `macGameFixAgentOff` default, removes any old LaunchAgent, and an old `--mgf-agent` job exits immediately. The standalone module’s Settings switch for the agent remains in the embedded module but cannot turn it on inside macSteam.
- Fixes are installed from the **Game Fixes** page, the **Store/Game detail MacGameFix card**, or the Install page’s plugin install, rather than automatically by a menu-bar agent.
- The Store and Games cards can install/remove a game’s fix and trigger a recomp installer.

---

## 13. Cloud saves and CloudRedirect

macSteam has two cloud-related systems. CloudRedirect is the current, full-featured one; macSteam’s older snapshot system remains as a fallback/legacy feature.

### CloudRedirect runtime

CloudRedirect is installed as `cloud_redirect.dylib` plus a credential helper into Steam by `RuntimeInstaller` (through `CloudRedirectSupport`). It intercepts Steam Cloud/stats calls and makes them behave for unowned/unlocked apps, while storing the data in the chosen provider.

Providers shown in Cloud Saves:

- **Local storage** — saves stay on this Mac, Cloud requests answered locally.
- **Custom folder** — sync to a chosen folder, e.g. network share.
- **Google Drive** — OAuth sign-in.
- **OneDrive** — OAuth sign-in.
- **Cloudflare R2** / **S3-compatible** — credentials bucket storage.

CloudRedirect also handles stats/playtime syncing, manifest pins and Lua syncing according to its own runtime. Its configuration lives at:

```text
~/Library/Application Support/CloudRedirect/config.json
```

Credentials (Google/OneDrive/buckets) are kept by the credential helper in the macOS Keychain. The full CloudRedirect window (opened from Cloud Saves) handles provider sign-in/setup, per-game selection, backups and migration.

Cloud Saves page actions:

- Install/update the runtime into Steam.
- Remove the runtime from Steam (keeps macSteam/NotProton/OnlineFix, settings and cloud data).
- Choose provider.
- Choose/commit sync folder.
- Open full CloudRedirect window for setup/migration/backups.
- Reveal config folder in Finder.

Installing CloudRedirect also configures macSteam’s older snapshot engine to stay out of the way (`CloudRedirect.configure()`), so two systems do not write conflicting saves.

### Legacy macSteam snapshots

The older system is configured by:

```text
~/Library/Application Support/macsteam/cloud.yaml
```

Keys include:

- `Enabled: yes/no` (or legacy `Cloud: yes` in config.yaml)
- `AutoDetect` — follow Steam’s log for save folder discovery
- `RestoreAll` — restore all known folders into empty locations
- `Destination` — backup destination folder
- `Provider` — macSteam folder, iCloud, OneDrive, Google Drive, Dropbox, custom
- `Remote` — `webdav`, `google` or `onedrive`
- `RemoteURL` / `RemoteUser` / Keychain password
- `GoogleClientID` / `OneDriveClientID`
- `Folders` / `CloudFolders` — app save folders outside Steam
- `Restore` / `CloudRestore` — apps allowed to restore

How it works:

- Copies `userdata/<account>/<appid>/remote/**` into `<support>/cloud/<appid>/files`.
- A file name is written once, first time seen, never overwritten, so a later corrupted/deleted save does not destroy the backup.
- For apps listed in Restore/CloudRestore, restores into Steam’s folder only when that folder is empty (new Mac/first launch).
- Extra `CloudFolders` map non-Steam save paths into `<support>/cloud/<appid>/game`.
- Remote push/pull runs headlessly through:

  ```text
  MacsteamApp --cloud-sync push
  MacsteamApp --cloud-sync pull
  ```

  through WebDAV, Google Drive or OneDrive. The local folder is the source of truth; remote is an extra copy.
- The Cloud Saves page’s older provider controls are now mainly CloudRedirect-facing; `cloud.yaml` remains the legacy snapshot settings file.

### Hide Steam Cloud errors

`HideCloudErrors` is **presentation-only**. It does not turn off cloud sync or answer cloud requests.

At Steam startup/JS read time (`hook_clouderrors.c` + `cloud_errors.js` via JavaScriptCore):

- Transforms `steamui/sp.js` to hide the Cloud error status badge, the cloud status container, the gamepad Cloud sync problem component, and Cloud warning colors.
- Makes launch-time cloud conflict/sync failure continue with Steam’s own “Ignore Cloud” callback rather than blocking launch.
- Turns off Cloud Sync Failure/Conflict toasts/tray/sound records.
- Preserves `sp.js` byte length and keeps a per-bundle SHA-256 recovery copy so a Steam update cannot restore an old bundle.
- Cloud state, traffic and sync are untouched. Restart Steam to apply.

---

## 14. Steam UI patches and launch options

### What’s New shelf

When `HideWhatsNew` is on, `hook_whatsnew.c` interposes `open`/`openat` (using raw syscalls to avoid recursion) for Steam UI `.css` files. On read, it finds shelf fingerprints, injects `;display:none!important` into the matching CSS rule, and serves the transformed file from a temporary file. The config flag is loaded once. Restart Steam to apply.

### Library sharing UI

`hook_librarysharing.c` rewrites `sp.js` in place, preserving file size, to hide:

- the shared-library owner row (`SharedLibrary` CSS-module key),
- the old-sharing warning (`OldSharingWarning` key).

It matches stable CSS-module keys rather than minified identifiers, and writes `style:{display:"none"},` padded with spaces so every offset and size stays identical. Steam’s startup verifier accepts it.

### Relaunch rewriting

When Steam restarts itself with `open -n Steam.app`, `hook_relaunch.c` rewrites the command to relaunch through the macSteam launcher after a short delay, and strips injected dylibs from child environments except for the Steam client executable (`steam_osx`). This keeps a self-restart from dropping injection or accidentally injecting into crash/helper processes.

### Launch options shell shim

macOS Steam parses launch options with `V_ParseShellCommandLinePOSIX`, which does not treat a leading `NAME=value` as an environment assignment. NotProton and OnlineFix need lines like:

```text
WINEMSYNC=1 CX_GRAPHICS_BACKEND=d3dmetal %command%
```

macSteam hooks `V_ParseShellCommandLinePOSIX`:

- Only lines beginning with `NAME=value` are touched.
- Simple assignments are passed to `/usr/bin/env` so values with semicolons stay intact under Steam’s own splitter.
- More complex lines (quotes, `$`, pipelines, `;`) are quoted and wrapped in `/bin/sh -c`.
- All other launch lines go through unchanged.

This is also what prevents the `OS error 260` “failed to start process” failure from environment-prefixed options on macOS.

### Achievement and Cloud UI patching order

UI patches run at loader startup and again from installed-bundle paths where needed. They are written to be idempotent and size-preserving where Steam checks sizes:
- achievement patches are fixed-length search/replace with recovery backups,
- library-sharing patch writes in place at fixed offsets,
- Cloud errors patch uses a SHA-256-keyed original copy and same-length padding,
- What’s New transforms at read time rather than modifying the file.

---

## 15. Updates

### macSteam updates (Sparkle)

- The app uses Sparkle with the feed URL and EdDSA public key from `Info.plist` (`SUFeedURL`, `SUPublicEDKey`).
- Default check interval is 3 hours. First launch enables auto-check and auto-download; Settings can change both.
- The toolbar `UpdateBadge` mirrors Sparkle states: idle, checking, up-to-date, available, downloading, ready, failed.
- Network failures during background checks do not produce a scary badge; manual checks do report failures.
- `scripts/appcast-add.sh` signs and prepends a release to the Sparkle appcast. `scripts/make-dmg.sh` packages the release.
- `build.sh` signs the built app ad hoc with the stable designated requirement `=designated => identifier "com.macsteam.app"` instead of the changing cdhash. That lets macOS keep App Management and Full Disk Access grants attached to macSteam across rebuilds; after replacing an older build, if a permission still looks stale, toggle macSteam off/on in System Settings or remove and re-add it.

A macSteam app update also brings the bundled NotProton build and the rest of the embedded packages. On next launch, the startup coordinator re-syncs the deployed dylibs/Steam pin if needed.

### Steam client pin/update block

- The app pins Steam to build `1794536281` and blocks self-updates with `steam.cfg` so signatures and hooks stay aligned.
- On launch, `SteamReleaseCoordinator.synchronize()` compares the installed/deployed state and repairs or pins as needed.
- Repair Steam performs a clean Valve download and re-pins.
- If Valve ships a new client, macSteam will keep pinning to the supported build until a macSteam release updates the manifest/signatures.

### Other update sources

- **MacGameFix catalogs** — signed fix/native-installer catalogs update independently; recomp installers are fetched from their GitHub releases with size/SHA-256 verification; fix updates are offered by the catalog.
- **LuaTools/Hubcap** — live service data; manifests/fixes are fetched on demand rather than bundled.
- **OnlineFix fixes** — live from online-fix.me; the fix pack allows repair without redownloading, but a new fix version requires a new download.
- **CloudRedirect runtime** — the app checks installed runtime content against the bundled runtime and offers Update when the executable content or helper differs.

---

## 16. Data paths

### macSteam companion

| Path | Purpose |
|---|---|
| `~/Library/Application Support/macsteam/config.yaml` | Main runtime configuration |
| `~/Library/Application Support/macsteam/backups/` | Last 10 config backups |
| `~/Library/Application Support/macsteam/macsteam.log` | Runtime/app log |
| `~/Library/Application Support/macsteam/signatures/` | Native signature profile databases |
| `~/Library/Application Support/macsteam/lua/` | LuaTools Lua files |
| `~/Library/Application Support/macsteam/hubcap-lua/` | Hubcap Lua receipts/files |
| `~/Library/Application Support/macsteam/lua-tools-auth.json` | LuaTools OAuth tokens (mode 0600) |
| `~/Library/Application Support/macsteam/cloud.yaml` | Legacy snapshot cloud settings |
| `~/Library/Application Support/macsteam/cloud/` | Legacy snapshot save store |
| `~/Library/Application Support/macsteam/steam-library.json` | Cached local library snapshot |
| `~/Library/Application Support/macsteam/hubcap-refresh.request` | Live config refresh request |
| `~/Library/Application Support/macsteam/hubcap-refresh.ack` | Refresh acknowledgement |
| `~/Library/Application Support/macsteam/hubcap-runtime.apps` | Running Steam PID + active apps |
| `~/Library/Application Support/macsteam/dylib.version` | Deployed dylib version marker |
| `~/Library/Application Support/macsteam/onlinefix-install/` | Store-card → windowed app OnlineFix install handoff (`*.request.json`, `*.progress.log`, `*.response.json`) |
| `~/Library/Application Support/macsteam/fixes-request.json` | Store-card → macSteam Games/LuaTools-fix handoff request |

### Steam and injected libraries

| Path | Purpose |
|---|---|
| `/Applications/Steam.app/Contents/Info.plist` | `LSEnvironment:DYLD_INSERT_LIBRARIES` and OnlineFix env |
| `/Applications/Steam.app/Contents/MacOS/macsteam.dylib` | Main native dylib |
| `/Applications/Steam.app/Contents/MacOS/cloud_redirect.dylib` | CloudRedirect runtime |
| `/Applications/Steam.app/Contents/MacOS/notproton.dylib` | NotProton runtime |
| `/Applications/Steam.app/Contents/MacOS/onlinefix.dylib` | Optional legacy deploy, not injected |
| `~/Library/Application Support/Steam/steam.cfg` and `Steam.AppBundle/Steam/Contents/MacOS/steam.cfg` | Update block |
| `~/Library/Application Support/Steam/depotcache/` | `<depot>_<manifest>.manifest` files |
| `~/Library/Application Support/Steam/appcache/stats/` | `UserGameStatsSchema_<app>.bin`, `UserGameStats_<acct>_<app>.bin` |
| `~/Library/Application Support/Steam/userdata/<acct>/querycache/achievements/` | Cached achievement schema JSON |
| `~/Library/Application Support/Steam/userdata/<acct>/config/librarycache/<app>.json` | Library cache with achievements |
| `~/Library/Application Support/Steam/userdata/<acct>/config/librarycache/achievement_progress.json` | Achievement badge progress |
| `~/Library/Application Support/Steam/userdata/<acct>/<appid>/remote/` | Steam Cloud save folder |
| `~/Library/Application Support/Steam/steamapps/libraryfolders.vdf` | Library roots |
| `~/Library/Application Support/Steam/steamapps/appmanifest_<appid>.acf` | Installed app state |
| `~/Library/Application Support/Steam/steamapps/compatdata/<appid>/pfx` | NotProton/Wine prefix |
| `<game folder>/.macsteam-fix/<fix key>/record.json` and `*.bak` | LuaTools game-file fix undo record and backups |

### OnlineFix

| Path | Purpose |
|---|---|
| `~/Library/Application Support/OnlineFixManager/games.json` | Manager game list/fix records |
| `~/Library/Application Support/OnlineFixManager/routing.json` | Routed subset |
| `~/Library/Application Support/OnlineFixManager/installation.json` | Manager installation state |
| `~/Library/Application Support/OnlineFixManager/runtime/` | Per-build signature profiles |
| `~/Library/Application Support/OnlineFixManager/onlinefix.log` | OnlineFix log |
| `~/Library/Application Support/OnlineFixManager/backup/` | Whole-removal/backup archive |
| `<game folder>/.macsteam-onlinefix/recipe.json` | Per-game fix recipe |
| `<game folder>/.macsteam-onlinefix/payload/` | Kept fix payload for repair |
| `<game folder>/.macsteam-onlinefix/originals/**` | Original files replaced by the fix (legacy `.onlinefix-backup` copies are migrated here) |
| `<game folder>/**/*.onlinefix-removed` | Files moved aside |
| `<game folder>/**/*.onlinefix-photon-backup` | Original Photon IDs |
| `<game folder>/**/*.onlinefix-photonauth-backup` | Original managed Photon auth assembly |

### NotProton, MacGameFix, CloudRedirect, CrossOver

| Path | Purpose |
|---|---|
| `~/Library/Application Support/notproton/` | NotProton support: runners, plugins, signatures, templates, tools |
| `~/.config/notproton/` | NotProton config (unless `XDG_CONFIG_HOME` set) |
| `~/Library/Application Support/MacGameFix/` | MacGameFix support/downloads/state/catalog |
| `~/.config/notproton/plugins` / `~/Library/Application Support/notproton/plugins` | Plugin rows/libraries seen by NotProton/MacGameFix |
| `~/Library/Application Support/CloudRedirect/config.json` | CloudRedirect provider/config |
| `~/Library/Application Support/CrossOver/` | CrossOver bottles/application support |
| `~/Library/Application Support/Bridgeplay/` | Bridgeplay support |
| `~/Library/Application Support/notproton/gdk/` | Staged Xbox GDK runtime/shims/fixture scripts from the app payload |
| `/Library/PrivilegedHelperTools/io.github.macgamefix.fans` | Optional fans helper (only if installed) |
| `/Library/PrivilegedHelperTools/io.github.macgamefix.btlink` | Optional Bluetooth link helper daemon (version 6) |
| `/Library/LaunchDaemons/io.github.macgamefix.btlink.plist` | Bluetooth link LaunchDaemon (load, every 60 s, watches device list/pads) |
| `/Library/Application Support/MacGameFix/btlink/` | Bluetooth helper state (`pads`, `status`, `renamed`, `restarts`, `devices-before.plist`, `asked`) |
| `/Library/Bluetooth/Library/Preferences/com.apple.MobileBluetooth.devices.plist` | Protected Bluetooth device list; helper changes selected pad names to “Car Kit” |
| `~/Library/Caches/notproton/` | Valve package/winetricks download cache |

---

## 17. Command line, tests and building

### App command-line modes

`MacsteamApp` accepts these modes before opening the window (from `main.swift`, `OnlineFixCommand`, NotProton and MacGameFix entry points):

| Mode | What it does |
|---|---|
| `--install` | Runs the non-window Install: CrossOver activation, NotProton install, macSteam deploy, MacGameFix NotProton plugins. |
| `--install-cloud-redirect` | Installs CloudRedirect’s runtime into Steam. |
| `--cloud-sync push\|pull` | Headless legacy Cloud snapshot push/pull (WebDAV/Google/OneDrive). |
| `--onlinefix-sync` | Writes OnlineFix manager list/toggles into `config.yaml` and exits. |
| `--uninstall-onlinefix [--keep-gamefiles]` | Removes OnlineFix only, leaving macSteam/NotProton/CloudRedirect. |
| `--onlinefix-install <appid> [--name <name>]` | Installs one game’s OnlineFix headlessly. |
| `--onlinefix-uninstall <appid> [--name <name>]` | Restores one game and updates routing. |
| `--onlinefix-diagnose <appid>` | Read-only diagnosis/plan for a game. |
| `--onlinefix-repair <appid>` / `--onlinefix-repair --all` | Re-applies fix packs/Photon state. |
| `--onlinefix-routing-only <appid>` | Keeps the game’s own Steam API and relies on routing. |
| `--onlinefix-mac-patch <folder> [--apply\|--off]` | Inspect/apply/remove native Mac bundle patch. |
| `--onlinefix-photon-audit <appid>` | Read-only Photon route evidence. |
| `--onlinefix-photon <appid>` | Reads the game’s Photon log and reports verdict. |
| `--onlinefix-photon-auth <appid> [--apply\|--off\|--strip]` | Inspect/patch managed Photon auth type. |
| `--onlinefix-photon-chain <appid>` | Installs/verifies the BepInEx Photon chain. |
| `--photon-ids <appid>` | Lists Photon IDs found in a game and what the automatic patch would do. |
| `--photon-swap <appid> [--id <guid>]` | Explicit Photon ID replacement. |
| `--diagnose-playing` | Read-only report of what Steam says is running. |
| `--hubcap-store-bridge` | Internal headless CEF storefront bridge helper. |
| `--mgf-agent` | Immediate no-op exit; macSteam does not use the menu-bar agent. |
| `--rebuild-prefix <prefix> <tool>` / `--remove-everything` | NotProton lifecycle modes handled by `NotProtonLaunch`. |
| MacGameFix report/agent modes (`--games-report`, `--games-report-json`, `--games-rows`, etc.) | Used by MacGameFix diagnostics/tests. |

`MACSTEAM_LAUNCHER_APP` can override the launcher path used by the relaunch hook (defaults to `/Applications/macSteam.app`).

### Tests

From `Makefile` and the repo docs:

```sh
make                       # build and ad-hoc sign out/macsteam.dylib
make test                  # native probes + OnlineFix config tests + app tests
make test-license
make test-family
make test-launch-options
make test-manifest
make test-onlinefix
swift test --package-path macsteam-app
```

Native probes cover licenses, family packet/ownership behavior, launch-option shell matching, manifests, OnlineFix config/runtime and ticket refresh. App XCTest covers config/store/hubcap/install state/OnlineFix routing/Steam UI compatibility, etc. Script tests include:

```sh
python3 scripts/tests/cloud_errors.py /path/to/steamui/sp.js
python3 scripts/tests/library_sharing.py
python3 scripts/tests/signatures.py
python3 scripts/tests/achievui_page.py
python3 scripts/tests/stats_owner_limit.py
python3 scripts/tests/ui_patch_order.py
node scripts/tests/store_onlinefix_scan_ui.cjs
node scripts/tests/store_fixes_ui.cjs
node scripts/tests/hubcap_store_ui.cjs
zsh macgamefix/app/test-btlink.sh
```

### Building a release

- `./build.sh` builds the integrated app at `dist/macSteam.app` using the pinned NotProton components, stages the GDK payload, rebuilds the Bluetooth link helper for macSteam (`SMAuthorizedClients` naming `com.macsteam.app`) and signs the app with the stable `identifier "com.macsteam.app"` designated requirement.
- `./scripts/make-dmg.sh` creates the DMG.
- `./scripts/appcast-add.sh` signs/prepends the advisory to `appcast.xml`.
- Version is defined in `src/version.h`; 0.8.65 is the current release.

---

## 18. Limits, risks and current caveats

1. **Local client only.** Ownership, licenses, DLC, packages, manifest request codes and tickets are spoofed or injected inside this Mac’s Steam. Valve’s servers do not consider the account the owner. Other PCs/accounts do not inherit the games.
2. **Manifest/CDN dependency.** Steam can download only while Valve’s CDN serves the exact depot manifests and macSteam can obtain keys/request codes. A delisted depot, removed CDN file, changed manifest, failed provider or changed Steam build can break an add/download.
3. **Account risk.** The README says everything added is local and usually not noticed, but downloading content from Valve’s CDN through a modified client still carries risk. This is not a guarantee.
4. **OnlineFix and anti-cheat.** OnlineFix is experimental. Kernel/server anti-cheat (EAC/BattlEye) and protected backends can refuse or ban; macSteam diagnosis flags some of these (`OF004`) but cannot make them accept. Don’t use it in competitive/protected games you care about.
5. **OnlineFix/Photon changes.** OnlineFix fixes come from a third-party file server and game updates can break routing/auth. The pipeline supports diagnosis, backups, repair and native Mac patches, but live online play is not guaranteed for every title. Microsoft Store/GDK fixes such as PEAK’s are allowed with the bundled Xbox GDK runtime layer and show no Microsoft/Xbox sign-in warning; PEAK keeps its own Photon IDs and Steam-auth route. Titles that require a real Microsoft/Xbox account sign-in (for example Minecraft Dungeons) still cannot sign in through the offline GDK fixtures. R.E.P.O. and PICO PARK 2 have dedicated patch paths but depend on the game’s current files and Photon app registration.
6. **Family bypass is protocol-level.** It drops family packets (`EMSg 9406` and the group running-apps service method) and rewrites ownership/expiry fields in memory for configured apps. It works in testing for concurrent play without the warning or termination, but Valve can change Steam Families or detect the modified client. It does not change the actual family licence/server state. Check that the AppID is in `Apps` if a shared game is still stopped.
7. **Pinned Steam build.** Steam must stay on build `1794536281` while using macSteam; a new Valve client requires a new macSteam signature build. The update block is there for that reason.
8. **Cloud provider caveats.** CloudRedirect depends on the provider setup and credentials; Google Drive/OneDrive/R2/S3 setups can fail or need re-auth. This document does not assume unsupported fast-fail or retry behavior beyond the provider code. Legacy snapshot cloud is a fallback and is turned off when CloudRedirect is active.
9. **CrossOver activation.** CrossOver activation is a file-based experimental patch and is not a purchased licence. If CrossOver is updated/reinstalled or the activation file is removed, the app tries to reapply it at launch; NotProton still needs a working CrossOver build to make its compatibility tool.
10. **MacGameFix and plugin limits.** MacGameFix’s menu-bar agent is disabled inside macSteam, so fixes are installed manually from Game Fixes/Store cards or the Install flow, not automatically in the background. Some fixes require a first game launch so NotProton creates the prefix. Only supported catalog games are handled. Fans and Bluetooth helpers require an administrator install and must be removed before deleting MacGameFix. The Bluetooth helper additionally needs Full Disk Access for macSteam (the helper is attributed to macSteam in the macSteam build); without it the helper reports `no-access` and leaves pad names alone.
11. **App update / rebuild.** `build.sh` signs macSteam with the stable designated requirement `identifier "com.macsteam.app"`, so App Management and Full Disk Access can persist across updates. A build from before that change, or a macOS that still shows a stale entry, may need the permission toggled off/on or macSteam removed and re-added. If direct writes to Steam are denied, Install falls back to an authorized shell. macOS 26/Apple Silicon is required.

---

## 19. Where to read more

The repository has deeper historical and implementation notes alongside this guide:

- [`README.md`](../README.md) — user-facing overview, setup, screenshots and release link.
- [`DEVELOPERS.md`](../DEVELOPERS.md) — build/test/release workflow and Sparkle publishing.
- [`docs/codebase-guide.md`](codebase-guide.md) — detailed source architecture, hook walkthroughs, OnlineFix pipeline, CloudRedirect, MacGameFix/NotProton integration and invariants.
- [`docs/onlinefix-handover.md`](onlinefix-handover.md) — OnlineFix history, Photon findings, R.E.P.O./PEAK notes, routing and test data paths.
- [`docs/onlinefix-errors.md`](onlinefix-errors.md) — historical `OFnnn` finding/remediation reference; `onlinefix/Sources/OnlineFixApp/FixDiagnosis.swift` is authoritative for current levels (GDK notices, retired codes).
- [`docs/luatools-fixes.md`](luatools-fixes.md) — LuaTools manifest/fix archive structure and categories.
- [`gdk/README.md`](../gdk/README.md) — Xbox GDK runtime layer, prebuilt payload, shims and tests.
- [`vendor/cloudredirect/MACOS-PORT.md`](../vendor/cloudredirect/MACOS-PORT.md) — CloudRedirect macOS port, runtime/installer behavior and update rules.
- [`macgamefix/docs/app.md`](../macgamefix/docs/app.md), [`fixes/`](../macgamefix/docs/fixes/), [`engine`](../macgamefix/docs/engine/), [`recomp.md`](../macgamefix/docs/recomp.md), [`notproton.md`](../macgamefix/docs/notproton.md), [`bluetooth-link.md`](../macgamefix/docs/bluetooth-link.md) — MacGameFix catalog, fixes, engine, recomp, NotProton and Bluetooth-helper behavior.
- [`src/`](../src/) — the native dylib source; [`macsteam-app/Sources/MacsteamApp/`](../macsteam-app/Sources/MacsteamApp/) — the companion app.
