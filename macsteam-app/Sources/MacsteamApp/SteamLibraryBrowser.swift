// Reads the local Steam account's owned library for the Games page. The running,
// signed-in Steam client is asked through the same local UI bridge macSteam uses
// for library pages; no username, profile link or SteamDB request is involved.
// The parsed snapshot is cached so the Games page paints immediately on reopen.
import Foundation

enum SteamLibrarySource: String, Codable, Sendable, Equatable {
    case steamDB
    case steamClient

    var title: String {
        switch self {
        case .steamDB: "SteamDB"
        case .steamClient: "Steam client"
        }
    }
}

struct SteamLibraryGame: Identifiable, Equatable, Codable, Sendable {
    let appID: Int
    let name: String
    let isFamilyShared: Bool

    var id: Int { appID }

    init(appID: Int, name: String, isFamilyShared: Bool = false) {
        self.appID = appID
        self.name = name
        self.isFamilyShared = isFamilyShared
    }

    var headerURL: String { Self.headerURL(for: appID) }

    static func headerURL(for appID: Int) -> String {
        "https://shared.steamstatic.com/store_item_assets/steam/apps/\(appID)/header.jpg"
    }
}

struct SteamLibrarySnapshot: Equatable, Codable, Sendable {
    let username: String
    let displayName: String
    let games: [SteamLibraryGame]
    let fetchedAt: Date
    let source: SteamLibrarySource
}

struct SteamLocalLibraryAccount: Equatable, Sendable {
    let accountName: String
    let personaName: String
    let steamID64: String
    let games: [SteamLibraryGame]
}

enum SteamLocalLibraryParser {
    /// Parses the compact JSON the running Steam client returns:
    /// `{ accountName, personaName, steamID64, games: [[appid, name, borrowed]] }`.
    static func parse(_ text: String) -> SteamLocalLibraryAccount? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let accountName = (root["accountName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let personaName = (root["personaName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let steamID64 = (root["steamID64"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accountName.isEmpty || !personaName.isEmpty || !steamID64.isEmpty else { return nil }

        var seen = Set<Int>()
        var games: [SteamLibraryGame] = []
        for row in (root["games"] as? [[Any]]) ?? [] {
            guard row.count >= 2,
                  let idNumber = row[0] as? NSNumber else { continue }
            let appID = idNumber.intValue
            let name = (row[1] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard appID > 0, !name.isEmpty, seen.insert(appID).inserted else { continue }
            let borrowed = (row.count >= 3) && ((row[2] as? NSNumber)?.boolValue ?? false)
            games.append(SteamLibraryGame(appID: appID, name: name, isFamilyShared: borrowed))
        }
        games.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return SteamLocalLibraryAccount(accountName: accountName, personaName: personaName,
                                        steamID64: steamID64, games: games)
    }
}

enum SteamLibraryError: LocalizedError, Equatable {
    case steamUnavailable
    case invalidLocalResponse

    var errorDescription: String? {
        switch self {
        case .steamUnavailable:
            "Steam isn’t running or isn’t signed in. Open Steam and sign in, then refresh your library."
        case .invalidLocalResponse:
            "Steam didn’t return a readable game list. Make sure Steam is signed in, then try again."
        }
    }
}

@MainActor
final class SteamLibraryClient {
    static let shared = SteamLibraryClient()

    typealias LocalLoader = @MainActor () async -> String?

    private let localLoader: LocalLoader
    private let cacheURL: URL

    init(localLoader: @escaping LocalLoader = { await SteamUICompat.steamLibrarySnapshot() },
         cacheURL: URL = Paths.configDir.appendingPathComponent("steam-library.json")) {
        self.localLoader = localLoader
        self.cacheURL = cacheURL
    }

    /// Reads the library of the Steam client currently signed in on this Mac.
    func load() async throws -> SteamLibrarySnapshot {
        guard let text = await localLoader(), !text.isEmpty else {
            throw SteamLibraryError.steamUnavailable
        }
        guard let account = SteamLocalLibraryParser.parse(text) else {
            throw SteamLibraryError.invalidLocalResponse
        }
        let fallback = account.steamID64.isEmpty ? "Steam account" : account.steamID64
        let accountName = account.accountName.isEmpty
            ? (account.personaName.isEmpty ? fallback : account.personaName)
            : account.accountName
        let snapshot = SteamLibrarySnapshot(
            username: accountName,
            displayName: account.personaName.isEmpty ? accountName : account.personaName,
            games: account.games,
            fetchedAt: Date(),
            source: .steamClient)
        save(snapshot)
        return snapshot
    }

    func cachedSnapshot() -> SteamLibrarySnapshot? {
        guard let data = try? Data(contentsOf: cacheURL),
              let snapshot = try? Self.decoder.decode(SteamLibrarySnapshot.self, from: data) else {
            return nil
        }
        return snapshot
    }

    private func save(_ snapshot: SteamLibrarySnapshot) {
        guard let data = try? Self.encoder.encode(snapshot) else { return }
        let dir = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

@MainActor
final class SteamLibraryModel: ObservableObject {
    let client: SteamLibraryClient
    @Published private(set) var snapshot: SteamLibrarySnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var statusTone: StatusTone = .neutral
    @Published private(set) var errorMessage: String?

    private var task: Task<Void, Never>?
    private var asked = false
    private var loadedFromCache = false
    /// App IDs configured in macSteam. Steam's ownership hooks make these look
    /// owned to Steam's UI, so they need filtering out of Your Games.
    private var configuredAppIDs: Set<Int> = []
    /// Filtered once per snapshot/exclusion change, not on every SwiftUI body pass.
    private var visibleGames: [SteamLibraryGame] = []

    init(client: SteamLibraryClient = .shared) {
        self.client = client
        if let cached = client.cachedSnapshot() {
            snapshot = cached
            loadedFromCache = true
            rebuildVisibleGames()
            setLoadedStatus(cached, cached: true)
        }
    }

    /// `Your Games` is the Steam library: genuinely owned games plus Steam
    /// Families-shared copies. macSteam's ownership hooks spoof configured apps
    /// as owned, so configured non-family entries are filtered out here instead
    /// of showing up as if they were in the Steam library.
    var games: [SteamLibraryGame] { visibleGames }

    nonisolated static func configuredAppIDs(from config: MacsteamConfig) -> Set<Int> {
        Set(config.apps).union(config.appParents.keys)
    }

    func updateConfiguredAppIDs(from config: MacsteamConfig) {
        updateConfiguredAppIDs(Self.configuredAppIDs(from: config))
    }

    private func updateConfiguredAppIDs(_ ids: Set<Int>) {
        guard configuredAppIDs != ids else { return }
        configuredAppIDs = ids
        rebuildVisibleGames()
        if let snapshot, errorMessage == nil, !isLoading {
            setLoadedStatus(snapshot, cached: loadedFromCache)
        }
    }

    private func rebuildVisibleGames() {
        visibleGames = GamesCatalog.libraryGames(snapshot?.games ?? [],
                                                 configuredIDs: configuredAppIDs)
    }

    var loadedUsername: String? { snapshot?.username }
    var displayName: String? { snapshot?.displayName }
    var sourceLabel: String? { snapshot?.source.title }
    var canLoad: Bool { !isLoading }
    /// True when the shown library came only from the saved snapshot.
    var showingCache: Bool { loadedFromCache && snapshot != nil }

    func appearing() {
        guard !asked else { return }
        asked = true
        // Paint the cached list immediately, then refresh from the local Steam
        // client so newly bought games appear without a manual refresh.
        if snapshot == nil || loadedFromCache { load() }
    }

    func load() {
        task?.cancel()
        isLoading = true
        errorMessage = nil
        statusMessage = snapshot == nil ? "Loading your Steam library…" : "Refreshing your Steam library…"
        statusTone = .neutral
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.client.load()
                guard !Task.isCancelled else { return }
                self.snapshot = loaded
                self.loadedFromCache = false
                self.rebuildVisibleGames()
                self.setLoadedStatus(loaded, cached: false)
                self.isLoading = false
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.errorMessage = message
                self.statusMessage = nil
                self.statusTone = .bad
            }
        }
    }

    private func setLoadedStatus(_ loaded: SteamLibrarySnapshot, cached: Bool) {
        let count = games.count
        let noun = count == 1 ? "game" : "games"
        let who = loaded.displayName.isEmpty ? loaded.username : loaded.displayName
        let prefix = cached ? "Cached" : "Loaded"
        statusMessage = "\(prefix) \(count) \(noun) from \(who)'s local Steam library."
        statusTone = .ok
        errorMessage = nil
    }
}

enum GamesCatalog {
    struct Entry: Identifiable, Equatable, Sendable {
        let appID: Int
        let name: String
        let isMacSteam: Bool
        let isFamilyShared: Bool
        var id: Int { appID }
    }

    /// Steam's appStore reports macSteam-configured games as owned because of
    /// macSteam's ownership hooks. Keep genuinely owned games and Steam Families
    /// copies, but drop configured non-family entries from the Steam library.
    static func libraryGames(_ steamGames: [SteamLibraryGame],
                             configuredIDs: Set<Int>) -> [SteamLibraryGame] {
        steamGames.filter { $0.isFamilyShared || !configuredIDs.contains($0.appID) }
    }

    /// Builds the rows for a Games tab. `Your Games` is the Steam library
    /// (owned plus Steam Families-shared copies); `macSteam Games` is macSteam's
    /// configured list. `All` de-duplicates by AppID and prefers the Steam-library
    /// entry for family-shared overlaps. Search matches names or App IDs.
    static func entries(tab: GamesTab,
                        macGames: [(appID: Int, name: String)],
                        steamGames: [SteamLibraryGame],
                        configuredIDs: Set<Int> = [],
                        query: String) -> [Entry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func matches(name: String, appID: Int) -> Bool {
            trimmed.isEmpty || name.lowercased().contains(trimmed) || String(appID).contains(trimmed)
        }
        let configured = configuredIDs.union(macGames.map(\.appID))
        let library = libraryGames(steamGames, configuredIDs: configured)
        let macEntries = macGames.map {
            Entry(appID: $0.appID, name: $0.name, isMacSteam: true, isFamilyShared: false)
        }
        let steamEntries = library.map {
            Entry(appID: $0.appID, name: $0.name, isMacSteam: false,
                  isFamilyShared: $0.isFamilyShared)
        }
        switch tab {
        case .macSteamGames:
            return macEntries.filter { matches(name: $0.name, appID: $0.appID) }
        case .yourGames:
            return steamEntries.filter { matches(name: $0.name, appID: $0.appID) }
        case .all:
            let steamIDs = Set(steamEntries.map(\.appID))
            let macOnly = macEntries
                .filter { !steamIDs.contains($0.appID) }
                .filter { matches(name: $0.name, appID: $0.appID) }
            let steamFiltered = steamEntries.filter { matches(name: $0.name, appID: $0.appID) }
            return macOnly + steamFiltered
        }
    }
}
