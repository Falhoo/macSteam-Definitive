// One fix, from the archive to a game that runs.
//
// Install reads the package and the game, decides what this game needs, builds and
// applies it, and packs the result in the game folder. Repair re-applies from that
// pack, so a Steam verify or an update needs no download. Uninstall puts the game
// back exactly as the pack found it.
import Foundation

enum FixService {

    struct Outcome: Sendable {
        var files: [String] = []
        var findings: [FixFinding] = []
        var notes: [String] = []
        /// Files a repair put back.
        var repaired: [String] = []
        /// The Photon ids the game was left carrying, when the patch ran.
        var photonTargets: [String] = []
        /// True when the plan keeps the game's own AppID for Steam's relay.
        var keepRealAppID = false
        var error: String?
        var installed = false
        /// Informational completion note for a finished install.
        var testNote: String?

        var message: String {
            if let error { return error }
            var parts: [String] = []
            if installed {
                parts.append("OnlineFix installed: \(files.count) file(s) written into the game folder.")
            }
            if !repaired.isEmpty {
                parts.append("Put \(repaired.count) file(s) back from the fix pack.")
            }
            if let testNote {
                parts.append(testNote)
            }
            // A Mac build's patch is not one of the pack's files, so a repair that only
            // had to write it back still has notes and no "nothing changed" sentence.
            if parts.isEmpty, notes.isEmpty {
                parts.append("The fix is in place; nothing needed changing.")
            }
            let worth = findings.filter { $0.level != .notice }
            if !worth.isEmpty {
                parts.append(worth.map { "\($0.code): \($0.title)." }.joined(separator: " "))
            }
            parts.append(contentsOf: notes)
            return parts.joined(separator: " ")
        }
    }

    // MARK: - Install

    /// Unpacks a fix archive and builds it for the game.
    static func install(appID: Int, name: String, archive: URL, password: String?,
                        photonRealtime: String = PhotonIDs.realtime,
                        photonVoice: String = PhotonIDs.voice,
                        progress: @escaping @Sendable (String) -> Void) async throws -> Outcome {
        let root = try await FixInstaller.extract(archive: archive, password: password,
                                                  progress: progress)
        defer { try? Paths.fm.removeItem(at: root) }
        return try install(appID: appID, name: name, root: root,
                           packageName: archive.lastPathComponent,
                           photonRealtime: photonRealtime, photonVoice: photonVoice,
                           progress: progress)
    }

    /// True when a native Mac bundle can take the fix in its own files: either the
    /// generic Photon app-id patch (with any per-game code profile) or an original
    /// SomeAppOnlineFix native patch (PICO PARK 2).
    static func canPatchNativeMac(appID: Int, bundle: URL) -> Bool {
        MacBundlePatch.canPatch(bundle) || SomeAppPhotonPatches.supportsNativeMac(appID: appID)
    }

    /// Applies the native Mac fix directly, without downloading a Windows package.
    /// The game's own files are detected and patched: the original SomeAppOnlineFix
    /// patch for PICO PARK 2 when it matches, otherwise the generic Photon app-id
    /// (and profile code) patch. The fix pack records it so Uninstall can restore
    /// the game's own files without a DLL-to-dylib conversion step.
    static func installNativeMac(appID: Int, name: String, folder: URL, bundle: URL,
                                 progress: @escaping @Sendable (String) -> Void = { _ in },
                                 sign: (URL) throws -> Void = PhotonPatch.resign)
        throws -> Outcome {
        var outcome = Outcome()
        progress("Detecting \(name)'s Photon patch…")
        var notes: [String] = []
        var written: [String] = []
        let original = SomeAppPhotonPatches.apply(
            appID: appID, name: name, gameFolder: folder, bundle: bundle)
        if let note = original.note { notes.append(note) }
        if original.applied {
            outcome.photonTargets = original.photonIDs
            if appID == 2644470 {
                for relative in [
                    PicoPark2Patch.dataPath + "/il2cpp_data/Metadata/global-metadata.dat",
                    PicoPark2Patch.binaryPath,
                ] {
                    let url = bundle.appendingPathComponent(relative)
                    if Paths.fm.fileExists(atPath: url.path) { written.append(url.path) }
                }
            }
        } else if MacBundlePatch.canPatch(bundle) {
            progress("Patching the Mac build's Photon app id…")
            written = try MacBundlePatch.setEnabled(true, app: bundle, sign: sign)
            let note = written.isEmpty
                ? "\(name)'s Mac build already carries OnlineFix's Photon patch."
                : "Patched \(name)'s Photon app id in the Mac build and signed it again."
            notes.append(note)
            outcome.photonTargets = MacBundlePatch.carriedIDs(in: bundle).shared
        } else if let note = original.note {
            throw ManagerError(note)
        } else {
            throw ManagerError("\(name)'s Mac build does not carry a Photon app id the fix can patch.")
        }

        var recipe = FixRecipe(
            appID: appID, name: name, installedAt: Date(), packageName: "",
            findings: [], entries: [], removed: [], keepRealAppID: false,
            photonSwap: false, picoPark2: true, wineDLLs: [],
            macBuild: true, notes: notes)
        recipe.notes = notes
        try FixPack.write(recipe, in: folder)

        outcome.files = written
        outcome.notes = notes
        outcome.keepRealAppID = false
        outcome.installed = true
        return outcome
    }

    /// The same, from an already extracted package (the tests use this).
    static func install(appID: Int, name: String, root: URL, packageName: String = "",
                        photonRealtime: String = PhotonIDs.realtime,
                        photonVoice: String = PhotonIDs.voice,
                        progress: @escaping @Sendable (String) -> Void = { _ in }) throws -> Outcome {
        var outcome = Outcome()
        // The Steam compatibility tool has its own copy of the runner. Repair it
        // before the game reads it, not only when the tool is first installed.
        _ = CompatibilityRunner.ensure()
        guard let folder = Store.gameFolder(for: appID, name: name) else {
            outcome.error = "Install \(name) in Steam first: OnlineFix needs its game folder "
                + "to put its files in."
            return outcome
        }
        guard Store.isInstalled(appID: appID, folder: folder) else {
            outcome.error = Store.notInstalledMessage
            return outcome
        }

        progress("Reading the fix…")
        let package = FixPackage.read(root: root, archiveName: packageName)
        var carried = "The package carries \(package.items.count) file(s)"
        if package.carriesPayload { carried += ", the OnlineFix payload among them" }
        if package.hasPhotonChain { carried += ", with its Photon patch" }
        progress(carried + ".")
        let scan = GameScan.read(folder: folder, appID: appID, name: name)
        progress("Reading \(name): \(scan.engine.name), \(scan.is64Bit ? "64" : "32")-bit"
            + (scan.apiFolder.map { ", Steam API in \(short($0, in: scan.folder))" } ?? "")
            + (scan.isPhoton ? ", Photon online play" : "") + ".")
        let candidates = PhotonPatch.scan(in: folder)
        let diagnosis = FixDiagnosis.run(scan: scan, package: package, candidates: candidates)
        outcome.findings = diagnosis.findings
        progress(diagnosis.findings.isEmpty
            ? "Nothing to work around for this game."
            : "\(diagnosis.findings.count) finding(s): "
                + diagnosis.findings.map(\.code).joined(separator: ", ") + ".")
        if diagnosis.isBlocked {
            outcome.error = diagnosis.blocking
                .map { "\($0.title). \($0.detail) \($0.remedy)" }
                .joined(separator: " ")
            return outcome
        }

        progress("Building the fix for \(name)…")
        let log = PhotonLog.read(gameFolder: folder, prefix: scan.prefix)
        var plan = FixPlan.build(appID: appID, name: name, scan: scan,
                                 package: package, diagnosis: diagnosis,
                                 candidates: candidates, log: log)
        var steps: [String] = []
        if !plan.copies.isEmpty { steps.append("copy \(plan.copies.count) file(s)") }
        if !plan.restores.isEmpty { steps.append("put \(plan.restores.count) back") }
        if !plan.edits.isEmpty { steps.append("edit \(plan.edits.count)") }
        if !plan.removals.isEmpty { steps.append("remove \(plan.removals.count)") }
        progress("Plan: " + (steps.isEmpty ? "nothing to change" : steps.joined(separator: ", ")) + ".")
        if plan.isEmpty, plan.keepGameAPI {
            outcome.error = "\(name)'s own Steam API DLL is no longer beside the fix's, so "
                + "there is nothing to put back. Verify the game in Steam, or install it again."
            return outcome
        }
        var applied = try FixApply.apply(plan, appID: appID, folder: folder, progress: progress)
        // The package may have brought Photon assemblies. Drop the pre-install answer
        // before the consistency pass reads the game again.
        PhotonFix.forget(folder: folder)

        // The package is in place now, so read the result rather than the intention:
        // a partial archive, a proxy the game never imports, an API DLL in the wrong
        // folder, a Photon plugin outside the loader's path. Every repair is a normal
        // plan, applied with the same backups as the install.
        let expectedAPI = plan.copies.first {
            FixPackage.apiNames.contains($0.destination.lastPathComponent.lowercased())
        }?.destination
        // A fix is not a single copy step: placing the loader can change what the
        // game imports, a proxy can reveal a second Steam API folder, and a Photon
        // chain can appear only after the loader is beside it. Read the folder again
        // after every repair, up to six rounds, instead of trusting the first read.
        var latestScan = scan
        var reported = Set<String>()
        for round in 1...6 {
            let audit = FixAudit.run(appID: appID, name: name, scan: latestScan,
                                     package: package, installed: plan,
                                     expectedAPI: expectedAPI,
                                     candidates: candidates, log: log)
            for finding in audit.findings {
                let key = finding.code + "|" + finding.title + "|" + finding.detail
                guard !reported.contains(key) else { continue }
                reported.insert(key)
                outcome.findings.append(finding)
            }
            guard audit.changed else { break }
            progress("Checking the installed fix against the game"
                + (round > 1 ? " (round \(round))" : "") + ": "
                + "\(audit.repairs.count) file(s) to put right.")
            let repaired = try FixApply.apply(audit.plan, appID: appID, folder: folder,
                                              progress: progress)
            applied = merge(applied, repaired)
            plan.notes.append(contentsOf: audit.notes)
            plan.wineDLLs = Array(Set(plan.wineDLLs + audit.plan.wineDLLs)).sorted()
            // Keep the audit's copies in the next round's installed view, or a
            // repair that fixed a file would look missing on the next read.
            for copy in audit.plan.copies where
                !plan.copies.contains(where: { $0.relative == copy.relative }) {
                plan.copies.append(copy)
            }
            for removal in audit.plan.removals where
                !plan.removals.contains(where: { $0.path == removal.path }) {
                plan.removals.append(removal)
            }
            // A Photon game whose chain only the consistency pass completed still
            // needs its app id patched, or the new plugin connects with the game's id.
            // `plan.photonSwap` was decided before the first copy, from the game's
            // log and package. An audit copy of the chain must not turn a Steam-auth
            // route into a swap: the chain is only legitimate when the route is
            // OnlineFix's shared app. Leave the flag alone.
            latestScan = GameScan.read(folder: folder, appID: appID, name: name)
        }

        // A Mac build takes the patch in its own files. The files written are what
        // the fix record holds, so the fix counts as installed (and the game stays
        // routed as itself) and a repair can put them back.
        var macWritten: [String] = []
        var originalMacApplied = false
        if plan.macBuild, let bundle = latestScan.macBundle {
            let original = SomeAppPhotonPatches.apply(
                appID: appID, name: name, gameFolder: folder, bundle: bundle)
            if let note = original.note { plan.notes.append(note) }
            if original.applied {
                originalMacApplied = true
                outcome.photonTargets = original.photonIDs
            } else if plan.picoPark2, MacBundlePatch.canPatch(bundle) {
                macWritten = try MacBundlePatch.setEnabled(
                    true, app: bundle, auth: plan.photonAuth)
            }
        }
        var photonWritten: [String] = []
        let finalRoute = PhotonRoute.decide(
            isPhoton: latestScan.isPhoton,
            packagePresent: true,
            packageSaysPhoton: package.iniValues["photonintegration"]?.lowercased() == "true"
                || package.items.contains { $0.name == "custom.dll" },
            packageHasCustom: package.items.contains { $0.name == "custom.dll" },
            packageHasChain: package.hasPhotonChain,
            installedChain: PhotonFix.status(gameFolder: folder, fixInstalled: true).isPhoton,
            vendorLoader: PhotonChain.hasVendorLoader(in: folder, exe: latestScan.exe),
            candidates: candidates,
            usesSteamNetworking: latestScan.usesSteamNetworking,
            ownsApp: log?.ownsApp ?? PhotonLog.ownsApp(appID: appID, folder: folder,
                                                       prefix: scan.prefix),
            log: log)
        // OnlineFix's master server hosts their own two apps and nothing else: it answers
        // any other app id with `InvalidRegion`. So the app ids and the server are one
        // decision, and both follow from whether the game plays on their network.
        // An unowned game, or one on their shared app, is patched to their pair.
        var authWritten: [String] = []
        let onTheirNetwork = finalRoute.kind == .customUnlicensed
            || (finalRoute.installsOnlineFix && !finalRoute.sharedIDs.isEmpty)
        if plan.photonSwap, finalRoute.installsOnlineFix || onTheirNetwork {
            if originalMacApplied {
                // The original SomeAppOnlineFix C patch already wrote PICO PARK 2's
                // Quantum endpoint and auth branch. Do not layer the generic scanner
                // over its signed metadata and binary.
                plan.photonSwap = false
            } else {
                let wanted = onTheirNetwork ? PhotonIDs.shared : [photonRealtime, photonVoice]
                let report = PhotonPatch.autoPatch(in: folder, realtime: wanted[0],
                                                   voice: wanted.count > 1 ? wanted[1] : "")
                photonWritten = report.written
                outcome.photonTargets = report.targets
            }
        } else if plan.photonSwap {
            plan.photonSwap = false
        }
        // The auth type is the other half: without it Photon still asks Steam to
        // vouch for a game this account does not hold.
        if let mode = plan.photonAuth {
            authWritten = try PhotonAuth.setEnabled(true, in: folder, mode: mode)
            photonWritten += authWritten
        }
        // A route that keeps the game's own Photon app must not inherit ids an
        // earlier pass swapped to OnlineFix's shared app. Put the backups back and
        // clear the master file, exactly as uninstalling that swap would.
        if finalRoute.isSteamAuth || finalRoute.kind == .nativeCustom {
            let restored = restoreOwnPhotonIDs(in: folder, outcome: &outcome)
            if !restored.isEmpty { outcome.photonTargets = [] }
        }

        var recipe = FixRecipe(
            appID: appID, name: name, installedAt: Date(),
            packageName: package.archiveName, findings: outcome.findings,
            entries: [], removed: applied.removed,
            keepRealAppID: plan.keepRealAppID, photonSwap: plan.photonSwap,
            photonRoute: finalRoute.kind.rawValue,
            photonAuth: plan.photonAuth?.rawValue,
            picoPark2: plan.picoPark2, wineDLLs: plan.wineDLLs,
            macBuild: plan.macBuild,
            notes: applied.notes + plan.notes)
        recipe.photonPatched = photonWritten.map {
            FixPlan.relative(URL(fileURLWithPath: $0), in: folder)
        }
        recipe.photonIDs = outcome.photonTargets
        ensurePhotonMaster(&recipe, folder: folder, outcome: &outcome)
        var fileIDs: [String: [String]] = [:]
        for relative in recipe.photonPatched ?? [] {
            let file = folder.appendingPathComponent(relative)
            guard let data = try? Data(contentsOf: file, options: [.mappedIfSafe]) else {
                continue
            }
            let carrying = outcome.photonTargets.filter {
                PhotonPatch.carries(data, id: $0)
            }
            if !carrying.isEmpty { fileIDs[relative] = carrying }
        }
        recipe.photonFileIDs = fileIDs
        recipe.notes.append(contentsOf: diagnosis.warnings.map { "\($0.code): \($0.title)." })

        // The Mac build's own files are not entries: its patch keeps the untouched
        // copies beside them, and undo and repair go through the native patch code,
        // so the pack does not need a second copy of a 100 MB binary.
        for wrote in applied.wrote {
            let url = folder.appendingPathComponent(wrote.relative)
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize, let hash = Hash.sha256(url) else { continue }
            recipe.entries.append(FixRecipe.Entry(path: wrote.relative, size: Int64(size),
                                                  sha256: hash, created: wrote.created))
        }
        try FixPack.write(recipe, in: folder)
        // The automatic swap records the files it wrote. A game that already carried
        // the target (or a custom pair from the patch sheet) still has its untouched
        // copies beside it, and those are what an undo has to restore.
        if recipe.photonSwap {
            FixPack.syncPhotonTargets(in: folder, targets: outcome.photonTargets)
        }
        prepareLaunchOverrides(recipe: recipe, folder: folder)
        clearLaunchWarning(recipe: &recipe, outcome: &outcome, folder: folder)
        progress("Packed the fix: \(recipe.entries.count) file(s) recorded in "
            + ".macsteam-onlinefix, so a repair needs no download.")

        outcome.files = applied.wrote.map { folder.appendingPathComponent($0.relative).path }
            + photonWritten + macWritten
        outcome.notes = recipe.notes
        outcome.keepRealAppID = plan.keepRealAppID
        outcome.installed = true
        return outcome
    }

    // MARK: - Kept Photon ids

    /// Puts the game's own Photon app ids back from any backups an earlier swap left.
    /// A GDK package's OnlineFix64.dll is its payload loader, not a Photon patch:
    /// swapping PEAK's ids onto OnlineFix's shared app makes Photon answer 32755
    /// (error response from Steam) because the ticket is for PEAK's own app, not
    /// OnlineFix's. SomeAppOnlineFix leaves a game with no explicit Photon patch on
    /// its own ids; this is the same rule for the automatic pass.
    @discardableResult
    private static func restoreOwnPhotonIDs(in folder: URL,
                                            outcome: inout Outcome) -> [String] {
        let restored = (try? PhotonPatch.restore(in: folder)) ?? []
        PhotonMaster.remove(from: folder)
        if !restored.isEmpty {
            let names = restored.map { URL(fileURLWithPath: $0).lastPathComponent }
            let note = "Put the game's own Photon app ids back in "
                + names.joined(separator: ", ")
                + "; a Steam-auth Photon game keeps them."
            if !outcome.notes.contains(note) { outcome.notes.append(note) }
        }
        return restored
    }

    /// Re-reads the evidence a repair has and decides the Photon route the same way
    /// FixAudit does. Used to take a stale shared-app swap back off a game that the
    /// current rules route to Steam auth.
    private static func currentPhotonRoute(folder: URL, appID: Int, name: String,
                                           recipe: FixRecipe) -> PhotonRoute.Decision {
        let scan = GameScan.read(folder: folder, appID: appID, name: name)
        let candidates = PhotonPatch.scan(in: folder)
        let log = PhotonLog.read(gameFolder: scan.folder, prefix: scan.prefix)
        return PhotonRoute.decide(
            isPhoton: scan.isPhoton || recipe.photonSwap
                || !(recipe.photonPatched ?? []).isEmpty,
            packagePresent: true,
            packageSaysPhoton: false,
            packageHasCustom: false,
            packageHasChain: false,
            installedChain: PhotonFix.status(gameFolder: scan.launchFolder,
                                             fixInstalled: true).isPhoton,
            vendorLoader: PhotonChain.hasVendorLoader(in: scan.launchFolder, exe: scan.exe),
            candidates: candidates,
            usesSteamNetworking: scan.usesSteamNetworking,
            ownsApp: PhotonLog.ownsApp(appID: appID, folder: scan.folder, prefix: scan.prefix),
            log: log)
    }

    /// Repair counterpart of the install-time restore: if the game is now on the
    /// Steam-auth (or native custom) route, put its own ids back and clear any old
    /// shared-route recipe bookkeeping. Returns true when game files were restored.
    @discardableResult
    private static func restoreSteamAuthPhoton(appID: Int, name: String, folder: URL,
                                               recipe: inout FixRecipe,
                                               outcome: inout Outcome) -> Bool {
        let route = currentPhotonRoute(folder: folder, appID: appID, name: name, recipe: recipe)
        guard route.isSteamAuth || route.kind == .nativeCustom else { return false }
        let restored = restoreOwnPhotonIDs(in: folder, outcome: &outcome)
        var changed = !restored.isEmpty
        if recipe.photonSwap || !(recipe.photonPatched ?? []).isEmpty
            || !(recipe.photonIDs ?? []).isEmpty
            || recipe.photonRoute != route.kind.rawValue {
            recipe.photonSwap = false
            recipe.photonPatched = []
            recipe.photonIDs = []
            recipe.photonFileIDs = [:]
            recipe.photonRoute = route.kind.rawValue
            changed = true
        }
        // A stale OF109 warning came from the old vendor-loader route treating a
        // GDK loader as a Photon patch. Drop it once the route is Steam auth.
        let stale = recipe.findings.filter {
            $0.code == "OF109" && $0.title == "Photon is not switched on in OnlineFix.ini"
        }
        if !stale.isEmpty {
            recipe.findings.removeAll { finding in
                stale.contains { $0.code == finding.code && $0.title == finding.title }
            }
            outcome.findings.removeAll { finding in
                stale.contains { $0.code == finding.code && $0.title == finding.title }
            }
            recipe.notes.removeAll { $0.hasPrefix("OF109:") }
            changed = true
        }
        if changed { try? FixPack.write(recipe, in: folder) }
        return !restored.isEmpty
    }

    /// Puts the Photon auth patch back if a Steam verify replaced the assembly.
    /// Photon's own answer decides the auth type. Every game ships a different app,
    /// and nothing on disk says which auth that app is registered for; the log does.
    /// When it names a refusal, the patch moves to the type that refusal implies, and
    /// the recipe keeps the new one so the next repair starts from it.
    @discardableResult
    static func learnPhotonAuth(appID: Int, folder: URL, recipe: inout FixRecipe,
                                        outcome: inout Outcome) -> Bool {
        // A Steam-auth game keeps its own Photon app; changing its auth type to make
        // OnlineFix's shared app accept the ticket is the opposite of the route.
        if recipe.photonRoute == PhotonRoute.Kind.steamAuth.rawValue
            || recipe.photonRoute == PhotonRoute.Kind.nativeCustom.rawValue {
            return false
        }
        // The game's own log is the only answer now that launch tests are retired.
        guard let evidence = PhotonLog.read(gameFolder: folder, prefix: nil),
              evidence.isFailure else { return false }
        let refusal = evidence.failure
        let said = evidence.message ?? evidence.title
        guard refusal != .none else { return false }
        let current = recipe.photonAuth.flatMap(PhotonAuth.Mode.init(rawValue:))
            ?? PhotonAuth.observedMode(in: folder)
        // OnlineFix's master takes one auth type and names it when given another:
        // "Authentication type 'Steam' not supported". So on their network the type is
        // not something to search for, and a search that has wandered off has to come
        // back rather than try the two of them for ever.
        if PhotonMaster.address(in: folder) != nil,
           PhotonMaster.applies(ids: recipe.photonIDs ?? []) {
            guard current != .custom else { return false }
            guard let written = try? PhotonAuth.setEnabled(true, in: folder, mode: .custom),
                  !written.isEmpty else { return false }
            recipe.photonAuth = PhotonAuth.Mode.custom.rawValue
            outcome.notes.append("OnlineFix's server only takes custom auth, so the auth type is "
                + "custom again instead of \(current?.title ?? "what the game shipped").")
            return true
        }
        guard let next = PhotonAuth.nextMode(after: refusal, current: current,
                                             in: folder) else { return false }
        guard let written = try? PhotonAuth.setEnabled(true, in: folder, mode: next),
              !written.isEmpty else { return false }
        recipe.photonAuth = next.rawValue
        let was = current?.title ?? "what the game shipped"
        outcome.notes.append("Photon said \(said.lowercased()), so the auth type is now \(next.title) "
            + "instead of \(was); launch it again.")
        return true
    }

    private static func repatchPhotonAuth(_ recipe: FixRecipe, folder: URL,
                                          outcome: inout Outcome) -> Bool {
        guard let raw = recipe.photonAuth, let mode = PhotonAuth.Mode(rawValue: raw) else {
            return false
        }
        guard let written = try? PhotonAuth.setEnabled(true, in: folder, mode: mode),
              !written.isEmpty else { return false }
        outcome.notes.append("Put the Photon auth patch back in "
            + written.map { URL(fileURLWithPath: $0).lastPathComponent }
                .joined(separator: ", ") + ".")
        return true
    }

    /// Returns true when it had to write anything.
    @discardableResult
    private static func repatchMacBuild(_ recipe: FixRecipe, folder: URL,
                                        outcome: inout Outcome) -> Bool {
        guard recipe.picoPark2,
              let bundle = FixInstaller.nativeMacBundle(in: folder) else { return false }
        let original = SomeAppPhotonPatches.apply(
            appID: recipe.appID, name: recipe.name, gameFolder: folder, bundle: bundle)
        if original.applied {
            outcome.findings.removeAll { $0.code == "OF032" }
            if let note = original.note { outcome.notes.append(note) }
            return false
        }
        let auth = recipe.photonAuth.flatMap(PhotonAuth.Mode.init(rawValue:))
        guard let written = try? MacBundlePatch.setEnabled(true, app: bundle, auth: auth),
              !written.isEmpty else { return false }
        let names = written.map { URL(fileURLWithPath: $0).lastPathComponent }
        outcome.findings.removeAll { $0.code == "OF032" }
        outcome.notes.append("Put the Mac build's patch back in "
            + names.joined(separator: ", ") + " and signed it again.")
        return true
    }

    // MARK: - Repair

    /// Puts back anything the pack says has changed since it was written.
    /// A repair puts the pack back exactly, then reads the result the same way an
    /// install does. That second pass is what catches a pack made by an older
    /// scanner, such as a dlllist.txt that names Custom.net or leaves the overlay out.
    private static func auditRepair(_ recipe: inout FixRecipe, folder: URL,
                                    appID: Int, name: String,
                                    outcome: inout Outcome) {
        var installed = FixPlan()
        installed.photonSwap = recipe.photonSwap
        installed.copies = recipe.entries.compactMap { entry in
            guard let destination = FixPack.file(entry.path, in: folder) else { return nil }
            return FixPlan.Copy(source: FixPack.payloadURL(in: folder, for: entry.path),
                                destination: destination, relative: entry.path)
        }
        installed.removals = recipe.removed.compactMap { relative in
            guard let path = FixPack.file(relative, in: folder) else { return nil }
            return FixPlan.Removal(path: path, reason: "removed by the fix")
        }
        let scan = GameScan.read(folder: folder, appID: appID, name: name)
        let candidates = PhotonPatch.scan(in: folder)
        let log = PhotonLog.read(gameFolder: folder, prefix: scan.prefix)
        let audit = FixAudit.run(appID: appID, name: name, scan: scan, package: nil,
                                 installed: installed, expectedAPI: nil,
                                 candidates: candidates, log: log)
        guard audit.changed else { return }
        guard let applied = try? FixApply.apply(audit.plan, appID: appID, folder: folder) else {
            outcome.notes.append("The repair found more to do but could not apply it.")
            return
        }
        outcome.findings.append(contentsOf: audit.findings)
        outcome.repaired.append(contentsOf: applied.wrote.map {
            folder.appendingPathComponent($0.relative).path
        })
        outcome.notes.append(contentsOf: applied.notes)
        for wrote in applied.wrote {
            let url = folder.appendingPathComponent(wrote.relative)
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize, let hash = Hash.sha256(url) else { continue }
            if let index = recipe.entries.firstIndex(where: { $0.path == wrote.relative }) {
                recipe.entries[index].size = Int64(size)
                recipe.entries[index].sha256 = hash
            } else {
                recipe.entries.append(FixRecipe.Entry(path: wrote.relative, size: Int64(size),
                                                      sha256: hash, created: wrote.created))
            }
        }
        // A repair can discover a file to move aside that the first install did
        // not know about, such as Steam restoring Unity's crash reporter. Record
        // it here or uninstall would leave it renamed.
        for removed in applied.removed where !recipe.removed.contains(removed) {
            recipe.removed.append(removed)
        }
        try? FixPack.write(recipe, in: folder)
    }

    static func repair(appID: Int, name: String) -> Outcome {
        var outcome = Outcome()
        _ = CompatibilityRunner.ensure()
        guard let folder = Store.gameFolder(for: appID, name: name) else {
            outcome.error = "Install \(name) in Steam first."
            return outcome
        }
        guard var recipe = FixPack.read(in: folder) else {
            outcome.error = "No fix pack for \(name), so there is nothing to repair from. "
                + "Install the fix again to build one."
            return outcome
        }
        // Retired launch-test findings and notes can still sit in old recipes.
        // They are not part of the fix's state and must never appear in a repair.
        let retiredFindings = ["OF060", "OF114", "OF115"]
        recipe.findings.removeAll { retiredFindings.contains($0.code) }
        outcome.findings = recipe.findings
        let beforeNotes = recipe.notes.count
        recipe.notes.removeAll { note in
            retiredFindings.contains { note.hasPrefix($0 + ":") || note.contains("\($0):") }
        }
        if recipe.notes.count != beforeNotes { try? FixPack.write(recipe, in: folder) }
        // A pack made by an older scanner can carry a warning the game no longer
        // justifies, such as OF035 when the game imports a doorway the package
        // actually ships. Re-read the game and drop that stale warning.
        let current = GameScan.read(folder: folder, appID: appID, name: name)
        let doorwayNames = Set(WineOverride.proxies)
        let carriedDoorways = Set(recipe.entries.map {
            ($0.path as NSString).lastPathComponent.lowercased()
        }).intersection(doorwayNames)
        if !carriedDoorways.isDisjoint(with: current.importedDLLs) {
            recipe.findings.removeAll { $0.code == "OF035" }
            outcome.findings.removeAll { $0.code == "OF035" }
            recipe.notes.removeAll { $0.hasPrefix("OF035:") }
            try? FixPack.write(recipe, in: folder)
        }

        let changed = FixPack.verify(in: folder)
        guard !changed.isEmpty else {
            // The patch a game takes in its own files is not one of the copied files,
            // so it is checked and re-applied here; every call is idempotent. A
            // repair must not stop at "no copied file changed" when the game's own
            // file lost its patch, which is exactly what a Steam verify leaves.
            ensureWine(recipe, appID: appID)
            prepareLaunchOverrides(recipe: recipe, folder: folder)
            clearLaunchWarning(recipe: &recipe, outcome: &outcome, folder: folder)
            auditRepair(&recipe, folder: folder, appID: appID, name: name, outcome: &outcome)
            let photonRestored = restoreSteamAuthPhoton(appID: appID, name: name, folder: folder,
                                                        recipe: &recipe, outcome: &outcome)
            recordPhotonPatch(&recipe, folder: folder)
            let macPatched = repatchMacBuild(recipe, folder: folder, outcome: &outcome)
            let authPatched = repatchPhotonAuth(recipe, folder: folder, outcome: &outcome)
            ensurePhotonMaster(&recipe, folder: folder, outcome: &outcome)
            // Photon's own answer outranks the recipe's idea of which auth the game
            // wants: a game that was patched with the type its app refuses says so in
            // its log, and moving to the other type is the difference between the fix
            // working and the player seeing "CustomAuthenticationFailed".
            if learnPhotonAuth(appID: appID, folder: folder, recipe: &recipe,
                               outcome: &outcome) {
                try? FixPack.write(recipe, in: folder)
            }
            if !macPatched, !authPatched, !photonRestored {
                outcome.notes.append("Every file the fix put in place is still there.")
            }
            return outcome
        }

        outcome.repaired = FixPack.restore(changed, in: folder)
        // A restored file is byte-for-byte the pack's copy. The recipe was written
        // against the game's old file, so update those records before verify runs
        // again, or the same files look changed forever.
        refreshEntries(outcome.repaired, recipe: &recipe, folder: folder)
        try? FixPack.write(recipe, in: folder)
        auditRepair(&recipe, folder: folder, appID: appID, name: name, outcome: &outcome)
        _ = restoreSteamAuthPhoton(appID: appID, name: name, folder: folder,
                                   recipe: &recipe, outcome: &outcome)
        recordPhotonPatch(&recipe, folder: folder)
        repatchMacBuild(recipe, folder: folder, outcome: &outcome)
        ensurePhotonMaster(&recipe, folder: folder, outcome: &outcome)
        _ = repatchPhotonAuth(recipe, folder: folder, outcome: &outcome)
        ensureWine(recipe, appID: appID)
        prepareLaunchOverrides(recipe: recipe, folder: folder)
        clearLaunchWarning(recipe: &recipe, outcome: &outcome, folder: folder)

        let remaining = FixPack.verify(in: folder)
        if !remaining.isEmpty {
            outcome.notes.append("Still to put back: \(remaining.joined(separator: ", ")). "
                + "Install the fix again to rebuild the pack.")
        }
        return outcome
    }

    /// Puts the game's own Steam API back and leaves the fix's loader out, for a game
    /// its loader never opens. macSteam's routing still starts the game as Spacewar,
    /// which is the identity the other OnlineFix copies meet on.
    static func routingOnly(appID: Int, name: String) -> Outcome {
        var outcome = Outcome()
        guard let folder = Store.gameFolder(for: appID, name: name) else {
            outcome.error = "Install \(name) in Steam first."
            return outcome
        }
        let scan = GameScan.read(folder: folder, appID: appID, name: name)
        guard let original = scan.originalSteamAPI else {
            outcome.error = "\(name)'s own Steam API DLL is not beside the fix's, so there is "
                + "nothing to put back. Install the game in Steam again, or verify its files."
            return outcome
        }
        guard let api = scan.loaderFiles["steam_api.dll"]
                ?? scan.loaderFiles["steam_api64.dll"]
                ?? scan.apiDLLs.first(where: {
                    FixPackage.apiNames.contains($0.lastPathComponent.lowercased())
                }) else {
            outcome.error = "\(name) has no Steam API DLL to put back."
            return outcome
        }
        do {
            try FixApply.copyIntoPlace(original, at: api, originalsIn: folder)
        } catch {
            outcome.error = error.localizedDescription
            return outcome
        }
        outcome.repaired = [api.path]
        outcome.notes.append("Put \(name)'s own \(api.lastPathComponent) back and left the "
            + "fix's loader out. macSteam's routing starts it as Spacewar, so it opens and "
            + "still meets other copies on 480.")
        return outcome
    }

    /// Repairs every installed pack, not only one whose files changed. A pack made
    /// by an older scanner can match its own manifest and still carry a bad
    /// dlllist.txt; the audit inside repair is what catches that.
    static func verifyAll(games: [ManagedGame], fixes: [FixRecord]) -> [Int: Outcome] {
        var results: [Int: Outcome] = [:]
        for fix in fixes {
            guard let folder = Store.gameFolder(for: fix.id, name: fix.gameName),
                  FixPack.hasPack(in: folder) else { continue }
            results[fix.id] = repair(appID: fix.id, name: fix.gameName)
        }
        return results
    }

    // MARK: - Uninstall and diagnosis

    /// Puts the game's own files back from the pack, removes it, and clears the
    /// launch options the fix added.
    static func uninstall(appID: Int, name: String) async throws -> Int {
        guard let folder = Store.gameFolder(for: appID, name: name) else {
            throw ManagerError("Install \(name) in Steam first.")
        }
        let assignments = launchAssignmentsForRemoval(appID: appID, name: name)
        let removed = try FixPack.undo(in: folder)
        _ = await clearLaunchOverrides(appID: appID, assignments: assignments)
        PluginOverrides.clear(appID: appID)
        return removed
    }

    /// The DLL override assignments a fix wrote, including the standard list for
    /// an older fix record whose pack recipe is gone. A native Mac pack wrote no
    /// Wine launch options, so there is nothing to clear for it.
    static func launchAssignmentsForRemoval(appID: Int, name: String) -> [String] {
        guard let folder = Store.gameFolder(for: appID, name: name),
              let recipe = FixPack.read(in: folder) else {
            return WineOverride.launchAssignments
        }
        return launchAssignments(recipe: recipe, folder: folder)
    }

    /// Re-applies the launch options for a fix that is already installed, so a
    /// fix packed by an older build gains the overrides without a reinstall.
    static func refreshLaunchOverrides(appID: Int, name: String) {
        guard let folder = Store.gameFolder(for: appID, name: name),
              let recipe = FixPack.read(in: folder) else { return }
        prepareLaunchOverrides(recipe: recipe, folder: folder)
    }

    /// The DLL names this fix needs Wine to take from the game folder, and which of
    /// them the app's launch options do not carry yet.
    ///
    /// This is the one thing about a launch that can be checked without reading a log:
    /// either Wine was told to prefer the package's `winmm.dll` and friends or it was
    /// not, and when it was not, nothing the package brought could have run.
    static func missingLaunchOverrides(appID: Int, name: String) -> [String] {
        guard let folder = Store.gameFolder(for: appID, name: name),
              let recipe = FixPack.read(in: folder) else { return [] }
        let assignments = launchAssignments(recipe: recipe, folder: folder)
        guard !assignments.isEmpty else { return [] }
        return LaunchOptionsStore.has(appID: appID, assignments: assignments)
            ? [] : assignments
    }

    /// Waits for the live Steam UI to accept the merged launch options before an
    /// install reports success. The synchronous file write already exists; this
    /// keeps Steam's in-memory copy in step so the next launch sees the overrides.
    static func confirmLaunchOverrides(appID: Int, name: String) async {
        guard let folder = Store.gameFolder(for: appID, name: name),
              let recipe = FixPack.read(in: folder) else { return }
        let assignments = launchAssignments(recipe: recipe, folder: folder)
        guard !assignments.isEmpty else { return }
        _ = LaunchOptionsStore.apply(appID: appID, assignments: assignments)
        guard let writer = OnlineFixLaunchBridge.writer else { return }
        if !(await writer(appID, assignments)) {
            _ = LaunchOptionsStore.apply(appID: appID, assignments: assignments)
        }
    }

    /// The same, but it waits: Steam's own copy is asked directly and the client is
    /// restarted around the write when the live copy refuses it, so a launch that
    /// follows this call knows Wine was told. Called before a game is started, where
    /// the few seconds of a Steam restart cost nothing and an unpatched launch costs
    /// the fix.
    ///
    /// Steam keeps the launch options it is using in memory and writes that copy back
    /// when it quits, so a change to `localconfig.vdf` under a running client is lost
    /// the moment Steam exits. That is why the client is closed around the write
    /// rather than written under.
    @discardableResult
    static func ensureLaunchOverrides(appID: Int, name: String) async -> Bool {
        guard let folder = Store.gameFolder(for: appID, name: name),
              let recipe = FixPack.read(in: folder) else { return true }
        let assignments = launchAssignments(recipe: recipe, folder: folder)
        guard !assignments.isEmpty else { return true }
        // The launch options are the source of truth; Steam is asked directly when
        // available and the file is the fallback. Existing arguments and unrelated
        // overrides are merged, never replaced.
        let written: Bool
        if let ensurer = OnlineFixLaunchBridge.ensurer {
            written = await ensurer(appID, assignments)
        } else {
            written = LaunchOptionsStore.apply(appID: appID, assignments: assignments)
        }
        if !written {
            _ = LaunchOptionsStore.apply(appID: appID, assignments: assignments)
        }
        return LaunchOptionsStore.has(appID: appID, assignments: assignments)
    }

    /// Runs `work` with Steam shut down, then starts it again. A game already running
    /// is left alone — its prefix belongs to that game — and the call answers false so
    /// the caller can say the change is still pending.
    private static func withSteamClosed(_ work: () -> Bool) async -> Bool {
        guard !aGameIsRunning else {
            _ = work()
            return false
        }
        Shell.run("/usr/bin/open", ["steam://exit"])
        if !(await waitFor(seconds: 25, until: { !steamIsRunning })) {
            Shell.run("/usr/bin/pkill", ["-x", "steam_osx"])
            _ = await waitFor(seconds: 10, until: { !steamIsRunning })
        }
        let written = work()
        Steam.open(Paths.steamApp)
        _ = await waitFor(seconds: 90, until: { steamIsRunning })
        return written
    }

    private static var steamIsRunning: Bool {
        Shell.run("/usr/bin/pgrep", ["-x", "steam_osx"]).code == 0
    }

    private static var aGameIsRunning: Bool {
        Shell.run("/usr/bin/pgrep", ["-f", "steamapps/common/"]).code == 0
    }

    private static func waitFor(seconds: TimeInterval, until ready: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if ready() { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return ready()
    }

    /// What this game and this package need, without writing anything.
    static func diagnose(appID: Int, name: String,
                         packageRoot: URL? = nil) -> (GameScan?, FixDiagnosis) {
        guard let folder = Store.gameFolder(for: appID, name: name) else {
            return (nil, FixDiagnosis())
        }
        // A read-only diagnosis after install has no archive open. The pack kept
        // beside the game is the same package, so use its payload rather than
        // reporting a package-less game.
        let recipe = FixPack.read(in: folder)
        let root = packageRoot ?? FixPack.folder(in: folder)
            .appendingPathComponent(FixPack.payloadName, isDirectory: true)
        let package = Paths.fm.fileExists(atPath: root.path)
            ? FixPackage.read(root: root, archiveName: recipe?.packageName ?? "")
            : nil
        let scan = GameScan.read(folder: folder, appID: appID, name: name)
        let candidates = PhotonPatch.scan(in: folder)
        return (scan, FixDiagnosis.run(scan: scan, package: package, candidates: candidates))
    }

    /// Re-applies the Photon swap after a restore and records any file it newly
    /// patched, so uninstall knows which backups to put back.
    /// Points the game at OnlineFix's own master server when their shared app is the
    /// one it runs on. It is a setting, not a byte: the autopilot applies it at startup.
    private static func ensurePhotonMaster(_ recipe: inout FixRecipe, folder: URL,
                                           outcome: inout Outcome) {
        // Their master hosts their own two apps only, so it is only the right server
        // when those are the ids the game now carries.
        let target = (recipe.photonIDs ?? []).map { $0.lowercased() }
        guard !target.isEmpty, target.allSatisfy({ id in
            PhotonIDs.shared.contains { $0.lowercased() == id }
        }) else { return }
        guard PhotonMaster.apply(in: folder) else { return }
        let note = "Photon is reached through OnlineFix's own master server "
            + "(\(PhotonMaster.address)); its apps do not exist on Photon's network."
        recipe.notes.append(note)
        if !outcome.notes.contains(note) { outcome.notes.append(note) }
    }

    /// Moves a Photon game to the next plan after the network refused it, and records
    /// it. Called after a launch test whose log named a refusal the *files* cannot fix:
    /// an app that is full, a master that does not host the id, an app that wants a
    /// different auth. Returns true when something was changed, so the caller can try
    /// the game again.
    @discardableResult
    static func escalatePhoton(appID: Int, name: String, folder: URL,
                               recipe: inout FixRecipe,
                               failure: PhotonLog.Evidence.Failure,
                               progress: @escaping @Sendable (String) -> Void = { _ in }) -> Bool {
        let candidates = PhotonPatch.scan(in: folder)
        let current = PhotonLadder.current(in: folder, candidates: candidates)
        let tried = PhotonLadder.tried(in: recipe.notes)
        guard let plan = PhotonLadder.next(after: failure, current: current, tried: tried) else {
            return false
        }

        progress("Trying Photon through \(plan.title)…")
        var changed = false
        if let ids = plan.ids {
            let report = PhotonPatch.autoPatch(in: folder, realtime: ids.realtime,
                                               voice: ids.voice)
            if report.written.isEmpty { return false }
            recipe.photonPatched = Array(Set(report.written.map {
                FixPlan.relative(URL(fileURLWithPath: $0), in: folder)
            })).sorted()
            recipe.photonIDs = report.targets
            var fileIDs: [String: [String]] = [:]
            for relative in recipe.photonPatched ?? [] {
                let file = folder.appendingPathComponent(relative)
                guard let data = try? Data(contentsOf: file, options: [.mappedIfSafe]) else {
                    continue
                }
                let carrying = report.targets.filter { PhotonPatch.carries(data, id: $0) }
                if !carrying.isEmpty { fileIDs[relative] = carrying }
            }
            recipe.photonFileIDs = fileIDs
            changed = true
        } else {
            // Back to the game's own files: the swap kept them, and nothing else has
            // to move.
            let restored = (try? PhotonIDs.apply(gameFolder: folder, realtime: "", voice: "")) ?? []
            guard !restored.isEmpty else { return false }
            recipe.photonPatched = []
            recipe.photonIDs = []
            recipe.photonFileIDs = [:]
            changed = true
        }

        if plan.usesMaster {
            PhotonMaster.apply(in: folder)
        } else {
            PhotonMaster.remove(from: folder)
        }

        let note = PhotonLadder.note(for: plan)
        if !recipe.notes.contains(where: { $0.hasPrefix(PhotonLadder.notePrefix) && $0 == note }) {
            recipe.notes.append(note)
        }
        recipe.notes.append(PhotonLadder.explanation(plan))
        return changed
    }

    private static func recordPhotonPatch(_ recipe: inout FixRecipe, folder: URL) {
        guard recipe.photonSwap,
              !(recipe.photonPatched ?? []).isEmpty || !(recipe.photonIDs ?? []).isEmpty
        else { return }
        // Packs written before the route was recorded have no field. Read the folder
        // rather than trusting the old flag: a ticket in the log outranks a swap.
        if let stored = recipe.photonRoute {
            guard stored == PhotonRoute.Kind.onlineFix.rawValue else { return }
        } else {
            let scan = GameScan.read(folder: folder, appID: recipe.appID, name: recipe.name)
            let log = PhotonLog.read(gameFolder: folder, prefix: scan.prefix)
            let route = PhotonRoute.decide(
                isPhoton: scan.isPhoton, packagePresent: true,
                installedChain: PhotonFix.status(gameFolder: folder,
                                                 fixInstalled: true).isPhoton,
                vendorLoader: PhotonChain.hasVendorLoader(in: folder, exe: scan.exe),
                usesSteamNetworking: scan.usesSteamNetworking,
                ownsApp: log?.ownsApp, log: log)
            guard route.installsOnlineFix else { return }
        }
        let targets = recipe.photonIDs ?? []
        let report = PhotonPatch.autoPatch(
            in: folder,
            realtime: targets.first ?? PhotonIDs.realtime,
            voice: targets.count > 1 ? targets[1] : PhotonIDs.voice)
        var patched = Set(recipe.photonPatched ?? [])
        let before = patched
        for path in report.written {
            patched.insert(FixPlan.relative(URL(fileURLWithPath: path), in: folder))
        }
        var fileIDs: [String: [String]] = [:]
        for relative in patched.sorted() {
            let file = folder.appendingPathComponent(relative)
            guard let data = try? Data(contentsOf: file, options: [.mappedIfSafe]) else {
                continue
            }
            let carrying = report.targets.filter {
                PhotonPatch.carries(data, id: $0)
            }
            if !carrying.isEmpty { fileIDs[relative] = carrying }
        }
        guard patched != before || report.targets != targets
                || fileIDs != (recipe.photonFileIDs ?? [:]) else { return }
        recipe.photonPatched = patched.sorted()
        recipe.photonIDs = report.targets
        recipe.photonFileIDs = fileIDs
        try? FixPack.write(recipe, in: folder)
    }

    /// Re-reads the pack's entries after a restore. Only the paths that were
    /// actually written are touched, so a file the pack could not restore still
    /// shows up in the verify pass.
    private static func refreshEntries(_ paths: [String], recipe: inout FixRecipe,
                                       folder: URL) {
        for relative in paths {
            guard let file = FixPack.file(relative, in: folder),
                  let values = try? file.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize, let hash = Hash.sha256(file),
                  let index = recipe.entries.firstIndex(where: { $0.path == relative })
            else { continue }
            recipe.entries[index].size = Int64(size)
            recipe.entries[index].sha256 = hash
        }
    }

    /// A path as the player sees it: from the game folder, or the last two parts.
    private static func short(_ url: URL, in folder: URL) -> String {
        let relative = FixPlan.relative(url, in: folder)
        return relative.isEmpty ? url.lastPathComponent : relative
    }

    /// Folds the consistency pass into the install's report, so the recipe records
    /// every file either plan wrote and uninstall removes both sets.
    private static func merge(_ first: FixApply.Result,
                              _ second: FixApply.Result) -> FixApply.Result {
        var merged = first
        for wrote in second.wrote where !merged.wrote.contains(where: {
            $0.relative == wrote.relative
        }) {
            merged.wrote.append(wrote)
        }
        for removed in second.removed where !merged.removed.contains(removed) {
            merged.removed.append(removed)
        }
        for note in second.notes where !merged.notes.contains(note) {
            merged.notes.append(note)
        }
        return merged
    }

    private static func ensureWine(_ recipe: FixRecipe, appID: Int) {
        guard WineOverride.prefix(appID: appID) != nil else { return }
        // Use every DLL in the fix's exact Windows override list, not only the
        // names the game happened to import, so the prefix matches the launch
        // options the player sees in Steam.
        for assignment in WineOverride.launchAssignments {
            let parts = assignment.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let dll = parts[0] + (parts[0].lowercased().hasSuffix(".dll") ? "" : ".dll")
            let modes = parts[1].split(separator: ",").map { String($0).lowercased() }
            let native = !modes.contains("b")
            _ = WineOverride.ensure(appID: appID, dll: dll, native: native)
        }
        for dll in recipe.wineDLLs {
            WineOverride.ensure(appID: appID, dll: dll, native: WineOverride.needsNative(dll))
        }
    }

    /// The exact Wine DLL overrides an OnlineFix Windows game needs. The list is
    /// fixed on purpose: Steam's `localconfig.vdf` gets the complete quoted line
    /// with the spelling and order from the CrossOver OnlineFix guide, including
    /// `dnet` and `steam_api64` even when the game does not import every name.
    private static func launchAssignments(recipe: FixRecipe, folder: URL) -> [String] {
        // A native Mac build takes only its Photon/bundle patch, not Wine overrides.
        guard recipe.macBuild != true else { return [] }
        return WineOverride.launchAssignments
    }

    /// The proxy DLLs only load when Wine prefers the copies beside the game, and
    /// the prefix registry alone does not say so: NotProton exports its own
    /// `WINEDLLOVERRIDES` into the game's environment, and Wine then ignores the
    /// registry completely. So the same names are written into the app's launch
    /// options, which NotProton turns into that environment before it starts Wine.
    ///
    /// Without this the fix installs, the game starts, and none of the fix's loaders
    /// run: `winmm.dll` is Wine's own, OnlineFix's chain never starts, the autopilot
    /// never boots, and a Photon game talks to its own app id with the auth type the
    /// enum patch leaves behind. Their master answers that with
    /// `CustomAuthenticationFailed` — which looks like a wrong patch and is only a
    /// door that was never opened.
    private static func prepareLaunchOverrides(recipe: FixRecipe, folder: URL) {
        let assignments = launchAssignments(recipe: recipe, folder: folder)
        guard !assignments.isEmpty else { return }
        NSLog("OnlineFixLaunch apply app=%d dlls=%@", recipe.appID,
              assignments.joined(separator: ","))
        // Give the complete list to Steam's own localconfig.vdf synchronously. The
        // store handoff runs this in the windowed app, and the CLI/test path has no
        // bridge object; writing here makes the requested launch string exist as
        // soon as install returns. Then ask the bridge to push it through Steam's
        // live UI, because Steam can keep an older copy in memory and write it back
        // when it quits.
        _ = LaunchOptionsStore.apply(appID: recipe.appID, assignments: assignments)
        guard let writer = OnlineFixLaunchBridge.writer else { return }
        let appID = recipe.appID
        Task.detached(priority: .utility) {
            let applied = await writer(appID, assignments)
            if !applied {
                _ = LaunchOptionsStore.apply(appID: appID, assignments: assignments)
            }
        }
    }

    /// Old packs could leave OF111 behind when Steam's config was unreadable. The
    /// warning no longer applies because the launch options are not the mechanism.
    private static func clearLaunchWarning(recipe: inout FixRecipe, outcome: inout Outcome,
                                           folder: URL) {
        guard recipe.findings.contains(where: { $0.code == "OF111" }) else { return }
        recipe.findings.removeAll { $0.code == "OF111" }
        outcome.findings.removeAll { $0.code == "OF111" }
        recipe.notes.removeAll { $0.hasPrefix("OF111:") }
        try? FixPack.write(recipe, in: folder)
    }

    /// Removes the fix's DLL names from Steam's launch options and waits for the
    /// live client when the host bridge is available, so the old line cannot be
    /// written back on quit. The config file is always updated too.
    @discardableResult
    static func clearLaunchOverrides(appID: Int, assignments: [String]) async -> Bool {
        guard !assignments.isEmpty else { return true }
        if let clearer = OnlineFixLaunchBridge.clearer {
            let cleared = await clearer(appID, assignments)
            if cleared { return true }
        }
        return LaunchOptionsStore.clear(appID: appID, assignments: assignments)
    }
}
