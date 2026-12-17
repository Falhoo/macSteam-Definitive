// macSteam + MacGameFix: the surface the combined app uses to host MacGameFix.
//
// MacGameFix is Mathias Kowoll's fixes for Windows games on a Mac
// (https://github.com/MathiasKowoll/MacGameFix, GPL-3.0-or-later). Its window is
// one model with a view per tab; macSteam shows those same views as pages in its
// sidebar, and the Store asks the same model to install a game's fix.
//
// The rest of the module is as its own app left it, with these exceptions:
// MacGameFix.swift has no @main (macSteam's main.swift starts everything, and
// its Entry enum replaces the app entry point), AppUpdate.swift never installs
// over the app it runs in, Automation.swift runs its agent mode from macSteam's
// arguments, Core.swift reads MacGameFixVersion from macSteam's Info.plist, and
// this file is the hosting surface itself.

import AppKit
import Combine
import SwiftUI

/// True while MacGameFix's code runs inside another app: the app bundle the user
/// updates is macSteam, not MacGameFix, so MacGameFix never replaces it.
let MacGameFixIsEmbedded = true

public enum MacGameFixEmbed {
    @MainActor
    public static func runCommandLine() { Entry.main() }

    /// Host the original window content, including its own tabs and navigation.
    @MainActor
    public static func contentView() -> AnyView { AnyView(ContentView()) }

    @MainActor
    public static func shouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        WindowApp().applicationShouldTerminate(application)
    }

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
    @MainActor private static let model = Model.shared

    /// The Recomp page's installers, for the Store's own Recomp button.
    @MainActor private static let recomp = NativeInstallersModel()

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
        Agent.runForever()
    }

    /// Keeps the menu-bar agent ("Run from the menu bar") in place: the agent is
    /// what takes new fixes, modules and plugins automatically and puts a kept fix
    /// back after Steam updates a game. It is on by default; once the user turns it
    /// off with the Settings switch it stays off (macGameFixAgentOff). After
    /// macSteam is updated or moved, the job is written again so the agent runs the
    /// new code.
    @MainActor
    public static func startBackground() {
        let defaults = UserDefaults.standard
        guard let me = Bundle.main.executablePath else { return }
        guard !defaults.bool(forKey: "macGameFixAgentOff") else { return }
        let stamp = agentStamp(me)
        let current = LaunchAgent.enabled && LaunchAgent.isCurrent(executable: me)
        guard !current || defaults.string(forKey: "macGameFixAgentStamp") != stamp else { return }
        if (try? LaunchAgent.enable(executable: me)) != nil {
            defaults.set(stamp, forKey: "macGameFixAgentStamp")
        }
    }

    /// The app copy an agent job was written for: its path and the day the binary
    /// was made, so an update or a move writes the job again.
    private static func agentStamp(_ executable: String) -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: executable),
              let modified = attributes[.modificationDate] as? Date else { return executable }
        return executable + ":" + String(Int(modified.timeIntervalSince1970))
    }

    // MARK: - MacGameFix's own updates (macSteam's Settings page)

    /// The state of MacGameFix's updates and its menu-bar agent, for the Settings
    /// section macSteam draws: the same switches as MacGameFix's own Settings tab.
    public struct UpdateSettings: Equatable, Sendable {
        public var agentOn = false
        public var modeID = "automatic"
        public var updateLine = ""
        public var noticeLine = ""
        public var hasNotice = false
        public var catalogLines = ""
        public var looksEvery = ""
        public var lastLook: Date?
        public var busy = false
        public var appVersion = ""
        public init() {}
    }

    public struct UpdateModeChoice: Identifiable, Hashable, Sendable {
        public let id: String
        public let label: String
    }

    public static var updateModeChoices: [UpdateModeChoice] {
        Model.UpdateMode.allCases.map { UpdateModeChoice(id: $0.rawValue, label: $0.label) }
    }

    @MainActor
    public static func updateSettings() -> UpdateSettings {
        prepare()
        var s = UpdateSettings()
        s.agentOn = model.agentOn
        s.modeID = model.updateMode.rawValue
        s.updateLine = model.updateLine
        s.noticeLine = model.noticeLine
        s.hasNotice = model.hasBanner
        s.catalogLines = model.catalogLines
        s.looksEvery = model.looksEvery
        s.lastLook = model.lastLook
        s.busy = model.busy
        s.appVersion = Catalog.appVersion
        return s
    }

    /// Fires whenever the model changes, so the Settings section follows the
    /// agent's and the model's own updates.
    @MainActor
    public static var settingsChanged: AnyPublisher<Void, Never> {
        prepare()
        return model.objectWillChange.eraseToAnyPublisher()
    }

    /// Turns the agent on or off, as MacGameFix's own settings tab does. Turning
    /// it off is remembered so the next launch keeps it off.
    @MainActor
    public static func setMenuBarAgent(_ on: Bool) {
        prepare()
        model.setAgent(on)
        let defaults = UserDefaults.standard
        defaults.set(!on, forKey: "macGameFixAgentOff")
        if on, let me = Bundle.main.executablePath {
            defaults.set(agentStamp(me), forKey: "macGameFixAgentStamp")
        }
    }

    @MainActor
    public static func setUpdateMode(_ id: String) {
        prepare()
        if let mode = Model.UpdateMode(rawValue: id) { model.setUpdateMode(mode) }
    }

    @MainActor
    public static func updateNow() {
        prepare()
        model.updateNow()
    }

    /// One of MacGameFix's pages, with no status line under it.
    @MainActor
    public static func pageView(for screen: Screen) -> AnyView {
        start()
        let page: AnyView
        switch screen {
        case .games: page = AnyView(GamesView(model: model))
        case .improvements: page = AnyView(EngineView(model: model))
        case .recomp: page = AnyView(NativeBuildsView(model: model))
        case .gameFeel: page = AnyView(ControllersView(model: model))
        case .report: page = AnyView(ReportView(model: model))
        case .settings: page = AnyView(SettingsView(model: model))
        }
        return AnyView(MacGameFixPage(model: model, page: page))
    }

    /// The status line and progress bar MacGameFix's own window keeps under its
    /// tabs. Every install, remove and scan writes one line there, so a hosted
    /// page carries it: without it a click that starts a minute of work looks
    /// like a click that did nothing.
    @MainActor
    public static func statusView() -> AnyView {
        start()
        return AnyView(MacGameFixStatus(model: model))
    }

    @MainActor
    public static func view(for screen: Screen) -> AnyView {
        AnyView(
            VStack(spacing: 0) {
                pageView(for: screen)
                statusView()
            }
        )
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
        /// True when the fix is switched on in NotProton's launch options, which
        /// Steam writes over while it runs: changing it means quitting Steam.
        public let usesRows: Bool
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
            folder: fresh.folder,
            usesRows: model.usesRows(fresh)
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
        guard var hit = await find(folder: folder) else {
            return "MacGameFix carries no fix for this game."
        }
        // Looked at, then installed: which way the fix goes in (the game's folder,
        // or NotProton's launch options) is what looking at it decides, and the
        // window always installs from a list it has looked at.
        hit = await model.probe(hit)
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

    /// The ports MacGameFix carries an installer for. Read here rather than through
    /// the Recomp page's model, whose table arrives in its own task: a Store row
    /// asks once and needs the answer now.
    private static func ports() async -> [NativeInstallers.Port] {
        await Task.detached { NativeInstallers.ports() }.value
    }

    /// The port for a Steam app, if MacGameFix carries one.
    private static func port(for appID: Int) async -> NativeInstallers.Port? {
        await ports().first { $0.steamApp == String(appID) }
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
        if let port = await port(for: appID) {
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
        guard let port = await port(for: appID) else { return nil }
        recomp.install(port, extra: extra)
        var waited = 0.0
        while recomp.busy != nil && waited < 600 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            waited += 0.25
        }
        return recomp.lines[port.id] ?? "Its installer is open."
    }
}

/// The same banners, environment and result sheets as the standalone window.
private struct MacGameFixPage: View {
    @ObservedObject var model: Model
    let page: AnyView
    @State private var windowSize = CGSize.zero

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.hasBanner { UpdateBanner(model: model) }
            if !model.behind.isEmpty { FixesBanner(model: model) }
            if model.pluginsNotice { PluginsBanner(model: model) }
            if model.fansOffer { FansBanner(model: model) }
            page
        }
        .padding(16)
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { windowSize = $0 }
        .environment(\.windowSize, windowSize)
        .sheet(item: $model.whatHappened) { WhatHappenedSheet(what: $0, catalog: model.catalogVersion) }
        .sheet(item: $model.beforePlay) { BeforePlaySheet(what: $0) }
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

/// The line MacGameFix's window shows under its tabs: what it is doing, how far
/// along, and what it last did.
struct MacGameFixStatus: View {
    @ObservedObject var model: Model

    var body: some View {
        HStack(spacing: 10) {
            if model.busy {
                if let progress = model.progress {
                    ProgressView(value: progress).frame(width: 140)
                } else {
                    ProgressView().controlSize(.small)
                }
            } else {
                Image(systemName: "info.circle")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            Text(model.status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !model.busy, !model.selected.isEmpty {
                Button("Install \(model.selected.count)…") { model.apply(install: true) }
                    .buttonStyle(.glass)
                Button("Remove \(model.selected.count)…") { model.apply(install: false) }
                    .buttonStyle(.glass)
            }
        }
        .animation(.smooth(duration: 0.25), value: model.status)
        .animation(.smooth(duration: 0.25), value: model.busy)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
