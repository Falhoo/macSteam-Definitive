<p align="center"><img src="docs/images/app-icon.png" alt="macSteam Definitive icon" width="128"></p>

# macSteam Definitive

**Steam, very _Definitive_.**

macSteam Definitive works with the native steam app for mac. use lua games and add games directly to your library (we even have a complete onlinefix, wink wink)

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
heres a quick list of features!

- adding lua games to library (achivements work perfectly, so cool)
- cloud saves
- notproton (play windows games on the naitive steam client!)
- macgamefix (fix games that dont work properly, e.g dmc 5, buckshot roulette, Drunken Godess Reflux)
- steam family bypassing (you can play your families games at the same time as them)
- crossover licence crack
- complete onlinefix (archives from online-fix.me (everything works))
- luatools fixes
- liquid glass ui
- store page cards

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
alr the rest is kinda boring heres some quick steps

to add games - go on the steam store page of ur desired game, and click add to library lmao

for onlinefix - if a game has a fix just go to its store page and click add lmao

for cloud redirect just go in app and set it up, kinda simple, google drive might not work btw, i use onedrive

steam family bypass should just work no issues, now tested 100% working

MacGameFix - will allow you to patch some games that have some issues (like buckshot roullete having cracking audio and black screen glitches)

and there may or may not be a crossover crack, MAY (wink wink ;) )

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
real quick

will you get banned?

**probably not, everything that gets added is locally on steam, nothing is uploaded to valve, however you are still downloading the game from them, so theres always a risk, but 99.99999999999999999% they dont really care, also you wont get banned from using the onlinefix** (be risk of family bypass, im not sure but messing with that might get you banned, however i havent tested long enough to know)

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

macSteam Definitive is a fork of [macSteam](https://github.com/crghofficial/macsteam) with NotProton, OnlineFix, MacGameFix and CloudRedirect built in, a Liquid Glass shell, and fixes and performance work on top. 

> [!IMPORTANT]
> Requires **Apple silicon** and **macOS 26 or later**. A Steam installation at `/Applications/Steam.app` is required for everything macSteam installs into Steam. 

> [!WARNING]
>  On first launch macOS may ask you to approve the app in **System Settings → Privacy & Security**. Only approve a download you trust. OnlineFix, CloudRedirect and the CrossOver activation are experimental and not condoned as a replacement for buying the games and CrossOver you use.

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------


## What it does

- **Unlock and add games.** Search Steam with LuaTools or browse Hubcap, add by App ID, or import a `.lua`, `.zip` or folder. The macSteam card on Steam's own store page adds a game with one click.
- **Play Windows games through NotProton.** Installs and activates CrossOver when available, adds NotProton's Steam Play compatibility tool, and manages prefixes, backups and per-game compatibility options.
- **Fix games.** MacGameFix installs supported game fixes, NotProton plugins, Wine modules, codecs, DualSense Game Feel, fans and native Apple silicon recomps. LuaTools fixes and OnlineFix routing live in the same app.
- **OnlineFix built in.** Diagnose, plan, install, test and uninstall OnlineFix patches, including Photon multiplayer routing and per-game **Keep real AppID**.
- **Achievements and cloud saves.** Refreshes achievement lists for unlocked games and syncs saves through CloudRedirect to local folders, Google Drive, OneDrive, R2 and S3-compatible storage.
- **Stays out of your way.** One SwiftUI sidebar keeps Library, OnlineFix, macSteam, NotProton and MacGameFix together, with shared state across pages, Sparkle updates and a pinned Steam client build.

> Full walkthrough of every feature and how it works: [docs/how-everything-works.md](docs/how-everything-works.md)

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
## Screenshots

<p align="center">
  <img src="docs/images/screenshots/store.png" alt="Store page: search Steam with LuaTools or browse the Hubcap library" width="49%">
  <img src="docs/images/screenshots/store-detail.png" alt="Store detail page: game metadata, screenshots, library actions and OnlineFix status" width="49%">
</p>
<p align="center"><sub><strong>Store</strong> · <strong>Store detail</strong></sub></p>

<p align="center">
  <img src="docs/images/screenshots/game-fixes.png" alt="MacGameFix Game Fixes page with filters and per-game fix state" width="49%">
  <img src="docs/images/screenshots/status.png" alt="NotProton Status page: Steam, NotProton and CrossOver status" width="49%">
</p>
<p align="center"><sub><strong>Game Fixes</strong> · <strong>Status</strong></sub></p>

<p align="center">
  <img src="docs/images/screenshots/cloud-redirect.png" alt="Cloud Redirect overview: local saves, cloud saves and providers" width="49%">
  <img src="docs/images/screenshots/steam-store-onlinefix.png" alt="Steam store page card with Add to library and Use OnlineFix" width="49%">
</p>
<p align="center"><sub><strong>Cloud Redirect</strong> · <strong>Steam store card</strong></sub></p>

<p align="center">
  <img src="docs/images/screenshots/steam-store-onlinefix-missing.png" alt="Steam store page OnlineFix card when no online-fix.me folder is available" width="49%">
</p>
<p align="center"><sub><strong>Steam store card</strong> — OnlineFix card when no online-fix.me folder is available</sub></p>

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
## What you need

- A Mac with Apple Silicon (M1 or later)
- macOS 26 or later
- [Steam](https://store.steampowered.com/about/) installed in your Applications folder
- CrossOver or a supported build for NotProton's Windows games (the app auto-installs the latest CrossOver, trying a supported Preview build first when available)
- LuaTools Discord sign-in or a Hubcap access key for the Store

## Get started

1. **Download** `macSteam-0.8.64.dmg` from the [latest release](https://github.com/Falhoo/macSteam-Definitive/releases/latest).
2. **Install:** open the downloaded file and drag **macSteam.app** into **Applications**. Don't run installation tasks from the mounted disk image.
3. **Open it:** the first time, macOS may say it can't verify the app. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. **Set up Steam:** macSteam opens on **Install** until its dylibs are in Steam. Click **Install** and approve the macOS prompts. If Steam is on a different build, let macSteam pin the supported one.
5. **Choose your Lua source** in **Settings**: sign in with **LuaTools** through Discord, or use **Hubcap** with an access key.
6. **Restart Steam** after installing or updating the dylib so the injected libraries take effect.

build from source

run ./build.sh in terminal (cd to source directory)

(if you want a beta version for every build, just download the source of the most recent commit, it gets updated every time i make a change)

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
here are some quick credits, and thanks, not possible without chyall :)

- @Selectively11 (not on git anymore, thanks for cloudredirect and macsteam)
- @ElfariaKensington (ty for the cloudredirect port)
- @NotProtonNot (notproton is such a fucking cool software, thank you)
- @MathiasKowoll (MacGameFix is so so cool thanks for making that)
- @SkillzNoLogic (i woulda just stopped development if i had no one to talk to about, lmao thanks ag)

thanks guys lmao

----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
e-2.0); see `LICENSE` and the `LICENSE` files inside each component folder for details.
