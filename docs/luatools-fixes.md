# lua.tools fixes: what they are, and what taking them would cost

Investigated 2026-12-15, before building anything. lua.tools' "Denuvo fixes" page
(https://lua.tools/fixes) is the catalog macSteam's Store already lists. This is
what a fix actually is, and what an installer for it would have to do.

## What a fix is

Two independent downloads per fix, and the API names them:

- a **manifest**, `<appid>_<title>.lua` — a SteamTools script that grants the app
  (a fake package, an app list, sometimes depot keys). Nothing about it is macOS
  or Wine specific: it is the same thing macSteam's own `config.yaml` does.
- a **fix zip**, `<appid>.zip` — the game's own files, replaced. This is the part
  that matters here.

Both slots sit behind a lua.tools account: `GET /api/denuvo/download?fix=…&slot=…`
answers `401 Unauthorized` without one, then a short-lived signed R2 URL. The
listings and the fix metadata are public.

## The catalog's own categories

The tag list is the whole taxonomy, and each tag is a different kind of work:

| tag | what the zip does | notes |
|---|---|---|
| `Generic` | Steam emulator DLLs (`steam_api64.dll`, `winmm.dll` …) | the same shape as OnlineFix, minus the online part |
| `Online Fix` | an OnlineFix build | already handled by macSteam's OnlineFix integration |
| `voices38 (crack)` | replaces the game executable | the instructions say to run it from the game folder, not through Steam |
| `SteamTools Achievements Fix` | SteamTools' achievement plumbing | macSteam reads the schema Steam already has on disk, so this is mostly redundant |
| `Ubisoft`, `Rockstar Games` | a vendor launcher (`Launcher.exe`, Ubisoft Connect stub) that starts the game | "run the game with **Launcher.exe** from game folder" is in the descriptions |

The descriptions are the install instructions, and they are already written for
something that is not Steam: "Apply / Extract and play!", "open from game folder
and not launch through steam", "run the game with Launcher.exe".

## What macSteam already has

Almost all of the mechanics, which is why this is a plausible feature and not a
research project:

- `SteamFixInstaller.apply(zipData:…)` backs up and applies a zip into a game
  folder and keeps a record so it can be reverted (`health(of:)`,
  `appliedFixes(…)` are the audit side).
- Wine DLL preferences have a durable home now: a NotProton plugin row
  (`onlinefix/Sources/OnlineFixApp/PluginOverrides.swift`, `overrides = …`), which
  is where a `Generic` fix's DLLs belong.
- A launch that is not the game's own executable is already modelled: NotProton
  plugin rows carry `launch`, `present` and `prelaunch`, and macSteam's
  `keepRealAppID` handles a replaced exe.
- LuaTools sign-in exists (`LuaToolsAuth.swift`), with the daily-limit and
  download-size handling the download slot needs.

## What is missing

1. **No way to read a zip's intent.** Nothing in a fix says "this replaces the
   exe" or "launch through `Launcher.exe`" in machine-readable form — only the
   free-text description and the tags. Either the tags are trusted (fragile: a
   mis-tagged `Generic` fix that replaces the exe would break a launch) or the zip
   is inspected after download (safer: an exe present beside the game's own exe is
   a launch change, DLLs are overrides).
2. **Vendor launchers.** A `Rockstar Games` fix needs the game started through
   `Launcher.exe`, and Rockstar's launcher needs its own runtime; some of these
   are the same DLL-override problem, some are not (Rockstar's social club is a
   separate install).
3. **The exe replacement and Steam.** Steam will still launch the old executable
   from its app manifest. A `voices38` fix needs either a launch-option change to
   the new exe or a rename, and the app manifest must not be rewritten (Steam
   "Validating" would fight it).
4. **Denuvo fixes are version-specific.** A fix is tied to a game build; an update
   after the fix breaks it, and the user gets an unexplained crash. Steam must be
   held at the fixed build (that is what the manifests' depot pinning is for, and
   macSteam currently pins nothing).
5. **Auth and rate limits.** Downloading needs an account and counts against a
   daily limit shared with the lua.tools website, so an automatic "install fix"
   can fail halfway for reasons that are not the game's fault.

## Recommendation, in order

1. **Ship the tag-driven split first, for `Generic` and `Online Fix` only.** Those
   are the two where the work is already understood: DLLs into the folder, names
   into a plugin row, launch untouched. `Online Fix` fixes should skip
   macSteam's own OnlineFix path so the two do not both patch an exe.
2. **Then zip inspection, and `voices38`.** After the download, list the zip:
   an `.exe` that is not the game's own is a launch change (`launch` on the row,
   `keepRealAppID` off), `.dll` names are overrides. Give the row a "run from the
   game folder" flag so the Store can offer a plain "Start" that skips Steam.
3. **Leave the `.lua` manifest unused** unless the app must appear in the library:
   macSteam's own spoofing already does that, and importing a SteamTools manifest
   would mean a second, competing source of truth.
4. **`SteamTools Achievements Fix`: do nothing.** macSteam's schema reader and
   client stat cache already produce achievements for these games.
5. **Pin the build for Denuvo titles** before offering their fixes at all,
   otherwise the first game update turns the fix into a crash report.

Effort: step 1 is a day (catalog → tags → existing installer + plugin rows); step
2 is two, mostly in reading zips safely; steps 3–5 are small once 2 exists.
