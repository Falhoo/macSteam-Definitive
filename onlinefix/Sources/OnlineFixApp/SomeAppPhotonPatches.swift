// The original SomeAppOnlineFix-2.0.0 game-specific Photon patches, called through
// their unmodified C implementations (OnlineFixPatches). They are the patches that
// shipped in SomeAppOnlineFix and are used before the generic Mac Photon scanner.
//
// PICO PARK 2: IL2CPP metadata endpoint id + GameAssembly auth instruction.
// Phasmophobia: resources.assets Photon id + GameAssembly auth flag.
// R.E.P.O.: Assembly-CSharp.dll Photon realtime/voice ids + auth IL.
// Terraria: dedicated server launcher environment.
import Darwin
import Foundation
import OnlineFixPatches

enum SomeAppPhotonPatches {

    /// AppIDs whose original SomeAppOnlineFix patch ships a native macOS implementation.
    static func supportsNativeMac(appID: Int) -> Bool {
        appID == 2644470
    }

    struct Report {
        let applied: Bool
        let photonIDs: [String]
        let note: String?
    }

    private static func detail(_ result: Int32, game: String) -> String {
        switch result {
        case ENOENT: return "Required game files are missing. Verify the installation in Steam."
        case ENOTSUP: return "Game file hashes or structure do not match this fix. Patch blocked."
        case ESTALE: return "Game files or backups do not match. Keep the OnlineFix patch backups for recovery."
        case EINVAL: return "Use valid, distinct Photon App IDs."
        case EWOULDBLOCK: return "Another \(game) patch operation is running."
        case EIO: return "Writing or signing failed. Keep the OnlineFix patch backups for recovery."
        default: return String(cString: strerror(result))
        }
    }

    // MARK: - PICO PARK 2 (native macOS)

    static func picoPark2Enabled(app: URL) -> Bool? {
        var enabled = false
        let result = app.path.withCString { of_pico_park_2_status($0, &enabled) }
        return result == 0 ? enabled : nil
    }

    @discardableResult
    static func setPicoPark2(_ enabled: Bool, app: URL) throws -> Bool {
        let result = app.path.withCString { of_pico_park_2_patch($0, enabled) }
        guard result == 0 else {
            throw ManagerError("PICO PARK 2 Photon compatibility fix: " + detail(result, game: "PICO PARK 2"))
        }
        return true
    }

    // MARK: - Phasmophobia

    static func phasmophobiaAppID(folder: URL) -> String? {
        var value = [CChar](repeating: 0, count: 37)
        let result = folder.path.withCString { of_phasmophobia_status($0, &value) }
        guard result == 0 else { return nil }
        return String(decoding: value.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    @discardableResult
    static func setPhasmophobia(folder: URL, appID: String, enabled: Bool) throws -> Bool {
        let result = folder.path.withCString { path in
            appID.withCString { id in of_phasmophobia_patch(path, id, enabled) }
        }
        guard result == 0 else {
            throw ManagerError("Phasmophobia Photon patch: " + detail(result, game: "Phasmophobia"))
        }
        return true
    }

    // MARK: - R.E.P.O.

    static func repoAppIDs(folder: URL) -> (realtime: String, voice: String)? {
        var realtime = [CChar](repeating: 0, count: 37)
        var voice = [CChar](repeating: 0, count: 37)
        let result = folder.path.withCString { of_repo_status($0, &realtime, &voice) }
        guard result == 0 else { return nil }
        func text(_ value: [CChar]) -> String {
            String(decoding: value.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return (text(realtime), text(voice))
    }

    static func validRepoIDs(realtime: String, voice: String) -> Bool {
        realtime.withCString { realtime in
            voice.withCString { voice in of_repo_validate_ids(realtime, voice) }
        }
    }

    @discardableResult
    static func setRepo(folder: URL, realtime: String, voice: String, enabled: Bool) throws -> Bool {
        let result = folder.path.withCString { path in
            realtime.withCString { pun in
                voice.withCString { voice in of_repo_patch(path, pun, voice, enabled) }
            }
        }
        guard result == 0 else {
            throw ManagerError("R.E.P.O. Photon patch: " + detail(result, game: "R.E.P.O."))
        }
        return true
    }

    // MARK: - Terraria dedicated server

    static func terrariaLauncher(in folder: URL) -> URL? {
        let fm = FileManager.default
        let direct = folder.appendingPathComponent("TerrariaServer")
        if fm.fileExists(atPath: direct.path) { return direct }
        if let children = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                let candidate = child.appendingPathComponent("TerrariaServer")
                if fm.fileExists(atPath: candidate.path) { return candidate }
            }
        }
        return nil
    }

    @discardableResult
    static func setTerrariaServer(launcher: URL, enabled: Bool) throws -> Bool {
        let result = launcher.path.withCString { of_terraria_server_patch($0, enabled) }
        guard result == 0 else {
            throw ManagerError("Terraria server environment fix: " + detail(result, game: "Terraria"))
        }
        return true
    }

    // MARK: - Dispatch

    /// Applies the original SomeAppOnlineFix patch for the games it ships one for.
    /// Returns applied == false, note == nil for games it has no special patch for,
    /// so the existing generic Photon/Mac bundle patch can still run.
    static func apply(appID: Int, name: String, gameFolder: URL, bundle: URL?) -> Report {
        switch appID {
        case 2644470:
            guard let bundle else {
                return Report(applied: false, photonIDs: [],
                              note: "PICO PARK 2's original Photon patch is for the native Mac build, which is not installed.")
            }
            do {
                let already = picoPark2Enabled(app: bundle) ?? false
                try setPicoPark2(true, app: bundle)
                return Report(
                    applied: true,
                    photonIDs: [PhotonPatch.onlineFixQuantumID],
                    note: already
                        ? "PICO PARK 2's original SomeAppOnlineFix Photon patch is already active."
                        : "Applied PICO PARK 2's original SomeAppOnlineFix Photon patch (metadata endpoint id and GameAssembly auth instruction).")
            } catch {
                return Report(applied: false, photonIDs: [],
                              note: error.localizedDescription + " Falling back to the generic Mac Photon patch.")
            }
        case 739630:
            do {
                if let current = phasmophobiaAppID(folder: gameFolder), !current.isEmpty {
                    return Report(applied: true, photonIDs: [current],
                                  note: "Phasmophobia's original SomeAppOnlineFix Photon patch is already active (\(current)).")
                }
                let wanted = PhotonIDs.realtime
                try setPhasmophobia(folder: gameFolder, appID: wanted, enabled: true)
                return Report(applied: true, photonIDs: [wanted],
                              note: "Applied Phasmophobia's original SomeAppOnlineFix Photon patch (resources.assets id and GameAssembly auth flag).")
            } catch {
                return Report(applied: false, photonIDs: [],
                              note: error.localizedDescription)
            }
        case 3241660:
            do {
                if let current = repoAppIDs(folder: gameFolder), !current.realtime.isEmpty {
                    return Report(applied: true,
                                  photonIDs: [current.realtime] + (current.voice.isEmpty ? [] : [current.voice]),
                                  note: "R.E.P.O.'s original SomeAppOnlineFix Photon patch is already active (\(current.realtime)).")
                }
                let stored = Store.load().games.first { $0.id == appID }?.repoPhoton
                let realtime = stored.flatMap { PhotonIDs.isGUID($0.realtime) ? $0.realtime : nil }
                    ?? PhotonIDs.realtime
                let voice = stored.flatMap { PhotonIDs.isGUID($0.voice) ? $0.voice : nil } ?? ""
                try setRepo(folder: gameFolder, realtime: realtime, voice: voice, enabled: true)
                return Report(applied: true, photonIDs: [realtime] + (voice.isEmpty ? [] : [voice]),
                              note: "Applied R.E.P.O.'s original SomeAppOnlineFix Photon patch (Assembly-CSharp.dll Photon ids and auth IL).")
            } catch {
                return Report(applied: false, photonIDs: [],
                              note: error.localizedDescription)
            }
        case 105600:
            guard let launcher = terrariaLauncher(in: gameFolder) else {
                return Report(applied: false, photonIDs: [],
                              note: "Terraria's dedicated server launcher was not found.")
            }
            do {
                try setTerrariaServer(launcher: launcher, enabled: true)
                return Report(applied: true, photonIDs: [],
                              note: "Applied Terraria's original SomeAppOnlineFix server environment patch.")
            } catch {
                return Report(applied: false, photonIDs: [],
                              note: error.localizedDescription)
            }
        default:
            return Report(applied: false, photonIDs: [], note: nil)
        }
    }

    /// Undoes the original patch for the games it knows, using the same C code.
    static func restore(appID: Int, gameFolder: URL, bundle: URL?) {
        switch appID {
        case 2644470:
            if let bundle { _ = try? setPicoPark2(false, app: bundle) }
        case 739630:
            _ = try? setPhasmophobia(folder: gameFolder, appID: "", enabled: false)
        case 3241660:
            _ = try? setRepo(folder: gameFolder, realtime: "", voice: "", enabled: false)
        case 105600:
            if let launcher = terrariaLauncher(in: gameFolder) {
                _ = try? setTerrariaServer(launcher: launcher, enabled: false)
            }
        default:
            break
        }
    }
}
