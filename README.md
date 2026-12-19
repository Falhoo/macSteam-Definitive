# macSteam Definitive

<p align="center">
  <img src="docs/images/hero.svg" alt="macSteam Definitive — the unified Steam companion for Apple silicon" width="100%">
</p>

<p align="center">
  <a href="https://github.com/Falhoo/macSteam-Definitive/releases/latest"><img src="docs/images/buttons/download.svg" alt="Download DMG"></a>
  <a href="#quick-start"><img src="docs/images/buttons/install.svg" alt="Quick Start"></a>
  <a href="https://github.com/Falhoo/macSteam-Definitive/releases"><img src="docs/images/buttons/releases.svg" alt="Releases"></a>
  <a href="https://github.com/Falhoo/macSteam-Definitive/issues/new"><img src="docs/images/buttons/issues.svg" alt="Report an Issue"></a>
</p>

<p align="center">
  <img alt="Release" src="https://img.shields.io/github/v/release/Falhoo/macSteam-Definitive?style=for-the-badge&amp;label=release&amp;labelColor=0F172A&amp;color=2563EB">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-0EA5E9?style=for-the-badge&amp;labelColor=0F172A">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-ARM64-10B981?style=for-the-badge&amp;labelColor=0F172A">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-6-7C3AED?style=for-the-badge&amp;labelColor=0F172A">
  <img alt="License" src="https://img.shields.io/badge/License-AGPL--3.0-3B82F6?style=for-the-badge&amp;labelColor=0F172A">
  <img alt="Stars" src="https://img.shields.io/github/stars/Falhoo/macSteam-Definitive?style=for-the-badge&amp;labelColor=0F172A&amp;color=F59E0B">
</p>

<p align="center">
  <strong>One polished macOS companion for Steam — unlock, play, fix, route and sync without leaving the app.</strong><br>
  macSteam · OnlineFix · NotProton · MacGameFix · CloudRedirect · LuaTools &amp; Hubcap<br>
  <sub>The Definitive fork of macSteam, with credit to <a href="https://github.com/crghofficial/macsteam">Selectively11</a>, <a href="https://github.com/NotProtonNot/NotProton">NotProtonNot</a>, <a href="https://github.com/MathiasKowoll/MacGameFix">MathiasKowoll</a> and <a href="https://github.com/ElfariaKensington">ElfariaKensington</a>.</sub>
</p>

> [!IMPORTANT]
> Requires **Apple silicon** and **macOS 26 or later**. Intel Macs are not supported. A Steam installation at `/Applications/Steam.app` is required for everything macSteam installs into Steam. A valid original game licence is still required for the games you play.

> [!WARNING]
> Release builds are **ad hoc signed and not Apple-notarized**. On first launch macOS may ask you to approve the app in **System Settings → Privacy & Security**. Only approve a download you trust. OnlineFix, CloudRedirect and the CrossOver activation are experimental and not condoned as a replacement for buying the games and CrossOver you use.

---

## Contents

- [Highlights](#highlights)
- [Screenshots](#screenshots)
- [Feature Tour](#feature-tour)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick Start](#quick-start)
- [Usage Guide](#usage-guide)
- [Troubleshooting](#troubleshooting)
- [Building from Source](#building-from-source)
- [Publishing Updates](#publishing-updates)
- [Credits and License](#credits-and-license)

---

## Highlights

| Module | What it brings |
| --- | --- |
| **macSteam** | Steam injection, the LuaTools and Hubcap storefronts, LuaTools game fixes, the merged Games hub, store cards inside Steam's own store pages, achievement lists and badges, Steam Cloud fixes, launch-option and compatibility controls, repair tools and Steam build pinning. |
| **OnlineFix** | My Games and Add Games, per-game OnlineFix patch routing, PE-level diagnosis, install plans, post-install audit, repair packs, launch-test runs, Photon multiplayer routing and AppID 480 handling with a per-game **Keep real AppID** escape hatch. |
| **NotProton** | Steam Play on macOS through CrossOver, prefix and backup management, plugin-host coverage and a guided CrossOver install/activation step. |
| **MacGameFix** | Per-game fixes, NotProton plugin improvements, Wine modules, DualSense Game Feel, fan control, native Apple silicon recomps and privacy-friendly game reports. |
| **CloudRedirect** | A cloud-save runtime deployed into Steam with local, custom-folder, Google Drive, OneDrive, Cloudflare R2 and S3-compatible storage, plus its own window for games, backups and migration. |
| **Liquid Glass shell** | A native SwiftUI sidebar with light and dark appearance, shared state across pages, signed Sparkle automatic updates and a pinned Steam client build. |

---

## Screenshots

<p align="center">
  <img src="docs/images/screenshots/store.png" alt="Store page" width="100%">
  <br><sub><strong>Store</strong> — search Steam with LuaTools or browse the Hubcap library, right inside macSteam</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/steam-store-onlinefix.png" alt="Steam store page card with Add to library and Use OnlineFix" width="100%">
  <br><sub><strong>Steam store card</strong> — Add to library and Use OnlineFix directly on Steam's own store page</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/steam-store-onlinefix-missing.png" alt="Steam store page OnlineFix card when no online-fix.me folder is available" width="100%">
  <br><sub><strong>OnlineFix card states</strong> — clear status and install actions, including when no online-fix.me folder is found</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/game-fixes.png" alt="MacGameFix Game Fixes page" width="100%">
  <br><sub><strong>Game Fixes</strong> — MacGameFix's per-game fix manager with filters, fix state, special instructions and one-click install</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/status.png" alt="NotProton Status page" width="100%">
  <br><sub><strong>Status</strong> — Steam, NotProton and CrossOver status with repair, update blocking and compatibility controls</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/cloud-redirect.png" alt="Cloud Redirect overview window" width="100%">
  <br><sub><strong>Cloud Redirect</strong> — save sync overview across this Mac and cloud providers, with backups and migration tools</sub>
</p>

---

## Feature Tour

Every module runs **in process** inside the unified SwiftUI shell. Each project keeps its own source, version and licence, while the sidebar brings every page together under the **Library**, **macSteam**, **NotProton** and **MacGameFix** groups.

### macSteam

| Area | Capabilities |
| --- | --- |
| **Install & repair** | Deploys `macsteam.dylib`, its signatures, the OnlineFix runtime and CloudRedirect's runtime into `Steam.app`, restores them after a Steam update replaces the bundle, blocks Steam client updates, uninstalls cleanly and rebuilds a clean Valve client with **Repair Steam**. Also keeps Wine's `steamclient.dylib` bridge in place. |
| **Steam build pinning** | One client build is supported (currently `1794536281`). Install pins Steam to it, and every launch puts the client and the injected dylib back in step. |
| **Store** | Browse **LuaTools** and **Hubcap** behind one toolbar picker. Search Steam by game name or App ID with LuaTools (Discord sign-in, daily quota shown), or connect a Hubcap access key and load the library in pages of 100 to install Lua manifests directly. |
| **Games hub** | One **Games** page with **Library**, **OnlineFix**, **Add** and **Fixes** tabs. Library shows unlocked games and nested DLC with double-click **Properties**, right-click actions, removal and row-size controls. Add searches Steam by name, takes a raw App ID, or imports a `.zip`, folder or `.lua` file. |
| **Properties** | Three per-game tabs: **LuaTools Fixes** (install, reinstall, manifest install, drift warning, Uninstall), **OnlineFix** (install, test, cancel test, uninstall, open in manager) and **Compatibility** (NotProton's per-game options, read live from its plugin declarations and written into the game's Steam launch options). |
| **Fixes** | Search the LuaTools fix catalog by game, filter by tag, jump to a game from its Steam store page, see which fixes are installed or changed after a game update, and undo a fix with its backed-up files restored. |
| **Store cards** | A card on **Steam's own store page** for each game: add/install it through macSteam, remove it from Steam, or **Restart** after adding so the library and achievements appear. The same cards expose OnlineFix install/uninstall, LuaTools fixes and MacGameFix Fix/Recomp actions. |
| **Achievements** | Refreshes the achievement list for games Steam does not own: schema lookup through owners who do, owner discovery via reviews, local stats for earned progress, library-cache and library-grid percentage writers, and a patched "View all achievements" page. |
| **Cloud Saves** | Installs, updates or removes CloudRedirect's runtime in Steam and opens its setup window for sign-in, games, backups, cloud files and migration. Also keeps macSteam's older snapshot cloud (`cloud.yaml`) as a fallback with local or online accounts (WebDAV, Google Drive, OneDrive). |
| **Settings** | Lua source (LuaTools or Hubcap), LuaTools sign-in, hide the What's New shelf, hide Steam Cloud errors and update preferences. |
| **Core fixes** | Ownership and licence injection, tickets, manifests and depot keys, launch-option repair, package and DLC enumeration, shared-library presentation (hides "From the library of…" and the retirement notice without changing sharing), Cloud error hiding and automatic recovery after Steam replaces its bundle. |

> [!TIP]
> After installing or updating the dylib, restart Steam. If Steam updated itself and the bundle looks clean, **Repair Steam** or **Install → Reinstall** puts macSteam back.

### OnlineFix

OnlineFix Manager's pages live in the **Games** hub through the **OnlineFix** and **Add** tabs, with the per-game controls on **Properties → OnlineFix**.

| Area | Capabilities |
| --- | --- |
| **My Games** | Lists every game OnlineFix handles, with artwork, App ID, installed-fix state and warnings. Open the patch sheet or remove a game from the list. |
| **Add Games** | Search Steam by name or add by App ID with an optional name, or import from a file. A game does not need to be installed to be added, but a fix needs a real game folder to install into. |
| **Diagnose & plan** | Reads the game's executable and Windows binaries (architecture, imports, exports), fingerprints known OnlineFix layouts, and emits stable `OF…` findings, a reviewable fix plan and a post-install audit before and after files land. |
| **Repair pack** | Every installed fix writes `.macsteam-onlinefix/` in the game folder with a recipe and payload copies, so a repair, uninstall or restore works later without downloading the archive again. |
| **Launch routing** | Games with an installed fix route their session as **AppID 480** (Spacewar) with optional patches restoring the original startup, overlay, controller and stats identities. Games without a fix keep their own AppID. Per-game **Keep real AppID** turns routing off for games whose online play runs on Steam networking (SDR relay) instead of Spacewar. |
| **Photon multiplayer** | Inspects Photon application IDs, authentication type and managed assemblies, decides between Steam-auth, OnlineFix's shared app or the game's own app, and applies the matching patch when the evidence is clear. |
| **Test & uninstall** | **Test fix** launches the game, watches it, and records the outcome; **Uninstall** restores replaced files from their backups, removes added files, takes the game out of routing and drops its OnlineFix configuration. |

> [!NOTE]
> OnlineFix routing is integrated into `macsteam.dylib`; newer macSteam builds ship the OnlineFix dylib, profiles and `7zz` alongside it so nothing else has to be installed. LuaTools fixes and OnlineFix patch the same game files, so pick one for a given game.

### NotProton

| Area | Capabilities |
| --- | --- |
| **Status** | Shows whether Steam is present, the NotProton version, every CrossOver installation found (with build and version) and the current install state. Add or remove CrossOver installs, toggle the Steam update block, reset Steam's controller permission, or repair Steam. |
| **CrossOver** | Detects CrossOver, asks before doing anything, and activates it so NotProton can run Windows games without a CodeWeavers licence. We do not condone piracy — buying CrossOver at [codeweavers.com/store](https://www.codeweavers.com/store) is what keeps it coming. |
| **Prefixes** | Lists per-game Wine prefixes with game, tool, App ID, library and private size. Reveal or back up a prefix in place. |
| **Prefix Backups** | Lists backups with game, creation date and size, and lets you reveal, delete one or delete all of them. |
| **Steam Play engine** | Enables Steam Play on macOS through CrossOver with Rosetta and FEX tool variants, `lsteamclient` and `steam-shim` support, and runner compatibility patches kept inside NotProton's own support folder. |
| **Plugins** | NotProton's plugin declarations drive the **Properties → Compatibility** rows and the game-fix/plugin rows MacGameFix installs. |

### MacGameFix

| Area | Capabilities |
| --- | --- |
| **Game Fixes** | Finds supported games across Steam libraries, CrossOver bottles and extra folders, reports each game's fix state (absent, installed, outdated, partial, broken, not needed…) and installs or removes fixes with their installers. Search, filter, read special instructions and report whether a fix works. |
| **Fix management** | Keeps Marked fixes selected on their launch-option and plugin rows, reports when a fix or Steam update changes game files, and lets you reinstall fixes or restore them after a Steam update or game verification. |
| **Improvements** | Installs and manages NotProton plugins, engine fixes, Wine modules, video codecs, D3DMetal and DualSense support, compiled shader-cache options, and optional fans-at-full-speed while a game or recomp runs. |
| **Recomp** | Builds or installs native Apple silicon ports from the copy you own (Batman: Arkham Asylum, BioShock Infinite, DOOM, DOOM Eternal, Wolfenstein titles, Ori titles and more), with size and hash checks, updates, and optional Steam shortcuts. |
| **Game Feel** | Configures DualSense/DualSense Edge haptics, adaptive triggers, XInput vibration, Bluetooth-as-cable, full motor power and DualShock 4 mode globally or per game, with an effect tester and settings export. |
| **Store & Steam page cards** | Store rows and Steam's own store page show a **Fix** button for any supported game (and **Recomp** where a port exists), including a restart flow when a fix lives in a NotProton launch-option row and Steam must be closed to change it. |
| **Catalogs & reports** | Fixes, Wine modules and plugins update from signed catalogs without a new app build. **Game Report** inspects a game folder without changing it and writes a privacy-minded report ready for a GitHub issue. |

> [!TIP]
> MacGameFix fixes and OnlineFix can share a game folder: OnlineFix replaces the game's Steam emulator DLL, while MacGameFix's proxies forward every export to it. Install OnlineFix first, then the MacGameFix fix. LuaTools fixes patch the same files as OnlineFix — pick one.

### CloudRedirect

| Area | Capabilities |
| --- | --- |
| **Runtime** | Builds and ships `cloud_redirect.dylib`, its CLI helpers and credential helper; macSteam's **Install** deploys them into Steam and re-signs it, and the **Cloud Saves** page can install, update or remove the runtime on its own. |
| **Providers** | **Local storage**, **Custom folder**, **Google Drive**, **OneDrive**, **Cloudflare R2** and **S3-compatible** buckets. Providers that need a sign-in or credentials open CloudRedirect's own window. |
| **Games, backups & migration** | Cloud status per game, per-game namespaces, content-hash deduplication, pending-operation recovery and migration live in CloudRedirect's window; the Cloud Saves page is the quick control. |
| **Optional features** | Manifest pinning, Lua sync, achievement/stat sync and playtime tracking are part of its runtime and can be enabled independently of save redirection. |

### Unified shell and distribution

| Feature | Details |
| --- | --- |
| **Liquid Glass sidebar** | **Library** (Store, Games), **macSteam** (Install, Repair Steam, Settings, Cloud Saves), **NotProton** (Status, Prefixes, Prefix Backups, Bridge Play) and **MacGameFix** (Game Fixes, Improvements, Recomp, Game Feel) in a frosted window with keyboard navigation and a light/dark switch. Until the dylibs are installed, only the macSteam group is shown and the app opens on Install. |
| **Shared state** | Component models stay alive across page switches, so scans, installs and backups keep running while you navigate. |
| **Updates** | The app checks the Sparkle feed in `appcast.xml` and verifies every update with the Ed25519 key stamped into the build. The bundled NotProton and MacGameFix versions are stamped into the app's Info.plist. |
| **Headless helpers** | The same executable runs helper modes for background work: `--hubcap-store-bridge`, `--cloud-sync push\|pull`, `--onlinefix-install`, `--onlinefix-diagnose`, `--onlinefix-uninstall`, `--onlinefix-probe`, `--photon-ids` and `--install-cloud-redirect`, among others. |

---

## Requirements

| | Requirement |
| --- | --- |
| **Mac** | Apple silicon (arm64) |
| **macOS** | macOS 26 or later |
| **Steam** | A Steam installation at `/Applications/Steam.app` |
| **Optional** | CrossOver 26.3 or a supported CrossOver build for NotProton's Windows game execution |
| **Building** | Xcode 26 with Swift 6.2+, CMake, Git and Homebrew |

---

## Installation

1. Download **macSteam-0.8.48.dmg** from the [latest release](https://github.com/Falhoo/macSteam-Definitive/releases/latest).
2. Open the DMG and drag **macSteam.app** to **Applications**.
3. Eject the disk image, then launch the app from Applications. Do not run installation tasks from the mounted DMG.
4. If macOS blocks the ad hoc-signed build, approve it in **System Settings → Privacy & Security**.
5. Continue with [Quick Start](#quick-start) to inject macSteam into Steam and set up your store source and runner.

More narrative on OnlineFix, achievements, Steam Cloud and MacGameFix is in [README-MERGED.md](README-MERGED.md). A full source walkthrough is in [docs/codebase-guide.md](docs/codebase-guide.md).

---

## Quick Start

1. **Open the Install page** in the sidebar and click **Install**. macSteam supports one Steam build: if Steam is on another, choose **Update and Install** or **Downgrade and Install** to pin it.
2. Approve the macOS prompt (and any folder-access prompts) so macSteam can modify Steam. NotProton and CrossOver are set up first when present, then macSteam's dylib, the OnlineFix runtime and CloudRedirect's runtime are deployed into Steam.
3. **Choose your Lua source** in **Settings**: **LuaTools** with **Sign in with Discord**, or **Hubcap** and an access key.
4. **Add games** from **Store** (search by name or App ID) or from **Games → Add** (search, App ID, or import a `.zip`, folder or `.lua`). Or skip all of that and use the macSteam card on a game's Steam store page.
5. **Install game fixes** from **Games → Fixes** (LuaTools) or **MacGameFix → Game Fixes**; for OnlineFix games use **Games → OnlineFix** or **Properties → OnlineFix**.
6. **Set up a runner** in **NotProton → Status** if you want Windows games: install or activate CrossOver, then choose the compatibility tool for a game in **Steam → Properties → Compatibility**.
7. **Restart Steam** after adding games or changing the dylib so the library reloads and the injected libraries take effect.

---

## Usage Guide

### 1. First launch and Steam injection

1. Launch **macSteam.app**. With nothing installed yet, it opens on **Install**.
2. Click **Install**. macSteam activates CrossOver when found (asking first), installs NotProton's compatibility tool, copies `macsteam.dylib`, the OnlineFix runtime and `cloud_redirect.dylib` into `Steam.app/Contents/MacOS/`, updates Steam's `DYLD_INSERT_LIBRARIES` list and environment, blocks Steam client updates, and re-signs Steam.
3. Quit and reopen Steam if it is not restarted for you; the Library, NotProton and MacGameFix groups appear in the sidebar once the installed dylib is detected.
4. Steam client updates stay blocked: macSteam is built for one Steam build and pins it on every launch. A Steam update replaces the injected bundle; macSteam restores it automatically when it notices, or use **Install → Reinstall**.
5. **Repair Steam** replaces Steam with a clean copy of the current build and downloads it fresh; **Uninstall** removes macSteam's injected files while leaving Steam usable.

> [!NOTE]
> macSteam remembers the installed dylib version. An installed-but-older dylib shows as outdated on the Install page so you can reinstall after updating the app. The NotProton and MacGameFix versions bundled with the build are stamped into the app's Info.plist.

### 2. Store, Store cards and adding games

- **Store → LuaTools** — search Steam by name or App ID, see the remaining daily quota, add the game to your unlock list and download its Lua/manifest. **Store → Hubcap** — connect an access key, browse or search the library, load 100 more games at a time, and install a manifest straight away.
- **Steam store pages** — with macSteam running, the Store bridge injects a card into Steam's own Store page for each game. It offers **Install**/**Add** (or opens Steam's install dialog once the game is in your library), **Remove from Steam**, and **Restart** after an add. Adding a game restarts Steam and comes back to that game's page so its achievements load; the card also shows OnlineFix status, LuaTools fix availability and MacGameFix **Fix**/**Recomp** buttons.
- **Games → Library** — see everything macSteam unlocks, including nested DLC. Double-click a game (or right-click → **Properties…**) for its LuaTools Fixes, OnlineFix and NotProton Compatibility tabs. Select and press Delete, or right-click → **Remove**, to take a game out of the unlock list.
- **Games → Add** — search Steam by name, enter an App ID with an optional name, or drag/choose a `.zip`, folder or `.lua` file. Review what will be imported, remove entries you do not want, then **Import**.
- **Games → Fixes** — browse the LuaTools fix catalog per game, filter by tag, see applied fixes and drift after a game update, and install, reinstall, install manifests or uninstall them.

> [!TIP]
> Use **Settings → Hide Steam Cloud errors** to silence library Cloud error indicators and launch warnings without turning sync off; restart Steam for it to take effect.

### 3. OnlineFix

1. Open **Games → OnlineFix** to see **My Games** — the games OnlineFix knows about. Use **Games → Add** to add a game by Steam search or App ID.
2. Open a game's patch sheet (or **Properties → OnlineFix**) to install its fix: OnlineFix downloads the package from online-fix.me or uses an archive you choose, diagnoses the game, builds a plan, applies it and audits the result. The game must be installed first.
3. Press **Test fix** to launch the game and record whether it stays up and connects; any recognised failure gets a repair and retry. **Uninstall** restores the game's original files and removes the routing.
4. If a game's online play uses Steam's own networking (SDR relay) or its own Steam identity (steam lobbies, Photon Steam-auth), turn on **Keep real AppID** so the session is not remapped to Spacewar. Games without an installed fix are never remapped.
5. OnlineFix options are stored per game in `config.yaml`:

```yaml
OnlineFix:
  105600:
    KeepRealAppID: no
    StartupAppID: yes
    OverlayAppID: yes
    InputAppID: yes
    StatsAppID: yes
```

The session uses AppID 480 for networking while the optional patches restore the original startup, overlay, controller and stats identities. Only one routed game per Steam process is supported; restart Steam after changing the list.

> [!IMPORTANT]
> OnlineFix routing does not itself grant ownership, and some games need a real Steamworks session or specific Photon app. Read the fix's diagnosis and the notes in [docs/onlinefix-errors.md](docs/onlinefix-errors.md) and [docs/onlinefix-handover.md](docs/onlinefix-handover.md) when a game still will not connect.

### 4. Achievements

A game the account does not own otherwise shows no achievement list: Steam's library card reads an `achievements` entry written only for owned apps, and its stats request fails. macSteam:

- intercepts the user-stats request and points it at an account that owns the game, found through public reviews and cached per game, while stripping the owner's own progress from the reply;
- turns the schema on disk (`appcache/stats/UserGameStatsSchema_<appid>.bin`) plus your local stats into the library-cache entry and the library grid's `achievement_progress.json`;
- patches Steam's UI so the card loads when the total is zero and "View all achievements" falls back to the cached list;
- refreshes the library while Steam runs when a new game's schema arrives, instead of waiting for a restart.

Whatever you earn is recorded by Steam as usual. There is nothing to configure.

### 5. NotProton, CrossOver and Windows games

1. Install or activate CrossOver from **NotProton → Status** or the offer shown during **Install**. CrossOver is detected automatically; other installs can be added.
2. In Steam, right-click a Windows game and open **Properties → Compatibility**. Enable **Force the use of a specific Steam Play compatibility tool** and choose the NotProton/CrossOver tool. A game with both native macOS and Windows versions then downloads and runs the Windows build.
3. Use **Prefixes** to inspect or back up a game's Wine prefix, and **Prefix Backups** to reveal or delete old backups.
4. Per-game NotProton options (the rows a plugin declares) appear in macSteam under **Properties → Compatibility** and are written into the game's Steam launch options, using Steam's live API when Steam is open.
5. **Status → Repair Steam** or **Remove Everything** cleans up NotProton's integration when needed.

### 6. Cloud Saves

1. Open **Cloud Saves**. Under **Runtime**, click **Install** or **Update** to deploy CloudRedirect's runtime into Steam.
2. Choose a **Cloud service**: local storage, a custom/cloud-synced folder, Google Drive, OneDrive, Cloudflare R2 or S3-compatible.
3. Click **Provider setup** (or **Open Cloud Redirect…**) to sign in or enter credentials in CloudRedirect's own window, and to manage games, backups, cloud files and migration there.
4. Installing CloudRedirect's runtime turns macSteam's older snapshot cloud off so the two never write the same saves. The older system still works from `cloud.yaml`, with a local backup folder plus optional WebDAV, Google Drive or OneDrive account, and can be driven headlessly with `--cloud-sync push|pull`.

> [!WARNING]
> CloudRedirect is experimental save-sync software. Back up saves you care about before enabling cloud sync for a game.

### 7. MacGameFix workflow

1. Open **MacGameFix → Game Fixes**. Add any extra library folder, then **Scan**.
2. Select a supported game and install its fix. Quit the game first, and read **Special Instructions** when present.
3. Open **Improvements** to install NotProton plugins, engine fixes, codecs, DualSense support, shader options or fans-at-full-speed. Close Steam and the game before installing plugins.
4. Use **Game Feel** for DualSense haptics, triggers, vibration and per-game controller options.
5. Use **Recomp** to build or install native Apple silicon ports from your own copy of a supported game; supported ports can be added to Steam as shortcuts.
6. If a game misbehaves, open **Game Report**, choose the game, follow the pre-report checks, and save the report or open a pre-filled GitHub issue.

> [!TIP]
> A fix that lives in a NotProton launch-option row needs Steam closed to change. macSteam says so, quits Steam for a moment, applies the fix, and brings Steam back to the same page — for removal as well as installation.

### 8. Settings, updates and repair

- **Settings → Lua Source** picks LuaTools or Hubcap and signs you in or out of LuaTools.
- **Settings → General** holds **Hide What's New shelf** and **Hide Steam Cloud errors**.
- **Settings → Updates** controls automatic update checks and background download/install; the badge in the window's corner shows update state and opens Sparkle's window.
- **Install → Reinstall** re-deploys the dylibs after an app update or Steam client replacement; **Repair Steam** restores an unmodified Valve client.

---

## Troubleshooting

| Symptom | What to try |
| --- | --- |
| **Steam crashed or won't launch after an update** | Open **Install** and click **Reinstall**, or use **Repair Steam** to get a clean client, then install again. |
| **Install offers to update/downgrade Steam** | Steam is on a build other than the one macSteam supports. Let it pin the supported build. |
| **A game was added but is not in the library or has no achievements** | Use the card's **Restart** button (it relaunches Steam straight onto that game's page) or restart Steam. Make sure the game is still on the unlock list in **Games → Library**. |
| **Store card or store source does nothing** | Check the chosen Lua source and sign-in in **Settings**. Hubcap needs an access key; LuaTools needs a Discord sign-in. Check `~/Library/Application Support/macsteam/macsteam.log` for bridge and `[restart]` entries. |
| **OnlineFix game will not connect** | Open **Properties → OnlineFix**, run **Test fix**, read its diagnosis, and check **Keep real AppID** for games that need their real Steam identity. For Photon games, check the route findings and the notes in `docs/onlinefix-errors.md`. |
| **LuaTools fix and OnlineFix fix fight** | They patch the same files — uninstall one and keep the other for that game. |
| **MacGameFix fix says “Quit Steam first”** | The fix lives in a NotProton launch-option row. Accept the restart prompt and macSteam quits Steam, applies or removes the fix and relaunches it. |
| **Windows game does not launch through NotProton** | Confirm CrossOver is installed and activated in **NotProton → Status**, the tool is forced in **Steam → Properties → Compatibility**, and the prefix is intact under **Prefixes**. |
| **Cloud saves are not syncing** | Install or update CloudRedirect's runtime on the **Cloud Saves** page, finish provider setup in CloudRedirect's window, and make sure the game is managed there. |
| **Prompts about modifying Steam, drives or folders** | Allow macSteam under **System Settings → Privacy & Security → App Management** and accept the folder prompts for Desktop, Documents, Downloads, external and network drives. |
| **App cannot be opened after download** | Approve it in **Privacy & Security**. Releases are ad hoc signed, not notarized. |
| **Prompts about CrossOver's licence** | macSteam activates CrossOver without a CodeWeavers licence and tells you before anything is downloaded; buy CrossOver at [codeweavers.com/store](https://www.codeweavers.com/store) to support it. |

---

## Building from Source

Install **Xcode 26** (Swift 6.2+), **CMake** and **Git**, then from the repository root:

```sh
./build.sh
```

`build.sh`:

- resolves the pinned NotProton pair (`notproton/payload-version`, currently **1.3.1**) and applies the integration patches in `patches/`,
- builds the macSteam dylib (ARM64 C17, Dobby, with a stub for the non-arm64 slice) and ad hoc signs it,
- stages NotProton's payload and app, OnlineFix's resources, CloudRedirect's runtime (dylib, CLI helpers, credential helper), signatures and MacGameFix's catalog and installers into `macSteam.app`,
- writes the bundle's `Info.plist` with the component versions and Sparkle feed/key,
- produces the signed app at `dist/macSteam.app`.

Useful options:

```sh
./build.sh --notproton-latest            # newest NotProton source and components together
./build.sh --notproton-app PATH          # use a NotProton.app or NotProton.zip from elsewhere
./scripts/build.sh                       # just the native dylib → out/macsteam.dylib
```

Checks and tests:

```sh
make test                                # native probes + OnlineFix config/integration checks
swift test --package-path macsteam-app   # app XCTest suite (add --disable-sandbox for local deps)
swift test --package-path onlinefix      # OnlineFix scanner/plan/audit/Photon tests
swift test --package-path notproton/app  # NotProton package tests
python3 scripts/tests/cloud_errors.py /path/to/steamui/sp.js   # Cloud-error patch regression check
python3 scripts/tests/steam_compat.py    # signatures and UI patches against the current client
./scripts/onlinefix-lab.sh               # reset/probe/install/test loop for one OnlineFix game
```

The GitHub workflows (`.github/workflows/app.yml` and `release.yml`) run the same build on `macos-26` runners. `Build.command` is a convenience launcher for `./build.sh`. Keep upstream licence notices when redistributing; the app copies them into `Contents/Resources/Licenses`.

---

## Publishing Updates

Automatic updates use Sparkle. The app reads `SUFeedURL` (this repository's `appcast.xml` on `main` by default) and verifies each download with the Ed25519 public key stamped by `build.sh`. The private key lives in the maintainer's Keychain (`$SPARKLE_ACCOUNT`, default `ed25519`) or in `$SPARKLE_KEY_FILE`; never commit or upload it.

After building and uploading the DMG to a GitHub release:

```sh
./scripts/appcast-add.sh macSteam-0.8.41.dmg 0.8.41 \
  https://github.com/Falhoo/macSteam-Definitive/releases/download/v0.8.41/macSteam-0.8.41.dmg \
  notes.txt
```

The script signs the DMG with Sparkle's `sign_update`, checks the signature, and prepends the new item to `appcast.xml`. Commit and push `appcast.xml`; installed copies pick the update up on their next check. Each release must use the same key and a higher version number. Builds made with `MACSTEAM_FEED_URL=""` never update; `MACSTEAM_FEED_URL` and `MACSTEAM_SPARKLE_PUBLIC_KEY` can point a build at another feed.

The manual **Release** workflow (`.github/workflows/release.yml`) runs `./build.sh`, tests the packages, builds the DMG with `scripts/make-dmg.sh` and creates the GitHub release; add the appcast entry afterwards.

---

## Credits and License

**macSteam Definitive** is maintained by [Falhoo](https://github.com/Falhoo), built on macSteam by [Selectively11](https://github.com/crghofficial/macsteam) with upstream credit to all the projects below.

| Upstream project | Link |
| --- | --- |
| macSteam | [crghofficial/macsteam](https://github.com/crghofficial/macsteam) |
| NotProton | [NotProtonNot/NotProton](https://github.com/NotProtonNot/NotProton) |
| MacGameFix | [MathiasKowoll/MacGameFix](https://github.com/MathiasKowoll/MacGameFix) |
| OnlineFix / SomeAppOnlineFix | [ElfariaKensington/SomeAppOnlineFix](https://github.com/ElfariaKensington/SomeAppOnlineFix) |
| CloudRedirect | [ElfariaKensington/cloudredirect-macos](https://github.com/ElfariaKensington/cloudredirect-macos) |
| Dobby | [jmpews/Dobby](https://github.com/jmpews/Dobby) |
| Sparkle | [sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle) |

This repository is distributed under the **GNU Affero General Public License v3.0**; bundled and upstream components keep their own licences (NotProton is GPL-3.0-or-later plus component notices, MacGameFix is GPL-3.0-or-later, CloudRedirect is MIT, Dobby is Apache-2.0). See [LICENSE](LICENSE) and the `LICENSE` files inside each component folder for details.

<p align="center">
  <sub>See <a href="README-MERGED.md">README-MERGED.md</a> · <a href="docs/codebase-guide.md">codebase guide</a> · <a href="docs/luatools-fixes.md">LuaTools fixes</a> · <a href="https://github.com/Falhoo/macSteam-Definitive/releases">all releases</a></sub>
</p>
