// Store page: the Steam storefront (Trending, search, game details) with games added
// through the Lua source selected in Settings (LuaTools or Hubcap). The add flow and
// the game's tools (OnlineFix, LuaTools fixes, MacGameFix, open-in-library/remove) live on the
// game's detail page, mirroring the Steam store card's normal behavior.
import AppKit
import Combine
import GlassUI
import OnlineFixApp
import SwiftUI

@MainActor
final class StoreModel: ObservableObject {
    enum BrowseMode {
        case trending
        case results
    }

    struct Selection: Equatable {
        let appID: Int
        var name: String
        var artURL: String?
    }

    struct OnlineProbe: Equatable {
        let state: String
        let available: Bool
        let gdk: Bool
        let folder: String?
        let message: String?
    }

    // MARK: Dependencies

    let store: ConfigStore
    private let onConfigChanged: @MainActor () -> Void
    private let gamesClient = LuaToolsGamesClient.shared
    private let storefront = SteamStorefrontClient.shared
    private let steamOwned: (Int) async -> Bool?
    private lazy var hubcapInstaller = HubcapStoreInstaller(store: store, steamOwned: steamOwned)
    private let fixes = HubcapStoreFixes()
    private var subscriptions: Set<AnyCancellable> = []

    // MARK: Browse

    @Published private(set) var provider = LuaProvider.current
    @Published var showingImport = false
    @Published var showingWelcome = false
    @Published var query = ""
    @Published private(set) var mode: BrowseMode = .trending
    @Published private(set) var sections: [TrendingSection] = []
    @Published private(set) var selectedList: TrendingList = .topSellers
    @Published private(set) var trendingLoading = false
    @Published private(set) var trendingError: String?
    @Published private(set) var updatedAt: Date?
    @Published private(set) var loadingMore = false
    @Published private(set) var results: [StoreSearchResult] = []
    @Published private(set) var searchLoading = false
    @Published private(set) var searchError: String?
    @Published private(set) var searchTerm = ""
    @Published private(set) var configuredApps: Set<Int> = []
    @Published private(set) var usageText = "LuaTools"
    @Published private(set) var usageRemaining: Int?
    @Published private(set) var usageIsWarning = false

    // MARK: Detail

    @Published private(set) var selected: Selection?
    @Published private(set) var detail: StoreAppDetails?
    @Published private(set) var detailLoading = false
    @Published private(set) var detailError: String?
    @Published private(set) var detailTags: [String] = []
    /// Steam itself already provides this app (owned or through Steam Families).
    @Published private(set) var detailSteamOwned = false

    // MARK: Add

    @Published private(set) var addingAppID: Int?
    @Published private(set) var addStatus = ""
    @Published private(set) var addStatusTone: StatusTone = .neutral

    // MARK: OnlineFix

    @Published private(set) var onlineStatus: OnlineFixStoreStatus?
    @Published private(set) var onlineProbe: OnlineProbe?
    @Published private(set) var onlineChecking = false
    @Published private(set) var onlineBusy = false
    @Published private(set) var onlineProgress: Double?
    @Published private(set) var onlineMessage = ""
    @Published private(set) var onlineTone: StatusTone = .neutral

    // MARK: LuaTools fixes

    @Published private(set) var luaFixes: [StoreLuaFix] = []
    @Published private(set) var luaState = ""
    @Published private(set) var luaStateTone: StatusTone = .neutral
    @Published private(set) var luaMessage = ""
    @Published private(set) var luaMessageTone: StatusTone = .neutral
    @Published private(set) var luaBusy = false
    @Published private(set) var luaGameInstalled = false
    @Published private(set) var luaManifestInstalled = false
    @Published private(set) var luaNativeMac = false
    private var luaFixesLoadedFor: Int?
    private var luaFixesLoadingFor: Int?

    // MARK: Remove / library

    @Published private(set) var removing = false
    @Published private(set) var removeMessage = ""
    @Published private(set) var removeTone: StatusTone = .neutral
    @Published private(set) var openingLibrary = false
    @Published private(set) var libraryOpenMessage = ""
    @Published private(set) var libraryOpenTone: StatusTone = .neutral

    // MARK: Tasks

    private var searchTask: Task<Void, Never>?
    private var trendingTask: Task<Void, Never>?
    private var moreTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?
    private var tagsTask: Task<Void, Never>?
    private var ownershipTask: Task<Void, Never>?
    private var toolsTask: Task<Void, Never>?
    private var usageTask: Task<Void, Never>?
    private var usageFetchedAt: Date?
    private static let usageTTL: TimeInterval = 60
    private var searchGeneration = 0
    private var toolsGeneration = 0
    private var onlineProbes: [Int: OnlineProbe] = [:]
    private var hasAppeared = false

    init(store: ConfigStore, onConfigChanged: @escaping @MainActor () -> Void,
         steamOwned: @escaping (Int) async -> Bool? = { await SteamUICompat.isSubscribed(appID: $0) }) {
        self.store = store
        self.onConfigChanged = onConfigChanged
        self.steamOwned = steamOwned
        store.load()
        configuredApps = Set(store.config.apps)
        NotificationCenter.default.publisher(for: LuaProvider.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.providerDidChange() }
            .store(in: &subscriptions)
    }

    // MARK: Lifecycle

    /// The old viewDidAppear.
    func appear() {
        hasAppeared = true
        store.load()
        refreshConfigured()
        refreshUsage()
        if !Self.welcomeSeen {
            Self.markWelcomeSeen()
            showingWelcome = true
        }
        Task { await StoreCurrencyModel.shared.refreshRates() }
        if sections.isEmpty && !trendingLoading {
            loadTrending(refresh: false)
        }
    }

    /// Re-reads config.yaml after another page (or an add here) changed it.
    func reloadFromStore() {
        store.load()
        refreshConfigured()
    }

    func showImport() { showingImport = true }

    static let welcomeDefaultsKey = "storeWelcomeSeen"

    static var welcomeSeen: Bool {
        isWelcomeSeen(in: .standard)
    }

    static func isWelcomeSeen(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: welcomeDefaultsKey)
    }

    static func markWelcomeSeen(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: welcomeDefaultsKey)
    }

    private func providerDidChange() {
        provider = LuaProvider.current
        refreshUsage(force: true)
    }

    private func refreshConfigured() {
        configuredApps = Set(store.config.apps)
    }

    func isConfigured(_ appID: Int) -> Bool {
        configuredApps.contains(appID)
    }

    // MARK: Trending

    var selectedGames: [TrendingGame] {
        sections.first { $0.list == selectedList }?.games ?? []
    }

    /// Card models are derived once per list update, not inside every rendered
    /// grid body (which would allocate while the user scrolls).
    private var cardItemsCache: (list: TrendingList, generation: Int, items: [StoreCardItem])?
    private var cardItemsGeneration = 0

    func cardItems(for games: [TrendingGame]) -> [StoreCardItem] {
        if let cache = cardItemsCache, cache.list == selectedList,
           cache.generation == cardItemsGeneration,
           cache.items.count == games.count {
            return cache.items
        }
        let items = games.map { StoreCardItem(game: $0) }
        cardItemsCache = (selectedList, cardItemsGeneration, items)
        return items
    }

    func searchCardItems(for results: [StoreSearchResult]) -> [StoreCardItem] {
        results.map { StoreCardItem(result: $0) }
    }

    var selectedHasMore: Bool {
        sections.first { $0.list == selectedList }?.hasMore ?? false
    }

    var updatedLabel: String {
        guard let updatedAt else { return "Not loaded" }
        let seconds = Int(Date().timeIntervalSince(updatedAt))
        if seconds < 60 { return "Updated just now" }
        let minutes = max(1, seconds / 60)
        if minutes < 60 { return "Updated \(minutes)m ago" }
        return "Updated \(updatedAt.formatted(date: .omitted, time: .shortened))"
    }

    func loadTrending(refresh: Bool) {
        if trendingLoading && !refresh { return }
        trendingTask?.cancel()
        trendingLoading = true
        trendingError = nil
        trendingTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.storefront.trending(refresh: refresh)
                guard !Task.isCancelled else { return }
                self.sections = loaded
                self.cardItemsGeneration += 1
                self.updatedAt = Date()
                if !loaded.contains(where: { $0.list == self.selectedList }),
                   let first = loaded.first {
                    self.selectedList = first.list
                }
                self.trendingLoading = false
            } catch is CancellationError {
                // A newer load replaced this one.
            } catch {
                guard !Task.isCancelled else { return }
                self.trendingLoading = false
                self.trendingError = error.localizedDescription
            }
        }
    }

    func refreshTrending() {
        loadTrending(refresh: true)
    }

    func selectList(_ list: TrendingList) {
        selectedList = list
        cardItemsGeneration += 1
    }

    func loadMoreTrending() {
        guard !loadingMore, !trendingLoading,
              let index = sections.firstIndex(where: { $0.list == selectedList }),
              sections[index].hasMore else { return }
        let list = selectedList
        let shown = sections[index].games.count
        loadingMore = true
        moreTask?.cancel()
        moreTask = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await self.storefront.trendingMore(list, after: shown)
                guard !Task.isCancelled else { return }
                if let current = self.sections.firstIndex(where: { $0.list == list }) {
                    var existing = Set(self.sections[current].games.map(\.appID))
                    let fresh = page.games.filter { existing.insert($0.appID).inserted }
                    self.sections[current].games.append(contentsOf: fresh)
                    self.sections[current].hasMore = page.hasMore
                    self.cardItemsGeneration += 1
                }
                self.loadingMore = false
            } catch is CancellationError {
                self.loadingMore = false
            } catch {
                guard !Task.isCancelled else { return }
                self.loadingMore = false
                self.trendingError = error.localizedDescription
            }
        }
    }

    // MARK: Search

    func queryChanged(_ text: String) {
        guard text != query else { return }
        query = text
        scheduleSearch(debounce: true)
    }

    func submitSearch() {
        scheduleSearch(debounce: false)
    }

    func clearSearch() {
        query = ""
        scheduleSearch(debounce: false)
    }

    private func scheduleSearch(debounce: Bool) {
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            searchTerm = ""
            searchError = nil
            searchLoading = false
            mode = .trending
            return
        }
        searchTerm = trimmed
        searchError = nil
        searchLoading = true
        results = []
        mode = .results
        searchTask = Task { [weak self] in
            guard let self else { return }
            if debounce {
                try? await Task.sleep(for: .milliseconds(360))
            }
            guard !Task.isCancelled else { return }
            do {
                let found = try await self.storefront.search(trimmed)
                guard !Task.isCancelled, generation == self.searchGeneration else { return }
                self.results = found
                self.searchLoading = false
            } catch is CancellationError {
                // Replaced by a newer query.
            } catch {
                guard !Task.isCancelled, generation == self.searchGeneration else { return }
                self.results = []
                self.searchLoading = false
                self.searchError = error.localizedDescription
            }
        }
    }

    // MARK: Detail

    func open(appID: Int, fallbackName: String, artURL: String? = nil) {
        cancelDetailWork()
        let shown = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines)
        selected = Selection(appID: appID,
                             name: shown.isEmpty ? "Steam app \(appID)" : shown,
                             artURL: artURL)
        detail = nil
        detailTags = []
        detailError = nil
        detailLoading = true
        detailSteamOwned = false
        addStatus = ""
        addStatusTone = .neutral
        resetToolsState()

        let id = appID
        let name = selected?.name ?? fallbackName
        detailTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.storefront.details(appID: id)
                guard !Task.isCancelled, self.selected?.appID == id else { return }
                self.detail = loaded
                if !loaded.name.isEmpty { self.selected?.name = loaded.name }
                self.detailLoading = false
            } catch is CancellationError {
                // Closed or replaced.
            } catch {
                guard !Task.isCancelled, self.selected?.appID == id else { return }
                self.detailLoading = false
                self.detailError = error.localizedDescription
            }
        }
        tagsTask = Task { [weak self] in
            guard let self else { return }
            guard let tags = try? await self.storefront.tags(appID: id) else { return }
            guard !Task.isCancelled, self.selected?.appID == id else { return }
            self.detailTags = tags
        }
        if !isConfigured(id) {
            ownershipTask = Task { [weak self] in
                guard let self else { return }
                let owned = await self.steamOwned(id) == true
                guard !Task.isCancelled, self.selected?.appID == id else { return }
                self.detailSteamOwned = owned
            }
        }
        refreshTools(appID: id, name: name)
    }

    func goBack() {
        guard addingAppID == nil, !onlineBusy else { return }
        cancelDetailWork()
        toolsGeneration += 1
        selected = nil
        detail = nil
        detailTags = []
        detailError = nil
        detailLoading = false
        detailSteamOwned = false
        onlineChecking = false
        addingAppID = nil
        addStatus = ""
        addStatusTone = .neutral
        libraryOpenMessage = ""
        libraryOpenTone = .neutral
        openingLibrary = false
    }

    func retryDetail() {
        guard let current = selected else { return }
        let art = current.artURL
        open(appID: current.appID, fallbackName: current.name, artURL: art)
    }

    private func cancelDetailWork() {
        detailTask?.cancel()
        detailTask = nil
        tagsTask?.cancel()
        tagsTask = nil
        ownershipTask?.cancel()
        ownershipTask = nil
        toolsTask?.cancel()
        toolsTask = nil
    }

    var detailName: String {
        if let name = detail?.name, !name.isEmpty { return name }
        return selected?.name ?? "Steam app"
    }

    var detailArtURL: String? {
        detail?.headerURL ?? selected?.artURL
    }

    func openSteamPage(appID: Int) {
        guard let url = URL(string: "https://store.steampowered.com/app/\(appID)/") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Open this game's library page in Steam. It never quits or relaunches the
    /// client: it launches Steam if needed and asks the live UI to open the page.
    /// That is all a newly added game needs for first-boot achievements to work.
    func openInLibrary(appID: Int, name: String) {
        guard !openingLibrary else { return }
        openingLibrary = true
        libraryOpenTone = .neutral
        libraryOpenMessage = "Opening \(name) in your Steam library…"
        Task { @MainActor [weak self] in
            guard let self else { return }
            let opened = await SteamRestarter.openLibrary(appID: appID, name: name)
            self.openingLibrary = false
            if opened {
                self.libraryOpenTone = .ok
                self.libraryOpenMessage = "Opened \(name) in your Steam library."
            } else {
                self.libraryOpenTone = .warn
                self.libraryOpenMessage = "Could not open the game's library page. Make sure Steam is installed and try again."
            }
        }
    }

    // MARK: Add flow

    func canAdd(appID: Int) -> Bool {
        !isConfigured(appID) && !detailSteamOwned && addingAppID == nil
    }

    func add(appID: Int, name: String) {
        guard addingAppID == nil else { return }
        guard !isConfigured(appID), !detailSteamOwned else { return }
        let chosen = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "App \(appID)" : name
        let chosenProvider = provider
        addingAppID = appID
        addStatusTone = .neutral
        addStatus = "Checking whether Steam already has \(chosen)…"

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                if await self.steamOwned(appID) == true {
                    if self.selected == nil || self.selected?.appID == appID {
                        self.detailSteamOwned = true
                    }
                    self.addingAppID = nil
                    self.addStatus = HubcapStoreInstaller.alreadyInSteamMessage
                    self.addStatusTone = .warn
                    return
                }
                if chosenProvider == .luaTools, self.usageRemaining == 0 {
                    self.addingAppID = nil
                    self.addStatus = ""
                    self.addStatusTone = .neutral
                    presentAlert("LuaTools daily limit reached",
                                      "LuaTools has no downloads left today. Wait for the reset or switch the Lua source to Hubcap in Settings.",
                                      style: .warning)
                    return
                }
                self.addStatus = "Checking \(chosenProvider.title) sources for \(chosen)…"
                let title: String
                switch chosenProvider {
                case .luaTools:
                    let sources = try await self.gamesClient.sources(appID: appID)
                    guard let source = self.chooseSource(sources, for: chosen) else {
                        self.addingAppID = nil
                        self.addStatus = "Add cancelled."
                        self.addStatusTone = .neutral
                        return
                    }
                    if !(await LuaToolsAuth.shared.isSignedIn()) {
                        self.addStatus = "Complete Discord sign-in in your browser…"
                        _ = try await LuaToolsAuth.shared.signIn()
                        NSApp.activate()
                    }
                    self.addStatus = "Downloading Lua + manifests for \(chosen)…"
                    let data = try await self.gamesClient.downloadManifest(
                        appID: appID, source: source, gameName: chosen)
                    self.addStatus = "Installing Lua + manifests for \(chosen)…"
                    let result = try LuaToolsManifestInstaller.installManifest(
                        data: data, appID: appID, store: self.store)
                    title = result.title
                case .hubcap:
                    self.addStatus = "Downloading Lua + manifests for \(chosen) from Hubcap…"
                    try await self.hubcapInstaller.install(appID: appID, name: chosen)
                    self.store.load()
                    title = chosen
                }

                self.onConfigChanged()
                // With Steam closed, the config write alone adds the game: the
                // live refresh only exists to tell a running client about it.
                // If Steam is running, refresh stays best-effort.
                if SteamRestarter.steamIsRunning() {
                    try? await SteamLibraryActivation.refresh(appID: appID)
                }
                self.store.load()
                self.refreshConfigured()
                self.refreshUsage(force: true)
                self.addingAppID = nil
                self.addStatus = "Added \(title)"
                self.addStatusTone = .ok
                let displayName = self.detail?.name ?? chosen
                if self.selected?.appID == appID {
                    await self.refreshOnlineAndProbe(appID: appID, name: displayName)
                    self.refreshLuaFixes(appID: appID)
                }
            } catch {
                self.addingAppID = nil
                self.addStatus = error.localizedDescription
                self.addStatusTone = .bad
                presentAlert("Couldn’t add \(chosen)", error.localizedDescription,
                             style: .warning)
            }
        }
    }

    private func chooseSource(_ sources: [String], for name: String) -> String? {
        guard let first = sources.first else { return nil }
        guard sources.count > 1 else { return first }
        let alert = NSAlert()
        alert.messageText = "Choose a LuaTools source"
        alert.informativeText = "Both sources have manifests for \(name)."
        alert.alertStyle = .informational
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26),
                                  pullsDown: false)
        popup.addItems(withTitles: sources)
        alert.accessoryView = popup
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return popup.titleOfSelectedItem ?? first
    }

    // MARK: OnlineFix

    private func resetToolsState() {
        onlineStatus = nil
        onlineProbe = nil
        onlineChecking = false
        onlineBusy = false
        onlineProgress = nil
        onlineMessage = ""
        onlineTone = .neutral
        libraryOpenMessage = ""
        libraryOpenTone = .neutral
        openingLibrary = false
        luaFixes = []
        luaState = "Loading LuaTools fixes…"
        luaStateTone = .neutral
        luaMessage = ""
        luaMessageTone = .neutral
        luaBusy = false
        luaGameInstalled = false
        luaManifestInstalled = false
        luaNativeMac = false
        luaFixesLoadedFor = nil
        luaFixesLoadingFor = nil
        removeMessage = ""
        removeTone = .neutral
        removing = false
    }

    private func refreshTools(appID: Int, name: String) {
        toolsGeneration += 1
        let generation = toolsGeneration
        onlineChecking = onlineProbes[appID] == nil
        if let cached = onlineProbes[appID] { onlineProbe = cached }
        toolsTask?.cancel()
        toolsTask = Task { [weak self] in
            guard let self else { return }
            let status = await OnlineFixEmbed.storeStatus(appID: appID)
            guard !Task.isCancelled, generation == self.toolsGeneration,
                  self.selected?.appID == appID else { return }
            self.applyOnlineStatus(status)
            let probe = await self.probeOnlineFix(appID: appID, name: name, force: false)
            guard !Task.isCancelled, generation == self.toolsGeneration,
                  self.selected?.appID == appID else { return }
            self.onlineProbe = probe
            self.onlineChecking = false
        }
        refreshLuaFixes(appID: appID)
    }

    private func probeOnlineFix(appID: Int, name: String, force: Bool) async -> OnlineProbe {
        if !force, let cached = onlineProbes[appID] { return cached }
        let result = await OnlineFixEmbed.probeFix(name: name)
        let probe = OnlineProbe(state: result.state, available: result.available,
                                gdk: result.gdk, folder: result.folder,
                                message: result.message)
        if result.state != "error" { onlineProbes[appID] = probe }
        return probe
    }

    private func applyOnlineStatus(_ status: OnlineFixStoreStatus) {
        onlineStatus = status
    }

    private func refreshOnlineAndProbe(appID: Int, name: String) async {
        let status = await OnlineFixEmbed.storeStatus(appID: appID)
        let probe: OnlineProbe
        if let cached = onlineProbes[appID] {
            probe = cached
        } else {
            probe = await probeOnlineFix(appID: appID, name: name, force: false)
        }
        guard selected?.appID == appID else { return }
        applyOnlineStatus(status)
        onlineProbe = probe
        onlineChecking = false
    }

    var onlineStateText: String {
        guard let status = onlineStatus else {
            return onlineChecking ? "Checking OnlineFix…" : "OnlineFix status isn't available yet."
        }
        if !status.gameInstalled {
            return "theres no folder right now, install the game first, then we can add the fix"
        }
        var text: String
        if status.fixInstalled {
            text = "OnlineFix is installed."
        } else if status.inList {
            text = "In My Games, but its fix is not installed."
        } else {
            text = "Not in My Games yet. Installing adds it."
        }
        if let issue = status.photonIssue {
            text += " " + issue
        }
        let xboxLive = status.gdkRestricted
            || onlineProbe?.gdk == true
            || onlineProbe?.state == "gdk_only"
        if let probe = onlineProbe {
            if probe.state == "error" {
                text += " the game doesnt have a fix on onlinefix.me"
            } else if probe.state == "gdk_only" {
                // The Xbox Live notice below covers this package.
            } else if !probe.available {
                text += probe.message.map { " " + $0 }
                    ?? " No OnlineFix archive was found on online-fix.me for this game."
            } else if probe.gdk || status.gdkRestricted {
                // The Xbox Live notice below covers this package.
            } else {
                text += " OnlineFix is available on online-fix.me for this game."
            }
        }
        if xboxLive {
            text += " " + onlineFixXboxLiveMessage
        }
        return text
    }

    var onlineStateTone: StatusTone {
        guard let status = onlineStatus else { return .neutral }
        if !status.gameInstalled { return .warn }
        if status.fixInstalled && status.photonIssue == nil { return .ok }
        if status.photonIssue != nil { return .warn }
        if onlineProbe?.state == "error" { return .warn }
        if onlineProbe?.gdk == true || onlineProbe?.state == "gdk_only" || status.gdkRestricted {
            return .neutral
        }
        if onlineProbe?.available == false { return .warn }
        return .neutral
    }

    var onlineInstallTitle: String {
        onlineStatus?.fixInstalled == true ? "Reinstall OnlineFix" : "Install OnlineFix"
    }

    var canInstallOnlineFix: Bool {
        guard let status = onlineStatus else { return false }
        guard status.gameInstalled, !onlineBusy else { return false }
        if let probe = onlineProbe, !probe.available, probe.state != "gdk_only" { return false }
        return true
    }

    var canUninstallOnlineFix: Bool {
        onlineStatus?.fixInstalled == true && !onlineBusy
    }

    func installOnlineFix(appID: Int, name: String, confirmed: Bool = false) {
        guard !onlineBusy else { return }
        onlineBusy = true
        onlineProgress = 0
        onlineTone = .neutral
        onlineMessage = "Starting…"
        Task { @MainActor [weak self] in
            let outcome = await OnlineFixEmbed.storeInstall(
                appID: appID, name: name, confirmed: confirmed,
                progress: { [weak self] text in
                    Task { @MainActor in
                        guard let self, self.selected?.appID == appID else { return }
                        self.onlineMessage = text
                    }
                },
                fraction: { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.selected?.appID == appID else { return }
                        self.onlineProgress = value
                    }
                })
            guard let self else { return }
            self.onlineBusy = false
            if let confirmation = outcome.confirmation {
                self.onlineProgress = nil
                guard self.selected?.appID == appID else { return }
                if confirm("OnlineFix may not work for \(name)", confirmation,
                           confirmTitle: "Install anyway") {
                    self.installOnlineFix(appID: appID, name: name, confirmed: true)
                } else {
                    self.onlineTone = .neutral
                    self.onlineMessage = "OnlineFix install cancelled."
                    await self.refreshOnlineAndProbe(appID: appID, name: name)
                }
                return
            }
            self.onlineProgress = (outcome.error == nil && outcome.installed) ? 1 : nil
            guard self.selected?.appID == appID else { return }
            self.onlineTone = outcome.error == nil ? .ok : .bad
            self.onlineMessage = outcome.message ?? outcome.error
                ?? (outcome.installed ? "OnlineFix installed." : "")
            self.onConfigChanged()
            self.store.load()
            self.refreshConfigured()
            await self.refreshOnlineAndProbe(appID: appID, name: name)
        }
    }

    func uninstallOnlineFix(appID: Int, name: String) {
        guard !onlineBusy else { return }
        onlineBusy = true
        onlineProgress = nil
        onlineTone = .neutral
        onlineMessage = "Removing OnlineFix…"
        Task { @MainActor [weak self] in
            let outcome = await OnlineFixEmbed.storeUninstall(appID: appID)
            guard let self else { return }
            self.onlineBusy = false
            guard self.selected?.appID == appID else { return }
            self.onlineTone = outcome.error == nil ? .ok : .bad
            self.onlineMessage = outcome.message ?? outcome.error ?? ""
            self.onConfigChanged()
            self.store.load()
            self.refreshConfigured()
            await self.refreshOnlineAndProbe(appID: appID, name: name)
        }
    }

    // MARK: LuaTools fixes

    func refreshLuaFixes(appID: Int) {
        guard !luaBusy else { return }
        luaState = "Loading LuaTools fixes…"
        luaStateTone = .neutral
        luaMessage = ""
        luaMessageTone = .neutral
        luaFixes = []
        luaFixesLoadedFor = nil
        luaFixesLoadingFor = appID
        Task { @MainActor [weak self] in
            guard let self else { return }
            let reply = await self.fixes.list(appID: appID)
            guard self.selected?.appID == appID else { return }
            self.luaFixesLoadingFor = nil
            self.luaFixesLoadedFor = appID
            self.renderLua(reply)
        }
    }

    private func renderLua(_ reply: [String: Any]) {
        luaFixes = []
        if let error = reply["error"] as? String {
            luaStateTone = .bad
            luaState = error
            return
        }
        luaNativeMac = reply["nativeMac"] as? Bool ?? false
        luaGameInstalled = reply["gameInstalled"] as? Bool ?? false
        luaManifestInstalled = reply["manifestInstalled"] as? Bool ?? false
        if luaNativeMac {
            luaStateTone = .neutral
            luaState = "No LuaTools fixes: Steam has a native macOS build of this game, "
                + "so LuaTools' Windows fixes do not apply."
            return
        }
        let raw = reply["fixes"] as? [[String: Any]] ?? []
        luaStateTone = .neutral
        if raw.isEmpty {
            luaState = "No LuaTools fixes for this game."
            return
        }
        luaState = luaGameInstalled
            ? "\(raw.count) available"
            : "\(raw.count) available — install the game in Steam first"
        luaStateTone = luaGameInstalled ? .neutral : .warn
        luaFixes = raw.enumerated().map { StoreLuaFix($0.element, index: $0.offset) }
    }

    func installLuaManifest(_ fix: StoreLuaFix) {
        performLua("fix-manifest", fixID: fix.actionID)
    }

    func installLuaFix(_ fix: StoreLuaFix) {
        performLua("fix-install", fixID: fix.actionID)
    }

    func uninstallLuaFix(_ fix: StoreLuaFix) {
        performLua("fix-undo", fixID: fix.actionID)
    }

    private func performLua(_ action: String, fixID: String) {
        guard !luaBusy, let appID = selected?.appID else { return }
        luaBusy = true
        luaMessageTone = .neutral
        luaMessage = "Working…"
        Task { @MainActor [weak self] in
            guard let self else { return }
            let reply = await self.fixes.perform(action, appID: appID, fixID: fixID)
            guard self.selected?.appID == appID else { return }
            self.luaBusy = false
            if let error = reply["error"] as? String {
                self.luaMessageTone = .bad
                self.luaMessage = error
                return
            }
            self.renderLua(reply)
            self.luaMessageTone = .ok
            self.luaMessage = reply["message"] as? String ?? ""
            self.onConfigChanged()
            self.store.load()
            self.refreshConfigured()
        }
    }

    // MARK: Remove / library

    func removeFromLibrary(appID: Int, name: String) {
        guard !removing else { return }
        guard confirm("Remove \(name) from the library?",
                      "This removes the game from the macSteam configuration. "
                          + "Steam drops it from the library the next time it refreshes.",
                      confirmTitle: "Remove") else { return }
        removing = true
        removeTone = .neutral
        removeMessage = "Removing…"
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try self.store.removeApps([appID])
                try? FileManager.default.removeItem(
                    at: Paths.configDir.appendingPathComponent("hubcap-lua")
                        .appendingPathComponent("\(appID).lua"))
                self.onConfigChanged()
                self.store.load()
                self.refreshConfigured()
                self.removeTone = .ok
                self.removeMessage = "Removed \(name)."
            } catch {
                self.removeTone = .bad
                self.removeMessage = error.localizedDescription
            }
            self.removing = false
        }
    }

    // MARK: Usage / source

    private func refreshUsage(force: Bool = false) {
        if provider == .hubcap {
            usageTask?.cancel()
            usageRemaining = nil
            usageText = "Source: Hubcap"
            usageIsWarning = false
            return
        }
        if !force, let fetched = usageFetchedAt,
           Date().timeIntervalSince(fetched) < Self.usageTTL { return }
        usageTask?.cancel()
        usageFetchedAt = Date()
        usageText = "Source: LuaTools"
        usageIsWarning = false
        usageTask = Task { [weak self] in
            guard let self else { return }
            guard await LuaToolsAuth.shared.isSignedIn() else {
                guard !Task.isCancelled else { return }
                self.usageRemaining = nil
                self.usageText = "LuaTools • sign in in Settings"
                return
            }
            guard let usage = await self.gamesClient.usage() else {
                guard !Task.isCancelled else { return }
                self.usageRemaining = nil
                self.usageText = "Source: LuaTools"
                return
            }
            guard !Task.isCancelled else { return }
            self.usageRemaining = usage.remaining
            if usage.remaining > 0 {
                self.usageText = "LuaTools • \(usage.remaining) left today"
                self.usageIsWarning = false
            } else {
                self.usageText = "LuaTools • daily limit reached"
                self.usageIsWarning = true
            }
        }
    }
}

// MARK: - Lua fix model

/// One LuaTools fix as HubcapStoreFixes reports it.
struct StoreLuaFix: Identifiable {
    let id: String
    let title: String
    let description: String
    let includesOnlineFix: Bool
    let drifted: Bool
    let hasManifest: Bool
    let hasFix: Bool
    let applied: Bool
    let actionID: String

    init(_ fix: [String: Any], index: Int) {
        let fixID = fix["id"] as? String ?? ""
        id = fixID.isEmpty ? "#\(index)" : fixID
        actionID = fixID
        title = fix["title"] as? String ?? "Fix"
        description = fix["description"] as? String ?? ""
        includesOnlineFix = fix["onlineFix"] as? Bool == true
        drifted = fix["drifted"] as? Bool ?? false
        hasManifest = fix["hasManifest"] as? Bool ?? false
        hasFix = fix["hasFix"] as? Bool ?? false
        applied = fix["applied"] as? Bool ?? false
    }
}

// MARK: - Page

struct StorePage: View {
    @ObservedObject var model: StoreModel
    @ObservedObject var imports: ImportModel

    var body: some View {
        Group {
            if model.selected != nil {
                StoreDetailView(model: model)
                    .transition(.blurReplace)
            } else {
                StoreBrowseView(model: model)
                    .transition(.blurReplace)
            }
        }
        .animation(.smooth(duration: 0.28), value: model.selected?.appID)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    model.showImport()
                } label: {
                    Label("Import a file…", systemImage: "square.and.arrow.down")
                }
                .help("Import a Lua or unlock file from disk")
            }
        }
        .sheet(isPresented: $model.showingImport) {
            VStack(spacing: 0) {
                HStack {
                    Text("Import from a file")
                        .font(.title3.weight(.semibold))
                    Spacer()
                    Button("Done") { model.showingImport = false }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(16)
                Divider()
                ImportPage(model: imports)
            }
            .frame(width: 760, height: 580)
        }
        .sheet(isPresented: $model.showingWelcome) {
            StoreWelcomeSheet()
        }
        .onAppear { model.appear() }
    }
}

// MARK: - Browse

struct StoreBrowseView: View {
    @ObservedObject var model: StoreModel
    @ObservedObject private var currency = StoreCurrencyModel.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                searchRow
                if model.mode == .trending {
                    trendingContent
                } else {
                    resultsContent
                }
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Store")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("Browse Steam and add games with \(model.provider.title). "
                     + "Prices are shown in \(currency.currency.title).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            StoreCountPill(
                symbol: model.provider == .luaTools
                    ? "gauge.with.dots.needle.33percent" : "shippingbox.fill",
                text: model.usageText.isEmpty ? "Source: \(model.provider.title)" : model.usageText,
                tint: model.usageIsWarning ? .orange : nil)
                .help("The Store adds games with the Lua source selected in Settings. "
                      + "Change the source and currency in Settings.")
        }
    }

    private var searchRow: some View {
        HStack(spacing: 10) {
            GlassSearchField(
                prompt: "Search Steam by game name or App ID",
                text: Binding(get: { model.query }, set: { model.queryChanged($0) }),
                large: true,
                onSubmit: { model.submitSearch() })
                .accessibilityLabel("Search Steam games")
            Button("Search") { model.submitSearch() }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    // MARK: Trending

    private var trendingContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            trendingHeader
            if model.trendingLoading && model.sections.isEmpty {
                StoreLoadingState(text: "Loading Steam charts…")
            } else if let error = model.trendingError, model.sections.isEmpty {
                StoreErrorState(message: error) { model.refreshTrending() }
            } else if model.selectedGames.isEmpty {
                GlassEmptyState(symbol: "chart.bar",
                                title: model.trendingLoading ? "Loading Steam charts…" : "No games in this list",
                                message: model.trendingLoading ? nil : "Try refreshing or another Trending list.")
                    .frame(minHeight: 240)
            } else {
                if let error = model.trendingError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button("Retry") { model.refreshTrending() }.buttonStyle(.link).font(.caption)
                    }
                }
                StoreCardGrid(items: model.cardItems(for: model.selectedGames),
                              configured: model.configuredApps) { item in
                    model.open(appID: item.appID, fallbackName: item.name, artURL: item.artURL)
                }
                loadMoreRow
            }
        }
    }

    private var trendingHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("TRENDING")
                    .font(.caption.weight(.semibold))
                    .tracking(0.7)
                    .foregroundStyle(.secondary)
                if model.trendingLoading {
                    ProgressView().controlSize(.small)
                }
                Spacer(minLength: 8)
                if !model.selectedGames.isEmpty {
                    Text("\(model.selectedGames.count) loaded")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text(model.updatedLabel)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Button {
                    model.refreshTrending()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("Refresh trending games")
                .accessibilityLabel("Refresh trending games")
                .disabled(model.trendingLoading)
            }
            Picker("Trending list", selection: Binding(
                get: { model.selectedList },
                set: { model.selectList($0) })) {
                ForEach(TrendingList.allCases, id: \.self) { list in
                    Text(list.rawValue).tag(list)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 560, alignment: .leading)
        }
    }

    @ViewBuilder
    private var loadMoreRow: some View {
        if model.selectedHasMore || model.loadingMore {
            HStack {
                Spacer()
                if model.loadingMore {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading…").font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    Text("\(model.selectedGames.count) games loaded")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button("Load 150 More", systemImage: "plus.circle") {
                        model.loadMoreTrending()
                    }
                    .buttonStyle(.glassProminent)
                }
                Spacer()
            }
            .padding(.top, 4)
        }
    }

    // MARK: Search results

    private var resultsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Results for “\(model.searchTerm)” · \(model.results.count) loaded")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if model.searchLoading {
                    ProgressView().controlSize(.small)
                }
                Spacer(minLength: 8)
                Button("Clear", systemImage: "xmark") { model.clearSearch() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            if model.searchLoading && model.results.isEmpty {
                StoreLoadingState(text: "Searching Steam…")
            } else if let error = model.searchError {
                StoreErrorState(message: error) { model.submitSearch() }
            } else if model.results.isEmpty {
                GlassEmptyState(symbol: "magnifyingglass",
                                title: "No games found",
                                message: "No Steam games matched “\(model.searchTerm)”. Try another title or its App ID.")
                    .frame(minHeight: 240)
            } else {
                StoreCardGrid(items: model.searchCardItems(for: model.results),
                              configured: model.configuredApps) { item in
                    model.open(appID: item.appID, fallbackName: item.name, artURL: item.artURL)
                }
            }
        }
    }
}

// MARK: - Cards

struct StoreCardItem: Identifiable, Equatable {
    let appID: Int
    let name: String
    let artURL: String?
    let price: StorePrice?
    let rank: Int?
    let metascore: Int?

    var id: Int { appID }

    init(game: TrendingGame) {
        appID = game.appID
        name = game.name
        artURL = game.artURL
        price = game.price
        rank = game.rank
        metascore = nil
    }

    init(result: StoreSearchResult) {
        appID = result.appID
        name = result.name
        artURL = result.artURL
        price = result.price
        rank = nil
        metascore = result.metascore
    }
}

struct StoreCardGrid: View {
    let items: [StoreCardItem]
    let configured: Set<Int>
    let onOpen: (StoreCardItem) -> Void

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 16)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
            ForEach(items, id: \.appID) { item in
                StoreCardView(item: item, isConfigured: configured.contains(item.appID)) {
                    onOpen(item)
                }
                .id(item.appID)
            }
        }
    }
}

struct StoreCardView: View {
    let item: StoreCardItem
    let isConfigured: Bool
    let onOpen: () -> Void
    @ObservedObject private var currency = StoreCurrencyModel.shared

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .topTrailing) {
                    StoreArtImage(urlString: item.artURL, appID: item.appID, targetWidth: 560)
                    if isConfigured {
                        Label("In Library", systemImage: "checkmark")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.62), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
                            .padding(8)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.name)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                    HStack(spacing: 6) {
                        if let price = item.price {
                            StorePricePill(price: price, compact: true)
                        } else if let rank = item.rank {
                            StorePill(text: "#\(rank)", symbol: "chart.bar.fill")
                        }
                        if let score = item.metascore, score > 0 {
                            StorePill(text: "\(score)", symbol: "star.fill", tint: score >= 75 ? .green : .orange)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 22)
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 2)
            }
            .padding(10)
            .glassSurface(cornerRadius: 22)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .help("Shows the Steam store preview for \(item.name)")
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityLabel: String {
        var parts = [item.name]
        if let price = item.price {
            if price.isFree {
                parts.append("Free")
            } else {
                parts.append(currency.format(usdCents: price.finalCents))
                if price.discountPercent > 0 {
                    parts.append("\(price.discountPercent) percent off")
                }
            }
        } else if let rank = item.rank {
            parts.append("Rank \(rank)")
        }
        if let score = item.metascore, score > 0 { parts.append("Metacritic \(score)") }
        if isConfigured { parts.append("In Library") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Shared pieces

/// Small glass capsule for a count or quota.
struct StoreCountPill: View {
    let symbol: String
    let text: String
    var tint: Color? = nil

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .monospacedDigit()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            .fixedSize()
    }
}

/// Status icon + text (+ spinner), toned like the AppKit pages' status labels.
struct StoreStatusLine: View {
    let text: String
    let tone: StatusTone
    var isBusy = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: tone.symbol)
                .foregroundStyle(tone.glassTint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tertiary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(tone == .bad ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .transition(.opacity.combined(with: .scale))
            }
        }
        .font(.callout)
        .animation(.smooth(duration: 0.25), value: text)
        .animation(.smooth(duration: 0.25), value: tone)
        .animation(.smooth(duration: 0.25), value: isBusy)
    }
}

struct StorePill: View {
    let text: String
    var symbol: String? = nil
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.caption2.weight(.semibold))
            }
            Text(text)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background((tint ?? .primary).opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder((tint ?? .primary).opacity(0.18), lineWidth: 0.75))
        .fixedSize()
    }
}

struct StorePricePill: View {
    let price: StorePrice
    var compact = false
    @ObservedObject private var currency = StoreCurrencyModel.shared

    var body: some View {
        if price.isFree {
            StorePill(text: "Free", symbol: "gift.fill", tint: .green)
        } else {
            HStack(spacing: compact ? 4 : 6) {
                if let initial = price.initialCents, price.discountPercent > 0,
                   initial > price.finalCents {
                    Text(currency.format(usdCents: initial))
                        .font(compact ? .caption2 : .callout)
                        .strikethrough()
                        .foregroundStyle(.secondary)
                }
                StorePill(text: currency.format(usdCents: price.finalCents),
                          tint: price.discountPercent > 0 ? .green : nil)
                if price.discountPercent > 0 {
                    StorePill(text: "−\(price.discountPercent)%", tint: .green)
                }
            }
            .fixedSize()
        }
    }
}

/// Steam artwork (header art, capsule art or a screenshot) loaded through the
/// shared Steam image cache, with a placeholder until it arrives.
struct StoreArtImage: View {
    let urlString: String?
    var appID: Int? = nil
    var targetWidth: CGFloat = 520
    var aspectRatio: CGFloat = 460.0 / 215.0
    var cornerRadius: CGFloat = 14
    var placeholderSymbol: String = "gamecontroller"

    @State private var image: NSImage?
    @State private var loadedKey: String?

    var body: some View {
        let shown = image ?? cachedImage
        ZStack {
            Rectangle().fill(.primary.opacity(0.07))
            if let shown {
                Image(nsImage: shown)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Image(systemName: placeholderSymbol)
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
        .accessibilityHidden(true)
        .task(id: urlString) { await load() }
    }

    private var cachedImage: NSImage? {
        guard let key = urlString, !key.isEmpty else { return nil }
        return StoreArtLoader.cachedImage(for: key, targetWidth: targetWidth)
    }

    private func load() async {
        let key = urlString
        if loadedKey == key, image != nil { return }
        if loadedKey != key { image = nil }
        loadedKey = key
        guard let key, !key.isEmpty else { return }
        if let cached = StoreArtLoader.cachedImage(for: key, targetWidth: targetWidth) {
            image = cached
            return
        }

        // Try the URL the caller already has first. For most cards it is final,
        // so a scroll costs one cache lookup instead of an extra metadata hop.
        // Only a missing legacy `/header.jpg` falls through to hashed art.
        var data = await SteamStoreClient.shared.imageData(for: key)
        if data == nil, let appID, appID > 0 {
            if let cached = await SteamStoreClient.shared.cachedHeaderURL(for: appID) {
                if cached != key {
                    data = await SteamStoreClient.shared.imageData(for: cached)
                }
                if data == nil,
                   let refreshed = await SteamStoreClient.shared.refreshHeaderURL(for: appID) {
                    data = await SteamStoreClient.shared.imageData(for: refreshed)
                }
            } else if let resolved = await SteamStoreClient.shared.resolvedHeaderURL(
                for: appID, fallback: nil),
                resolved != key {
                data = await SteamStoreClient.shared.imageData(for: resolved)
            }
        }
        guard !Task.isCancelled, loadedKey == key, let data else { return }
        let decoded = await StoreArtLoader.decodeAsync(data, targetWidth: targetWidth, cacheKey: key)
        guard !Task.isCancelled, loadedKey == key else { return }
        image = decoded
    }
}

struct StoreLoadingState: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .glassSurface(cornerRadius: 26)
    }
}

struct StoreErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.orange)
            Text("Couldn’t load the Steam store")
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true)
            Button("Retry", systemImage: "arrow.clockwise") { retry() }
                .buttonStyle(.glassProminent)
        }
        .padding(28)
        .frame(maxWidth: .infinity, minHeight: 240)
        .glassSurface(cornerRadius: 26)
    }
}
