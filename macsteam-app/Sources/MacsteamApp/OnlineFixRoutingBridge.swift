// The OnlineFix Manager is the source of truth for OnlineFix settings.
//
// Its list and per-game toggles are copied into config.yaml's OnlineFix section,
// which macSteam's dylib reads at each game's launch and turns into the AppID 480
// session with the optional App ID restores. Each game is also added to the Apps
// list, so a game added in the manager can be launched from Steam straight away.
import Foundation
import OnlineFixApp

enum OnlineFixRoutingBridge {

    struct ApplyResult {
        let changed: Bool
        let needsSteam: Bool
    }

    /// Merges the manager's games into the config. Returns true when anything changed.
    /// `excludedNewApps` are titles Steam already provides directly or through Steam
    /// Families: their routing options stay, but they are not appended to Apps, so
    /// Steam does not show a second library copy.
    @MainActor
    static func merge(_ entries: [RoutingEntry], into cfg: inout MacsteamConfig,
                      excludingNewApps excluded: Set<Int> = [],
                      writeRoutingFile: Bool = true) -> Bool {
        var changed = false
        var wanted: [Int: OnlineFixOptions] = [:]

        for entry in entries {
            // Every game in My Games runs as AppID 480: that is how OnlineFix
            // matches other players, and a fix is not required for it (the game
            // may have been unlocked by LuaTools instead). "Keep real AppID" is
            // the per-game opt-out.
            wanted[entry.appID] = OnlineFixOptions(
                keepRealAppID: entry.keepRealAppID,
                startupAppID: entry.startupAppID,
                overlayAppID: entry.overlayAppID,
                inputAppID: entry.inputAppID,
                statsAppID: entry.statsAppID)

            if !excluded.contains(entry.appID), !cfg.apps.contains(entry.appID) {
                cfg.apps.append(entry.appID)
                changed = true
            }
            if cfg.apps.contains(entry.appID),
               (cfg.appNames[entry.appID] ?? "").isEmpty, !entry.name.isEmpty {
                cfg.appNames[entry.appID] = entry.name
                changed = true
            }
        }

        if cfg.onlineFixGames != wanted {
            cfg.onlineFixGames = wanted
            changed = true
        }
        // The separate dylib routes from its own file; keep the routed subset in
        // step with the toggles so a change applies on the next launch.
        if writeRoutingFile { OnlineFixRoutingFile.writeFromManager() }
        return changed
    }

    /// New My Games entries that must not be appended to config Apps. A nil
    /// subscription set means Steam could not be asked, in which case every new
    /// app is deferred: a Family-shared title must never become a second copy.
    static func protectedNewApps(_ entries: [RoutingEntry], configuredApps: Set<Int>,
                                 subscribed: Set<Int>?) -> Set<Int> {
        let candidates = Set(entries.map(\.appID).filter {
            $0 > 0 && $0 <= Int32.max && !configuredApps.contains($0)
        })
        guard let subscribed else { return candidates }
        return candidates.intersection(subscribed)
    }

    /// Writes the manager's list and toggles into config.yaml. If Steam's UI is
    /// temporarily unavailable, routing options are still merged, but new apps are
    /// held back (and retried when requested) until ownership can be checked.
    @MainActor
    static func apply(_ entries: [RoutingEntry], to store: ConfigStore,
                      retries: Int = 0) async throws -> ApplyResult {
        var remaining = max(0, retries)
        var changedAny = false
        while true {
            store.load()
            let configured = Set(store.config.apps)
            let candidates = entries.map(\.appID).filter {
                $0 > 0 && $0 <= Int32.max && !configured.contains($0)
            }
            var subscribed: Set<Int>?
            var needsSteam = false
            if Set(candidates).isEmpty {
                subscribed = []
            } else if let answer = await SteamUICompat.subscribedAppIDs(candidates) {
                subscribed = answer
            } else {
                needsSteam = true
            }
            guard !Task.isCancelled else {
                return ApplyResult(changed: changedAny, needsSteam: false)
            }
            let protected = protectedNewApps(entries, configuredApps: configured,
                                             subscribed: subscribed)
            var probe = store.config
            if merge(entries, into: &probe, excludingNewApps: protected) {
                try store.mutate { cfg in
                    _ = merge(entries, into: &cfg, excludingNewApps: protected)
                }
                changedAny = true
            }
            if needsSteam, remaining > 0, !Task.isCancelled {
                remaining -= 1
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            return ApplyResult(changed: changedAny, needsSteam: needsSteam)
        }
    }
}
