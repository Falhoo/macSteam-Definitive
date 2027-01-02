// Games page: the Steam library and the games macSteam unlocks (config.yaml
// `apps`), presented with the same Store-style glass header, search field, lazy
// grid and pills across All / Your Games / macSteam Games tabs.
import AppKit
import Combine
import GlassUI
import OnlineFixApp
import SwiftUI

/// Which Games view is showing.
enum GamesTab: String, CaseIterable, Identifiable {
    case all
    case yourGames
    case macSteamGames

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .yourGames: "Your Games"
        case .macSteamGames: "macSteam Games"
        }
    }
}

@MainActor
final class GamesModel: ObservableObject {
    let store: ConfigStore
    let library: SteamLibraryModel
    @Published var tab: GamesTab = .all
    private var asked: GamesTab?

    init(store: ConfigStore, library: SteamLibraryModel? = nil) {
        self.store = store
        let library = library ?? SteamLibraryModel()
        self.library = library
    }

    func show(_ tab: GamesTab) {
        asked = tab
        self.tab = tab
    }

    func appearing() {
        if let asked {
            tab = asked
            self.asked = nil
        }
    }
}

struct GamesPage: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: GamesModel
    @ObservedObject var apps: AppsModel
    @ObservedObject var library: SteamLibraryModel
    @ObservedObject var installCache: SteamLibraryCache = .shared
    @ObservedObject private var storeFix = StoreMacGameFixModel.shared

    @State private var selectedAppID: Int?
    @State private var selectedFromSteam = false
    @State private var viewer: StoreViewerItem?
    @State private var steamQuery = ""
    @FocusState private var gridFocused: Bool

    var body: some View {
        Group {
            if let appID = selectedAppID {
                if let game = library.games.first(where: { $0.appID == appID }) {
                    steamDetail(game)
                } else if apps.games.contains(where: { $0.appID == appID }) {
                    libraryDetail(appID: appID)
                } else {
                    libraryBrowse
                }
            } else {
                libraryBrowse
            }
        }
        .animation(.smooth(duration: 0.25), value: selectedAppID)
        .background { AppsResponderBridge(responder: apps.commandResponder) }
        .onAppear {
            apps.reloadFromStore()
            library.appearing()
            installCache.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            installCache.refresh()
        }
        .onChange(of: apps.games) { _, games in
            if let selectedAppID, !games.contains(where: { $0.appID == selectedAppID }),
               !library.games.contains(where: { $0.appID == selectedAppID }) {
                self.selectedAppID = nil
                selectedFromSteam = false
            }
        }
        .onChange(of: library.games) { _, games in
            if let selectedAppID, !games.contains(where: { $0.appID == selectedAppID }),
               !apps.games.contains(where: { $0.appID == selectedAppID }) {
                self.selectedAppID = nil
                selectedFromSteam = false
            }
        }
        .sheet(item: $viewer) { item in
            StoreImageViewerSheet(item: item)
        }
    }

    // MARK: - Library browse

    private var libraryBrowse: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                tabPicker
                searchRow
                browseContent
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
            .background {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture {
                        apps.clearSelection()
                        gridFocused = true
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($gridFocused)
        .onKeyPress(keys: [.delete, .deleteForward], phases: .down) { _ in
            guard model.tab != .yourGames, !apps.selection.isEmpty else { return .ignored }
            apps.removeSelection()
            return .handled
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard model.tab != .yourGames else { return .ignored }
            apps.moveSelection(by: press.key == .upArrow ? -1 : 1,
                               extend: press.modifiers.contains(.shift))
            return .handled
        }
        .onKeyPress(.escape) {
            apps.clearSelection()
            selectedAppID = nil
            selectedFromSteam = false
            return .handled
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Games")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("Your owned Steam games and macSteam games in one place.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            StoreCountPill(
                symbol: "square.grid.2x2.fill",
                text: "\(headerCount) \(headerCount == 1 ? "game" : "games")")
                .help("Games in the selected tab")
        }
    }

    private var macSteamOnlyCount: Int {
        let owned = Set(library.games.map(\.appID))
        return apps.games.reduce(0) { $0 + (owned.contains($1.appID) ? 0 : 1) }
    }

    private var headerCount: Int {
        switch model.tab {
        case .macSteamGames:
            macSteamOnlyCount
        case .yourGames:
            library.games.count
        case .all:
            Set(apps.games.map(\.appID)).union(library.games.map(\.appID)).count
        }
    }

    private var tabPicker: some View {
        Picker("Games tab", selection: Binding(
            get: { model.tab },
            set: { newTab in
                model.tab = newTab
                selectedAppID = nil
                selectedFromSteam = false
                apps.clearSelection()
            })) {
            ForEach(GamesTab.allCases) { tab in
                Text(tab.title).tag(tab)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(maxWidth: 470, alignment: .leading)
    }

    private var searchRow: some View {
        GlassSearchField(
            prompt: searchPrompt,
            text: searchBinding,
            large: true,
            onSubmit: {})
            .accessibilityLabel("Search games")
    }

    private var searchPrompt: String {
        switch model.tab {
        case .all: "Search all games by name or App ID"
        case .yourGames: "Search your owned Steam games by name or App ID"
        case .macSteamGames: "Search macSteam games by name or App ID"
        }
    }

    private var searchBinding: Binding<String> {
        switch model.tab {
        case .macSteamGames:
            Binding(get: { apps.searchQuery }, set: { apps.updateSearch($0) })
        case .all, .yourGames:
            Binding(get: { steamQuery }, set: { steamQuery = $0 })
        }
    }

    private var catalogQuery: String {
        model.tab == .macSteamGames ? apps.searchQuery : steamQuery
    }

    private var macCatalogGames: [(appID: Int, name: String)] {
        apps.filteredGames(matching: catalogQuery).map {
            (appID: $0.appID, name: apps.displayName(for: $0.appID))
        }
    }

    private var entries: [GamesCatalog.Entry] {
        GamesCatalog.entries(
            tab: model.tab,
            macGames: macCatalogGames,
            steamGames: library.games,
            query: model.tab == .macSteamGames ? "" : catalogQuery)
    }

    @ViewBuilder
    private var browseContent: some View {
        if entries.isEmpty {
            emptyState
        } else {
            gameGrid(entries)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch model.tab {
        case .macSteamGames:
            if apps.games.isEmpty {
                GlassEmptyState(symbol: "square.stack.3d.up", title: "No macSteam games yet",
                                message: "Add games from the Store or import a game to build your macSteam library.")
                    .frame(minHeight: 260)
            } else if macSteamOnlyCount == 0 {
                GlassEmptyState(symbol: "checkmark.circle",
                                title: "No macSteam-only games",
                                message: "Games you own on Steam stay in Your Games and All.")
                    .frame(minHeight: 220)
            } else {
                GlassEmptyState(symbol: "magnifyingglass", title: "No matching games",
                                message: "Try another name or App ID.")
                    .frame(minHeight: 220)
            }
        case .yourGames:
            if library.isLoading && library.snapshot == nil {
                StoreLoadingState(text: "Loading your Steam library…")
            } else if library.games.isEmpty {
                if library.snapshot == nil {
                    GlassEmptyState(symbol: "gamecontroller",
                                    title: "Open Steam to load your library",
                                    message: library.errorMessage ?? "Your Games reads the games owned by the Steam client signed in on this Mac. Open Steam and sign in, then press Refresh from Steam.")
                        .frame(minHeight: 240)
                } else {
                    GlassEmptyState(symbol: "gamecontroller", title: "No games found",
                                    message: "Steam didn’t return any owned games for \(library.displayName ?? library.loadedUsername ?? "this account").")
                        .frame(minHeight: 240)
                }
            } else {
                GlassEmptyState(symbol: "magnifyingglass", title: "No matching games",
                                message: "Try another name or App ID.")
                    .frame(minHeight: 220)
            }
        case .all:
            if library.isLoading && library.snapshot == nil && apps.games.isEmpty {
                StoreLoadingState(text: "Loading your Steam library…")
            } else if apps.games.isEmpty && library.games.isEmpty {
                GlassEmptyState(symbol: "square.stack.3d.up", title: "No games yet",
                                message: "Add games from the Store or open Steam to load your owned library.")
                    .frame(minHeight: 260)
            } else {
                GlassEmptyState(symbol: "magnifyingglass", title: "No matching games",
                                message: "Try another name or App ID.")
                    .frame(minHeight: 220)
            }
        }
    }

    private func gameGrid(_ entries: [GamesCatalog.Entry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 16)],
                  alignment: .leading, spacing: 16) {
            ForEach(entries) { entry in
                if entry.isMacSteam {
                    macSteamCard(entry)
                        .id(entry.appID)
                } else {
                    steamCard(entry)
                        .id(entry.appID)
                }
            }
        }
    }

    private func macSteamCard(_ entry: GamesCatalog.Entry) -> some View {
        let gameID = entry.appID
        let name = entry.name
        let dlcCount = apps.games.first(where: { $0.appID == gameID })?.dlc.count ?? 0
        let selected = apps.isSelected(gameID)
        return ZStack(alignment: .bottomTrailing) {
            Button {
                selectedFromSteam = false
                selectedAppID = gameID
            } label: {
                VStack(alignment: .leading, spacing: 9) {
                    ZStack(alignment: .topTrailing) {
                        StoreArtImage(urlString: apps.artURL(for: gameID), appID: gameID, targetWidth: 560)
                        HStack(spacing: 4) {
                            if let state = installCache.state(for: gameID) {
                                installStatePill(state)
                            }
                            Spacer(minLength: 4)
                            if dlcCount > 0 {
                                StorePill(text: dlcCount == 1 ? "1 DLC" : "\(dlcCount) DLC",
                                          symbol: "square.stack.3d.up.fill")
                            }
                        }
                        .padding(8)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                        HStack(spacing: 6) {
                            StorePill(text: "App \(gameID)", symbol: "number")
                            Spacer(minLength: 0)
                        }
                        .padding(.trailing, 72)
                        .frame(minHeight: 22)
                    }
                    .padding(.horizontal, 2)
                    .padding(.bottom, 2)
                }
                .padding(10)
                .glassSurface(cornerRadius: 22,
                              tint: selected ? Color.accentColor.opacity(0.22) : nil)
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(selected ? 0.55 : 0),
                                      lineWidth: 1.5)
                }
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), App \(gameID), \(installAccessibilityState(gameID))\(dlcCount > 0 ? ", \(dlcCount) DLC" : "")")
            .help("Open \(name) details")
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                apps.click(gameID, modifiers: NSEvent.modifierFlags)
                apps.openProperties(appID: gameID)
            })
            .simultaneousGesture(TapGesture().onEnded {
                apps.click(gameID, modifiers: NSEvent.modifierFlags)
                gridFocused = true
            })
            .contextMenu {
                playInstallMenuItem(appID: gameID, name: name)
                Divider()
                Button("Properties…") { apps.openProperties(appID: gameID) }
                Divider()
                Button(apps.removeTitle(for: [gameID]), role: .destructive) {
                    apps.remove([gameID])
                }
            }
            playInstallCardButton(appID: gameID, name: name)
                .padding(18)
        }
    }

    private func steamCard(_ entry: GamesCatalog.Entry) -> some View {
        let color = entry.isFamilyShared ? Color.orange : Color.accentColor
        return ZStack(alignment: .bottomTrailing) {
            Button {
                apps.clearSelection()
                selectedFromSteam = true
                selectedAppID = entry.appID
            } label: {
                VStack(alignment: .leading, spacing: 9) {
                    ZStack(alignment: .topTrailing) {
                        StoreArtImage(urlString: SteamLibraryGame.headerURL(for: entry.appID),
                                      appID: entry.appID, targetWidth: 560)
                        HStack(spacing: 4) {
                            if let state = installCache.state(for: entry.appID) {
                                installStatePill(state)
                            }
                            Spacer(minLength: 4)
                            if entry.isFamilyShared {
                                StorePill(text: "Family", symbol: "person.2.fill", tint: .orange)
                            }
                        }
                        .padding(8)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.name)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                        HStack(spacing: 6) {
                            StorePill(text: "App \(entry.appID)", symbol: "number")
                            Spacer(minLength: 0)
                        }
                        .padding(.trailing, 72)
                        .frame(minHeight: 22)
                    }
                    .padding(.horizontal, 2)
                    .padding(.bottom, 2)
                }
                .padding(10)
                .glassSurface(cornerRadius: 22,
                              tint: selectedAppID == entry.appID ? color.opacity(0.18) : nil)
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(color.opacity(selectedAppID == entry.appID ? 0.5 : 0),
                                      lineWidth: 1.5)
                }
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(entry.name), App \(entry.appID), \(installAccessibilityState(entry.appID))\(entry.isFamilyShared ? ", Family shared" : "")")
            .help("Open \(entry.name) details")
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(selectedAppID == entry.appID ? .isSelected : [])
            .contextMenu {
                playInstallMenuItem(appID: entry.appID, name: entry.name)
                Divider()
                Button("Open in Steam", systemImage: "arrow.up.forward.app") {
                    openInSteamLibrary(appID: entry.appID, name: entry.name)
                }
                Button("View on Steam", systemImage: "arrow.up.right") {
                    if let url = URL(string: "https://store.steampowered.com/app/\(entry.appID)/") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .simultaneousGesture(TapGesture().onEnded { gridFocused = true })
            playInstallCardButton(appID: entry.appID, name: entry.name)
                .padding(18)
        }
    }

    // MARK: - Library detail

    private func libraryDetail(appID: Int) -> some View {
        let name = apps.displayName(for: appID)
        let game = apps.games.first { $0.appID == appID }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                detailTopBar
                detailCard(appID: appID, name: name, game: game)
                if let game, !game.dlc.isEmpty {
                    dlcCard(game)
                }
                actionCard(appID: appID, name: name, game: game)
                AchievementLibraryCard(
                    appID: appID,
                    name: name,
                    owned: library.snapshot?.games.contains {
                        $0.appID == appID && !$0.isFamilyShared
                    } ?? false)
                onlineFixCard(appID: appID, name: name)
                luaToolsFixCard(appID: appID)
                macGameFixCard(appID: appID)
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .onExitCommand {
            selectedAppID = nil
            selectedFromSteam = false
        }
        .task(id: appID) {
            guard appID > 0 else { return }
            await storeFix.look(appID: appID)
        }
    }

    private var detailTopBar: some View {
        HStack(spacing: 10) {
            Button {
                selectedAppID = nil
                selectedFromSteam = false
            } label: {
                Label("Back to Games", systemImage: "chevron.left")
            }
            .buttonStyle(.glass)
            .keyboardShortcut(.cancelAction)
            Spacer(minLength: 10)
            StoreCountPill(symbol: "square.grid.2x2.fill", text: model.tab.title)
        }
    }

    private func detailCard(appID: Int, name: String, game: AppsModel.Game?) -> some View {
        let header = artURL(appID)
        return GlassCard(cornerRadius: 28) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 18) {
                    Button {
                        if let header, !header.isEmpty {
                            viewer = StoreViewerItem(urlString: header, title: name, appID: appID)
                        }
                    } label: {
                        StoreArtImage(urlString: header, appID: appID, targetWidth: 504, cornerRadius: 12)
                            .frame(width: 252)
                    }
                    .buttonStyle(.plain)
                    .help("View header art")

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(name)
                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                .lineLimit(2)
                                .truncationMode(.tail)
                                .textSelection(.enabled)
                            Spacer(minLength: 8)
                            Button("View on Steam", systemImage: "arrow.up.right") {
                                if let url = URL(string: "https://store.steampowered.com/app/\(appID)/") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                            .font(.callout.weight(.medium))
                        }
                        if let game, !game.dlc.isEmpty {
                            Text(game.dlc.count == 1 ? "1 DLC included" : "\(game.dlc.count) DLC included")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        StoreFlowLayout(spacing: 6) {
                            StorePill(text: "App \(appID)", symbol: "number")
                            StorePill(text: "In macSteam", symbol: "checkmark.circle.fill", tint: .green)
                            if let state = installCache.state(for: appID) {
                                installStatePill(state)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(18)
        }
    }

    private func steamDetail(_ game: SteamLibraryGame) -> some View {
        let configured = apps.games.first { $0.appID == game.appID }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                detailTopBar
                GlassCard(cornerRadius: 28) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 18) {
                            Button {
                                viewer = StoreViewerItem(urlString: game.headerURL, title: game.name, appID: game.appID)
                            } label: {
                                StoreArtImage(urlString: game.headerURL, appID: game.appID, targetWidth: 504, cornerRadius: 12)
                                    .frame(width: 252)
                            }
                            .buttonStyle(.plain)
                            .help("View header art")
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(game.name)
                                        .font(.system(size: 21, weight: .bold, design: .rounded))
                                        .lineLimit(2)
                                        .truncationMode(.tail)
                                        .textSelection(.enabled)
                                    Spacer(minLength: 8)
                                    Button("View on Steam", systemImage: "arrow.up.right") {
                                        if let url = URL(string: "https://store.steampowered.com/app/\(game.appID)/") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }
                                    .buttonStyle(.link)
                                    .font(.callout.weight(.medium))
                                }
                                StoreFlowLayout(spacing: 6) {
                                    StorePill(text: "App \(game.appID)", symbol: "number")
                                    StorePill(text: "In your Steam library",
                                              symbol: "checkmark.circle.fill", tint: .green)
                                    if let state = installCache.state(for: game.appID) {
                                        installStatePill(state)
                                    }
                                    if game.isFamilyShared {
                                        StorePill(text: "Shared via Steam Families",
                                                  symbol: "person.2.fill", tint: .orange)
                                    }
                                }
                                HStack(spacing: 10) {
                                    playInstallDetailButton(appID: game.appID, name: game.name)
                                    Spacer(minLength: 8)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(18)
                }
                GlassCard(cornerRadius: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Label("Steam library", systemImage: "gamecontroller.fill")
                                .font(.headline)
                            Spacer(minLength: 8)
                            if let source = library.sourceLabel {
                                StoreCountPill(symbol: "globe", text: source)
                            }
                        }
                        HStack(spacing: 10) {
                            Button("Open in Steam", systemImage: "arrow.up.forward.app") {
                                openInSteamLibrary(appID: game.appID, name: game.name)
                            }
                            .buttonStyle(.glass)
                            Button("Refresh Steam library", systemImage: "arrow.clockwise") {
                                library.load()
                            }
                            .buttonStyle(.glass)
                            .disabled(!library.canLoad)
                            Spacer(minLength: 8)
                        }
                        Text("Your library comes straight from the Steam client signed in on this Mac. No username or SteamDB sign-in is needed; use Refresh from Steam after buying or installing a game.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                }
                if let configured {
                    if !configured.dlc.isEmpty {
                        dlcCard(configured)
                    }
                    actionCard(appID: game.appID, name: game.name, game: configured)
                }
                AchievementLibraryCard(
                    appID: game.appID,
                    name: game.name,
                    owned: !game.isFamilyShared)
                onlineFixCard(appID: game.appID, name: game.name)
                luaToolsFixCard(appID: game.appID)
                if configured != nil {
                    macGameFixCard(appID: game.appID)
                }
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .onExitCommand {
            selectedAppID = nil
            selectedFromSteam = false
        }
        .task(id: game.appID) {
            guard configured != nil else { return }
            await storeFix.look(appID: game.appID)
        }
    }

    private func dlcCard(_ game: AppsModel.Game) -> some View {
        GlassCard(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label(game.dlc.count == 1 ? "Included DLC" : "Included DLC", systemImage: "square.stack.3d.up.fill")
                        .font(.headline)
                    Spacer(minLength: 8)
                    StoreCountPill(symbol: "square.stack.3d.up.fill", text: "\(game.dlc.count)")
                }
                ForEach(game.dlc, id: \.self) { dlc in
                    HStack(spacing: 10) {
                        Text(apps.displayName(for: dlc))
                            .font(.callout.weight(.medium))
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        Button("Properties…", systemImage: "info.circle") {
                            apps.openProperties(appID: dlc)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            apps.remove([dlc])
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .help(apps.removeTitle(for: [dlc]))
                    }
                    if dlc != game.dlc.last { Divider().opacity(0.45) }
                }
            }
            .padding(16)
        }
    }

    private func actionCard(appID: Int, name: String, game: AppsModel.Game?) -> some View {
        GlassCard(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Label("In your macSteam library", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.green)
                    Spacer(minLength: 8)
                    if let state = installCache.state(for: appID) {
                        installStatePill(state)
                    }
                    StoreCountPill(symbol: "square.grid.2x2.fill", text: "Library")
                }
                HStack(spacing: 10) {
                    playInstallDetailButton(appID: appID, name: name)
                    Button("Open in Library", systemImage: "arrow.up.forward.app") {
                        openInSteamLibrary(appID: appID, name: name)
                    }
                    .buttonStyle(.glass)
                    Button("Properties…", systemImage: "info.circle") {
                        apps.openProperties(appID: appID)
                    }
                    .buttonStyle(.glass)
                    Spacer(minLength: 8)
                    Button("Remove from Library…", systemImage: "trash", role: .destructive) {
                        apps.remove([appID])
                    }
                    .buttonStyle(.glass)
                    .help(apps.removeTitle(for: [appID]))
                }
                if let game, !game.dlc.isEmpty {
                    Text("Removing this game also removes its \(game.dlc.count) DLC.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
    }

    private func openInSteamLibrary(appID: Int, name: String) {
        Task { _ = await SteamRestarter.openLibrary(appID: appID, name: name) }
    }

    // MARK: - Install state / Play / Install

    @ViewBuilder
    private func installStatePill(_ state: SteamGameInstallState) -> some View {
        let tint: Color? = switch state {
        case .installed: .green
        case .updatePending, .libraryOffline: .orange
        case .incomplete, .notInstalled: nil
        }
        StorePill(text: state.label,
                  symbol: state.isPlayable ? "checkmark.circle.fill" : "arrow.down.circle.fill",
                  tint: tint)
    }

    private func installAccessibilityState(_ appID: Int) -> String {
        installCache.state(for: appID)?.label ?? "checking install"
    }

    private func playInstallTitle(_ appID: Int) -> String {
        let playable = installCache.state(for: appID)?.isPlayable ?? true
        return playable ? "Play" : "Install"
    }

    private func playInstallSymbol(_ appID: Int) -> String {
        let playable = installCache.state(for: appID)?.isPlayable ?? true
        return playable ? "play.fill" : "arrow.down.circle.fill"
    }

    private func playOrInstall(appID: Int, name: String) {
        if installCache.state(for: appID)?.isPlayable == false {
            _ = SteamLauncher.install(appID: appID)
        } else {
            _ = SteamLauncher.run(appID: appID)
        }
    }

    @ViewBuilder
    private func playInstallMenuItem(appID: Int, name: String) -> some View {
        Button(playInstallTitle(appID), systemImage: playInstallSymbol(appID)) {
            playOrInstall(appID: appID, name: name)
        }
    }

    private func playInstallCardButton(appID: Int, name: String) -> some View {
        Button {
            playOrInstall(appID: appID, name: name)
        } label: {
            Label(playInstallTitle(appID), systemImage: playInstallSymbol(appID))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    Capsule().fill(colorScheme == .dark
                                   ? Color.black.opacity(0.55)
                                   : Color.white.opacity(0.82))
                }
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .help(installCache.state(for: appID)?.isPlayable == false
              ? "Install \(name) in Steam"
              : "Launch \(name) in Steam")
        .accessibilityLabel("\(playInstallTitle(appID)) \(name)")
    }

    private func playInstallDetailButton(appID: Int, name: String) -> some View {
        Button(playInstallTitle(appID), systemImage: playInstallSymbol(appID)) {
            playOrInstall(appID: appID, name: name)
        }
        .buttonStyle(.glassProminent)
        .help(installCache.state(for: appID)?.isPlayable == false
              ? "Install \(name) in Steam"
              : "Launch \(name) in Steam")
    }

    @ViewBuilder
    private func onlineFixCard(appID: Int, name: String) -> some View {
        OnlineFixLibraryCard(appID: appID, name: name)
    }

    @ViewBuilder
    private func luaToolsFixCard(appID: Int) -> some View {
        LuaToolsLibraryCard(appID: appID, onChanged: {
            model.store.load()
            apps.reloadFromStore()
            installCache.refresh()
        })
    }

    @ViewBuilder
    private func macGameFixCard(appID: Int) -> some View {
        if let row = storeFix.rows[appID], row.fix != nil || row.recomp != nil {
            GlassCard(cornerRadius: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Label("MacGameFix", systemImage: "wrench.and.screwdriver.fill")
                            .font(.headline)
                        Spacer(minLength: 8)
                        StoreMacGameFixControls(appID: appID)
                    }
                    if let fix = row.fix {
                        Text("\(fix.title): \(fix.symptom)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Status: \(fix.state)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let recomp = row.recomp {
                        Text("\(recomp.title): \(recomp.summary)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let version = recomp.version {
                            Text("Installer: \(version)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private func artURL(_ appID: Int) -> String? {
        guard appID > 0 else { return nil }
        return "https://shared.steamstatic.com/store_item_assets/steam/apps/\(appID)/header.jpg"
    }
}

/// Small native card for a game's OnlineFix status and actions. This replaces the
/// old OnlineFix sub-tab while keeping its actions reachable from the Library.
private struct OnlineFixLibraryCard: View {
    let appID: Int
    let name: String
    @State private var status: OnlineFixStoreStatus?
    @State private var busy = false
    @State private var progress: Double?
    @State private var message = ""
    @State private var messageTone: StatusTone = .neutral

    var body: some View {
        GlassCard(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("OnlineFix", systemImage: "bolt.horizontal.circle.fill")
                        .font(.headline)
                    Spacer(minLength: 8)
                    if let status {
                        StorePill(text: status.fixInstalled ? "Installed" : "Not installed",
                                  symbol: status.fixInstalled ? "checkmark" : "minus",
                                  tint: status.fixInstalled ? .green : .secondary)
                    }
                }
                Text(statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(status?.fixInstalled == true ? "Reinstall OnlineFix" : "Install OnlineFix") {
                        install()
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!(status?.gameInstalled ?? false) || busy)
                    .help(status?.gameInstalled == true
                          ? "Download and install OnlineFix for this game"
                          : "OnlineFix needs the game's folder in Steam; install the game in Steam first")
                    Button("Uninstall", systemImage: "trash", role: .destructive) {
                        uninstall()
                    }
                    .buttonStyle(.glass)
                    .disabled(status?.fixInstalled != true || busy)
                    if busy { ProgressView().controlSize(.small) }
                    Spacer(minLength: 8)
                }
                if let progress {
                    HStack(spacing: 8) {
                        ProgressView(value: min(max(progress, 0), 1))
                            .progressViewStyle(.linear)
                        Text("\(Int((min(max(progress, 0), 1) * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("OnlineFix progress \(Int((min(max(progress, 0), 1) * 100).rounded())) percent")
                }
                if !message.isEmpty {
                    StoreStatusLine(text: message, tone: messageTone, isBusy: busy)
                }
                Text("Install downloads the game's fix for a Windows build. On a native Mac "
                     + "build it detects the game's Photon app id and patches it in place, with "
                     + "no DLL conversion; a Mac build that cannot be patched offers the Windows "
                     + "version switch. The game is not launched automatically; start it from "
                     + "Steam when ready. Uninstall restores the files the fix replaced and "
                     + "removes its AppID 480 routing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .task(id: appID) { await refresh() }
    }

    private var statusText: String {
        if let status {
            if !status.gameInstalled {
                return "theres no folder right now, install the game first, then we can add the fix"
            }
            return status.fixInstalled ? "OnlineFix is installed." : "OnlineFix is not installed yet."
        }
        return "Checking OnlineFix…"
    }

    private func refresh() async {
        status = await OnlineFixEmbed.storeStatus(appID: appID)
    }

    private func install(confirmed: Bool = false) {
        guard !busy else { return }
        busy = true
        progress = 0
        message = "Starting…"
        messageTone = .neutral
        Task {
            let outcome = await OnlineFixEmbed.storeInstall(
                appID: appID, name: name, confirmed: confirmed,
                progress: { line in
                    Task { @MainActor in message = line }
                },
                fraction: { value in
                    Task { @MainActor in progress = value }
                })
            if let confirmation = outcome.confirmation {
                await MainActor.run {
                    busy = false
                    progress = nil
                    if confirm("OnlineFix may not work for \(name)", confirmation,
                               confirmTitle: "Install anyway") {
                        install(confirmed: true)
                    } else {
                        message = "OnlineFix install cancelled."
                        messageTone = .neutral
                    }
                }
                await refresh()
                return
            }
            await MainActor.run {
                busy = false
                if let error = outcome.error {
                    progress = nil
                    message = error
                    messageTone = .bad
                } else {
                    progress = outcome.installed ? 1 : nil
                    message = outcome.message ?? "OnlineFix installed."
                    messageTone = .ok
                }
            }
            await refresh()
        }
    }

    private func uninstall() {
        guard !busy else { return }
        busy = true
        progress = nil
        message = "Removing OnlineFix…"
        messageTone = .neutral
        Task {
            let outcome = await OnlineFixEmbed.storeUninstall(appID: appID)
            await MainActor.run {
                busy = false
                if let error = outcome.error {
                    message = error
                    messageTone = .bad
                } else {
                    message = outcome.message ?? "OnlineFix removed."
                    messageTone = .ok
                }
            }
            await refresh()
        }
    }
}
