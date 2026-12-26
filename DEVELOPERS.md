# Building from source

Install **Xcode 26** (Swift 6.2+), **CMake** and **Git**, then from the repository root:

```sh
./build.sh
```

`build.sh`:

- resolves the pinned NotProton pair (`notproton/payload-version`, currently **1.3.2**) and applies the integration patches in `patches/`,
- builds the macSteam dylib (ARM64 C17, Dobby, with a stub for the non-arm64 slice) and ad hoc signs it,
- stages NotProton's payload and app (including the Xbox GDK runtime payload from `gdk/`), OnlineFix's resources, CloudRedirect's runtime (dylib, CLI helpers, credential helper), signatures, and MacGameFix's catalogue and installers into `macSteam.app`,
- writes the bundle's `Info.plist` with the component versions and Sparkle feed/key,
- verifies the bundled MacGameFix payload hashes,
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

# Publishing updates

Automatic updates use Sparkle. The app reads `SUFeedURL` (this repository's `appcast.xml` on `main` by default) and verifies each download with the Ed25519 public key stamped by `build.sh`. The private key lives in the maintainer's Keychain (`$SPARKLE_ACCOUNT`, default `ed25519`) or in `$SPARKLE_KEY_FILE`; never commit or upload it.

After building and uploading the DMG to a GitHub release:

```sh
./scripts/appcast-add.sh macSteam-0.8.62.dmg 0.8.62 \
  https://github.com/Falhoo/macSteam-Definitive/releases/download/v0.8.62/macSteam-0.8.62.dmg \
  notes.txt
```

The script signs the DMG with Sparkle's `sign_update`, checks the signature, and prepends the new item to `appcast.xml`. Commit and push `appcast.xml`; installed copies pick the update up on their next check. Each release must use the same key and a higher version number. Builds made with `MACSTEAM_FEED_URL=""` never update; `MACSTEAM_FEED_URL` and `MACSTEAM_SPARKLE_PUBLIC_KEY` can point a build at another feed.

The manual **Release** workflow (`.github/workflows/release.yml`) runs `./build.sh`, tests the packages, builds the DMG with `scripts/make-dmg.sh` and creates the GitHub release; add the appcast entry afterwards.

# More documentation

- [docs/how-everything-works.md](docs/how-everything-works.md) — complete feature and mechanism guide
- [docs/codebase-guide.md](docs/codebase-guide.md) — source walkthrough
- [README-MERGED.md](README-MERGED.md) — detailed narrative for each module
- [docs/luatools-fixes.md](docs/luatools-fixes.md) — LuaTools fixes
- [docs/onlinefix-errors.md](docs/onlinefix-errors.md) — OnlineFix diagnosis notes
- [docs/onlinefix-handover.md](docs/onlinefix-handover.md) — OnlineFix handover notes
