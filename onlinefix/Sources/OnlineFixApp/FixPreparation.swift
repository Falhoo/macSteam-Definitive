import Foundation

/// Refresh-time repair and Wine setup can touch thousands of game files. Keep
/// that work away from the main actor so opening or switching pages stays responsive.
enum FixPreparation {
    static func run(games: [ManagedGame], fixes: [FixRecord],
                    repairedIDs: Set<Int>) -> Bool {
        var repaired = false
        let gamesByID = Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0) })

        for fix in fixes {
            guard let folder = Store.gameFolder(for: fix.id, name: fix.gameName) else { continue }

            for path in fix.files where (path as NSString).lastPathComponent == "SteamOverlay64.dll" {
                OverlayStub.disable(at: URL(fileURLWithPath: path))
            }

            if WineOverride.prefix(appID: fix.id) != nil {
                var dlls = Set(fix.files.compactMap { path -> String? in
                    guard path.lowercased().hasSuffix(".dll") else { return nil }
                    return (path as NSString).lastPathComponent.lowercased()
                })
                for dll in WineOverride.fixDLLs
                where Paths.fm.fileExists(atPath: folder.appendingPathComponent(dll).path) {
                    dlls.insert(dll)
                }
                for dll in dlls {
                    WineOverride.ensure(appID: fix.id, dll: dll,
                                        native: WineOverride.needsNative(dll))
                }
            }

            FixService.refreshLaunchOverrides(appID: fix.id, name: fix.gameName)
            if let game = gamesByID[fix.id],
               (!game.repoPhoton.realtime.isEmpty || !game.repoPhoton.voice.isEmpty),
               PhotonFix.isPhotonGame(in: folder) {
                _ = try? PhotonIDs.apply(gameFolder: folder,
                                         realtime: game.repoPhoton.realtime,
                                         voice: game.repoPhoton.voice)
                let realtime = PhotonIDs.isGUID(game.repoPhoton.realtime)
                    ? game.repoPhoton.realtime : PhotonIDs.realtime
                let voice = PhotonIDs.isGUID(game.repoPhoton.voice)
                    ? game.repoPhoton.voice : PhotonIDs.voice
                FixPack.syncPhotonTargets(in: folder, targets: [realtime, voice])
            }
            repaired = repaired || repairedIDs.contains(fix.id)
        }
        return repaired
    }
}
