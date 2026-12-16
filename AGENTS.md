# Repository Guidelines

## Project Structure & Module Organization

The Swift companion app lives in `macsteam-app/Sources/MacsteamApp/`, with pages in `UI/Pages/` and assets in `Resources/`. `glass-ui/` supplies shared components. Native C modules live in `src/core/`, `src/feats/`, `src/hooks/`, and `src/resolver/`. Integration packages are in `notproton/`, `onlinefix/`, and `macgamefix/`; third-party code is in `vendor/`. Tests live in `tests/`, `scripts/tests/`, and `macsteam-app/Tests/MacsteamAppTests/`. Consult `docs/` for integration notes. Treat `build/`, `out/`, `dist/`, and `backups/` as generated output or snapshots.

## Build, Test, and Development Commands

Use an Apple Silicon Mac with Xcode 26, Swift 6.2, and CMake. The companion UI targets macOS 26.

- `./build.sh`: build the integrated app at `dist/macSteam.app` using pinned NotProton components.
- `make`: build and ad hoc sign `out/macsteam.dylib`.
- `make test`: run native regression probes and OnlineFix configuration checks.
- `swift test --package-path macsteam-app`: run app XCTest tests with local package dependencies available.
- `python3 scripts/tests/cloud_errors.py /path/to/steamui/sp.js`: check Cloud UI patching against an unmodified Steam bundle.
- `open dist/macSteam.app`: launch the built application.

## Coding Style & Naming Conventions

Follow surrounding code: four-space indentation in Swift and C, and tabs for Makefile recipes. Use `UpperCamelCase` for Swift types and filenames, `lowerCamelCase` for members, and existing `sx_` prefixes for native APIs. Keep feature code in its corresponding module. Preserve C17 compatibility and address enabled compiler warnings. No repository-wide formatter configuration was identified.

## Testing Guidelines

Use XCTest classes named `*Tests.swift` for app behavior and `*_probe.c` for native regression probes. Cover changed behavior, including failure and recovery paths. Prefer temporary fixtures over modifying a live Steam installation. No numeric coverage threshold is specified.

## Commit & Pull Request Guidelines

This checkout has no root Git metadata, so historical commit conventions could not be verified. Use concise, imperative commit subjects. PR descriptions should explain the behavior changed, affected integrations, and validation commands and results. Link related issues and include screenshots for visible UI changes. Keep generated binaries and local credentials out of source changes.
