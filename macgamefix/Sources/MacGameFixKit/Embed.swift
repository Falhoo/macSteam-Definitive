// macSteam + MacGameFix: the surface the combined app uses to host MacGameFix.
//
// MacGameFix is Mathias Kowoll's fixes for Windows games on a Mac
// (https://github.com/MathiasKowoll/MacGameFix, GPL-3.0-or-later). Its window is
// one model with a view per tab; macSteam shows those same views as pages in its
// sidebar, and the Store asks the same model to install a game's fix.
//
// The rest of the module is as its own app left it, with three exceptions:
// MacGameFix.swift has no @main (macSteam's main.swift starts everything), and
// AppUpdate.swift never installs over the app it runs in.

import AppKit
import SwiftUI

/// True while MacGameFix's code runs inside another app: the app bundle the user
/// updates is macSteam, not MacGameFix, so MacGameFix never replaces it.
let MacGameFixIsEmbedded = true

public enum MacGameFixEmbed {

    // MARK: - Pages

    public enum Screen: String, CaseIterable, Hashable, Sendable {
        case games
        case improvements
        case recomp
        case gameFeel
        case report
        case settings

        public var title: String {
            switch self {
            case .games: return "Game Fixes"
            case .improvements: return "Improvements"
            case .recomp: return "Recomp"
            case .gameFeel: return "Game Feel"
            case .report: return "Report"
            case .settings: return "MacGameFix Settings"
            }
        }

        public var symbol: String {
            switch self {
            case .games: return "wrench.and.screwdriver"
            case .improvements: return "sparkles"
            case .recomp: return "cpu"
            case .gameFeel: return "gamecontroller"
            case .report: return "doc.text.magnifyingglass"
            case .settings: return "gearshape"
            }
        }
    }

    /// The one model the window's pages share, as MacGameFix's own window does.
    @MainActor private static let model = Model()

    /// The Recomp page's installers, for the Store's own Recomp button.
    @MainActor private static let recomp = NativeInstallersModel()
    @MainActor private static var recompLoaded = false

    @MainActor private static var catalogLoaded = false
    @MainActor private static var started = false

    /// The catalog is read once: it decides which games have a fix.
    @MainActor
    private static func prepare() {
        guard !catalogLoaded else { return }
        catalogLoaded = true
        model.loadCatalog()
    }

    /// Call once, at launch, when macSteam's window opens. The shell builds each
    /// page's view when the page is shown, so this is asked again on every visit;
    /// the look for games and the plugins happens once.
    @MainActor
    public static func start() {
        prepare()
        guard !started else { return }
        started = true
        model.scan()
        model.refreshPlugins()
    }

    /// What macSteam runs for --mgf-agent: MacGameFix's background work, no window.
    @MainActor
    public static func runAgent() -> Never {
        start()
        Agent.runForever()
    }

    @MainActor
    public static func view(for screen: Screen) -> AnyView {
        start()
        switch screen {
        case .games: return AnyView(GamesView(model: model).padding(.top, 6))
        case .improvements: return AnyView(EngineView(model: model).padding(.top, 6))
        case .recomp: return AnyView(NativeBuildsView(model: model).padding(.top, 6))
        case .gameFeel: return AnyView(ControllersView(model: model).padding(.top, 6))
        case .report: return AnyView(ReportView(model: model).padding(.top, 6))
        case .settings: return AnyView(SettingsView(model: model).padding(.top, 6))
        }
    }

    // MARK: - The Store

    /// A catalog fix, as the Store shows it beside the game: what it is for, and
    /// how it stands in the folder Steam installed the game in.
    public struct StoreFix: Sendable {
        public let title: String
        public let symptom: String
        public let why: String
        public let state: String
        public let installed: Bool
        public let needsAttention: Bool
        public let cannotInstall: String?
        public let instructions: String?
        public let folder: URL
    }

    /// The fix MacGameFix carries for the game in this folder, if any.
    @MainActor
    public static func storeFix(folder: URL) async -> StoreFix? {
        prepare()
        guard let hit = await find(folder: folder) else { return nil }
        let fresh = await model.probe(hit)
        return StoreFix(
            title: fresh.game.name,
            symptom: fresh.game.symptom,
            why: fresh.game.why,
            state: fresh.state.label,
            installed: fresh.state == .installed || fresh.state == .outdated,
            needsAttention: [.half, .broken].contains(fresh.state),
            cannotInstall: fresh.blocker,
            instructions: fresh.game.instructionsText(in: model.resources),
            folder: fresh.folder
        )
    }

    /// Installs the fix for the game in this folder; the answer is what the
    /// window's status line says it did.
    @MainActor
    public static func installFix(folder: URL) async -> String {
        await act(install: true, folder: folder)
    }

    /// Removes it, putting the game's own files back.
    @MainActor
    public static func removeFix(folder: URL) async -> String {
        await act(install: false, folder: folder)
    }

    @MainActor
    private static func act(install: Bool, folder: URL) async -> String {
        prepare()
        guard let hit = await find(folder: folder) else {
            return "MacGameFix carries no fix for this game."
        }
        // The window installs from its list, so the game goes in it first, as if
        // the player had found the same game in its folder.
        if !model.hits.contains(where: { $0.id == hit.id }) { model.hits.append(hit) }
        model.apply(install: install, only: [hit])
        var waited = 0.0
        while model.busy && waited < 1_800 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            waited += 0.25
        }
        return model.status
    }

    /// The catalog's entry for the game in this folder: the folder alone is
    /// looked at, not the whole disk.
    @MainActor
    private static func find(folder: URL) async -> Hit? {
        let games = model.games
        let wanted = folder.standardizedFileURL.path
        let found = await Task.detached { Libraries.find(games, extra: [folder]).hits }.value
        return found.first {
            let path = $0.folder.standardizedFileURL.path
            return path == wanted || wanted.hasPrefix(path + "/") || path.hasPrefix(wanted + "/")
        }
    }

    // MARK: - Recomp

    /// The table of ports, read once; the Recomp page reads its own copy.
    @MainActor
    private static func loadRecomps(extra: [URL]) {
        guard !recompLoaded else { return }
        recompLoaded = true
        recomp.refresh(extra: extra)
    }

    /// A game with a build of its own: a port that recompiles it for Apple
    /// silicon, or a native installer for one already built.
    public struct StoreRecomp: Sendable {
        public let title: String
        public let summary: String
        public let installed: Bool
        public let version: String?
    }

    /// The recomp MacGameFix carries for this Steam app, if any.
    @MainActor
    public static func storeRecomp(appID: Int, folder: URL?) async -> StoreRecomp? {
        prepare()
        loadRecomps(extra: folder.map { [$0] } ?? [])
        if let port = recomp.ports.first(where: { $0.steamApp == String(appID) }) {
            let state = await Task.detached { NativeInstallers.state(port) }.value
            switch state {
            case .installed(let version):
                return StoreRecomp(title: port.title, summary: port.summary,
                                   installed: true, version: version)
            case .update(_, let version):
                return StoreRecomp(title: port.title, summary: port.summary,
                                   installed: true, version: version)
            case .installing:
                return StoreRecomp(title: port.title, summary: port.summary,
                                   installed: false, version: nil)
            case .notInstalled:
                return StoreRecomp(title: port.title, summary: port.summary,
                                   installed: false, version: port.version)
            }
        }
        return nil
    }

    /// Opens the recomp's installer, which builds the game from the copy the
    /// player owns; the answer is what the Recomp page says about it.
    @MainActor
    public static func installRecomp(appID: Int, folder: URL?) async -> String? {
        prepare()
        let extra = folder.map { [$0] } ?? []
        loadRecomps(extra: extra)
        guard let port = recomp.ports.first(where: { $0.steamApp == String(appID) }) else {
            return nil
        }
        recomp.install(port, extra: extra)
        var waited = 0.0
        while recomp.busy != nil && waited < 600 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            waited += 0.25
        }
        return recomp.lines[port.id] ?? "Its installer is open."
    }
}

extension Game {
    /// The Markdown an installer's MGVF-INSTRUCTIONS names, when the catalog
    /// carries it beside the installers.
    func instructionsText(in dir: URL) -> String? {
        guard let name = instructions else { return nil }
        return try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
    }
}
