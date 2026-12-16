# macSteam Definitive: How the Code Works

Source walkthrough prepared December 17, 2026. This guide combines the conversation exported in `/Users/falhoo/Desktop/unspecified-request.md` with the source in this workspace. The export contains messages and proposed plans; it explicitly omits tool output, attachments, and much of the execution history. Historical success claims below are therefore labelled as historical. The current files determine what this checkout implements.

## Contents

- [1. Architecture and terminology](#1-architecture-and-terminology)
- [2. Repository and build](#2-repository-and-build)
- [3. Application startup and GUIs](#3-application-startup-and-guis)
- [4. Configuration and state ownership](#4-configuration-and-state-ownership)
- [5. Installation into Steam](#5-installation-into-steam)
- [6. Native macSteam startup and hooks](#6-native-macsteam-startup-and-hooks)
- [7. Library, packages, depots, and downloads](#7-library-packages-depots-and-downloads)
- [8. Store cards and adding games](#8-store-cards-and-adding-games)
- [9. Achievements](#9-achievements)
- [10. Steam Families and the bypass setting](#10-steam-families-and-the-bypass-setting)
- [11. OnlineFix installation and scanning](#11-onlinefix-installation-and-scanning)
- [12. OnlineFix plans, audit, and recovery](#12-onlinefix-plans-audit-and-recovery)
- [13. OnlineFix runtime routing](#13-onlinefix-runtime-routing)
- [14. Photon multiplayer](#14-photon-multiplayer)
- [15. Native Mac fixes and live connection tests](#15-native-mac-fixes-and-live-connection-tests)
- [16. NotProton and Windows game execution](#16-notproton-and-windows-game-execution)
- [17. NotProton plugins and compatibility settings](#17-notproton-plugins-and-compatibility-settings)
- [18. MacGameFix discovery, installation, and catalogs](#18-macgamefix-discovery-installation-and-catalogs)
- [19. Devil May Cry and interactions between fixes](#19-devil-may-cry-and-interactions-between-fixes)
- [20. CloudRedirect](#20-cloudredirect)
- [21. Older cloud backup code and Cloud UI patches](#21-older-cloud-backup-code-and-cloud-ui-patches)
- [22. Updates and differences from the conversation](#22-updates-and-differences-from-the-conversation)
- [23. Data paths and debugging](#23-data-paths-and-debugging)
- [24. Validation and unresolved work](#24-validation-and-unresolved-work)

## 1. Architecture and terminology

1. **macSteam is both a desktop application and an injected library.** The application manages installation and configuration. `macsteam.dylib` runs inside Steam and changes selected client behaviours. See [the app entry point](../macsteam-app/Sources/MacsteamApp/main.swift) and [the native loader](../src/core/loader.c).
2. **The desktop window embeds several projects.** Swift Package dependencies bring NotProton, OnlineFix, MacGameFix, CloudRedirect, GlassUI, and Sparkle into the host executable. These are source integrations with explicit embedding APIs, rather than a collection of external application windows. See [Package.swift](../macsteam-app/Package.swift).
3. **Steam is a separate process with separate state.** Changing a model in the companion app has no effect until something writes configuration, invokes Steam's UI API, deploys a component, or reaches an installed hook. This boundary explains many apparent “button worked, behaviour did not change” failures.
4. **NotProton supplies the Windows execution path.** It integrates compatibility tools with Steam and launches a Wine/CrossOver runner. CrossOver can be the engine inside a NotProton tool; the two names do not indicate mutually exclusive choices.
5. **OnlineFix and MacGameFix solve different problems.** OnlineFix handles multiplayer packages, their loading, identity routing, and some network authentication patches. MacGameFix handles known game/engine compatibility defects, codecs, controllers, shaders, and related settings. Both may affect the same game.
6. **CloudRedirect supplies another injected runtime.** Its cloud hooks, provider clients, metadata sync, CLI tools, and UI live under `vendor/cloudredirect/`. The host integrates them through Swift packages and installation wrappers.
7. **An AppID appears in several roles.** The game's real ID, the ID reported for an OnlineFix session, a depot ID, a package ID, and a Photon application ID are different identifiers. Photon IDs are not Steam AppIDs. Debugging requires tracking which layer reads each value.
8. **A successful local change proves only its own layer.** A library entry, copied DLL, running game window, authenticated Photon session, and joined room are progressively different results. The code contains distinct checks because none implies all the others.

```mermaid
flowchart TD
    Host[macSteam companion app] --> Config[Configuration and installation]
    Host --> GUI[Embedded SwiftUI modules]
    Store[Steam Store page cards] --> Bridge[Local CEF bridge]
    Bridge --> Host
    Config --> Steam[Steam process]
    Steam --> MS[macsteam.dylib and integrated OnlineFix hooks]
    Steam --> NP[notproton.dylib and compatibility tool]
    Steam --> CR[cloud_redirect.dylib]
    NP --> Runner[Wine or CrossOver runner]
    Runner --> Game[Windows game]
    GUI --> OF[OnlineFix game files and recipe]
    GUI --> MGF[MacGameFix catalog and plugins]
    OF --> Game
    MGF --> Runner
    CR --> Saves[Local or remote save provider]
```

## 2. Repository and build

9. **`src/` is the native macSteam implementation.** `core/` handles process startup and shared context; `resolver/` finds Steam functions; `hooks/` wraps those functions; `feats/` implements feature logic; `config/` parses settings; `onlinefix/` implements integrated routing.
10. **`macsteam-app/` is the host application.** `Sources/MacsteamApp/UI/Pages/` contains its native pages. The surrounding Swift files contain installers, service clients, configuration models, Store integration, launch-option management, and save support.
11. **The component directories remain meaningful.** `onlinefix/`, `notproton/`, `macgamefix/`, `glass-ui/`, and `vendor/cloudredirect/` each contain their own source and often their own build or test entry points. Understanding an embedded feature usually requires reading both the host adapter and the component.
12. **`./build.sh` assembles the full application.** It resolves the NotProton source/payload pairing, applies integration patches, builds the host, gathers MacGameFix resources, builds cloud and OnlineFix resources, writes bundle metadata, and signs the result. See [build.sh](../build.sh).
13. **NotProton includes prebuilt payloads.** `notproton/payload-version` identifies the pinned component version. A Swift rebuild alone does not rebuild every Wine bridge, detour, DLL, or native runtime shipped inside the app. The build script checks required payload files.
14. **The native Makefile builds the macSteam dylib.** It uses ARM64 C17 sources and Dobby, then combines the ARM64 library with an x86_64 stub into `out/macsteam.dylib`. The stub does not provide full Intel Mac support. See [Makefile](../Makefile) and [stub_x86_64.c](../src/stub_x86_64.c).
15. **Build output and deployment are separate.** `dist/macSteam.app` is the assembled application. Installing that into `/Applications/macSteam.app` replaces the companion app. Deploying its dylibs into `Steam.app` is another operation handled by its installer.
16. **The working root is authoritative for this guide.** The root has no Git metadata; `macsteam-repo/` is another checkout described as stale in the handover. Historical commit IDs in the conversation do not prove that this working root contains those revisions.

## 3. Application startup and GUIs

17. **`main.swift` first dispatches command-line modes.** The same executable can run headless operations such as cloud sync, OnlineFix installation/diagnosis/removal, Photon inspection, and component-specific commands. The normal window is created only after applicable command modes have been handled.
18. **`AppDelegate` wires the host together.** It loads configuration, installs OnlineFix routing callbacks, registers the Store bridge executable, starts updater integration, and handles navigation requests. See [AppDelegate.swift](../macsteam-app/Sources/MacsteamApp/AppDelegate.swift).
19. **AppKit owns the application/window lifecycle.** SwiftUI supplies the page content and glass shell. `NSHostingController` is the bridge where SwiftUI views are embedded into AppKit controllers. See [MainViewController.swift](../macsteam-app/Sources/MacsteamApp/MainViewController.swift).
20. **The main shell controls navigation and appearance.** [GlassShell.swift](../macsteam-app/Sources/MacsteamApp/UI/GlassShell.swift), [GlassSidebar.swift](../macsteam-app/Sources/MacsteamApp/UI/GlassSidebar.swift), and [DesignSystem.swift](../macsteam-app/Sources/MacsteamApp/DesignSystem.swift) define the host presentation. Shared reusable controls live in [GlassComponents.swift](../glass-ui/Sources/GlassUI/GlassComponents.swift).
21. **The Games page combines several older surfaces.** Its Library, OnlineFix, and Add sections reuse host/component views. Legacy page identifiers still exist as navigation aliases, so finding an old enum case does not mean the old sidebar structure remains visible. See [GamesPage.swift](../macsteam-app/Sources/MacsteamApp/UI/Pages/GamesPage.swift).
22. **NotProton shares its models across embedded pages.** `NotProtonEmbed` owns persistent status/prefix models and supplies views for status, prefixes, backups, and plugins. It also exposes installation into Steam. See [NotProton Embed.swift](../notproton/app/Sources/NotProtonApp/Embed.swift).
23. **OnlineFix similarly exposes a small host API.** `OnlineFixEmbed` owns an `AppModel`, provides manager pages, opens patch sheets, and exposes Store install/status operations. The host does not need direct access to every internal OnlineFix type. See [OnlineFix Embed.swift](../onlinefix/Sources/OnlineFixApp/Embed.swift).
24. **MacGameFix has its own shared model.** `MacGameFixEmbed` starts discovery, loads catalogs, exposes its pages, and lets Store actions invoke the same game-fix machinery. Embedded mode suppresses replacement of the host app by MacGameFix's standalone app updater. See [MacGameFix Embed.swift](../macgamefix/Sources/MacGameFixKit/Embed.swift).
25. **Per-game properties are an aggregation layer.** The host's properties window combines game-specific features, including OnlineFix and NotProton compatibility settings. UI state is only one representation; persistent settings live in the corresponding manager files or Steam launch options. See [AppsPropertiesWindow.swift](../macsteam-app/Sources/MacsteamApp/UI/Pages/AppsPropertiesWindow.swift).
26. **CloudRedirect's full setup remains a separate hosted window.** The Cloud Saves page exposes a smaller direct interface, while `CloudRedirectEmbed.openWindow()` presents upstream `ContentView` with a shared `BackendStore`. A consistent host shell does not automatically restyle every embedded upstream dialog.

## 4. Configuration and state ownership

27. **macSteam's main configuration is `config.yaml`.** [MacsteamConfig.swift](../macsteam-app/Sources/MacsteamApp/MacsteamConfig.swift) models app IDs, packages, depot keys, names/parents, OnlineFix options, UI toggles, and the family setting. [config.c](../src/config/config.c) reads the native runtime's subset.
28. **The parser is purpose-built.** The `.yaml` extension does not mean a general YAML engine is used. Swift serialization and native parsing must agree on the supported keys and indentation. Adding a Swift field alone does not teach the native runtime about it.
29. **`ConfigStore` controls writes.** It reloads changed disk content before mutation, writes atomically, tracks a content hash, and keeps a bounded backup history. This reduces accidental loss when another process also edits configuration. See [ConfigStore.swift](../macsteam-app/Sources/MacsteamApp/ConfigStore.swift).
30. **Library-affecting writes notify Steam.** Changes to app IDs, package IDs, or depot keys write `hubcap-refresh.request` and post a Darwin notification. Native reconciliation consumes the request and refreshes relevant library/package state. A setting-only change does not use that same activation key.
31. **OnlineFix's manager is the source of truth for its routing choices.** The manager emits `RoutingEntry` values, and the host merges them into native configuration. `games.json`, the routing projection, `config.yaml`, and the game's installed files have related but different jobs.
32. **Steam owns its launch options while running.** Writing `localconfig.vdf` alone can be overwritten by Steam's in-memory state. The recent compatibility change uses Steam's live API when available and serializes UI saves. Closed-Steam writes use the existing disk path.
33. **MacGameFix has independent state.** Its support directory holds automation settings, kept-game selections, agent state, catalogs, and plugin installation records. Those are not all represented in `config.yaml`. See `Paths` in [Core.swift](../macgamefix/Sources/MacGameFixKit/Core.swift).
34. **Credentials have separate storage.** Host Keychain helpers and CloudRedirect's credential broker/token storage serve different integrations. A diagnostic document should reference the mechanism, not dump OAuth tokens, API keys, cookies, or login configuration.

## 5. Installation into Steam

35. **`SteamInstaller` detects deployment state.** It checks for Steam, the injected dylib, injection-list membership, and bundled/deployed version records. Its status is about the Steam-side deployment, rather than merely whether the companion app exists. See [SteamInstaller.swift](../macsteam-app/Sources/MacsteamApp/SteamInstaller.swift).
36. **Installation changes Steam's application bundle.** Dylibs are placed in `Contents/MacOS`, and `LSEnvironment`/`DYLD_INSERT_LIBRARIES` select what Steam loads. The installer and component wrappers handle signing and injection-list composition. Uncoordinated plist replacement can drop another component.
37. **Steam updates can replace those files.** `repairIfReplaced()` uses prior deployment evidence to notice a missing dylib or lost injection entry, restores the NotProton dylib as appropriate, and reinstalls the macSteam deployment. This is distinct from repairing game files.
38. **Wine needs a usable native Steam bridge path.** `ensureClientBridge()` maintains a `steamclient.dylib` link in the support-side Steam root pointing into `Steam.AppBundle`. The source documents an assertion failure when Wine's bridge cannot locate that library.
39. **NotProton installation is its own workflow.** Its Swift installer stages compatibility tools, runner resources, bridge libraries, signatures, and the NotProton dylib. A healthy macSteam dylib does not prove those resources match.
40. **CloudRedirect uses its upstream installer.** [CloudRedirectRuntime.swift](../macsteam-app/Sources/MacsteamApp/CloudRedirectRuntime.swift) delegates runtime deployment/removal to `RuntimeInstaller`, including credential helper and injection management. It waits briefly for Steam to finish leaving the process list.
41. **Version labels are weaker than content checks.** A version marker can be stale, and equal version strings can describe different payloads. Check the relevant executable/resource content and signature when the UI and behaviour disagree. The conversation contains several examples of these mismatches.
42. **A complete deployment has multiple checkpoints.** Source → packaged resources → `/Applications/macSteam.app` → Steam-injected components → installed compatibility tools → game-specific files/settings. A fix present in one copy can be absent from the next.

## 6. Native macSteam startup and hooks

43. **The dylib constructor checks the process name.** It becomes inert outside `steam_osx`, because modifying helper processes can break Steam's cross-process communication. Loading the dylib in a helper is not equivalent to activating its Steam hooks.
44. **Startup has an early UI-patching phase.** The constructor starts the Store helper, patches achievement/shared-library JavaScript, applies the optional Cloud-error patch, and handles other UI work before starting the hook worker. Patch order matters because Cloud recovery copies depend on resulting hashes.
45. **The hook worker waits for `steamclient.dylib`.** It locates the loaded Mach-O image and its text segment before resolving functions. Early bootstrap processes may exit without loading that image; the relaunched client is expected to perform the real initialization.
46. **Signature databases map Steam builds to function locations.** The loader prefers a profile matching the running build, supports `MACSTEAM_SIG`, and can fall back to an available profile with a warning. A resolved address still depends on the profile matching the actual client.
47. **The resolver combines binary matching strategies.** [resolver.c](../src/resolver/resolver.c), [aob.c](../src/resolver/aob.c), and [anchor.c](../src/resolver/anchor.c) turn signature/anchor information into runtime addresses. These are private client internals, so Steam updates can invalidate assumptions.
48. **Hook modules register individual targets.** [hooks.c](../src/hooks/hooks.c) installs apps, depot, DLC, package, license, manifest, stats, and ticket hooks with Dobby. Some targets are optional; unresolved optional hooks do not establish that the associated feature works.
49. **There are two interception styles.** Replacement hooks call a wrapper with access to the original implementation; instrumentation hooks run a callback at a target site. Their ABI requirements differ. Both need correct signatures and data layouts.
50. **Integrated OnlineFix installs from this same resolved set.** `sx_hooks_install_all()` explicitly calls `of_install_resolved()`. Its comment explains that a separate late-installed spawn hook previously missed Steam's already-cached function address.
51. **Live reload needs reconciliation.** [reconcile.c](../src/core/reconcile.c) handles configuration changes, package-cache repair, subscription recomputation, app-dirty notifications, and delayed achievement refresh. Editing a file does not itself rebuild Steam's cached library state.
52. **Diagnostic switches can isolate hooks.** `MACSTEAM_DISABLE` and `MACSTEAM_PASSTHROUGH` are read by the hook framework. These are investigation controls; their presence can also explain why a correctly deployed library behaves as though a feature is absent.

## 7. Library, packages, depots, and downloads

53. **App ownership logic is scoped to configured apps.** [apps.c](../src/feats/apps.c) first checks configuration and initialization readiness. It generally preserves positive original ownership answers and treats known family-shared apps specially.
54. **Library enumeration and ownership are separate calls.** Adding an app to a subscribed list, answering an ownership query, and satisfying depot-related queries are separate feature paths. A game may become visible before every downstream operation succeeds.
55. **Package injection associates configured apps/depots with selected packages.** [package.c](../src/feats/package.c) appends IDs using Steam's own vector growth helper. It derives helper addresses from resolved binary code; incorrect layouts or unresolved helpers can prevent injection.
56. **License injection constructs client-side license records.** [license.c](../src/feats/license.c) clones a suitable record and fills package, account, and license fields. This changes Steam's local interpretation and is not evidence of a server-issued purchase.
57. **Depot keys and manifests solve different problems.** A depot key is used for content decryption; a manifest identifies a depot build/file set. Having either one does not establish that Steam's backend will authorize every download request. See [depot.c](../src/feats/depot.c) and [hook_manifest.c](../src/hooks/hook_manifest.c).
58. **Lua import is a metadata/configuration path.** [LuaManifest.swift](../macsteam-app/Sources/MacsteamApp/LuaManifest.swift) extracts supported declarations and manifest references, while provider/import installers persist IDs, keys, and manifest data. Do not assume arbitrary Lua downloaded from a provider executes inside the native dylib.
59. **Installed-game detection checks more than one flag.** Store and OnlineFix code inspect manifests, actual executables/bundles, and some already-installed/update-required states. This avoids offering a fresh install for a usable family copy already on disk.
60. **The history's queued-download failure was a backend refusal.** The export records a manifest-request “Access Denied” response. That historical example shows why a visible library entry or local ownership answer cannot prove server download access.

## 8. Store cards and adding games

61. **The Steam Store cards are JavaScript UI attached through CEF debugging.** [HubcapStoreBridge.swift](../macsteam-app/Sources/MacsteamApp/HubcapStoreBridge.swift) discovers local DevTools targets on port 8080 and injects [hubcap-store.js](../macsteam-app/Sources/MacsteamApp/Resources/hubcap-store.js). The card runs in Steam's Store page, not in the companion's SwiftUI hierarchy.
62. **The bridge restricts target pages and endpoints.** It checks Store URL origin and local WebSocket endpoint properties. This is a specific local control channel; it should not be described as an unrestricted public installation API.
63. **Steam can launch the helper without the main window.** The dylib reads the registered executable path and spawns the companion with `--hubcap-store-bridge`, removing inherited injection variables. Closing the visible app therefore need not remove the cards.
64. **Stale helpers are a real versioning problem.** The host records PID/start-time information and stops older bridge helpers. Otherwise an updated card may send actions to code from an earlier application copy.
65. **`HubcapStoreInstaller` owns the add transaction.** It checks current installation/configuration, downloads provider data when needed, validates and persists it, then asks for library activation. A refresh retry can reuse its saved Lua receipt.
66. **Providers are selected behind an abstraction.** `LuaProvider`, `HubcapClient`, and LuaTools clients represent different acquisition paths. API credentials, download receipts, and depot manifests should not be confused with the game binaries themselves.
67. **OnlineFix and MacGameFix cards call their embedded service APIs.** Card actions ultimately reach the same models/installers used by the application pages. A card's “installed” status must be derived from the feature's actual state rather than the mere presence of a card.
68. **The restart button has a deliberate sequence.** [SteamRestarter.swift](../macsteam-app/Sources/MacsteamApp/SteamRestarter.swift) opens the selected game's library page, attempts cache synchronization, requests Steam exit, restarts it, and returns to that game's page. There are guards against overlapping restarts.
69. **LuaTools game fixes are a separate integration.** [LuaToolsFixesClient.swift](../macsteam-app/Sources/MacsteamApp/LuaToolsFixesClient.swift), [SteamFixInstaller.swift](../macsteam-app/Sources/MacsteamApp/SteamFixInstaller.swift), and [luatools-fixes.md](luatools-fixes.md) cover manifests/packages and tracked fixes. A completed Lua import does not mean every launcher patch or native-Mac adaptation exists.
70. **Client package repair uses a local package server.** [PackageServer.swift](../macsteam-app/Sources/MacsteamApp/PackageServer.swift) serves staged client packages on loopback port 1666 for the repair/downgrade workflow. This server is separate from the CEF Store bridge.

## 9. Achievements

71. **The library card needs achievement metadata.** Steam's library reads an `achievements` entry from `userdata/<account>/config/librarycache/<appid>.json`. A zero total can suppress the card even when the game is known to have achievements. See [achiev_cache.c](../src/feats/achiev_cache.c).
72. **The schema and progress are different inputs.** A schema contains achievement definitions, display text, icons, and stat/bit mappings. The local stats blob contains this user's unlock state. Displaying a complete list must not import somebody else's unlocked progress.
73. **The current stats hook requests schemas through owners.** [hook_stats.c](../src/hooks/hook_stats.c) intercepts the user-stats request/response path for configured apps. It tries a previously successful owner and reviewer candidates when necessary, with fallback to the original request.
74. **Owner discovery has bounded state.** [schema_owners.c](../src/feats/schema_owners.c) and its header provide preferred-owner selection, failed-owner blacklisting, a cooldown, and a bounded public-review lookup. Owner discovery is not the same as granting ownership.
75. **Other users' progress is stripped from successful schema replies.** The hook clears returned stat and achievement-block counts while keeping the schema. This is specifically intended to avoid presenting another account's unlocked achievements as this user's progress.
76. **The cache writer consumes Steam's schema file.** It reads `appcache/stats/UserGameStatsSchema_<appid>.bin`, parses binary KeyValues, combines local progress, and writes the library-cache representation. It cannot build that representation from a schema that has not arrived.
77. **There are retry/refresh paths for delayed schemas.** Startup synchronizes known entries; a watcher and delayed sync revisit missing schemas. A changed cache can arm a library refresh so the existing page has a chance to see new metadata.
78. **The host can call the native writer directly.** [AchievCache.swift](../macsteam-app/Sources/MacsteamApp/AchievCache.swift) loads the installed dylib and resolves an exported cache-sync function. The dylib's constructor stays inert outside Steam, while the exported cache helper remains callable.
79. **The achievement UI patch is another layer.** [hook_achievui.c](../src/hooks/hook_achievui.c) adjusts Steam's JavaScript presentation. A schema on disk, a JSON entry, an in-memory details cache, and a visible banner can disagree; debug each step rather than assuming the missing banner means missing definitions.
80. **Local achievement display does not prove backend unlock synchronization.** This path primarily supplies definitions and local display state. CloudRedirect also has optional stats/achievement synchronization, which is a separate persistence system.
81. **The conversation contains incompatible achievement schemes.** It describes a public-community schema fetch, later reverts, and claims about immediate first-open display. This checkout's active path is the owner-schema/stat hook plus cache writer described above. Do not use a historical “instant achievements” claim as a guarantee.
82. **The missing-banner report is still distinct from the MacGameFix work.** The recent completed fixes addressed catalogs, plugin detection, and compatibility persistence. They did not establish that every newly added game's achievement banner now appears correctly.

## 10. Steam Families and the bypass setting

83. **The normal family logic tries to preserve borrowed licenses.** [family.c](../src/feats/family.c) remembers apps Steam identifies as shared, reads sharing-log evidence, and inspects installation ownership. Without the bypass, other app features use that information to avoid replacing a valid borrowed answer.
84. **Family discovery is partly historical.** The code stores remembered app IDs and loads some evidence once into process-local caches. A changing live family session does not imply every helper immediately re-derives every member/copy relationship.
85. **`FamilyBypass` is a configuration setting, off by default in the model.** It is written by the Settings path and read by native feature code. A visible switch proves configuration plumbing exists; it does not prove simultaneous family play succeeds.
86. **The intended bypass has ownership and notification pieces.** `sx_family_bypass_app()` checks whether an app is recognized as shared and the setting is enabled. Ownership/depot/enumeration paths use that predicate; a packet helper separately attempts to suppress a running-app notification.
87. **The ownership implementation is narrower than the strongest historical description.** `sx_apps_spoof_ownership()` requires a configured app and preserves an already-positive original answer before rewriting failure results. It is not a universal rewrite of every borrowed-license answer.
88. **Packet handling is a serious code/history discrepancy.** The current [hook_license.c](../src/hooks/hook_license.c) casts the incoming packet to `CNetPacket_t`; `sx_family_drop_packet()` reads `pubData` and `cubData`. The export explicitly describes that older cast as the source of a Steam crash and claims a later vtable-based repair. That repair is not present in these files.
89. **This walkthrough does not validate the packet ABI.** The discrepancy is an observed source mismatch, not proof from a new crash reproduction. The current family feature needs a focused ABI audit and live verification before it can be described as reliably preventing kicks.
90. **The “Purchase” button report remains unresolved.** It involves Steam's current shared-license/library state, not just depot manifests or MacGameFix. Hiding the “From the library of…” row changes presentation only and cannot establish a playable concurrent license.

## 11. OnlineFix installation and scanning

91. **The manager owns OnlineFix game records.** `AppModel` coordinates UI state, `Store` persists games and finds installed folders, and `FixService` drives install/repair/test operations. See [AppModel.swift](../onlinefix/Sources/OnlineFixApp/AppModel.swift), [Store.swift](../onlinefix/Sources/OnlineFixApp/Store.swift), and [FixService.swift](../onlinefix/Sources/OnlineFixApp/FixService.swift).
92. **Fix acquisition precedes compatibility analysis.** `FixSource` locates/downloads packages; `FixInstaller` extracts archives using bundled tooling and identifies usable package content. Online-fix.me archives and a manually chosen archive eventually enter the same build/apply pipeline.
93. **An installed game is a prerequisite.** The services need a concrete folder, executable or Mac bundle, and usable installation state. Adding an AppID to a list is insufficient to choose safe file destinations.
94. **`GameScan` is read-only evidence collection.** It determines the launch folder, likely game executable, architecture, Steam API locations, engine, imports/exports, existing loader files, prefix, and network-related evidence. See [GameScan.swift](../onlinefix/Sources/OnlineFixApp/GameScan.swift).
95. **Executable selection matters.** Unreal shipping executables may be nested under `Binaries/Win64`, while a root executable may only be a launcher. The relevant DLL search directory follows what actually runs, not simply the largest or first file in the root.
96. **PE inspection supplies structural evidence.** [PortableExecutable.swift](../onlinefix/Sources/OnlineFixApp/PortableExecutable.swift) reads Windows binary architecture, imported DLLs/functions, and exports. That allows rules to distinguish a present file from a file the executable can actually load.
97. **`FixPackage` describes the archive separately from the game.** It indexes payloads, proxies, Steam APIs, plugin chains, configuration, and architecture variants. Keeping package evidence separate makes mismatches visible before copying files.
98. **`FixDiagnosis` emits findings rather than arbitrary code.** Findings carry stable `OF...` identifiers, severity, and explanations. See [FixDiagnosis.swift](../onlinefix/Sources/OnlineFixApp/FixDiagnosis.swift) and [onlinefix-errors.md](onlinefix-errors.md). The scanner uses implemented rules; it does not synthesize a new compatibility engine for an unknown crash.
99. **Important rules are role-based.** Examples include wrong-bitness payloads, missing exported functions, a proxy the executable never imports, an API copied to the wrong directory, and missing native DLL overrides. These apply across games that share the same structure.
100. **Some repairs are explicitly game-specific.** `PicoPark2Patch`, profiles, and other named patches coexist with the generic scanner. “Game-agnostic scanner” describes the evidence/rule framework, not a claim that every patch is universal.

## 12. OnlineFix plans, audit, and recovery

101. **`FixPlan` makes intended changes reviewable.** It contains copies, removals, restores, text edits, overlay work, Wine overrides, route decisions, and optional Photon operations. See [FixBuild.swift](../onlinefix/Sources/OnlineFixApp/FixBuild.swift).
102. **Loader selection follows actual imports.** A package's `winmm.dll` doorway is useless when the executable only imports another supported doorway. The builder can select a bundled matching chain when the game/package evidence permits it.
103. **Configuration edits participate in the plan.** These include OnlineFix INI IDs/options, `steam_appid.txt`, and `dlllist.txt`. They are not merely cosmetic files: a loader may fail or load the wrong module because of their contents.
104. **`FixApply` performs the mutations.** The separation between plan construction and application gives diagnosis a read-only form and allows recovery metadata to be collected consistently. See [FixApply.swift](../onlinefix/Sources/OnlineFixApp/FixApply.swift).
105. **A second scan runs after files land.** [FixAudit.swift](../onlinefix/Sources/OnlineFixApp/FixAudit.swift) re-reads the installed game and compares the resulting loader/API/configuration layout with expectations. It can build another ordinary plan to repair gaps the pre-install view could not see.
106. **The audit is bounded by available evidence and payloads.** It can replace a wrong-architecture DLL if a matching copy exists, repair a known list format, or report an unsupported chain. It cannot infer the correct machine code for every missing proprietary function.
107. **The game stores its own repair pack.** `.macsteam-onlinefix/recipe.json` records affected paths, sizes, hashes, created-versus-replaced state, removed files, route choices, and patch metadata. `payload/` retains installed file copies for offline repair. See [FixPack.swift](../onlinefix/Sources/OnlineFixApp/FixPack.swift).
108. **Repair compares expected content with disk.** Steam verification or a game update may restore original files while manager metadata still says a fix exists. The recipe/payload lets repair detect and restore known installed content without downloading the archive again.
109. **Uninstall must undo several mutation types.** Created files are removed, replaced files are restored, removed files are put back, Photon backups are restored, and route/launch state is cleaned. Legacy installs without a modern recipe have a separate recovery path.
110. **The `dlllist.txt` history illustrates format sensitivity.** The export records crashes caused by treating managed/native payloads alike, removing a necessary overlay entry, or leaving unsupported blank/newline layout. Current list handling should be understood through its parser/edit rules and tests, not “all DLL filenames are interchangeable.”

## 13. OnlineFix runtime routing

111. **The manager emits a routing projection.** `RoutingEntry` carries `hasFix`, `keepRealAppID`, and startup/overlay/input/stats identity options. The host's bridge turns these into configuration consumed by native routing. See [Routing.swift](../onlinefix/Sources/OnlineFixApp/Routing.swift) and [OnlineFixRoutingBridge.swift](../macsteam-app/Sources/MacsteamApp/OnlineFixRoutingBridge.swift).
112. **Installed-file validity gates routing.** A recorded fix whose files have been restored by Steam should not keep running as Spacewar without its required payload. `hasFix` is intended to represent usable installed state, not just a remembered game entry.
113. **The active native hook is integrated into macSteam.** [onlinefix.c](../src/onlinefix/onlinefix.c) installs resolved Steam hooks and uses session/config helpers under `src/onlinefix/`. Older README sections describing a completely separate OnlineFix dylib are incomplete for this implementation.
114. **Some separate OnlineFix payload plumbing still exists.** Build scripts/resources and legacy paths mention `onlinefix.dylib`. Distinguish a packaged artifact from which routing hook actually installs; `hooks.c` is decisive for the integrated path.
115. **The launch hook establishes per-session identity.** It recognizes configured games and applies the selected routing decisions around process startup. [session.c](../src/onlinefix/session.c) tracks context needed by later identity-related interception.
116. **Identity has independent consumers.** Modules under `src/onlinefix/patch/universal/` handle identity, input, overlay, and stats. Restoring the real AppID for one interface does not imply every other consumer sees it.
117. **Spacewar is a routing identity, not a generic network fix.** AppID 480 can support a shared-session path, but a game using a real-AppID-bound Steam relay or authentication flow may need its own ID. The plan's `keepRealAppID` must reach runtime configuration.
118. **Wine loading also needs launch preparation.** [OnlineFixLaunchOptions.swift](../macsteam-app/Sources/MacsteamApp/OnlineFixLaunchOptions.swift), `PluginOverrides`, and `WineOverride` arrange native proxy loading. A correct Steam session route cannot load a proxy that Wine never chooses.

## 14. Photon multiplayer

119. **Photon has its own application namespace.** Realtime and voice IDs can be stored separately and in multiple files. Connecting to a different Photon application can isolate players even when their Steam sessions look identical.
120. **`PhotonRoute` chooses among supported authentication paths.** It considers game code, package/chain evidence, candidate IDs, ownership evidence, and recent logs. Steam networking imports alone are insufficient to determine how Photon authenticates. See [PhotonRoute.swift](../onlinefix/Sources/OnlineFixApp/PhotonRoute.swift).
121. **The route is evidence-sensitive.** The source contains paths for a game's own Steam-auth application, shared/custom OnlineFix authentication, unchanged game-owned IDs, ambiguous evidence, and an unlicensed/custom strategy. These are implementation decisions, not guarantees that a remote service accepts them.
122. **The ID scanner finds supported representations.** `PhotonPatch` and managed/asset helpers identify candidate strings and patch supported formats. The installer must distinguish known replacement IDs from a game's own IDs instead of assuming every UUID belongs to the shared route.
123. **Realtime and voice must remain paired correctly.** The recipe records both overall target IDs and per-file target sets. A file containing only a realtime ID cannot be verified against an unrelated global realtime-plus-voice list.
124. **Auth-type patching is a separate operation.** [PhotonAuth.swift](../onlinefix/Sources/OnlineFixApp/PhotonAuth.swift) inspects managed metadata/IL and recognizes method bodies it knows how to rewrite. [ManagedAssembly.swift](../onlinefix/Sources/OnlineFixApp/ManagedAssembly.swift) provides structural parsing.
125. **Enum values are read from the assembly.** The implementation should not equate zero with “no authentication” by intuition: the historical R.E.P.O. investigation found a build where zero represented Custom and None had another value.
126. **The vendor chain can patch authentication at runtime.** Package `Custom.dll`, OnlineFix's loader, or a BepInEx/Harmony chain may influence auth type and master-server address. A chain that exists on disk still needs a working doorway and compatible runtime.
127. **A direct assembly patch and a loader chain are not interchangeable everywhere.** Supported managed builds expose recognizable IL. IL2CPP/native code, changed metadata, integrity checks, and Unity/BepInEx version differences can defeat that path.
128. **`PhotonMaster`, `PhotonLog`, and probe helpers supply network evidence.** A successful transport connection, successful authentication, lobby entry, and room join are separate observations. “Authenticated” alone should not be recorded as a proven playable session.
129. **Retry ladders use observed outcomes.** Auth/route helpers can choose another supported mode after a known rejection and retain what was attempted. This is a finite repair strategy, not an unlimited attempt to invent valid backend credentials.
130. **The conversation changed its Photon conclusions over time.** Early entries report PEAK failure and R.E.P.O. failure; later handover notes report an authenticated R.E.P.O. lobby/room. Those are historical runs under particular files/accounts/backends, not proof that every current game connects.

## 15. Native Mac fixes and live connection tests

131. **Native Mac games cannot load Windows OnlineFix DLLs directly.** `FixPlan` has a Mac-bundle branch that uses relevant routing and supported edits to the game's own files. Copying `OnlineFix64.dll` beside a `.app` is not that branch.
132. **Mac bundle edits have signature consequences.** [MacAppFix.swift](../onlinefix/Sources/OnlineFixApp/MacAppFix.swift) and [MacBundlePatch.swift](../onlinefix/Sources/OnlineFixApp/MacBundlePatch.swift) handle supported bundle changes and signing concerns. Recovery must include original file content and the bundle's usable signature state.
133. **Some native games require a specific profile.** Generic readable-ID changes may work for one build while a session-limit/code patch needs a recognized binary form. Unknown forms should not be treated as equivalent just because the game title matches.
134. **`installAndTest` can launch after installation.** `FixService` invokes `LaunchTest`, records the outcome, applies a known repair for a repairable failure, and can retry. Not every install entry point or platform necessarily performs the same Windows launch probe.
135. **The test uses multiple observations.** `LaunchProbe`, `PhotonProbe`, process/window checks, and logs contribute evidence. A game remaining alive is stronger than successful process creation, but weaker than a joined multiplayer room.
136. **Menu driving is explicit machinery.** `Autopilot`, `MenuDriver`, and bundled test payloads try to reach online screens so authentication occurs. Unknown menus, waiting screens, or user interaction can leave a result inconclusive.
137. **Repairs should preserve successful runs.** The service comment specifies that recognized failures get a repair/retry, while success leaves game/fix files alone. The result and notes are retained in the recipe for later diagnosis.
138. **The lab is an orchestration tool.** [onlinefix-lab.sh](../scripts/onlinefix-lab.sh) and [onlinefix-test.md](onlinefix-test.md) coordinate reset/probe/install/test/report work. Running a lab that mutates games is different from running the read-only diagnosis command.

## 16. NotProton and Windows game execution

139. **NotProton adds compatibility-tool behaviour to macOS Steam.** Its native dylib intercepts client functionality, and installed tool entries provide the runner Steam invokes for Windows titles. See [NotProton loader.c](../notproton/dylib/core/loader.c).
140. **Its resolver/signatures are distinct from macSteam's.** Even though both inject into Steam, they maintain their own source, profiles, feature modules, and deployment state. A fixed macSteam signature profile does not repair a NotProton profile automatically.
141. **The run script prepares the game environment.** The payload script under `notproton/app/Sources/NotProtonApp/Resources/payload/run` selects runner/prefix context, sets Steam/Wine variables, processes plugin options, and invokes the Windows program.
142. **A prefix is the game's Windows environment.** It contains registry state, a Windows directory tree, runtime configuration, and installed components. A different prefix can explain why a redistributable appears installed but the game still reports it missing.
143. **Runner variants have different capabilities.** Stable CrossOver 26.3, newer Rosetta variants, and FEX variants are not identical engines. Plugin `tools` patterns and build restrictions exist because hooks, decoders, and DLL loading can depend on that choice.
144. **`lsteamclient` bridges Windows Steamworks calls to native Steam.** Its sources include [steamclient_main.c](../notproton/lsteamclient/steamclient_main.c), `unixlib.cpp`, and generated/SDK-facing interfaces. This crosses Wine and native client boundaries; the native `steamclient.dylib` link is part of that chain.
145. **Runner patching and bridge payloads must agree.** `NtdllPatcher`, detour resources, bridge payloads, and runner setup code are version-specific pieces. Replacing one file from a different release can leave an apparently current but incompatible installation.
146. **The quoted executable path must survive all layers.** The conversation's How to Fish failure came from splitting a path containing spaces. Runner patches and regression checks preserve the first executable argument and locate OnlineFix in nested layouts.
147. **Overrides decide which DLL implementation Wine loads.** Native/builtin order and module names matter. Launch-option parsing on macOS and the runner's exported environment can override what a prefix registry entry alone would suggest.
148. **The host keeps upstream operations available through models.** Prefixes, backups, winetricks, runner installation, repair, and uninstall live in NotProton's Swift model layer. Hosting those views does not flatten all operations into macSteam's installer.

## 17. NotProton plugins and compatibility settings

149. **Plugins are declarative records plus optional executable payloads.** `.conf` files under NotProton's plugins directory declare IDs, labels, tool/app restrictions, choices, requirements, and loading/patch instructions. Shared payloads can be reused by many games.
150. **The plugin host performs native-side loading and patch support.** [plugin_host.c](../notproton/plugin-host/plugin_host.c) and [notproton_plugin.h](../notproton/plugin-host/notproton_plugin.h) implement the host contract; `npload.c` supplies loading support. A plugin label appearing in the UI does not prove its library attached.
151. **Tool restrictions are functional.** A row naming `notproton-fex-rosetta*` is not automatically offered to FEX tools. The runner and MacGameFix must agree about which rows apply, otherwise a fix can be “installed” in a directory yet never loaded.
152. **Host compatibility rows are parsed from `NOTPROTON_ENV_...` records.** [NotProtonCompatibility.swift](../macsteam-app/Sources/MacsteamApp/NotProtonCompatibility.swift) reads labels, groups, defaults, choices, descriptions, and app restrictions from installed plugin files. It does not render every possible plugin record as a host toggle.
153. **A row's value is stored in Steam launch options.** The model reads `NAME=value` before `%command%`, falls back to the declaration's default, and preserves other option tokens when applying a setting. This is persistent game state, not merely a SwiftUI preference.
154. **The recent save fix uses the live Steam API.** With Steam open, `SteamUICompat.setLaunchOptions()` sends the update through the client, then the code updates disk readback. With Steam closed, it uses the disk writer. A failure is surfaced rather than treated as success.
155. **The properties model queues writes.** `compatibilitySave` waits for the previous save before applying the next. This reduces races when several toggles are changed quickly against one launch-options string.
156. **Passing parsing tests does not prove a restart round trip.** The four targeted tests validate supported declaration/options behaviour. Live Steam acceptance, the runner's environment, and persistence after quit/relaunch are additional verification layers.

## 18. MacGameFix discovery, installation, and catalogs

157. **MacGameFix's catalog describes supported games and installers.** `Core.swift` models game requirements and searches Steam libraries, user folders, prefixes, and bottles. The GUI turns those results into hits with install/status information.
158. **Installers define a status contract.** Scripts can report states such as absent, installed, outdated, half, broken, blocked, or not needed. The UI must interpret those states rather than treating any successful subprocess exit as an installed fix.
159. **The same installer is used by UI and automation.** [Core.swift](../macgamefix/Sources/MacGameFixKit/Core.swift), [Probe.swift](../macgamefix/Sources/MacGameFixKit/Probe.swift), and [Automation.swift](../macgamefix/Sources/MacGameFixKit/Automation.swift) share discovery/status/installation concepts. This avoids independent GUI-only patch implementations.
160. **Folder and plugin installation are different supported ways.** Some fixes place a proxy beside the executable and preserve an original DLL. Others install payloads into NotProton's plugin tree and enable a Game fix row. Some scripts support both and some do not.
161. **`game-fix-row.sh` centralizes plugin installation checks.** It discovers the Steam AppID/prefix, selects the appropriate shared row, checks tool compatibility and plugin-host support, manages per-game files, and coordinates launch options. See [game-fix-row.sh](../macgamefix/fixes/game-fix-row.sh).
162. **Shared Game fix payloads live outside the game.** A typical per-game directory is `notproton/plugins/mgf-game-fixes/<appid>/`. `fix.txt` identifies which executable should receive which DLL/redirect, and the shared loader is `mgf-game-fixes.dll`.
163. **Restore needs the same coordination as install.** Removing a row may edit Steam launch options and delete plugin payloads. The GUI's restart/close workflow must cover removal too, not only copying files during installation.
164. **The agent maintains opted-in fixes.** It periodically examines marked games, notices missing/outdated content after updates/verifies, and reinstalls when conditions are safe. The automation header describes a two-minute game-maintenance cadence, separate from release-check intervals.
165. **Catalogs are independently updateable data.** Fixes, Wine modules, and NotProton plugins have separate catalog kinds. Signed manifests and per-file hashes let a newer compatible catalog replace scripts/payloads without recompiling Swift UI code.
166. **The embedded component version must be read correctly.** `Catalog.appVersion` now prefers `MacGameFixVersion` in the host plist. Comparing a catalog's minimum MacGameFix version against macSteam's `0.8.x` version previously rejected otherwise compatible catalogs.
167. **Plugin compatibility has multiple gates.** `NotProtonVersion`, installed runner builds, plugin-host availability, and `worksWith` restrictions determine which payload is usable. Raising a displayed version alone does not implement missing runner capabilities.
168. **The recent ten-entry correction restored one source definition.** Eight definitions now exist in `notproton-plugins.json`; the shared Engine fixes and Game fixes entries account for the reported total of ten. Utawarerumono was the definition missing from this source copy.
169. **Plugin versions have a content inventory.** [plugin-versions.py](../macgamefix/tools/plugin-versions.py) compares definitions/payload hashes with `notproton-plugins.versions.json`. Resource assembly checks this inventory so a changed plugin cannot silently keep an inconsistent recorded version.
170. **Recomp and game-feel controls are separate subsystems.** `NativeInstallers`, `NativePort`, `Pad`, `Fans`, `GameMode`, `ProcessorsRow`, and `ShaderCache` implement additional supported operations. Their presence does not mean every title has a native recompilation or every Mac exposes the same hardware controls.

## 19. Devil May Cry and interactions between fixes

171. **Devil May Cry 5 uses the RE Engine video installer.** [install-re-vc1-fix.sh](../macgamefix/fixes/install-re-vc1-fix.sh) also handles Resident Evil 2/3. Its documented target is VC-1/ASF video playback failure. It selects a proxy build using the executable it finds.
172. **The folder path uses an AMD AGS proxy and reader.** The installer preserves the game's original library and supplies the appropriate proxy plus `mgvf-asf-reader.dll` when needed. The plugin path loads the corresponding fix through the shared Game fix machinery instead.
173. **NotProton's CrossOver 26.3 runner can support that Game fix row.** The row template includes stable `notproton-26*` support. “CrossOver 26.3” in a prefix record is compatible with running through NotProton; it does not mean the standalone CrossOver app is handling the install.
174. **The most recent detection fix covers a missing mapping.** When Steam has no explicit/default mapping, `gfr_rosetta()` now recognizes the stable prefix record `CrossOver 26.x` and still checks the row's allowed tool patterns. This repairs DMC5's incorrectly hidden plugin choice.
175. **A real Steam mapping takes precedence.** An explicit or default FEX mapping overrides a stale stable-prefix record. Conversely, a stable mapping overrides an old FEX record. The new [test-game-fix-tool.sh](../macgamefix/fixes/test-game-fix-tool.sh) exercises those cases offline.
176. **The confirmed DMC5 result is eligibility, not gameplay.** A read-only check using the installed app's script returned `plugin: yes` and `absent`. That establishes that the plugin way is offered; it does not say the game fix was installed or a video/gameplay run was completed.
177. **Video codecs can make a separate game fix unnecessary.** `gfr_codecs_cover` checks whether the enabled codec row already covers the relevant videos on the selected runner. A `notneeded` result can be correct and should not be treated as failed installation.
178. **OnlineFix can occupy the same proxy DLL a compatibility fix wants.** The Buckshot history illustrates this interaction around `steam_api64.dll`. Plugin loading can avoid replacing the same file twice, but it still needs a verified DLL load/attachment chain.

## 20. CloudRedirect

179. **CloudRedirect has three main layers.** SwiftUI/AppKit presents settings; native CLI/support tools manage configuration, credentials, diagnostics, and migration; `cloud_redirect.dylib` intercepts selected Steam operations. See [MACOS-PORT.md](../vendor/cloudredirect/MACOS-PORT.md).
180. **The runtime starts only in Steam's main process.** [runtime.cpp](../vendor/cloudredirect/src/platform/macos/runtime.cpp) loads configuration, decides whether cloud/manifest/stats/Lua features are enabled, waits for the Steam client, and publishes runtime status.
181. **Runtime activation is profile-gated.** Native profile resolution, expected Mach-O identity, protobuf helper validation, and relevant self-tests precede installation of hooks. A deployed dylib can remain inactive because the client build is unsupported.
182. **Cloud redirection uses RPC/remote-storage hooks.** `cloud_hooks.cpp` and `cloud_intercept.cpp` intercept selected calls and route them through the local/native storage machinery. This is deeper integration than copying a save directory after a game closes.
183. **Only the selected namespace is managed.** Runtime startup checks selected game IDs and a Steam account. `managed_games`, app state, and namespace handling determine which games are redirected, rather than assuming every game in the library is covered.
184. **Provider implementations share storage abstractions.** The host offers local storage, a folder, Google Drive, OneDrive, R2, and S3-compatible choices. Native provider/storage code supplies authentication, transport, metadata, and blob operations.
185. **Local metadata and content blobs are separate.** `cloud_storage.cpp`, `local_metadata_store`, `batch_tracker`, and related modules track file metadata, hashes, operations, and content. A content-hash index can find identical data stored under another filename.
186. **Pending operations need durable recovery.** `pending_ops_journal` and staging/work-queue code preserve enough information to retry/recover transfers. This is why deleting “cache-looking” directories without understanding their role can destroy recovery state.
187. **AutoCloud requires path translation.** AutoCloud scanning and the macOS path resolver map Steam root identifiers and game-specific paths to real files. A supported storage provider cannot sync a save location that discovery resolves incorrectly.
188. **Credentials use native platform support.** The credential helper/broker and token store support operations from Steam without requiring the visible companion window. Configuration should point to those mechanisms rather than expose raw tokens in logs.
189. **CloudRedirect also implements optional metadata features.** Manifest pinning, Lua sync, achievement/stat sync, and live playtime have dedicated native modules. Enabling one does not require treating save redirection as the source of all achievement UI behaviour.
190. **The host Cloud Saves page is a wrapper over this system.** [CloudSavesPage.swift](../macsteam-app/Sources/MacsteamApp/UI/Pages/CloudSavesPage.swift) selects providers/folders and runtime setup; [CloudRedirectEmbed.swift](../macsteam-app/Sources/MacsteamApp/CloudRedirectEmbed.swift) opens the complete upstream setup interface.

## 21. Older cloud backup code and Cloud UI patches

191. **There is another cloud implementation in macSteam itself.** [src/feats/cloud.c](../src/feats/cloud.c) observes saves and maintains a macSteam-side store. Its documented first-copy behaviour and restore rules differ from CloudRedirect's RPC redirection. Do not combine them into one imaginary implementation.
192. **That older path reads its own settings.** It supports `cloud.yaml` and legacy configuration keys, discovers save locations, watches relevant activity, and can invoke the host's headless cloud-sync mode. Its config readers are not limited to fields in `sx_config_t`.
193. **The host retains headless provider sync code.** [CloudSync.swift](../macsteam-app/Sources/MacsteamApp/CloudSync.swift), `CloudSettings`, `RemoteStore`, `GoogleDrive`, and `OneDrive` implement push/pull of the macSteam store. These are separate from CloudRedirect's C++ provider clients.
194. **Cloud-error hiding is presentation logic.** [hook_clouderrors.c](../src/hooks/hook_clouderrors.c) and [cloud_errors.js](../src/hooks/cloud_errors.js) hide supported error indicators/dialogs. They do not make failed uploads succeed or select a winning local/remote save.
195. **The Cloud patch preserves file length and recovery identity.** The source/docs describe semantic matching, fixed-size changes, and recovery tied to the patched bundle hash. This avoids restoring an old JavaScript bundle over a newer Steam update.
196. **Shared-library and achievement patches run before the Cloud patch.** The constructor order is intentional because another edit afterward would change the hash used for Cloud recovery. [ui_patch_order.py](../scripts/tests/ui_patch_order.py) guards that relationship.

## 22. Updates and differences from the conversation

197. **Sparkle updates the compiled host application.** [UpdaterManager.swift](../macsteam-app/Sources/MacsteamApp/UpdaterManager.swift), the appcast, and build-stamped feed settings form that path. This guide documents the configured code, not a live check of GitHub's latest release.
198. **Current Settings component checks use the macSteam feed.** [Components.swift](../macsteam-app/Sources/MacsteamApp/Components.swift) reads the newest appcast item and extracts component versions from its description. It compares those with `NotProtonVersion` and `MacGameFixVersion` stamped into the bundle.
199. **Current component update buttons call the host updater.** The code represents a newer bundled pair as a newer macSteam release. It does not establish independent replacement of compiled NotProton/MacGameFix UI code.
200. **The independent `ComponentUpdater` described in the export is absent here.** The conversation claims launch-time GitHub checks and release ZIP merging. No `ComponentUpdater.swift` exists in this root, and current Settings references `Components`. That claimed implementation must not be assumed present.
201. **MacGameFix catalog updates are genuinely a separate path.** Signed data/scripts/libraries can update through its catalog system, subject to minimum app version and compatibility. That can change fixes without changing compiled Swift views.
202. **Updating resources cannot update compiled UI by itself.** A new upstream Swift page, parser, or model requires source integration and a rebuild unless explicitly implemented as data-driven behaviour. Labels/version stamps alone cannot port an upstream release.
203. **The rate-limit fix in the history is also absent from current source.** The export's 0.8.40 account says Google 403/429 responses fail fast with a ten-second cooldown. Current [cloud_provider_base.cpp](../vendor/cloudredirect/src/common/cloud_provider_base.cpp) still retries rate limits and timeouts up to five attempts with exponential backoff.
204. **The consequence is an investigation lead, not a newly reproduced hang.** Provider calls may still incur retry delays in this checkout. Confirm the call stack, deadline, actual deployed binary, and live response before assigning a current Steam loading hang to this cause.
205. **The family repair claim is a third divergence.** The export describes vtable packet access; this root still uses the direct struct cast described earlier. Rebuilding current source preserves that difference unless a separate repair is made.
206. **The recent MacGameFix corrections are present.** Component-version lookup, the restored Utawarerumono definition/inventory, improved unknown-tool wording, folder fallback for an unusable prior plugin, queued compatibility saves, and stable-prefix recognition are in the current source.

## 23. Data paths and debugging

| Location | What it represents |
| --- | --- |
| `/Applications/macSteam.app` | Installed companion executable and bundled resources |
| `/Applications/Steam.app/Contents/MacOS/` | Dylibs deployed into the Steam launcher bundle |
| `~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/` | Steam's support-side client and UI resources |
| `~/Library/Application Support/macsteam/config.yaml` | Main host/native macSteam configuration |
| `~/Library/Application Support/macsteam/macsteam.log` | macSteam diagnostics; inspect actual case/path on the filesystem |
| `~/Library/Application Support/OnlineFixManager/` | Manager games/routing/runtime state |
| `<game>/.macsteam-onlinefix/` | OnlineFix recipe and offline repair payload |
| `~/Library/Application Support/notproton/` | NotProton runners, plugins, bridges, and related state |
| `~/Library/Application Support/Steam/compatibilitytools.d/` | Steam-visible compatibility tool entries and runner scripts |
| `<Steam library>/steamapps/compatdata/<appid>/` | Steam game's prefix and runner records/logs |
| `~/Library/Application Support/MacGameFix/` | MacGameFix settings, catalogs, automation state |
| CloudRedirect's `XdgConfigHome()/CloudRedirect/` | Runtime config/status and provider-related state; resolve through its macOS path helper |
| `dist/`, `out/`, `build/`, `.build/` | Build products and caches; not automatically deployed state |
| `backups/` | Local snapshots; some preserve app/source recovery points |

207. **Start debugging at the last proven boundary.** If a Store button responds but no game appears, inspect bridge logs, provider/install state, config, and reconciliation. If a game appears but will not download, inspect Steam content/backend errors before changing a compatibility DLL.
208. **For a game crash, identify the actual executable and prefix.** Then inspect the selected tool, DLL load chain, architecture, exports, overrides, and game logs. Do not install dependencies into an arbitrary default Wine prefix.
209. **For an OnlineFix connection failure, record the route and server response.** Capture real/fake Steam identity, Photon ID/auth/master evidence where applicable, and the last concrete authentication/room event. Avoid reducing every error to “needs 480.”
210. **For MacGameFix, inspect script status before reinstalling.** Read the selected way, `plugin: yes/no`, explanation, and final state. A missing plugin host, disallowed tool, already-covering codec, and stale installed payload require different responses.
211. **For missing achievements, follow the data chain.** Schema file → user's stats data → librarycache JSON → client refresh → UI render. A known store achievement count alone does not identify which step failed.
212. **For cloud issues, identify which cloud subsystem is enabled.** Then inspect runtime-status/profile validation, selected app namespace, provider credentials, pending operations, and live HTTP failures. Suppressed Cloud-error UI is not a substitute for these checks.

## 24. Validation and unresolved work

213. **Native regressions have their own entry point.** `make test` runs relevant probes/checks, with fixtures under `tests/` and script-level checks under `scripts/tests/`. Consult the Makefile for the exact current set.
214. **Host Swift tests are separate.** `swift test --package-path macsteam-app --disable-sandbox` exercises the host package when its local dependencies are available. `--filter NotProtonCompatibilityTests` narrows this to the recent compatibility parsing/options checks.
215. **OnlineFix has substantial dedicated coverage.** `swift test --package-path onlinefix --disable-sandbox` covers scanner, diagnosis, plans, audit, recipes, routes, Photon operations, PE parsing, launch tests, and other helpers. Test counts in the export are historical, not counts measured for this guide.
216. **MacGameFix's installer suite uses disposable fixtures.** `/bin/bash macgamefix/fixes/test-installers.sh` exercises install/update/repair/restore cycles without requiring real game modification. The completed earlier pass exited successfully; this documentation pass did not rerun it.
217. **The new tool-detection test is focused and offline.** `/bin/bash macgamefix/fixes/test-game-fix-tool.sh` covers stable-prefix fallback, row restrictions, explicit/default FEX precedence, stale-prefix handling, Rosetta fallback, and unknown-tool behaviour. Its eight eligibility checks passed in the preceding fix.
218. **JavaScript patch checks require appropriate fixtures.** `python3 scripts/tests/cloud_errors.py /path/to/unmodified/sp.js` verifies Cloud UI edits. Related script checks cover library sharing, patch order, signatures, Store JavaScript, and Steam bundle compatibility.
219. **Build/signature checks prove packaging, not live game compatibility.** The preceding fix rebuilt successfully, verified signing, installed into `/Applications/macSteam.app`, and checked that the installed DMC5 installer offers plugins. That does not validate all optional features or game/server combinations.
220. **The outstanding reports remain separate work items.** Achievement-banner rendering, family Purchase/concurrent-play behaviour, Settings component-check feedback, CloudRedirect setup styling, Buckshot/other live gameplay, and LuaTools patch parity require their own verification. The source/history discrepancies above should be investigated before assuming historical fixes survived in this root.

### Reading order for a new contributor

Read `Package.swift` and `build.sh` first; then `main.swift`, `AppDelegate.swift`, and `MainViewController.swift`. Follow configuration through `ConfigStore.swift` into `src/core/loader.c` and `src/hooks/hooks.c`. For one concrete game, trace Store action → embedded service → plan/installer → deployed settings/files → runner/runtime → log/test evidence. That route exposes the actual ownership of each operation without requiring every file to be understood at once.

---

# Technical Addendum: Functions, Binary Formats, and Execution Paths

This addendum preserves the overview above and adds implementation detail from the current source. Code blocks marked **schematic** summarize control flow rather than reproduce complete compilable functions. Literal excerpts are identified separately. Numeric offsets and private method identifiers describe this checkout's assumptions; they are not stable Steam SDK contracts.

## A. Following one value across the application boundary

Consider a compatibility toggle for a game. Its visible SwiftUI value, persistent Steam launch option, and Wine environment value are three separate representations:

```text
Plugin .conf declaration
  [NOTPROTON_ENV_SOME_SETTING]
       │ parse() removes the NOTPROTON_ENV_ prefix
       ▼
NotProtonCompatibility.Row(variable: SOME_SETTING, ...)
       │ UI chooses a value
       ▼
LaunchOptions: SOME_SETTING=1 %command%
       │ Steam launches the selected compatibility tool
       ▼
NotProton runner interprets supported options/plugin declarations
       ▼
Game process receives the corresponding environment/configuration
```

`NotProtonCompatibility.parse(_:)` scans line by line. A bracketed section flushes the previous record. Only section IDs starting with `NOTPROTON_ENV_` become these host rows. Repeated `apps` fields accumulate numeric restrictions; repeated `choice` fields become value/label pairs. More than one choice produces `.choice`; otherwise the current implementation uses `.toggle`.

The parser's output is a Swift value model. `Row` contains the ID, variable name, label, group, optional description, kind, default, and app IDs. Its equality implementation compares ID and variable, rather than every display field. Consequently, equality of two rows does not prove their labels, defaults, or choices match.

`value(of:appID:)` reads the game's launch-options string and examines space-separated tokens before `%command%`. `applying(_:to:in:)` removes tokens beginning with that variable's `NAME=` prefix, optionally inserts the replacement at the front, ensures `%command%` exists, and joins tokens with spaces. That function uses a simpler split than some helpers in `LaunchOptions.swift`; it should not be described as a complete shell parser.

The properties model queues each save in a `Task<Void, Never>`. It captures the previous task and waits for its result before reading/applying the next change. This protects sequential updates made through this model; it does not lock out another application or Steam-side editor.

With Steam running, `set()` awaits `SteamUICompat.setLaunchOptions()`. That method constructs a JavaScript expression calling `SteamClient.Apps.SetAppLaunchOptions(...)`. The client UI realm is required: the Store page realm does not expose the same native interface. The implementation tries a direct DevTools connection and then `Target.attachToTarget` through an attachable page.

There is a subtle verification boundary here: `succeeded(_:)` checks for protocol errors and JavaScript exceptions. The expression ends in `true`; it does not independently read back the newly persisted Steam option. The subsequent disk update supports the host's readback, but a reported success is still weaker evidence than closing/reopening Steam and inspecting the game's effective environment.

Sources: [NotProtonCompatibility.swift](../macsteam-app/Sources/MacsteamApp/NotProtonCompatibility.swift), [AppsPropertiesWindow.swift](../macsteam-app/Sources/MacsteamApp/UI/Pages/AppsPropertiesWindow.swift), [SteamUICompat.swift](../macsteam-app/Sources/MacsteamApp/SteamUICompat.swift), [LaunchOptions.swift](../macsteam-app/Sources/MacsteamApp/LaunchOptions.swift).

## B. Native initialization, address resolution, and trampolines

### B.1 Constructor versus worker thread

The native constructor `sx_init()` runs when dyld loads the dylib. Its process-name guard happens before Steam-specific initialization. Once inside `steam_osx`, it performs early UI work and creates a detached pthread for `loader_worker()`. Waiting for the Steam client image therefore does not require doing all startup work synchronously inside the constructor.

The worker obtains a `mach_header_64` pointer and ASLR slide for `steamclient.dylib`, then discovers its `__TEXT` segment. Code addresses in a profile, file offsets on disk, and loaded addresses in memory are different coordinate systems. The resolver is responsible for connecting them.

### B.2 The resolver's actual fallback order

`sx_resolve_all_ex()` processes each signature record in this order:

1. Deprecated entries are recorded with address zero.
2. An AOB hex pattern is parsed and scanned for a **unique** match in loaded text.
3. If that fails, file-based scanning can recover an address from the on-disk image, including when another runtime patch changed memory bytes.
4. A nonzero `match_offset` moves from the matched interior sequence back to the intended function start. The adjusted address must remain within `__TEXT`.
5. An anchor resolver is tried when the pattern path produces no usable address.
6. A `reference_va + slide` development fallback is considered. It must be in text and begin with one of the recognized ARM64 prologue forms.

The last check is a plausibility filter, not proof of function identity. Many functions begin with a stack adjustment, frame save, or pointer-authentication prologue. A stale reference address that happens to pass this filter can still be wrong.

Results are appended to a dynamically grown array of name/address pairs. `sx_resolve_find()` performs a linear string lookup. The returned addresses are then copied into hook definitions or helper function pointers before the result array is freed. The named profile data can be freed after installation because execution uses the resolved addresses/trampolines, not a continuing lookup through that array.

### B.3 What Dobby installation stores

The replacement-hook pattern is **schematic**:

```c
static ReturnType (*original)(ExactArguments);

static ReturnType replacement(ExactArguments) {
    if (!feature_applies(...))
        return original(...);
    return adjusted_behavior(...);
}

DobbyHook(target_address, replacement, (void **)&original);
```

`original` is the trampoline Dobby supplies so the wrapper can execute the displaced original path. It is not simply another ordinary call to the now-hooked entry point, which would recurse. An incorrect function-pointer prototype can corrupt arguments or return values even if the target address is correct.

Instrumentation is different: a callback receives register context at a code site. OnlineFix's launch callback reads ARM64 `x2` as the command pointer and `x4` as the game-ID pointer. That dependence is why a Steam signature/profile update must also validate the call-site ABI.

Sources: [loader.c](../src/core/loader.c), [resolver.c](../src/resolver/resolver.c), [hooks.c](../src/hooks/hooks.c), [onlinefix.c](../src/onlinefix/onlinefix.c).

## C. Configuration parsing and runtime publication

### C.1 The native parser is a state machine

`sx_config_load()` zeroes the destination structure, opens the file, and reads fixed-size lines. It strips trailing text whitespace, counts indentation, and maintains a section enum such as `SEC_APPS`, `SEC_PACKAGE_IDS`, `SEC_DEPOT_KEYS`, or `SEC_ONLINEFIX`. A top-level line resets section-local state. This is a constrained indentation-based format.

The OnlineFix section has especially explicit validation:

- At indentation two, the key must parse as a numeric app ID in range; 480 itself is rejected as a managed game key.
- Duplicate game entries are rejected.
- A new entry starts with `keep_real_app_id = 0` and the four patch switches enabled.
- At indentation four, only the five supported option names are accepted.
- A bitset tracks which option names were already seen, rejecting duplicate fields.
- Invalid OnlineFix content clears the optional routing array and disables that section without discarding the rest of the unlock configuration.

This is an example of scoped failure: one malformed optional feature does not necessarily make every app disappear from the library.

### C.2 Notification does not directly call a Swift object inside Steam

`ConfigStore.mutate()` works in the companion process. Its notification is an interprocess signal. `live_reload_if_requested()` in Steam checks the Darwin notification token, reads the request identifier, validates its shape, checks required refresh helpers, and allocates/parses a candidate `sx_config_t`.

When the load fails, it frees the candidate and retains the active pointer. When a materially different candidate is accepted, it publishes it with `atomic_store(&sx_config_current, next)`. Hook code uses the shared configuration pointer when answering calls.

The current equality shortcut compares app/package/depot data and `hide_whats_new`; it does not compare every setting in `sx_config_t`. The host activation key likewise focuses on library-affecting data. Therefore this path should not be described as a guaranteed live reload mechanism for every UI setting, including family/routing options.

Atomic pointer publication makes the pointer replacement atomic. It does not by itself solve object lifetime: freeing an old configuration while another thread uses it would require additional ownership coordination. The visible reload branch does not immediately free the previously published object when it swaps to a new one.

After publication, the code updates the refresh app list, identifies newly added apps, and can start an achievement worker before arming library reconciliation. This sequencing tries to place metadata on disk before Steam redraws the added entries.

Sources: [ConfigStore.swift](../macsteam-app/Sources/MacsteamApp/ConfigStore.swift), [config.c](../src/config/config.c), [config.h](../src/config/config.h), [reconcile.c](../src/core/reconcile.c).

## D. Store bridge protocol and asynchronous request handling

The bridge uses Chrome DevTools Protocol messages over a local WebSocket. A command has a monotonically increasing integer `id`, a `method`, and `params`. The bridge stores a checked continuation in `waiting[id]`, sends a text JSON frame, and resumes the continuation when a matching reply arrives.

The implementation also schedules a five-second timeout that removes/resumes the same dictionary entry. Removal returns an optional continuation, so a later reply or timeout finds no entry after the first completion. Closing the connection cancels the socket and resumes all remaining waiters with a connection error. This is the mechanism that prevents a caller from waiting forever merely because its target disappeared.

Events arrive without a command response ID. The receiver distinguishes these paths and maintains execution-context state from events such as `Page.frameNavigated` and `Runtime.executionContextCreated`. It tracks the default context for the top frame, not just any iframe on a Store page.

For `Runtime.bindingCalled`, the code requires the binding name `macsteamHubcap`, a known matching top-frame context, a small bounded payload, a decodable request, bounded ID/name fields, and an allowed action. Before mutation, `handle()` evaluates `location.href` in that live context and checks that its Store AppID matches the request.

The resulting call path is **schematic**:

```text
Card click
  → JavaScript binding payload
  → Runtime.bindingCalled event
  → context/payload/action validation
  → live location/AppID revalidation
  → action-specific Swift installer or embedded service
  → JSON reply evaluated back in that context
```

A restart-dependent action must send its reply before Steam exits and destroys the page. The handler therefore separates some follow-up work from the immediate response. This is a lifetime issue: the page that initiated the request cannot remain the sole owner of work that intentionally closes it.

Source: [HubcapStoreBridge.swift](../macsteam-app/Sources/MacsteamApp/HubcapStoreBridge.swift).

## E. OnlineFix installation as an explicit pipeline

### E.1 Function-level call flow

```mermaid
sequenceDiagram
    participant Caller as UI or command
    participant Service as FixService
    participant Scan as GameScan / FixPackage
    participant Plan as Diagnosis / FixPlan
    participant Apply as FixApply
    participant Audit as FixAudit
    participant Pack as FixPack
    Caller->>Service: install(archive, appID, name)
    Service->>Service: extract archive; defer temporary cleanup
    Service->>Scan: read package and installed game
    Service->>Plan: diagnose; stop on blocking finding
    Service->>Plan: build intended changes
    Service->>Apply: apply(plan)
    loop Up to six audit rounds
        Service->>Audit: compare current state with expected state
        Audit-->>Service: findings and repair plan
        Service->>Apply: apply repairs if changed
        Service->>Scan: read updated game state
    end
    Service->>Service: supported Photon / Mac bundle operations
    Service->>Pack: write recipe and repair payload
    Service-->>Caller: Outcome
```

The archive overload extracts into a temporary root and uses `defer` to remove that root. The root-based overload first calls `CompatibilityRunner.ensure()`, resolves the actual game folder, and checks installation state. Failure at those guards produces an `Outcome.error` rather than proceeding with guessed destinations.

The service then reads `FixPackage`, builds a `GameScan`, collects Photon candidates, and runs diagnosis. Blocking findings stop before `FixApply`. Non-blocking findings remain in the outcome/recipe so an installed result can still carry warnings.

### E.2 Audit convergence is bounded

The audit is more than one blind second copy. The current loop runs `1...6`, deduplicates findings by code/title/detail, applies the returned repair plan, merges written/removed records, unions Wine DLL requirements, and includes new copies/removals in the next installed-plan view. A fresh scan follows each changed round.

That merge matters: if a repaired DLL were omitted from the next round's expected plan, the next audit could treat the repair as an inconsistency and undo/repeat it. Nevertheless the loop cap is a safety bound, not a mathematical proof that all possible inconsistencies converged. A sixth changed round is not equivalent to exhaustive compatibility validation.

Later operations compute a final Photon route from the observed state, perform supported ID/auth changes, and construct `FixRecipe`. The recipe stores route/auth strings, file metadata, notes, removed paths, and per-file Photon ID information. `prepareLaunchOverrides()` handles the launch side before the outcome is returned.

`Outcome.installed = true` means this service reached its installed completion path. A live connection verdict lives in a separate `launchTest` field and can only exist when that testing path ran.

Sources: [FixService.swift](../onlinefix/Sources/OnlineFixApp/FixService.swift), [FixAudit.swift](../onlinefix/Sources/OnlineFixApp/FixAudit.swift), [FixBuild.swift](../onlinefix/Sources/OnlineFixApp/FixBuild.swift).

## F. How the scanner reads Windows binaries

### F.1 PE header validation

`PortableExecutable.read(_ data:)` checks minimum size, the DOS `MZ` signature, and `e_lfanew` at file offset `0x3C`. That field locates the PE header, which must carry `PE\0\0`. It then reads machine type, section count, optional-header size, and characteristics using bounded little-endian helpers.

The optional-header magic distinguishes PE32 (`0x010B`) from PE32+ (`0x020B`). That changes where data-directory records begin and whether import thunks are 32 or 64 bits. The word “optional” is the PE format's historical name; the parser still needs the relevant header content.

### F.2 RVA to file-offset conversion

A Relative Virtual Address names a position in the image's loaded address space. It cannot simply be used as an index into the file bytes. The parser searches a section containing that RVA, then computes:

```text
fileOffset = section.rawAddress + (rva - section.virtualAddress)
```

The section span uses `max(virtualSize, rawSize)`. Bounds checks on subsequent reads still matter: an address inside the virtual section span may not correspond to usable bytes in a malformed/truncated file.

### F.3 Import and export evidence

The import directory is data-directory entry one. The parser walks 20-byte descriptors, with a hard iteration bound, stopping at a zero terminator or insufficient bytes. The module name is lowercased for comparisons. Function-name lookup uses `OriginalFirstThunk` when present and `FirstThunk` otherwise.

Delay imports have their own directory and descriptor shape. The source specifically reads the DLL name RVA at descriptor offset four; the import-address-table RVA at offset twelve is not a DLL-name pointer. This is the sort of structural distinction a raw string search misses.

The resulting evidence is represented as a set of imported modules and a dictionary from module name to a set of imported function names. Diagnosis can compare these names with exports supplied by a candidate payload. A DLL with the correct filename but missing a required export can still fail at load time.

### F.4 Choosing the executable

`GameScan.mainExecutable()` filters `.exe` files and known helpers, then ranks candidates. Its score combines file size, normalized game/folder-name matches, launcher-name penalties, and small bonuses for relevant imports. A reasonably sized exact game-name match gets a strong preference.

The fallback regex import scan is limited to small malformed binaries in that ranking path; scanning large binaries as text was expensive. Even the normal PE path only proves static imports: a module loaded through `LoadLibrary` or engine plugin configuration may not appear there.

Sources: [PortableExecutable.swift](../onlinefix/Sources/OnlineFixApp/PortableExecutable.swift), [GameScan.swift](../onlinefix/Sources/OnlineFixApp/GameScan.swift).

## G. File mutation, recovery packs, and their exact guarantees

`FixApply.apply()` has a defined operation order: copies, restores, text edits, overlay modifications, removals, and prefix overrides. The `Result` records written relative paths and whether a copy created a previously missing file. The first record for a path wins so a later edit does not erase the copy step's created/replaced decision.

`copyIntoPlace()` stages a copy beside the destination, creates a `.onlinefix-backup` if the destination exists and no backup exists yet, removes the current destination, and moves staging into its place. This preserves an original backup, but it is **not** a whole-install transaction and not a single atomic replace of an existing destination: there is a remove/move interval, and a later failure can leave earlier mutations applied.

Removals use `.onlinefix-removed` copies so uninstall can recover content. Text/configuration edits have their own helper behaviour. A recovery explanation must distinguish the recipe, installed payload, replacement backups, removed-file backups, and Photon-specific backups; one file does not replace all the others.

`FixPack.file(_:in:)` rejects absolute paths, NUL bytes, empty components, `.` and `..`. It canonicalizes the base and candidate and requires the candidate to remain under the canonical game root. This helps prevent recipe paths or symlink traversal from reaching unrelated files.

`FixPack.write()` recreates the payload directory and copies recorded installed files into it. `writeRecipe()` serializes metadata; `verify()` compares supported expected content; `restore()` uses the payload; `undo()` uses created/replaced state and recovery files. A corrupted recipe or missing backup can limit recovery even if some payload files remain.

Dates are decoded with ISO-8601 first and an older default strategy as fallback. Optional fields such as `macBuild`, route, auth, and per-file Photon targets let older recipes remain readable when newer metadata is absent.

Sources: [FixApply.swift](../onlinefix/Sources/OnlineFixApp/FixApply.swift), [FixPack.swift](../onlinefix/Sources/OnlineFixApp/FixPack.swift).

## H. OnlineFix's native session state and IPC rewriting

### H.1 Readiness is published last

`of_install_resolved()` gathers seven required targets before installing anything. Missing/disabled targets prevent activation. It then installs replacement or instrumentation hooks and only sets atomic `of_ready = true` after every installation succeeds.

If installation fails partway, the code does not roll back every already-installed Dobby hook. Its intended containment is that those wrappers remain in passthrough while `of_ready` is false. Thus “all-or-nothing activation” is more precise than “all-or-nothing patch installation.”

### H.2 Session changes happen under a mutex

`of_start()` creates a fresh `OFSession`, validates the game pointer/value, reads configured options, and recognizes exact launch arguments through `of_argument()`. The argument parser handles whitespace, quote delimiters, and escapes so `-onlinefix` is an argument match rather than an arbitrary substring.

Under the session mutex it increments `generation`, replaces `current`, and releases the lock. `of_session()` copies the structure under that same lock. `of_networking()` sets the networking flag under lock and logs its first transition.

The source explicitly uses one active session per Steam process. It is not a per-pipe/per-game session map. Concurrent launches can replace that shared context; the generation value helps reject stale in-flight rewrites but does not provide independent concurrent sessions.

### H.3 Pipe identity and returned identity differ

`session_hook()` changes the ID passed to `SetAppIDForCurrentPipe` to 480 only when the active game matches and `keep_id` is false. It preserves the ID when real-ID pipe behaviour is requested.

The utilities IPC hook has a different rule. `of_identity()` temporarily restores the real game ID when startup restoration is enabled and networking has not yet been touched. Once networking begins, that restoration condition stops applying. The code comment explicitly distinguishes the client-side pipe ID from what the game is told.

### H.4 Buffer layout and response checks

The current `IPCBuffer` declaration has compile-time offset assertions: cursor at byte 16 and error at byte 30. `readable()` checks pointers, error/mode flags, cursor, written/capacity consistency, extent, and required available bytes. Those checks depend on the declared layout being correct for the running Steam build.

In `utils_hook()`, a session snapshot and output write position are captured before calling the original dispatcher. Afterward, it checks the method identifier, output growth, a serialized type marker, and that the session generation is unchanged. Only then does it overwrite the returned 32-bit AppID using `memcpy`.

The generation check prevents a reply initiated under session A from being rewritten using session B after another launch occurred during the original call. It does not validate the semantic correctness of an outdated IPC method identifier.

Sources: [onlinefix.c](../src/onlinefix/onlinefix.c), [session.c](../src/onlinefix/session.c), [ipc.h](../src/onlinefix/ipc.h), [identity.c](../src/onlinefix/patch/universal/identity.c).

## I. Managed assembly parsing and supported Photon edits

The managed parser treats a .NET assembly as structured PE/CLI data, rather than searching for a method name and editing the nearest bytes. Its model exposes types, fields, methods, constant values, signatures, metadata tables, and IL method-body ranges.

Metadata indices vary in width. Heap-size flags determine whether string/GUID/blob indices use two or four bytes. Table row counts similarly affect table-index sizes, and coded indices combine a table-selection tag with a row number. A parser that assumed every index was two bytes would misread larger assemblies.

`enumValue(of:)` reads constants attached to enum fields. `type(named:namespace:)`, `fields(of:)`, and `methods(of:)` locate the relevant authentication type and methods. Signature tokens connect referenced types back to metadata rows.

`ilBody(rva:)` maps a method RVA to file bytes and recognizes tiny versus fat IL headers. The current fat-header branch uses a 12-byte header. This is a concrete supported form, not an unrestricted implementation of every possible managed executable variant.

Photon helpers then recognize particular getter/setter or authentication-site shapes and prepare bounded modifications. Keeping replacement code within the original body length avoids shifting the remainder of the file and invalidating every downstream offset. Unknown shapes remain a reason not to apply that specific patch.

Three validations must remain separate:

| Validation | What it establishes |
| --- | --- |
| Assembly structure parses | Metadata and method ranges can be located |
| Recognized method form matches | This implementation knows a bounded edit for that code |
| Photon accepts the resulting request | The live server accepted this route and payload |

The first two happen locally; the third is a network observation. Altering a getter or ID cannot prove the backend supports the selected auth mode or that another player's client uses the same application/region/version.

Sources: [ManagedAssembly.swift](../onlinefix/Sources/OnlineFixApp/ManagedAssembly.swift), [PhotonAuth.swift](../onlinefix/Sources/OnlineFixApp/PhotonAuth.swift), [PhotonRoute.swift](../onlinefix/Sources/OnlineFixApp/PhotonRoute.swift).

## J. Achievement cache internals and an added clarification

The overview emphasizes the schema/stats request path. The full `achiev_cache.c` implementation also has **local querycache reconstruction**, which is an important additional input rather than a new network schema fetch.

The current `sync_app()` sequence is:

1. Allocate a bounded achievement array.
2. Call `sx_achiev_purge_borrowed()` before reconstructing stats, because purging afterward could delete the file just created. Its marker prevents repeating that cleanup indiscriminately.
3. If the binary schema is absent, attempt `write_schema_from_querycache()`.
4. Attempt `write_stats_from_querycache()` for the selected user directory.
5. Prefer the binary schema; fall back to `load_schema_querycache()` if necessary.
6. Read the existing library-cache document as an array of key/value pairs. Preserve other entries.
7. Load the account's local stats snapshot and build a replacement achievements entry.
8. Write a separate progress cache used by the grid badge.
9. Serialize the library-cache JSON, compare bytes, and write only when changed.

The querycache contains gzipped JSON. Its `internal_key` encodes the stat/bit mapping as `stat * 256 + bit`, allowing the writer to reconstruct supported binary KeyValues data. The source documents required output details such as `ACHIEVEMENTS` stat type, root fields, and terminal END markers. A visually similar JSON list without those mappings is weaker than a complete schema.

The sync return value has three meanings:

```text
0 = could not produce/write a usable entry
1 = entry changed and was written
2 = usable serialized entry already matched disk
```

`hook_stats.c` uses those distinctions: a new write arms refresh; a missing schema schedules retry; an unchanged result does not trigger an endless redraw loop. `AchievCache.syncNow()` in Swift intentionally collapses nonzero results to success.

The JavaScript patch changes the guard that decides whether Steam asks for cached achievements. Its literal search/replacement pair includes:

```javascript
// Existing guard shape:
.details?.achievements.vecHighlight===void 0
// Replacement guard shape, padded to equal byte length:
.details?.achievements?.nTotal===0
```

The distinction is that an empty object can already contain `vecHighlight`; checking only for its absence skips a cache read even when `nTotal` is zero. The patch also adjusts the corresponding request guard. This is why metadata files alone can exist while the visible card stays absent.

Sources: [achiev_cache.c](../src/feats/achiev_cache.c), [stats_cache.c](../src/core/stats_cache.c), [hook_stats.c](../src/hooks/hook_stats.c), [hook_achievui.c](../src/hooks/hook_achievui.c).

## K. Family state and the packet ABI boundary

`family.c` uses a mutex around remembered shared-app arrays and evidence loading. It combines an on-disk remembered list, sharing-log evidence, and manifest ownership evidence. Several loaded flags cache that work for the process lifetime. This is an implementation choice with consequences for stale observations.

The current ownership path has the following effective shape, **schematic**:

```c
if (!configured(app) || !ownership_ready) return original_result;
observe_family_evidence(app, info, original_result);
if (shared(app) && !bypass_applies(app)) return original_result;
if (original_result) return original_result;
fill_supported_local_ownership_fields(info);
return 1;
```

That positive-result early return is important when evaluating claims that it rewrites every family-owned response. It does not. Eligibility also depends on the game being in the configured app list, not merely present somewhere in Steam's family UI.

The packet discrepancy is about C object representation. A plain `CNetPacket_t` with data/length fields and a C++ interface object with a vtable/refcount are not interchangeable even though both are passed as pointers. Casting a `void *` only changes the compiler's interpretation; it does not convert the object.

The current notification scanner limits the byte scan to 4096 and checks for `NotifyRunningApps`. That bounds the search length only after a valid data pointer and length have been obtained. It cannot make an incorrect field interpretation safe. The export's vtable-access repair claim therefore needs direct source/ABI verification before being treated as restored.

Sources: [family.c](../src/feats/family.c), [apps.c](../src/feats/apps.c), [hook_license.c](../src/hooks/hook_license.c), [steam_types.h](../src/steam_types.h).

## L. MacGameFix's shell protocol and Windows loader

### L.1 Shared script dispatch

`gfr_main()` runs inside a game-specific installer. `GFR_INNER=1` bypasses the shared-row wrapper so the script can query or restore its original folder implementation without recursing through the same wrapper indefinitely.

`gfr_setup()` records the executable list, DLL, required files, discovered AppID/prefix, shared row, and per-game plugin directory. `gfr_can()` checks prerequisites. `gfr_status()` compares installed payloads/manifests and verifies that the row remains usable under the currently selected tool.

The status output is a small text protocol: diagnostic lines explain the situation and a recognized state word drives the model. Some outputs such as `plugin: yes` are capability metadata rather than the final installed state. Parsing an arbitrary occurrence of the word “installed” in a log would be incorrect.

Tool eligibility uses Steam's specific/default mapping first. Only when that yields nothing does the stable-prefix fallback synthesize `notproton-26` from a `CrossOver 26.x` record and compare it with the row's patterns. That synthesized value is internal eligibility evidence; it does not write a new Steam mapping.

### L.2 Per-file publication and one-way-at-a-time installation

`gfr_install()` copies changed payloads as `.mgf-new` and renames them into place. It writes notes and `fix.txt` similarly, removes stale DLL names no longer referenced by the manifest, then invokes `np_plugins_install()`.

This uses atomic rename for individual files, allowing an already-loaded old file to remain mapped while its directory entry changes. It does not make the complete multi-file/plugin/options operation one atomic transaction. Status checks and later maintenance detect incomplete combinations.

Switching to the plugin way first restores an existing folder installation. Switching back removes plugin state before using the folder path. This avoids intentionally loading two copies of the same fix through both mechanisms.

### L.3 What `fix.txt` actually drives

The manifest line format is:

```text
<exe>[,<exe>...]|<dll>[|<library>:<function>[,<function>...]]
```

`mgf-game-fixes.dll` is a Windows loader. It finds records matching the current executable, validates bare DLL names, and calls `LoadLibraryW()` for the referenced fix inside that game's plugin directory. Where a third field exists, `GetProcAddress()` finds the replacement function and `redirect_import()` points the executable's corresponding import at it.

Import redirection changes the function pointer the executable calls; it does not require rewriting every call instruction. Its applicability depends on that executable importing the named function from the named library in a supported form.

Timing also matters. The loader comments state that NotProton queues loading after imported DLL initialization but before the executable entry point. This is early enough for many executable-import hooks, but too late for a fix that must run before an already-initialized imported DLL.

Sources: [game-fix-row.sh](../macgamefix/fixes/game-fix-row.sh), [notproton-plugins.sh](../macgamefix/fixes/notproton-plugins.sh), [mgf-game-fixes.c](../macgamefix/fixes/mgf-game-fixes.c).

## M. Signed catalog installation and switching

The MacGameFix updater authenticates manifest bytes with `Curve25519.Signing.PublicKey.isValidSignature()`. It accepts the supported encoded signature form, decodes the manifest, compares its version, and checks `minimumApp` against the component version.

`update()` then downloads the ZIP and verifies its SHA-256 against `zipSHA256`. It extracts into a UUID-named staging directory. Files must match the signed manifest's flat inventory: unlisted entries are rejected, unsafe names are rejected, and each listed file's content hash is checked. Supported installer scripts receive executable permissions.

After validation, it moves the staged files into a version-named directory, creates a temporary relative symlink, and renames that symlink to `current`. This makes the active-directory switch a single directory-entry change. Consumers resolving `current` get one selected version rather than a directory progressively overwritten file by file.

`Catalog.active()` chooses that downloaded catalog only when it is newer than the bundle's and compatible with the embedded component version. Otherwise it returns the bundled resources. Merely having a downloaded directory does not prove the app uses it.

The distinction between manifest authenticity, ZIP integrity, per-file integrity, and runtime compatibility is useful: a correctly signed catalog can still be incompatible with an older app, and a compatible manifest cannot excuse a mismatched file hash.

Sources: [Automation.swift](../macgamefix/Sources/MacGameFixKit/Automation.swift), [Core.swift](../macgamefix/Sources/MacGameFixKit/Core.swift).

## N. NotProton's runner and plugin phases

The runner is a large shell program with configuration parsing, runner/prefix selection, environment preparation, feature staging, and execution phases. Plugin declarations are not arbitrary shell code: the parser recognizes a fixed field vocabulary including `tools`, `apps`, `env`, `overrides`, `stage`, `inject`, `patch`, `processes`, and lifecycle fields. Their interpretation is implemented in the runner/host.

A plugin may add Wine overrides, stage a file, request injection, or declare a binary patch. These actions happen at different layers. An `overrides` field changes module resolution order; an injected DLL executes code; a `patch` record asks supported patch machinery to alter recognized bytes. A label/group field only changes presentation.

The run script maintains staged-plugin originals and copies under a keep directory. That lets it distinguish content previously placed by a plugin from the game's own content when applying or restoring supported staged files.

OnlineFix-related launch preparation additionally scans the actual game/nested executable layout and assembles native override entries. The runner comments state that the last duplicate DLL entry in `WINEDLLOVERRIDES` wins, so append order is semantic, not just formatting.

Plugin-host patch structures include architecture, target module, trigger, byte forms/masks, and a bounded applied-patch record. It inspects supported images and sections. This is a finite declarative patch engine whose records need to match their binary targets; it is not a generic compiler that derives a fix from an error message.

Sources: [payload/run](../notproton/app/Sources/NotProtonApp/Resources/payload/run), [plugin_host.c](../notproton/plugin-host/plugin_host.c), [notproton_plugin.h](../notproton/plugin-host/notproton_plugin.h).

## O. CloudRedirect's protobuf interception in detail

### O.1 Installation order and original function pointers

The macOS runtime resolves the validated native profile and protobuf helpers before replacing transport slots. It stores originals for transport slots 5, 7, and 8, then replaces them with the supported wrappers. Remote-storage slot 24 is separately wrapped for `IsCloudEnabledForApp`. These slot numbers are this port's validated profile assumptions.

The wrapper entry uses a `HookGuard`, checks shutdown state, and loads the original function pointer with acquire ordering. During shutdown it falls through to the original where available. The yielding-send path also has a bounded wait for an original pointer, covering startup ordering.

### O.2 Request dispatch

The request path is **schematic**:

```cpp
if (shutting_down) return original(...);
if (supported_metadata_request && metadata_feature_enabled)
    return metadata_specific_path(...);
if (!redirect_enabled || !recognized_cloud_rpc || !protobuf_helpers)
    return original(...);
serialize_request_object_to_bytes();
parse_supported_protobuf_fields();
identify_app_and_validate_managed_namespace();
RpcResult reply = DispatchCloudRpc(method, app, fields);
parse_generated_reply_bytes_into_Steam_response_object();
return_supported_result_or_fall_through();
```

Steam passes its own protobuf message objects, so the hook needs resolved serialize/parse helpers. The local `PB::Field` representation is an intermediate view of bytes, not permission to reinterpret arbitrary Steam objects as that vector.

Recognized method names include `Cloud.GetAppFileChangelist#1`, begin/commit upload, begin/complete batch, file download, delete, launch intent, session suspend/resume, and conflict reporting. Their handlers return a `RpcResult` with a protobuf writer body and an EResult, defaulting to OK for successful constructed responses.

A generated body and success code must agree. Returning a success code while failing to populate the expected response object can leave Steam with an internally inconsistent result. The wrappers explicitly check helper availability and parsing outcomes rather than assuming any local JSON/blob result is a valid Steam response.

### O.3 Provider interface and error distinctions

`ICloudProvider` exposes initialization/authentication, upload/download/remove, existence checks, and listing operations. `ExistsStatus` distinguishes Missing, Exists, and Error. The default upload-batch path skips only definite Exists; Error does not mean the content already exists.

The path convention includes account, app, and blob namespaces. Metadata and blob indices allow lookups by filename and content hash. Pending journals and batch trackers preserve transfer/commit state independently of the visible file list.

Provider HTTP retry is an inner operation: `CloudProviderBase::ApiRequest()` obtains a token, throttles calls, performs a request, exits immediately on TLS failure, and retries supported rate-limit/timeout failures with backoff. Multiple provider requests can multiply the delay seen by a higher-level Steam operation. A per-request attempt cap is not a total startup deadline.

This is why the absent historical cooldown matters technically. A fast-fail policy would change control flow at this provider layer; a UI-only loading indicator cannot remove those sleeps from a synchronous caller's path.

Sources: [runtime.cpp](../vendor/cloudredirect/src/platform/macos/runtime.cpp), [cloud_hooks.cpp](../vendor/cloudredirect/src/platform/macos/cloud_hooks.cpp), [rpc_handlers.h](../vendor/cloudredirect/src/common/rpc_handlers.h), [cloud_provider.h](../vendor/cloudredirect/src/common/cloud_provider.h), [cloud_provider_base.cpp](../vendor/cloudredirect/src/common/cloud_provider_base.cpp).

## P. GUI models, lifetime, and background work

SwiftUI views describe presentation from state. Models marked `ObservableObject` expose `@Published` fields, and `@ObservedObject` views invalidate when those fields change. A button closure generally invokes a model method; the actual persistent mutation is performed by that method's service/configuration layer.

`@MainActor` models serialize actor-isolated UI access. That annotation does not automatically make synchronous file reads, archive operations, or subprocess waits run in the background. Each operation still needs its own asynchronous/detached/external-process design where appropriate.

Embedding APIs retain shared models so page navigation does not recreate every scan/install state. Cached hosting controllers also preserve view/controller lifetime. Conversely, a transient page or dialog should not be the only owner of work intended to survive its dismissal.

`NSHostingController.sizingOptions = []` in embedding code stops upstream view sizing from dictating the host window. Some integrations also suppress toolbar bridging. These choices explain why upstream pages can share logic while their toolbar/window behaviour differs inside macSteam.

Headless modes use the same executable but a different lifecycle. Some call `dispatchMain()` while a `Task` performs async work and exits with a code. Starting a command mode is not equivalent to launching an AppKit window and waiting for user events.

Sources: [main.swift](../macsteam-app/Sources/MacsteamApp/main.swift), [MainViewController.swift](../macsteam-app/Sources/MacsteamApp/MainViewController.swift), [OnlineFix Embed.swift](../onlinefix/Sources/OnlineFixApp/Embed.swift), [NotProton Embed.swift](../notproton/app/Sources/NotProtonApp/Embed.swift), [CloudRedirectEmbed.swift](../macsteam-app/Sources/MacsteamApp/CloudRedirectEmbed.swift).

## Q. Technical invariants to check when changing this code

| Invariant | Concrete failure when violated | Main code to inspect |
| --- | --- | --- |
| Hook signature matches the target ABI | Corrupted arguments, invalid pointer reads, crashes | `src/hooks/`, `src/steam_types.h`, profiles |
| Resolved address identifies the intended function | Detour installs successfully into unrelated code | `src/resolver/` |
| Session context survives an in-flight reply | Another game's response gets the wrong identity | `src/onlinefix/session.c`, `identity.c` |
| DLL bitness and exports match consumers | Loader error before the game's first frame | `PortableExecutable`, `FixDiagnosis` |
| A proxy is in the real executable's loading path | Files look installed but no fix code executes | `GameScan`, `FixBuild`, runner script |
| Recovery metadata distinguishes created/replaced files | Uninstall removes original content or fails to restore it | `FixApply`, `FixPack` |
| Plugin tool restriction matches the selected runner | Payload exists but is never offered/loaded | `game-fix-row.sh`, `.conf` records |
| Launch options are updated through the active owner | Steam writes the old setting back at exit | `SteamUICompat`, launch-options writers |
| Schema definitions remain separate from borrowed progress | Another user's unlocks appear locally | `hook_stats.c`, `achiev_cache.c` |
| Cloud response bytes match the expected protobuf result | Steam accepts an incomplete or inconsistent reply | `cloud_hooks.cpp`, RPC handlers |
| Catalog manifest and file hashes match | Updater refuses activation or wrong payload is used | MacGameFix `Automation.swift` |
| Bundle/resources/deployed copies match the tested code | A fix passes in source but installed behaviour stays old | `build.sh`, installers, content checks |

These invariants provide a code-review checklist, not a claim that every one has been revalidated in live Steam during this documentation pass. The addendum changes documentation only.
