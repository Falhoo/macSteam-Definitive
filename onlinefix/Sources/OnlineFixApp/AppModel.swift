import AppKit
import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {

    // Games
    @Published var games: [ManagedGame] = []
    @Published var fixes: [FixRecord] = []
    @Published private(set) var fixWarnings: [Int: String] = [:]

    @Published var busy = false
    private var refreshTask: Task<Void, Never>?
    private var refreshAgain = false
    private var refreshAuditAgain = false
    private var gamesRevision: UInt64 = 0
    private var lastMaintenanceAt: Date?
    private var resolvedFixWarnings: Set<Int> = []

    @Published var fixMessage = ""
    private var lastAddedID: Int?

    // Photon app ids, read out of a game's own files
    /// What the scanner found in each game's files, by AppID.
    @Published var photonScans: [Int: [PhotonPatch.Candidate]] = [:]
    /// Games whose files are being read right now.
    @Published var photonScanning: Set<Int> = []
    /// The folder each scan read, so the same one is not read twice.
    private var photonScanFolders: [Int: String] = [:]

    init() {
        let file = Store.load()
        if games != file.games { games = file.games }
        if fixes != file.fixes { fixes = file.fixes }
        lastAddedID = file.lastAddedID
        refresh(fullAudit: true)
    }

    // MARK: - Refresh

    func refresh(fullAudit: Bool = false) {
        guard !busy else {
            refreshAgain = true
            refreshAuditAgain = refreshAuditAgain || fullAudit
            return
        }
        guard refreshTask == nil else {
            refreshAgain = true
            refreshAuditAgain = refreshAuditAgain || fullAudit
            return
        }
        refreshAgain = false
        let runMaintenance = fullAudit || lastMaintenanceAt.map {
            Date().timeIntervalSince($0) >= 300
        } ?? true
        let startingRevision = gamesRevision
        // Another process (the store-page bridge) may have added a game or an
        // installed fix. Read manifests and verify installed files off the UI actor.
        refreshTask = Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                let file = Store.load()
                let repaired = runMaintenance
                    ? FixService.verifyAll(games: file.games, fixes: file.fixes) : [:]
                // Reload after verification so an external bridge write made
                // while files were being checked is reflected in this result.
                let latest = Store.load()
                let warnings: [Int: String]? = runMaintenance
                    ? Dictionary(uniqueKeysWithValues: latest.fixes.compactMap { fix in
                        if case .missing = FixInstaller.state(of: fix) {
                            return (fix.id, "Fix files are missing or were replaced, reinstall it")
                        }
                        return FixInstaller.gdkIssue(for: fix).map { (fix.id, $0) }
                    }) : nil
                let storeChangedDuringVerification = latest.games != file.games
                    || latest.fixes != file.fixes
                return (latest, repaired, warnings, storeChangedDuringVerification)
            }.value
            guard let self else { return }
            let (file, repaired, warnings, storeChangedDuringVerification) = snapshot
            if storeChangedDuringVerification { self.refreshAgain = true }
            if self.gamesRevision == startingRevision {
                if file.games != self.games {
                    self.games = file.games
                    self.resolvedFixWarnings.formIntersection(Set(file.games.map(\.id)))
                }
                if file.fixes != self.fixes {
                    self.fixes = file.fixes
                    self.resolvedFixWarnings.formIntersection(Set(file.fixes.map(\.id)))
                }
                if file.lastAddedID != self.lastAddedID { self.lastAddedID = file.lastAddedID }
            } else {
                self.refreshAgain = true
            }
            if let warnings {
                if self.fixWarnings != warnings { self.fixWarnings = warnings }
                self.resolvedFixWarnings = Set(warnings.keys)
            }
            if self.gamesRevision == startingRevision && runMaintenance {
                let repairedIDs = Set(repaired.keys)
                let repairMessage = repaired.values.first?.message
                let didRepair = await Task.detached(priority: .utility) {
                    FixPreparation.run(games: file.games, fixes: file.fixes,
                                      repairedIDs: repairedIDs)
                }.value
                if didRepair {
                    self.fixMessage = repairMessage ?? "Repaired OnlineFix files."
                    self.persist()
                }
                self.lastMaintenanceAt = Date()
            }
            self.refreshTask = nil
            if self.refreshAgain {
                self.refreshAgain = false
                let auditAgain = self.refreshAuditAgain
                self.refreshAuditAgain = false
                self.refresh(fullAudit: auditAgain)
            }
        }
    }

    private func waitForRefreshToFinish() async {
        while let pending = refreshTask {
            await pending.value
        }
    }

    // MARK: - Busy state

    private func finishBusyOperation() {
        busy = false
        refresh()
    }

    /// Downloads an archive through the original OnlineFix install path (extract,
    /// build, apply for Wine/NotProton), then applies original SomeAppOnlineFix
    /// Photon patches where applicable. No installer window opens.
    private func installArchiveDirect(appID: Int, name: String, archive: URL,
                                      password: String?,
                                      relay: InstallProgressRelay) async throws -> String {
        let photon = photonTargets(appID: appID)
        let report: @Sendable (String) -> Void = { relay.report($0) }
        let outcome = try await Task.detached(priority: .userInitiated) {
            try await FixService.install(
                appID: appID, name: name, archive: archive, password: password,
                photonRealtime: photon.0, photonVoice: photon.1,
                progress: report)
        }.value
        if let error = outcome.error { throw ManagerError(error) }
        guard outcome.installed else {
            throw ManagerError(outcome.message.isEmpty
                ? "The OnlineFix install did not complete." : outcome.message)
        }
        var recorded = outcome
        if let folder = Store.gameFolder(for: appID, name: name),
           ![2644470, 739630, 3241660, 105600].contains(appID) == false,
           !recorded.notes.contains(where: { $0.contains("SomeAppOnlineFix Photon patch") }) {
            let original = SomeAppPhotonPatches.apply(
                appID: appID, name: name, gameFolder: folder,
                bundle: FixInstaller.nativeMacBundle(in: folder))
            if let note = original.note, recorded.notes.last != note {
                recorded.notes.append(note)
            }
        }
        await FixService.confirmLaunchOverrides(appID: appID, name: name)
        if let game = games.first(where: { $0.id == appID }) {
            recordFix(recorded, for: game)
            storeSetKeepRealAppID(recorded.keepRealAppID, appID: appID, name: name)
        }
        let identity = recorded.keepRealAppID
            ? "its own AppID, which Steam's relay needs"
            : "AppID 480"
        let message = recorded.message
            + " Launch \(name) from Steam. It runs as \(identity)."
        relay.finish(message)
        return message
    }

    // MARK: - Games

    /// Games and fixes removed in this session. The store-page bridge helper runs
    /// its own AppModel against the same games.json, so a removal has to survive the
    /// helper writing back its older copy of the file.
    private var removedGames: Set<Int> = []
    private var removedFixes: Set<Int> = []

    /// The Store card runs in another process and the windowed app performs installs.
    /// Pick up a games.json/fix record written there before reporting status or acting
    /// on a game, so the card sees an install or removal immediately.
    private func reloadStoreFromDisk() {
        guard !busy else { return }
        let file = Store.load()
        if file.games != games { games = file.games }
        if file.fixes != fixes { fixes = file.fixes }
        if file.lastAddedID != lastAddedID { lastAddedID = file.lastAddedID }
    }

    func persist() {
        // Merge with what is on disk: another process may have added a game or an
        // installed fix since this one last read it.
        var file = Store.load()
        let ourGames = Set(games.map(\.id))
        let ourFixes = Set(fixes.map(\.id))
        file.games = games + file.games.filter {
            !ourGames.contains($0.id) && !removedGames.contains($0.id)
        }
        file.fixes = fixes + file.fixes.filter {
            !ourFixes.contains($0.id) && !removedFixes.contains($0.id)
        }
        file.lastAddedID = lastAddedID
        games = file.games
        fixes = file.fixes
        removedGames = removedGames.subtracting(ourGames)
        removedFixes = removedFixes.subtracting(ourFixes)
        do {
            try Store.save(file)
            gamesRevision &+= 1
            fixWarnings = [:]
            resolvedFixWarnings.removeAll()
            OnlineFixRouting.emit(routingEntries)
        } catch {
            fixMessage = "Could not save games.json: \(error.localizedDescription)"
        }
    }

    /// A game is only fixed when the fix's files are still in its folder. Steam
    /// re-downloads, verifies and repairs games by putting the game's own files
    /// back, which removes the fix while the record of it stays behind.
    func fixIsInstalled(_ appID: Int) -> Bool {
        if let fix = fixes.first(where: { $0.id == appID }),
           FixInstaller.isInstalled(fix) {
            return true
        }
        let name = games.first { $0.id == appID }?.name ?? ""
        guard let folder = Store.gameFolder(for: appID, name: name) else { return false }
        return FixInstaller.hasOnlineFix(in: folder)
    }

    /// The list and toggles macSteam's dylib applies at each game's launch.
    ///
    /// A game whose recorded fix is no longer on disk is left out: Steam put the
    /// game's own files back (a verify, an update, a repair), so launching it as
    /// Spacewar would land it in Spacewar's identity without the fix that goes with
    /// it, which is how a game that "worked yesterday" stops starting. Until the
    /// fix is reinstalled it starts as itself, which at least works.
    var routingEntries: [RoutingEntry] {
        Self.routingEntries(games: games, fixes: fixes)
    }

    /// Builds the routing list straight from games.json without constructing a model or
    /// running the install audit. The launch-time sync and the headless store bridge only
    /// need this projection, and the audit scans every fixed game folder.
    nonisolated static func routingEntries(games: [ManagedGame], fixes: [FixRecord]) -> [RoutingEntry] {
        let fixesByID = Dictionary(fixes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let installedByID = fixesByID.mapValues { FixInstaller.isInstalled($0) }
        return games.compactMap { game in
            let fix = fixesByID[game.id]
            let installed = installedByID[game.id] ?? false
            if fix != nil, !installed { return nil }
            // The recipe decides this: SomeAppOnlineFix routes PICO PARK 2's native
            // Mac build as Spacewar (480) so its Photon session matches everyone
            // else's, while Steam-auth games keep their own AppID for relay. Do not
            // force every Mac bundle to its real AppID here.
            return RoutingEntry(appID: game.id, name: game.name,
                                hasFix: installed,
                                keepRealAppID: game.keepRealAppID,
                                startupAppID: game.patches.startupAppID,
                                overlayAppID: game.patches.overlayAppID,
                                inputAppID: game.patches.inputAppID,
                                statsAppID: game.patches.statsAppID)
        }
    }


    // MARK: - Adding games

    func alreadyAdded(_ id: Int) -> Bool { games.contains { $0.id == id } }

    @discardableResult
    private func insertGame(id: Int, name: String, imageURL: String? = nil) -> Bool {
        guard id > 0 else { return false }
        guard !alreadyAdded(id) else { return false }
        var game = ManagedGame(id: id, name: name, imageURL: imageURL)
        game.keepRealAppID = true
        game.patches.startupAppID = true
        game.patches.overlayAppID = true
        game.patches.inputAppID = true
        game.patches.statsAppID = true
        games.append(game)
        lastAddedID = id
        removedGames.remove(id)
        persist()
        return true
    }

    /// Adds a game handed over by the store page without reporting it as an add.
    func addGameIfNeeded(id: Int, name: String, imageURL: String? = nil) {
        guard id > 0, !alreadyAdded(id) else { return }
        _ = insertGame(id: id, name: name, imageURL: imageURL)
    }
    func recordFix(_ outcome: FixService.Outcome, for game: ManagedGame) {
        fixes.removeAll { $0.id == game.id }
        fixes.append(FixRecord(id: game.id, gameName: game.name, files: outcome.files,
                               sizes: FixInstaller.sizes(of: outcome.files)))
        removedFixes.remove(game.id)
        prepareWine(for: game)
        // The plan knows whether Steam's relay needs the game's own AppID. The
        // recipe carries that answer; routing reads it from the game's entry.
        if let folder = Store.gameFolder(for: game.id, name: game.name),
           let recipe = FixPack.read(in: folder),
           let index = games.firstIndex(where: { $0.id == game.id }) {
            if (recipe.macBuild ?? false) || recipe.picoPark2 {
                // Native recipes are authoritative: PICO PARK 2 must run as 480
                // even if an older saved game entry said to keep its real AppID.
                games[index].keepRealAppID = recipe.keepRealAppID
            } else {
                games[index].keepRealAppID = games[index].keepRealAppID || recipe.keepRealAppID
            }
        }
        // Stored Photon app IDs are applied with the fix, so the player never has to
        // press Apply. The install already got them; this is for a package whose
        // automatic patch skipped the game, where the older direct replace still can.
        if let folder = Store.gameFolder(for: game.id, name: game.name),
           !game.repoPhoton.realtime.isEmpty || !game.repoPhoton.voice.isEmpty {
            let wanted = photonTargets(appID: game.id)
            let applied = outcome.photonTargets.first == wanted.0
                && (outcome.photonTargets.count < 2 || outcome.photonTargets[1] == wanted.1)
            if !applied {
                _ = try? PhotonIDs.apply(gameFolder: folder,
                                         realtime: game.repoPhoton.realtime,
                                         voice: game.repoPhoton.voice)
                FixPack.syncPhotonTargets(in: folder, targets: [wanted.0, wanted.1])
            }
        }
        // The fix may have brought the Photon assemblies: drop the cached "not a
        // Photon game" answer before anything reads it again.
        if let folder = Store.gameFolder(for: game.id, name: game.name) {
            PhotonFix.forget(folder: folder)
        }
        // The fix's own files are in place now, so read the game for the Photon app id
        // it connects to. A game whose online play runs on Photon needs that id swapped
        // for the one everyone plays on, and the patch for it is made from the game's
        // own files here rather than kept per game.
        scanPhotonIDs(appID: game.id, name: game.name, force: true)
        persist()
    }

    /// Makes the game's Wine prefix run the fix that was just installed.
    ///
    /// Two things hold a fix back on macOS, and they are not Photon-specific:
    /// Wine prefers its own built-in copy of a proxy DLL over the one the fix put
    /// beside the game, and OnlineFix64 refuses a `dlllist.txt` that does not name
    /// the Steam overlay first. The overlay line stays; its DllMain is made inert
    /// instead, because a missing renderer would otherwise stop the rest of the
    /// list with error 126.
    private func prepareWine(for game: ManagedGame, fix: FixRecord? = nil) {
        guard let record = fix ?? fixes.first(where: { $0.id == game.id }) else { return }
        let folder = Store.gameFolder(for: game.id, name: game.name)
        // An imported overlay stub (steam_api64.dll -> SteamOverlay64.dll) cannot be
        // taken out of a list, so it is made to do nothing instead.
        for path in record.files where (path as NSString).lastPathComponent == "SteamOverlay64.dll" {
            OverlayStub.disable(at: URL(fileURLWithPath: path))
        }

        // Steam creates the prefix on the game's first launch.
        guard WineOverride.prefix(appID: game.id) != nil else { return }
        // Every DLL the fix brought gets its native copy, and the loader proxies
        // keep a builtin fallback. The emulator's own DLLs are the ones Wine can
        // otherwise answer for: a loader that is handed another copy stops with
        // "Failed to get OnlineFix interface" before the game starts.
        var names = Set<String>()
        for path in record.files where path.lowercased().hasSuffix(".dll") {
            names.insert((path as NSString).lastPathComponent.lowercased())
        }
        if let folder {
            for dll in WineOverride.fixDLLs
            where Paths.fm.fileExists(atPath: folder.appendingPathComponent(dll).path) {
                names.insert(dll)
            }
        }
        for dll in names {
            WineOverride.ensure(appID: game.id, dll: dll, native: WineOverride.needsNative(dll))
        }
    }


    // MARK: - Steam store page

    func storeStatus(appID: Int) async -> OnlineFixStoreStatus {
        reloadStoreFromDisk()
        let game = games.first { $0.id == appID }
        let fix = fixes.first { $0.id == appID }
        let inList = game != nil
        let keepRealAppID = game?.keepRealAppID ?? true
        let photonIssue: String?
        if let cached = fixWarnings[appID] {
            photonIssue = cached
        } else {
            let games = games
            let fixes = fixes
            let candidates = photonScans[appID] ?? []
            photonIssue = await Task.detached(priority: .utility) {
                FixWarning.resolve(appID: appID, games: games, fixes: fixes,
                                   candidates: candidates)
            }.value
        }
        return await Task.detached(priority: .userInitiated) {
            let folder = Store.gameFolder(for: appID, name: game?.name ?? "")
            let bundle = folder.flatMap(FixInstaller.nativeMacBundle(in:))
            let nativeMac = bundle != nil
            let buildInUse = GameBuildInUse.resolve(appID: appID, folder: folder)
            let recorded = fix.map(FixInstaller.isInstalled) ?? false
            // An OnlineFix copied into the game folder by hand or by another tool
            // has no games.json record. Read the folder too, so the card shows
            // Reinstall and Uninstall instead of offering to install it again.
            let detected = recorded ? nil : folder.flatMap {
                FixInstaller.detectedInstall(in: $0)
            }
            let installed = recorded || detected != nil
            return OnlineFixStoreStatus(
                inList: inList,
                fixInstalled: installed,
                gameInstalled: Store.isInstalled(appID: appID, folder: folder),
                usesSteamNetworking: SteamNetworking.uses(appID: appID, gameFolder: folder),
                keepRealAppID: keepRealAppID,
                photonIssue: photonIssue,
                gdkRestricted: FixCompatibility.requiresMicrosoftSignIn(folder: folder),
                nativeMacBuild: nativeMac,
                macPatchable: bundle.map { FixService.canPatchNativeMac(appID: appID, bundle: $0) } == true
                    && buildInUse != .windows,
                compatTool: Steam.notProtonTool(),
                windowsBuildInstalled: buildInUse == .windows,
                buildInUse: buildInUse,
                macBuildInstalled: nativeMac,
                overlayStub: fix?.files.contains {
                    ($0 as NSString).lastPathComponent == "SteamOverlay64.dll"
                } ?? detected?.files.contains {
                    $0.lastPathComponent == "SteamOverlay64.dll"
                } ?? false,
                // Launch-test verdicts are retired. Never surface an old saved
                // report on the card, even if one is still on disk.
                lastOnlineCheck: nil)
        }.value
    }

    /// "still route my game through spacewar", from the store page: puts the game in
    /// My Games if it is not there and sets the identity Steam starts it with. It
    /// writes no game files, which is all a native build can use.
    @discardableResult
    func storeRouteAsSpacewar(_ on: Bool, appID: Int, name: String) async -> OnlineFixStoreStatus {
        reloadStoreFromDisk()
        addGameIfNeeded(id: appID, name: name)
        if let index = games.firstIndex(where: { $0.id == appID }) {
            games[index].keepRealAppID = !on
            persist()
        }
        return await storeStatus(appID: appID)
    }

    // MARK: - Photon app id

    /// Reads the game's files for the Photon app id they carry, off the main thread,
    /// and keeps what it finds for the store card. Runs when a fix is installed; a
    /// folder already read is not read again unless forced.
    func scanPhotonIDs(appID: Int, name: String, force: Bool = false) {
        guard let folder = Store.gameFolder(for: appID, name: name) else { return }
        if !force, photonScans[appID] != nil, photonScanFolders[appID] == folder.path { return }
        guard !photonScanning.contains(appID) else { return }
        photonScanning.insert(appID)
        Task { @MainActor [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                PhotonPatch.scan(in: folder)
            }.value
            guard let self else { return }
            self.photonScans[appID] = found
            self.photonScanFolders[appID] = folder.path
            self.photonScanning.remove(appID)
            self.autoPatchPhoton(appID: appID, name: name, found: found)
        }
    }

    /// Runs the Photon pass and waits for it, where `scanPhotonIDs` leaves it running in
    /// the background. A script installs and launches in one go, so the game's files
    /// have to be patched before it starts rather than a moment after.
    @discardableResult
    func finishPhotonPatch(appID: Int, name: String) async -> PhotonPatch.AutoPatch? {
        guard let folder = Store.gameFolder(for: appID, name: name) else { return nil }
        let found = await Task.detached(priority: .userInitiated) {
            PhotonPatch.scan(in: folder)
        }.value
        photonScans[appID] = found
        photonScanFolders[appID] = folder.path
        guard fixIsInstalled(appID), found.contains(where: { !$0.isOnlineFixShared }) else {
            return nil
        }
        // A ticket in the game's own log makes this a Steam-auth route even when
        // the package also carries Custom.dll. Steam networking alone does not:
        // a custom-auth game can use Steam's relay for voice or achievements.
        let log = PhotonLog.read(gameFolder: folder,
                                 prefix: WineOverride.prefix(appID: appID))
        let route = PhotonRoute.decide(
            isPhoton: true,
            packagePresent: true,
            installedChain: PhotonFix.status(gameFolder: folder,
                                             fixInstalled: true).isPhoton,
            vendorLoader: PhotonChain.hasVendorLoader(in: folder, exe: nil),
            candidates: found,
            usesSteamNetworking: SteamNetworking.uses(appID: appID, gameFolder: folder),
            ownsApp: log?.ownsApp ?? PhotonLog.ownsApp(appID: appID, folder: folder,
                                                       prefix: WineOverride.prefix(appID: appID)),
            log: log)
        guard route.installsOnlineFix else { return nil }
        // A Mac build takes the patch in its own files: the Photon app id, and any code
        // change the game's profile names. There is no Windows chain to complete, and
        // the routing applies as it does for any other build.
        if let bundle = FixInstaller.nativeMacBundle(in: folder),
           MacBundlePatch.canPatch(bundle) || SomeAppPhotonPatches.supportsNativeMac(appID: appID) {
            let original = SomeAppPhotonPatches.apply(
                appID: appID, name: name, gameFolder: folder, bundle: bundle)
            if !original.applied {
                _ = try? MacBundlePatch.setEnabled(true, app: bundle)
            }
            // The switch reads this flag, so the record has to agree with the bundle.
            if let index = games.firstIndex(where: { $0.id == appID }) {
                var changed = false
                if !games[index].picoPark2Photon {
                    games[index].picoPark2Photon = true
                    changed = true
                }
                if appID == 2644470, games[index].keepRealAppID {
                    games[index].keepRealAppID = false
                    changed = true
                }
                if changed { persist() }
            }
            return nil
        }
        // The candidates are proof enough that this is a Photon game. Asking the
        // filename cache as well could refuse a game whose fix supplied the Photon
        // assemblies after that cache was filled.
        let targets = photonTargets(appID: appID)
        let report = await Task.detached(priority: .userInitiated) {
            PhotonPatch.autoPatch(in: folder, realtime: targets.0, voice: targets.1)
        }.value
        if report.replaced != nil {
            fixMessage = photonPatchMessage(name, report)
        } else if let skipped = report.skipped {
            fixMessage = skipped
        }
        persist()
        return report
    }

    /// The patch every Photon game gets without being asked: the app id its files
    /// carry is replaced by OnlineFix's, which is what lets it meet players on that
    /// app. It runs after each scan and is idempotent, so a game already carrying
    /// OnlineFix's id is left alone. PICO PARK 2 also needs its session limit lifted,
    /// so it goes through its own patch instead.
    private func autoPatchPhoton(appID: Int, name: String, found: [PhotonPatch.Candidate]) {
        guard fixIsInstalled(appID), !found.isEmpty else { return }
        guard found.contains(where: { !$0.isOnlineFixShared }) else { return }
        guard !photonScanning.contains(appID) else { return }
        guard let folder = Store.gameFolder(for: appID, name: name) else { return }
        let log = PhotonLog.read(gameFolder: folder,
                                 prefix: WineOverride.prefix(appID: appID))
        let route = PhotonRoute.decide(
            isPhoton: true,
            packagePresent: true,
            installedChain: PhotonFix.status(gameFolder: folder,
                                             fixInstalled: true).isPhoton,
            vendorLoader: PhotonChain.hasVendorLoader(in: folder, exe: nil),
            candidates: found,
            usesSteamNetworking: SteamNetworking.uses(appID: appID, gameFolder: folder),
            ownsApp: log?.ownsApp ?? PhotonLog.ownsApp(appID: appID, folder: folder,
                                                       prefix: WineOverride.prefix(appID: appID)),
            log: log)
        guard route.installsOnlineFix else { return }

        if let bundle = FixInstaller.nativeMacBundle(in: folder),
           MacBundlePatch.canPatch(bundle) || SomeAppPhotonPatches.supportsNativeMac(appID: appID) {
            let original = SomeAppPhotonPatches.apply(
                appID: appID, name: name, gameFolder: folder, bundle: bundle)
            if !original.applied {
                _ = try? MacBundlePatch.setEnabled(true, app: bundle)
            }
            if appID == 2644470, let index = games.firstIndex(where: { $0.id == appID }),
               games[index].keepRealAppID || !games[index].picoPark2Photon {
                games[index].keepRealAppID = false
                games[index].picoPark2Photon = true
                persist()
            }
            return
        }
        let targets = photonTargets(appID: appID)
        photonScanning.insert(appID)
        Task { @MainActor [weak self] in
            let report = await Task.detached(priority: .userInitiated) {
                PhotonPatch.autoPatch(in: folder, realtime: targets.0, voice: targets.1)
            }.value
            guard let self else { return }
            self.photonScanning.remove(appID)
            if report.replaced != nil {
                self.fixMessage = self.photonPatchMessage(name, report)
                self.scanPhotonIDs(appID: appID, name: name, force: true)
            } else if let skipped = report.skipped {
                self.fixMessage = skipped
            }
        }
    }

    /// The ids a game should carry: the player's own when they set valid GUIDs, and
    /// OnlineFix's published pair otherwise. The custom ids are written at install, so
    /// the automatic pass must not put the defaults back over them.
    private func photonTargets(appID: Int) -> (String, String) {
        guard let game = games.first(where: { $0.id == appID }) else {
            return (PhotonIDs.realtime, PhotonIDs.voice)
        }
        let realtime = PhotonIDs.isGUID(game.repoPhoton.realtime)
            ? game.repoPhoton.realtime : PhotonIDs.realtime
        let voice = PhotonIDs.isGUID(game.repoPhoton.voice)
            ? game.repoPhoton.voice : PhotonIDs.voice
        return (realtime, voice)
    }

    private func photonPatchMessage(_ name: String, _ report: PhotonPatch.AutoPatch) -> String {
        if report.voiceReplaced != nil {
            return "Patched \(name)'s Photon realtime and voice app ids to OnlineFix's, "
                + "so it can meet players on that app. The game's own files are kept "
                + "beside them."
        }
        return "Patched \(name)'s Photon app id to OnlineFix's, so it can meet players "
            + "on that app. The game's own files are kept beside them."
    }

    /// "Use real AppID" from the Steam store page: a game whose online play runs on
    /// Steam's relay network has to start as itself, since the relay only exists
    /// for the game's own AppID. A game that is not in My Games yet is put there
    /// first, so the choice works from a store page nobody has installed from.
    @discardableResult
    func storeSetKeepRealAppID(_ keep: Bool, appID: Int, name: String = "") -> Bool {
        guard appID > 0, appID != 480 else { return false }
        reloadStoreFromDisk()
        if !games.contains(where: { $0.id == appID }) {
            addGameIfNeeded(id: appID, name: name.isEmpty ? "App \(appID)" : name)
        }
        guard let index = games.firstIndex(where: { $0.id == appID }) else { return false }
        games[index].keepRealAppID = keep
        persist()
        return true
    }

    /// Adds the game to My Games, finds its fix on online-fix.me, downloads and
    /// installs it. Used by the "Use OnlineFix" button on Steam's store pages.
    func installFromStore(appID: Int, name: String, imageURL: String? = nil,
                          folderName: String? = nil, confirmed: Bool = false,
                          progress: @escaping @Sendable (String) -> Void = { _ in },
                          fraction: @escaping @Sendable (Double) -> Void = { _ in })
        async -> OnlineFixStoreOutcome {
        guard !busy else {
            return OnlineFixStoreOutcome(message: nil, error: "Another OnlineFix operation is already running.",
                                         needsGame: false, installed: false)
        }
        reloadStoreFromDisk()
        busy = true
        defer { finishBusyOperation() }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = trimmed.isEmpty ? "App \(appID)" : trimmed
        // Progress stays inline (the store card's percentage bar and the app's
        // status bar); no separate installer window is opened.
        let progressRelay = InstallProgressRelay { text, value in
            if let value { fraction(min(max(value, 0), 1)) }
            progress(text)
        }
        let report: @Sendable (String) -> Void = { progressRelay.report($0) }
        // Tell the card something is happening before any folder scanning. Waiting
        // for a background game refresh used to leave the card on its opening line
        // for tens of seconds with no sign of progress.
        report("Starting the OnlineFix install…")
        guard let folder = Store.gameFolder(for: appID, name: display) else {
            return OnlineFixStoreOutcome(message: nil,
                                         error: "Install the game in Steam first, OnlineFix needs its game folder.",
                                         needsGame: true, installed: false)
        }
        // A folder Steam made and never filled is not an install: the fix is built from
        // the game's files, and there are none to read.
        guard Store.isInstalled(appID: appID, folder: folder) else {
            return OnlineFixStoreOutcome(message: nil, error: Store.notInstalledMessage,
                                         needsGame: true, installed: false)
        }
        // OnlineFix is Windows PE files that hook Windows Steam's API. A native build
        // runs as a Mach-O process and loads `libsteam_api.dylib`, so its files can
        // never load there. A build whose Photon app id can be read is patched in its
        // own files instead; otherwise the way in is to switch the game to NotProton
        // and let Steam download the Windows build, which is what the store page does
        // with this reply.
        let nativeBuild = FixInstaller.nativeMacBundle(in: folder)
        let patchableMac = nativeBuild.map {
            FixService.canPatchNativeMac(appID: appID, bundle: $0)
        } ?? false
        if let bundle = nativeBuild, !confirmed, !patchableMac {
            // Nothing is installed yet: the page switches Steam to NotProton first, so
            // the Windows build is what gets downloaded, and the fix has a folder it
            // can work in.
            addGameIfNeeded(id: appID, name: display, imageURL: imageURL)
            return OnlineFixStoreOutcome(
                message: "\(display) is the native macOS build (\(bundle.lastPathComponent)). "
                    + "Switching it to NotProton makes Steam download the Windows build; the "
                    + "fix installs there and can work. No OnlineFix file was written yet.",
                error: nil, needsGame: false, installed: false,
                windowsBuild: true, compatTool: Steam.notProtonTool())
        }
        // Download the fix from online-fix.me and install it with the original
        // path (no installer window). A fix can install and still never connect;
        // ask before downloading it when the game's own files say it may not work.
        report("Reading \(display)'s game folder…")
        let compatibility = await Task.detached(priority: .userInitiated) {
            FixCompatibility.check(appID: appID, name: display, folder: folder)
        }.value
        if compatibility.needsConfirmation, !confirmed {
            return OnlineFixStoreOutcome(
                message: nil, error: nil, needsGame: false, installed: false,
                confirmation: compatibility.title + ". " + compatibility.reason)
        }
        addGameIfNeeded(id: appID, name: display, imageURL: imageURL)
        guard games.contains(where: { $0.id == appID }) else {
            return OnlineFixStoreOutcome(message: nil,
                                         error: "The game could not be added to My Games.",
                                         needsGame: false, installed: false)
        }

        // A patchable native Mac build needs no Windows package: detect its Photon
        // app id (or original SomeAppOnlineFix game patch) and write the patch into
        // the game's own files, with no DLL-to-dylib conversion.
        if let bundle = nativeBuild, patchableMac {
            do {
                report("Preparing the Mac build's Photon patch…")
                let outcome = try await Task.detached(priority: .userInitiated) {
                    try FixService.installNativeMac(
                        appID: appID, name: display, folder: folder, bundle: bundle,
                        progress: report)
                }.value
                if let game = games.first(where: { $0.id == appID }) {
                    recordFix(outcome, for: game)
                }
                storeSetKeepRealAppID(false, appID: appID, name: display)
                let message = outcome.message
                    + " It runs as AppID 480 (Spacewar)."
                progressRelay.finish(message)
                return OnlineFixStoreOutcome(message: message, error: nil,
                                             needsGame: false, installed: true)
            } catch {
                progressRelay.fail(error.localizedDescription)
                return OnlineFixStoreOutcome(
                    message: nil, error: error.localizedDescription,
                    needsGame: false, installed: false)
            }
        }

        var downloadDir: URL?
        defer {
            if let downloadDir { try? Paths.fm.removeItem(at: downloadDir) }
        }
        do {
            let folder: FixSource.FolderMatch
            if let folderName = folderName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !folderName.isEmpty {
                // The player picked one of the similar folders on the store page.
                folder = FixSource.FolderMatch(name: folderName,
                                               url: FixSource.folderURL(named: folderName),
                                               score: 1, isExact: true)
                report("Using “\(folderName)” on online-fix.me…")
            } else {
                report("Looking for \(display) on online-fix.me…")
                let matches = await FixSource.findFolders(for: display) { report($0) }
                guard let best = matches.first else {
                    throw ManagerError("No OnlineFix upload folder for “\(display)” on online-fix.me. "
                        + "Not every game has one (single-player games often do not).")
                }
                // A similar name is a guess, and a wrong guess installs another
                // game's files, so the store page asks which one it is.
                if !best.isExact {
                    progressRelay.finish("Several upload folders matched — pick one on the store card.")
                    return OnlineFixStoreOutcome(
                        message: "Several games on online-fix.me look like “\(display)”. "
                            + "Pick the right one below and it installs that fix.",
                        error: nil, needsGame: false, installed: false,
                        choices: matches.map {
                            OnlineFixStoreChoice(name: $0.name, percent: $0.percent)
                        })
                }
                folder = best
            }
            let archives = try await FixSource.fixArchives(inFolder: folder.url) { report($0) }

            let dir = Paths.fm.temporaryDirectory
                .appendingPathComponent("onlinefix-store-\(UUID().uuidString)", isDirectory: true)
            try Paths.ensureDir(dir)
            downloadDir = dir

            report("Downloading \(archives.count) file(s) from online-fix.me…")
            var downloaded: [URL] = []
            for url in archives {
                let destination = dir.appendingPathComponent(url.lastPathComponent)
                try await FixSource.download(url, to: destination) { report($0) }
                downloaded.append(destination)
            }

            let entry = downloaded.first {
                $0.lastPathComponent.lowercased().contains("part1")
            } ?? downloaded.first
            guard let entry else {
                throw ManagerError("The server returned no fix archives for \(display).")
            }

            let message = try await installArchiveDirect(
                appID: appID, name: display, archive: entry,
                password: FixSource.defaultPassword, relay: progressRelay)
            return OnlineFixStoreOutcome(message: message, error: nil,
                                         needsGame: false, installed: true)
        } catch {
            // Report the failure to the store card and stop: returning error nil here
            // used to make the card fall through and announce a successful install.
            addGameIfNeeded(id: appID, name: display, imageURL: imageURL)
            progressRelay.fail(error.localizedDescription)
            return OnlineFixStoreOutcome(
                message: "\(display) is in My Games. It starts as itself until an "
                    + "OnlineFix fix is installed: \(error.localizedDescription)",
                error: error.localizedDescription, needsGame: false, installed: false)
        }
    }

    /// Uninstall: put the game's files back, and take the game out of My Games, so it
    /// stops being routed as AppID 480 (Spacewar) and Steam starts it normally again.
    /// Used by the manager's patch sheet, the store card and the game's Properties window.
    func uninstallFromStore(appID: Int) async -> OnlineFixStoreOutcome {
        guard !busy else {
            return OnlineFixStoreOutcome(message: nil, error: "Another OnlineFix operation is already running.",
                                         needsGame: false, installed: true)
        }
        reloadStoreFromDisk()
        busy = true
        await waitForRefreshToFinish()
        let name = games.first { $0.id == appID }?.name ?? "App \(appID)"
        let record = fixes.first { $0.id == appID }
        let hadDetected = Store.gameFolder(for: appID, name: name).flatMap {
            FixInstaller.detectedInstall(in: $0)
        } != nil
        let assignments = FixService.launchAssignmentsForRemoval(appID: appID, name: name)
        let (restored, failure) = await Task.detached(priority: .userInitiated) {
            () async -> (Int, Optional<String>) in
            var restored = 0
            let folder = Store.gameFolder(for: appID, name: name)
            do {
                if let folder {
                    // Restore any original SomeAppOnlineFix game-specific Photon
                    // patch first; its own backups live in the game folder or beside
                    // the Mac bundle and are removed by its own C implementation.
                    SomeAppPhotonPatches.restore(
                        appID: appID, gameFolder: folder,
                        bundle: FixInstaller.nativeMacBundle(in: folder))
                }
                if let folder, FixPack.hasPack(in: folder) {
                    // The pack holds every file the fix wrote and what each one
                    // replaced, so it puts the game back exactly; the old sweep guessed.
                    restored = try await FixService.uninstall(appID: appID, name: name)
                } else {
                    if let record {
                        restored = try FixInstaller.uninstall(record)
                    }
                    // An install with no record in games.json (put into the folder by
                    // hand or another tool) still has to be removed from disk.
                    if let folder, let detected = FixInstaller.detectedInstall(in: folder) {
                        restored += try FixInstaller.uninstall(detected)
                    }
                    // Older records, and games with only routing left, still need
                    // the OnlineFix launch options taken out.
                    _ = await FixService.clearLaunchOverrides(
                        appID: appID, assignments: assignments)
                }
                return (restored, Optional<String>.none)
            } catch {
                return (0, Optional(error.localizedDescription))
            }
        }.value
        if let failure {
            finishBusyOperation()
            return OnlineFixStoreOutcome(message: nil, error: failure,
                                         needsGame: false, installed: true)
        }
        fixes.removeAll { $0.id == appID }
        removedFixes.insert(appID)
        let listed = games.contains { $0.id == appID }
        games.removeAll { $0.id == appID }
        removedGames.insert(appID)
        persist()
        finishBusyOperation()

        var message = (record != nil || hadDetected)
            ? "OnlineFix removed: \(restored) file(s) restored or deleted."
            : "No OnlineFix files were recorded for \(name)."
        message += listed
            ? " \(name) is out of My Games, so it no longer starts as AppID 480."
            : " It was not in My Games."
        return OnlineFixStoreOutcome(message: message, error: nil,
                                     needsGame: false, installed: false)
    }

}
