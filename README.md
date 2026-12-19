<p align="center"><img src="docs/images/app-icon.png" alt="macSteam Definitive icon" width="128"></p>

# macSteam Definitive

**Steam, unlocked and finished on Apple silicon.**

macSteam Definitive works with the real Steam app on your Mac. Find and add games, fix and play them, manage OnlineFix, NotProton and MacGameFix, and sync saves without leaving one polished companion app.

**[⬇ Download the latest version](https://github.com/Falhoo/macSteam-Definitive/releases/latest)**

Works on every Apple Silicon Mac (M1 and later). Intel Macs aren't supported. Requires macOS 26 or later and a Steam installation at `/Applications/Steam.app`.

macSteam Definitive is a fork of [macSteam](https://github.com/crghofficial/macsteam) with NotProton, OnlineFix, MacGameFix and CloudRedirect built in, a Liquid Glass shell, and fixes and performance work on top. Credit and thanks to [Selectively11](https://github.com/crghofficial/macsteam), [NotProtonNot](https://github.com/NotProtonNot/NotProton), [MathiasKowoll](https://github.com/MathiasKowoll/MacGameFix) and [ElfariaKensington](https://github.com/ElfariaKensington).

> [!IMPORTANT]
> Requires **Apple silicon** and **macOS 26 or later**. A Steam installation at `/Applications/Steam.app` is required for everything macSteam installs into Steam. A valid original game licence is still required for the games you play.

> [!WARNING]
> Release builds are **ad hoc signed and not Apple-notarized**. On first launch macOS may ask you to approve the app in **System Settings → Privacy & Security**. Only approve a download you trust. OnlineFix, CloudRedirect and the CrossOver activation are experimental and not condoned as a replacement for buying the games and CrossOver you use.

## What it does

- **Unlock and add games.** Search Steam with LuaTools or browse Hubcap, add by App ID, or import a `.lua`, `.zip` or folder. The macSteam card on Steam's own store page adds a game with one click.
- **Play Windows games through NotProton.** Installs and activates CrossOver when available, adds NotProton's Steam Play compatibility tool, and manages prefixes, backups and per-game compatibility options.
- **Fix games.** MacGameFix installs supported game fixes, NotProton plugins, Wine modules, codecs, DualSense Game Feel, fans and native Apple silicon recomps. LuaTools fixes and OnlineFix routing live in the same app.
- **OnlineFix built in.** Diagnose, plan, install, test and uninstall OnlineFix patches, including Photon multiplayer routing and per-game **Keep real AppID**.
- **Achievements and cloud saves.** Refreshes achievement lists for unlocked games and syncs saves through CloudRedirect to local folders, Google Drive, OneDrive, R2 and S3-compatible storage.
- **Stays out of your way.** One SwiftUI sidebar keeps Library, OnlineFix, macSteam, NotProton and MacGameFix together, with shared state across pages, Sparkle updates and a pinned Steam client build.

## Screenshots

<p align="center">
  <img src="docs/images/screenshots/store.png" alt="Store page: search Steam with LuaTools or browse the Hubcap library" width="49%">
  <img src="docs/images/screenshots/game-fixes.png" alt="MacGameFix Game Fixes page with filters and per-game fix state" width="49%">
</p>
<p align="center"><sub><strong>Store</strong> · <strong>Game Fixes</strong></sub></p>

<p align="center">
  <img src="docs/images/screenshots/status.png" alt="NotProton Status page: Steam, NotProton and CrossOver status" width="49%">
  <img src="docs/images/screenshots/cloud-redirect.png" alt="Cloud Redirect overview: local saves, cloud saves and providers" width="49%">
</p>
<p align="center"><sub><strong>Status</strong> · <strong>Cloud Redirect</strong></sub></p>

<p align="center">
  <img src="docs/images/screenshots/steam-store-onlinefix.png" alt="Steam store page card with Add to library and Use OnlineFix" width="49%">
  <img src="docs/images/screenshots/steam-store-onlinefix-missing.png" alt="Steam store page OnlineFix card when no online-fix.me folder is available" width="49%">
</p>
<p align="center"><sub><strong>Steam store cards</strong> — Add to library and Use OnlineFix right on Steam's store page</sub></p>

## What you need

- A Mac with Apple Silicon (M1 or later)
- macOS 26 or later
- [Steam](https://store.steampowered.com/about/) installed in your Applications folder
- Optional: CrossOver 26.3 or a supported build for NotProton's Windows games
- Optional: LuaTools Discord sign-in or a Hubcap access key for the Store

## Get started

1. **Download** `macSteam-0.8.48.dmg` from the [latest release](https://github.com/Falhoo/macSteam-Definitive/releases/latest).
2. **Install:** open the downloaded file and drag **macSteam.app** into **Applications**. Don't run installation tasks from the mounted disk image.
3. **Open it:** the first time, macOS may say it can't verify the app. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. **Set up Steam:** macSteam opens on **Install** until its dylibs are in Steam. Click **Install** and approve the macOS prompts. If Steam is on a different build, let macSteam pin the supported one.
5. **Choose your Lua source** in **Settings**: sign in with **LuaTools** through Discord, or use **Hubcap** with an access key.
6. **Restart Steam** after installing or updating the dylib so the injected libraries take effect.

That's it. You only do this once.

## Add a game

1. Open **Store** and search Steam by name or App ID with LuaTools, or connect Hubcap and browse its library. Or open **Games → Add** to enter an App ID or import a `.lua`, `.zip` or folder.
2. Click add/install and follow the prompt. With macSteam running, the same actions are available on the game's **Steam store page** card.
3. If Steam is open, click **Restart** so the game appears in your library with its achievements ready.
4. Open **Games → Library** to see everything you added, including DLC. Double-click a game for **Properties → LuaTools Fixes**, **OnlineFix** and **Compatibility** tabs.

## Play Windows games with NotProton

Want to run a Windows game on your Mac? [NotProton](https://github.com/NotProtonNot/NotProton) runs it through CrossOver, and macSteam sets it up.

1. Open **NotProton → Status** and install or activate CrossOver when offered. CrossOver is detected automatically; add another installation with **Add CrossOver…**.
2. In Steam, right-click the game and open **Properties → Compatibility**. Enable **Force the use of a specific Steam Play compatibility tool** and choose the NotProton/CrossOver tool.
3. Per-game NotProton options appear in macSteam under **Properties → Compatibility** and are written into the game's Steam launch options.
4. Use **Prefixes** to inspect or back up a game's Wine prefix, and **Prefix Backups** to reveal or delete backups.

We do not condone piracy — buying CrossOver at [codeweavers.com/store](https://www.codeweavers.com/store) is what keeps it coming.

## Game fixes with MacGameFix

Open **MacGameFix → Game Fixes**, add any extra library folder if needed, then **Scan**. Select a supported game and install its fix; quit the game first and read **Special Instructions** when present.

- **Improvements** installs NotProton plugins, engine fixes, Wine modules, codecs, D3DMetal support, shader-cache options, DualSense support and optional fans-at-full-speed.
- **Game Feel** configures DualSense/DualSense Edge haptics, triggers, vibration, Bluetooth-as-cable, full motor power and DualShock 4 mode globally or per game.
- **Recomp** builds or installs native Apple silicon ports from your own copy of supported games, with size and hash checks and optional Steam shortcuts.
- **Catalogues and reports** update from signed catalogues without a new app build; **Game Report** inspects a game folder and writes a privacy-minded report for GitHub issues.

MacGameFix fixes, NotProton plugins and Wine modules are managed from the app. A fix that lives in a NotProton launch-option row needs Steam closed; macSteam says so, quits Steam for a moment, applies the fix and brings Steam back.

## OnlineFix

Open **Games → OnlineFix** for **My Games** and per-game patch sheets, or **Properties → OnlineFix**.

- **Diagnose and plan** reads the game's executable and Windows binaries, fingerprints known OnlineFix layouts, emits findings and a reviewable fix plan, then audits the files after install.
- **Launch routing** starts fixed games as **AppID 480** (Spacewar) with optional startup, overlay, controller and stats identity patches. Turn on **Keep real AppID** for games whose online play uses Steam's own networking.
- **Photon multiplayer** inspects Photon app IDs, auth type and managed assemblies and applies the matching patch when the evidence is clear.
- **Test and uninstall** launches the game to verify the fix, repairs recognised failures, and restores the original files on uninstall. Every fix keeps a repair recipe in `.macsteam-onlinefix/`.

OnlineFix routing is integrated into `macsteam.dylib`; the OnlineFix dylib, profiles and `7zz` ship with macSteam. LuaTools fixes and OnlineFix patch the same files, so pick one for a given game. OnlineFix routing does not grant ownership by itself; see [docs/onlinefix-errors.md](docs/onlinefix-errors.md) when a game still won't connect.

## Achievements

macSteam refreshes achievement lists for games the account doesn't own by finding an owner through public reviews, copying the schema into Steam's library cache, and patching Steam's UI so the card and **View all achievements** load even when progress is zero. Progress you earn is recorded by Steam as usual; there is nothing to configure.

## Cloud saves with CloudRedirect

Open **Cloud Saves** and click **Install** or **Update** under **Runtime**. Then choose a provider in **Provider setup** or open **Cloud Redirect…**:

- Local storage or a custom folder
- Google Drive or OneDrive
- Cloudflare R2 or an S3-compatible bucket

CloudRedirect has its own window for games, backups, cloud files and migration. Installing its runtime turns off macSteam's older `cloud.yaml` snapshot cloud so the two never write the same saves.

> [!WARNING]
> CloudRedirect is experimental save-sync software. Back up saves you care about before enabling cloud sync for a game.

## Good to know

- **Steam updates:** macSteam supports one Steam client build at a time and blocks Steam from updating itself. **Install → Reinstall** restores the injected files after a Steam update, and **Repair Steam** restores a clean Valve client.
- **LuaTools sign-in:** some Store results and fixes need a Discord sign-in in **Settings**. Hubcap needs an access key.
- **OnlineFix vs LuaTools:** they patch the same game files — install one or the other for a game.
- **OnlineFix + MacGameFix:** they can share a game folder. Install OnlineFix first, then the MacGameFix fix.
- **Permissions:** allow macSteam under **System Settings → Privacy & Security → App Management** and accept folder prompts for Desktop, Documents, Downloads and external/network drives.
- **Logs:** macSteam writes `macsteam.log` under `~/Library/Application Support/macsteam/`.
- **Settings and updates:** **Settings** picks LuaTools or Hubcap, hides the What's New shelf or Steam Cloud errors, and controls Sparkle update checks. The corner badge shows update state.
- **Headless helpers:** the same executable runs helper modes such as `--hubcap-store-bridge`, `--cloud-sync push|pull`, `--onlinefix-install`, `--onlinefix-diagnose`, `--onlinefix-uninstall`, `--onlinefix-probe`, `--photon-ids` and `--install-cloud-redirect`.

## Troubleshooting

<details>
<summary>App cannot be opened after download</summary>

Release builds are ad hoc signed, not notarized. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Only approve a download you trust.

</details>

<details>
<summary>Steam crashed or won't launch after an update</summary>

Open **Install** and click **Reinstall**, or use **Repair Steam** to restore a clean client, then install again. If **Install** offers to update or downgrade Steam, let it pin the supported build.

</details>

<details>
<summary>A game was added but is not in the library or has no achievements</summary>

Use the card's **Restart** button, which relaunches Steam onto that game's page, or restart Steam. Make sure the game is still on the unlock list in **Games → Library**.

</details>

<details>
<summary>Store card or store source does nothing</summary>

Check the chosen Lua source and sign-in in **Settings**. Hubcap needs an access key; LuaTools needs a Discord sign-in. Check `~/Library/Application Support/macsteam/macsteam.log` for bridge and `[restart]` entries.

</details>

<details>
<summary>OnlineFix game will not connect</summary>

Open **Properties → OnlineFix**, run **Test fix**, read its diagnosis, and check **Keep real AppID** for games that need their real Steam identity. For Photon games, check the route findings and the notes in [docs/onlinefix-errors.md](docs/onlinefix-errors.md).

</details>

<details>
<summary>LuaTools fix and OnlineFix fix fight</summary>

They patch the same files — uninstall one and keep the other for that game.

</details>

<details>
<summary>MacGameFix fix says “Quit Steam first”</summary>

The fix lives in a NotProton launch-option row. Accept the restart prompt and macSteam quits Steam, applies or removes the fix and relaunches it. For removal the same restart prompt appears.

</details>

<details>
<summary>Windows game does not launch through NotProton</summary>

Confirm CrossOver is installed and activated in **NotProton → Status**, the tool is forced in **Steam → Properties → Compatibility**, and the prefix is intact under **Prefixes**.

</details>

<details>
<summary>Cloud saves are not syncing</summary>

Install or update CloudRedirect's runtime on the **Cloud Saves** page, finish provider setup in CloudRedirect's window, and make sure the game is managed there.

</details>

<details>
<summary>Prompts about modifying Steam, drives or folders</summary>

Allow macSteam under **System Settings → Privacy & Security → App Management** and accept the folder prompts for Desktop, Documents, Downloads, external and network drives.

</details>

<details>
<summary>Prompts about CrossOver's licence</summary>

macSteam activates CrossOver without a CodeWeavers licence and tells you before anything is downloaded; buy CrossOver at [codeweavers.com/store](https://www.codeweavers.com/store) to support it.

</details>

## What's new in 0.8.48

- **UI fixes.** Library and OnlineFix pages are left-aligned, Game Fixes opens on the first click, and the OnlineFix/LuaTools recommendation prompts are gone. Page transitions, sidebar selection and hover animations are smooth again.
- **Faster, smoother UI.** Rows and cards in scrolling lists use lightweight translucent surfaces instead of live Liquid Glass; MacGameFix scans and art/name updates are batched off the main thread; page switching no longer hitches.
- **MacGameFix.** The menu-bar background agent and its setting were removed and are disabled permanently. Background scans and fix checks run off the main thread, and packaging verifies bundled payload hashes.
- **More fixes since 0.8.40.** Includes MacGameFix 2.1.1 updates, Bridgeplay, pinned Steam build updates, SLSsteam family fixes, OnlineFix, Steam compatibility, CloudRedirect and sign-in/credential fixes, plus a startup crash fix.

See [all releases](https://github.com/Falhoo/macSteam-Definitive/releases) for history.

## For developers

Building from source, tests, project layout and releasing are in [DEVELOPERS.md](DEVELOPERS.md). The source walkthrough is in [docs/codebase-guide.md](docs/codebase-guide.md); deeper notes live in [README-MERGED.md](README-MERGED.md), [docs/luatools-fixes.md](docs/luatools-fixes.md) and [docs/onlinefix-errors.md](docs/onlinefix-errors.md).

## Credits

- [crghofficial/macsteam](https://github.com/crghofficial/macsteam): the original macSteam, which this fork builds on.
- [NotProtonNot/NotProton](https://github.com/NotProtonNot/NotProton): Steam Play on macOS through CrossOver.
- [MathiasKowoll/MacGameFix](https://github.com/MathiasKowoll/MacGameFix): per-game fixes, improvements, recomps and plugin rows.
- [ElfariaKensington/SomeAppOnlineFix](https://github.com/ElfariaKensington/SomeAppOnlineFix): OnlineFix and SomeAppOnlineFix.
- [ElfariaKensington/cloudredirect-macos](https://github.com/ElfariaKensington/cloudredirect-macos): CloudRedirect.
- [jmpews/Dobby](https://github.com/jmpews/Dobby): inline hooking.
- [sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle): automatic updates.

## License

[AGPL-3.0](LICENSE), same as upstream. Bundled and upstream components keep their own licences (NotProton is GPL-3.0-or-later plus component notices, MacGameFix is GPL-3.0-or-later, CloudRedirect is MIT, Dobby is Apache-2.0); see `LICENSE` and the `LICENSE` files inside each component folder for details.
