// Games page: the games macSteam unlocks (config.yaml `apps`), presented with the
// same Store-style glass header, search field, lazy grid and pills. The old
// OnlineFix/Fixes sub-tabs are intentionally gone: Library is the only Games view.
import AppKit
import GlassUI
import OnlineFixApp
import SwiftUI

/// Which game view is showing. Library is the only Games view now; keeping the
/// type lets existing hand-offs and menu actions land on the Library page.
enum GamesTab: String, CaseIterable, Identifiable {
    case library

    var id: Self { self }

    var title: String { "Library" }
}

@MainActor
final class GamesModel: ObservableObject {
    let store: ConfigStore
    @Published var tab: GamesTab = .library
    private var asked: GamesTab?

    init(store: ConfigStore) {
        self.store = store
    }

    func show(_ tab: GamesTab) {
        asked = tab
        self.tab = tab
    }

    func appearing() {
        tab = asked ?? .library
        asked = nil
    }
}

struct GamesPage: View {
    @ObservedObject var model: GamesModel
    @ObservedObject var apps: AppsModel
    @ObservedObject private var storeFix = StoreMacGameFixModel.shared

    @State private var selectedAppID: Int?
    @State private var viewer: StoreViewerItem?
    @FocusState private var gridFocused: Bool

    private var appID: Int { selectedAppID ?? 0 }

    var body: some View {
        Group {
            if let appID = selectedAppID, apps.games.contains(where: { $0.appID == appID }) {
                libraryDetail(appID: appID)
            } else {
                libraryBrowse
            }
        }
        .animation(.smooth(duration: 0.25), value: selectedAppID)
        .background { AppsResponderBridge(responder: apps.commandResponder) }
        .onAppear { apps.reloadFromStore() }
        .onChange(of: apps.games) { _, games in
            if let selectedAppID, !games.contains(where: { $0.appID == selectedAppID }) {
                self.selectedAppID = nil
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
                searchRow
                if apps.games.isEmpty {
                    GlassEmptyState(symbol: "square.stack.3d.up", title: "No games yet",
                                    message: "Add games from the Store or import a game to build your library.")
                        .frame(minHeight: 260)
                } else if apps.filteredGames.isEmpty {
                    GlassEmptyState(symbol: "magnifyingglass", title: "No matching games",
                                    message: "Try another name or App ID.")
                        .frame(minHeight: 220)
                } else {
                    libraryGrid
                }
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
            apps.removeSelection()
            return .handled
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            apps.moveSelection(by: press.key == .upArrow ? -1 : 1,
                               extend: press.modifiers.contains(.shift))
            return .handled
        }
        .onKeyPress(.escape) {
            apps.clearSelection()
            return .handled
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Games")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("Your macSteam library. Manage games, inspect details, and open them in Steam.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            StoreCountPill(
                symbol: "square.grid.2x2.fill",
                text: "\(apps.games.count) \(apps.games.count == 1 ? "game" : "games")")
                .help("Games unlocked by macSteam")
        }
    }

    private var searchRow: some View {
        GlassSearchField(
            prompt: "Search your library by name or App ID",
            text: Binding(get: { apps.searchQuery }, set: { apps.updateSearch($0) }),
            large: true,
            onSubmit: {})
            .accessibilityLabel("Search your game library")
    }

    private var libraryGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 16)],
                  alignment: .leading, spacing: 16) {
            ForEach(apps.filteredGames) { game in
                libraryCard(game)
                    .id(game.appID)
            }
        }
    }

    private func libraryCard(_ game: AppsModel.Game) -> some View {
        let name = apps.displayName(for: game.appID)
        let art = apps.image(for: game.appID)
        let dlcCount = game.dlc.count
        return Button {
            selectedAppID = game.appID
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .topTrailing) {
                    LibraryArtImage(image: art)
                    if dlcCount > 0 {
                        StorePill(text: dlcCount == 1 ? "1 DLC" : "\(dlcCount) DLC",
                                  symbol: "square.stack.3d.up.fill")
                            .padding(8)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(name)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                    HStack(spacing: 6) {
                        StorePill(text: "App \(game.appID)", symbol: "number")
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 22)
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 2)
            }
            .padding(10)
            .glassSurface(cornerRadius: 22,
                          tint: apps.isSelected(game.appID) ? Color.accentColor.opacity(0.22) : nil)
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(apps.isSelected(game.appID) ? 0.55 : 0),
                                  lineWidth: 1.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), App \(game.appID)\(dlcCount > 0 ? ", \(dlcCount) DLC" : "")")
        .help("Open \(name) details")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(apps.isSelected(game.appID) ? .isSelected : [])
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            apps.click(game.appID, modifiers: NSEvent.modifierFlags)
            apps.openProperties(appID: game.appID)
        })
        .simultaneousGesture(TapGesture().onEnded {
            apps.click(game.appID, modifiers: NSEvent.modifierFlags)
            gridFocused = true
        })
        .contextMenu {
            Button("Properties…") { apps.openProperties(appID: game.appID) }
            if apps.canOpenOnlineFix(game.appID) {
                Button("OnlineFix…") { apps.openInOnlineFixManager(appID: game.appID) }
            }
            Divider()
            Button(apps.removeTitle(for: [game.appID]), role: .destructive) {
                apps.remove([game.appID])
            }
        }
    }

    // MARK: - Library detail

    private func libraryDetail(appID: Int) -> some View {
        let name = apps.displayName(for: appID)
        let art = apps.image(for: appID)
        let game = apps.games.first { $0.appID == appID }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                detailTopBar
                detailCard(appID: appID, name: name, art: art, game: game)
                if let game, !game.dlc.isEmpty {
                    dlcCard(game)
                }
                actionCard(appID: appID, name: name, game: game)
                onlineFixCard(appID: appID, name: name)
                macGameFixCard(appID: appID)
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .onExitCommand { selectedAppID = nil }
        .task(id: appID) {
            guard appID > 0 else { return }
            await storeFix.look(appID: appID)
        }
    }

    private var detailTopBar: some View {
        HStack(spacing: 10) {
            Button {
                selectedAppID = nil
            } label: {
                Label("Back to Library", systemImage: "chevron.left")
            }
            .buttonStyle(.glass)
            .keyboardShortcut(.cancelAction)
            Spacer(minLength: 10)
            StoreCountPill(symbol: "square.grid.2x2.fill", text: "Library")
        }
    }

    private func detailCard(appID: Int, name: String, art: NSImage?, game: AppsModel.Game?) -> some View {
        GlassCard(cornerRadius: 28) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 18) {
                    Button {
                        if let url = artURL(appID), !url.isEmpty {
                            viewer = StoreViewerItem(urlString: url, title: name)
                        }
                    } label: {
                        LibraryArtImage(image: art, cornerRadius: 12)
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
                            StorePill(text: "In your library", symbol: "checkmark.circle.fill", tint: .green)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(18)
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
                    StoreCountPill(symbol: "square.grid.2x2.fill", text: "Library")
                }
                HStack(spacing: 10) {
                    Button("Open in Library", systemImage: "arrow.up.forward.app") {
                        openInSteamLibrary(appID: appID, name: name)
                    }
                    .buttonStyle(.glass)
                    Button("Properties…", systemImage: "info.circle") {
                        apps.openProperties(appID: appID)
                    }
                    .buttonStyle(.glass)
                    if apps.canOpenOnlineFix(appID) {
                        Button("OnlineFix…", systemImage: "network") {
                            apps.openInOnlineFixManager(appID: appID)
                        }
                        .buttonStyle(.glass)
                    }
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

    @ViewBuilder
    private func onlineFixCard(appID: Int, name: String) -> some View {
        OnlineFixLibraryCard(appID: appID, name: name)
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

/// Header art for the Library grid and detail view, using the same in-memory
/// image cache and background decoding as the Store cards.
private struct LibraryArtImage: View {
    let image: NSImage?
    var cornerRadius: CGFloat = 14
    var aspectRatio: CGFloat = 460.0 / 215.0

    var body: some View {
        ZStack {
            Rectangle().fill(.primary.opacity(0.07))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Image(systemName: "gamecontroller")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(.primary.opacity(0.08)))
        .animation(.smooth(duration: 0.3), value: image != nil)
        .accessibilityHidden(true)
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
                    Button("Open in OnlineFix Manager…") {
                        OnlineFixEmbed.prepareGame(appID: appID, name: name)
                        NotificationCenter.default.post(name: OnlineFixHandoff.notification, object: nil,
                                                        userInfo: [OnlineFixHandoff.appIDKey: appID])
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    .buttonStyle(.glass)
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
