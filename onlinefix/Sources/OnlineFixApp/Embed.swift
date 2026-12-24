// macSteam + OnlineFix: the small public surface the combined app uses to drive
// OnlineFix Manager's game records, routing, and store installs without a window.
import Foundation

public enum OnlineFixEmbed {

    @MainActor private static let model = AppModel()

    // Re-sends the list and toggles to whoever is writing config.yaml.
    // Read games.json directly: touching `model` here ran a full repair audit of
    // every installed fix on app launch.
    @MainActor
    public static func pushRouting() {
        OnlineFixRouting.emit(routingEntries())
    }

    @MainActor
    public static func routingEntries() -> [RoutingEntry] {
        let file = Store.load()
        return AppModel.routingEntries(games: file.games, fixes: file.fixes)
    }

    // The Steam store page's "Use OnlineFix" card.
    @MainActor
    public static func storeStatus(appID: Int) async -> OnlineFixStoreStatus {
        await model.storeStatus(appID: appID)
    }

    @MainActor
    public static func storeInstall(appID: Int, name: String,
                                    folderName: String? = nil,
                                    confirmed: Bool = false,
                                    progress: @escaping @Sendable (String) -> Void,
                                    fraction: @escaping @Sendable (Double) -> Void = { _ in })
        async -> OnlineFixStoreOutcome {
        await model.installFromStore(appID: appID, name: name,
                                     folderName: folderName, confirmed: confirmed,
                                     progress: progress, fraction: fraction)
    }

    /// True when the game's folder holds a Mac build the fix can patch *and* no
    /// Windows build beside it. Steam has to start such a game natively for the patch
    /// to be what runs, and it only can when the Mac depot is the installed one; a
    /// folder that also holds the Windows build is the forced-Windows install, where
    /// taking the force off would leave Steam with nothing it can launch.
    public static func hasPatchableMacBuild(appID: Int) -> Bool {
        guard let folder = Store.gameFolder(for: appID),
              let bundle = FixInstaller.nativeMacBundle(in: folder),
              !FixInstaller.hasWindowsBuild(in: folder) else { return false }
        return FixService.canPatchNativeMac(appID: appID, bundle: bundle)
    }

    @MainActor
    public static func storeUninstall(appID: Int) async -> OnlineFixStoreOutcome {
        await model.uninstallFromStore(appID: appID)
    }

    /// What online-fix.me has for a game, for the store card before anything is
    /// installed: an exact fix, a GDK-only package, no fix, or an explicit
    /// failed check. `available` stays true only when the package is reported.
    public struct StoreProbe: Codable, Sendable {
        public let state: String
        public let available: Bool
        public let gdk: Bool
        public let folder: String?
        public let message: String?
    }

    public static func probeFix(name: String) async -> StoreProbe {
        let probe = await FixSource.probe(name: name)
        let state: String
        switch probe.state {
        case .checking: state = "checking"
        case .available: state = "available"
        case .unavailable: state = "unavailable"
        case .gdkOnly: state = "gdk_only"
        case .error: state = "error"
        }
        return StoreProbe(state: state, available: probe.state == .available,
                          gdk: probe.gdk, folder: probe.folder, message: probe.message)
    }

    /// The newest NotProton compatibility tool Steam has installed, so the store
    /// page can name it when it switches a native game to the Windows build.
    public static func notProtonTool() -> String? { Steam.notProtonTool() }

    /// Puts the game in My Games and makes Steam start it as Spacewar (480), the
    /// identity OnlineFix gives a Windows build. No files are written.
    @MainActor
    @discardableResult
    public static func storeRouteAsSpacewar(appID: Int, name: String, on: Bool)
        async -> OnlineFixStoreStatus {
        await model.storeRouteAsSpacewar(on, appID: appID, name: name)
    }

    /// Starts the game as its own AppID instead of Spacewar (480), which is what a
    /// game without an OnlineFix needs when its own code uses Steam's relay. A game
    /// with an OnlineFix matches players as Spacewar, so it does not need this.
    /// A game that is not in My Games yet is added first, so the store page can
    /// offer the choice for any game. Returns false only for an invalid AppID.
    @MainActor
    @discardableResult
    public static func storeKeepRealAppID(appID: Int, name: String = "", keep: Bool) -> Bool {
        model.storeSetKeepRealAppID(keep, appID: appID, name: name)
    }
}
