// Reads a player's Steam library for the Games page. The username/profile flow
// asks SteamDB first, then falls back to the signed-in Steam client (SteamDB
// serves no public API and blocks automated requests with Cloudflare). The
// parsed snapshot is cached so the Games page paints immediately on reopen.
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

enum SteamDBLibraryParser {
    private static let anchorRegex = try! NSRegularExpression(
        pattern: #"<a\b[^>]*\bhref\s*=\s*["'](?:https?://steamdb\.info)?/app/(\d+)(?:/[^"']*)?["'][^>]*>(.*?)</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let tagRegex = try! NSRegularExpression(pattern: #"<[^>]+>"#)
    private static let spaceRegex = try! NSRegularExpression(pattern: #"\s+"#)
    private static let entityRegex = try! NSRegularExpression(pattern: #"&(?:#x([0-9a-fA-F]+)|#(\d+)|([a-zA-Z]+));"#)

    /// Extracts `/app/<id>/` links with their text from a SteamDB page. This
    /// also works on a calculator page that lists the user's apps as rows.
    static func parse(_ html: String) -> [SteamLibraryGame] {
        guard !html.isEmpty else { return [] }
        var byID: [Int: String] = [:]
        let full = NSRange(html.startIndex..., in: html)
        for match in anchorRegex.matches(in: html, range: full) {
            guard let idRange = Range(match.range(at: 1), in: html),
                  let id = Int(html[idRange]),
                  let bodyRange = Range(match.range(at: 2), in: html) else { continue }
            let inner = String(html[bodyRange])
            let name = cleaned(inner)
            guard id > 0, !name.isEmpty else { continue }
            if byID[id] == nil || name.count > (byID[id]?.count ?? 0) {
                byID[id] = name
            }
        }
        return byID.map { SteamLibraryGame(appID: $0.key, name: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func cleaned(_ html: String) -> String {
        let full = NSRange(html.startIndex..., in: html)
        let noTags = tagRegex.stringByReplacingMatches(in: html, range: full, withTemplate: " ")
        let unescaped = unescape(noTags)
        let range = NSRange(unescaped.startIndex..., in: unescaped)
        let collapsed = spaceRegex.stringByReplacingMatches(in: unescaped, range: range, withTemplate: " ")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var cursor = text.startIndex
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        for match in entityRegex.matches(in: text, range: full) {
            guard let r = Range(match.range, in: text) else { continue }
            if cursor < r.lowerBound { out += text[cursor..<r.lowerBound] }
            let replacement: String
            if match.range(at: 1).location != NSNotFound,
               let range = Range(match.range(at: 1), in: text),
               let value = UInt32(text[range], radix: 16),
               let scalar = UnicodeScalar(value) {
                replacement = String(scalar)
            } else if match.range(at: 2).location != NSNotFound,
                      let range = Range(match.range(at: 2), in: text),
                      let value = UInt32(text[range], radix: 10),
                      let scalar = UnicodeScalar(value) {
                replacement = String(scalar)
            } else if let range = Range(match.range(at: 3), in: text) {
                switch text[range].lowercased() {
                case "amp": replacement = "&"
                case "lt": replacement = "<"
                case "gt": replacement = ">"
                case "quot": replacement = "\""
                case "apos": replacement = "'"
                case "nbsp": replacement = " "
                default: replacement = String(text[r])
                }
            } else {
                replacement = String(text[r])
            }
            out += replacement
            cursor = r.upperBound
        }
        if cursor < text.endIndex { out += text[cursor...] }
        return out
    }
}

enum SteamLibraryError: LocalizedError, Equatable {
    case emptyUsername
    case invalidUsername
    case notFound(String)
    case steamDBUnavailable(String, signedInAs: String?)

    var errorDescription: String? {
        switch self {
        case .emptyUsername:
            "Enter your Steam username or profile link first."
        case .invalidUsername:
            "That doesn’t look like a Steam username or profile link."
        case .notFound(let username):
            "SteamDB didn’t list any public games for “\(username)”. Check the username or make the Steam profile’s game details public."
        case .steamDBUnavailable(let username, let signedInAs):
            if let signedInAs, !signedInAs.isEmpty {
                "SteamDB blocked the request (Cloudflare), and Steam is signed in as “\(signedInAs)”, not “\(username)”. Open Steam signed in as \(username) and try again."
            } else {
                "SteamDB blocked the request (Cloudflare), and Steam isn’t signed in to read “\(username)”’s library. Open Steam signed in as that account and try again."
            }
        }
    }
}

@MainActor
final class SteamLibraryClient {
    static let shared = SteamLibraryClient()
    static let usernameDefaultsKey = "SteamLibraryUsername"

    typealias LocalLoader = @MainActor () async -> String?
    typealias URLFetcher = @MainActor (URL) async -> (status: Int?, body: String?)

    private let localLoader: LocalLoader
    private let fetchURL: URLFetcher
    private let cacheURL: URL
    private let defaults: UserDefaults

    init(localLoader: @escaping LocalLoader = { await SteamUICompat.steamLibrarySnapshot() },
         fetchURL: @escaping URLFetcher = SteamLibraryClient.fetchRemote,
         cacheURL: URL = Paths.configDir.appendingPathComponent("steam-library.json"),
         defaults: UserDefaults = .standard) {
        self.localLoader = localLoader
        self.fetchURL = fetchURL
        self.cacheURL = cacheURL
        self.defaults = defaults
    }

    var savedUsername: String {
        get { defaults.string(forKey: Self.usernameDefaultsKey) ?? "" }
        set { defaults.set(newValue, forKey: Self.usernameDefaultsKey) }
    }

    /// Normalizes a username, profile URL, SteamID64 or SteamDB calculator link
    /// to the single token used for lookups and snapshot matching.
    nonisolated static func normalizeAccount(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.contains("://") || value.contains("steamcommunity.com") || value.contains("steamdb.info") {
            let candidate = value.contains("://") ? value : "https://\(value)"
            if let comps = URLComponents(string: candidate)?.url?.pathComponents.filter({ $0 != "/" }),
               let marker = comps.firstIndex(where: { ["id", "profiles", "calculator"].contains($0.lowercased()) }),
               marker + 1 < comps.count {
                value = comps[marker + 1]
            }
        }
        while value.hasPrefix("@") { value.removeFirst() }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !value.isEmpty else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return value
    }

    nonisolated static func matches(_ account: SteamLocalLibraryAccount, username: String) -> Bool {
        let q = username.lowercased()
        return account.accountName.lowercased() == q
            || account.personaName.lowercased() == q
            || account.steamID64 == q
    }

    func load(username raw: String) async throws -> SteamLibrarySnapshot {
        guard let username = Self.normalizeAccount(raw) else {
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw SteamLibraryError.emptyUsername
            }
            throw SteamLibraryError.invalidUsername
        }

        // 1. SteamDB, as requested. Its calculator page is HTML-backed and often
        //    behind Cloudflare; a 403/empty page falls through to the live client.
        var steamDBResult: (status: Int?, body: String?) = (nil, nil)
        if let url = URL(string: "https://steamdb.info/calculator/\(username)/") {
            steamDBResult = await fetchURL(url)
        }
        let steamGames = SteamDBLibraryParser.parse(steamDBResult.body ?? "")
        if !steamGames.isEmpty {
            let snapshot = SteamLibrarySnapshot(username: username, displayName: username,
                                                games: steamGames, fetchedAt: Date(),
                                                source: .steamDB)
            save(snapshot)
            return snapshot
        }

        let status = steamDBResult.status
        let body = steamDBResult.body ?? ""
        let blocked = status == 403 || status == 429 || body.contains("Just a moment")
            || body.localizedCaseInsensitiveContains("cloudflare")
        if status == 200 && !blocked {
            throw SteamLibraryError.notFound(username)
        }

        // 2. The running, signed-in Steam client: complete, no password needed,
        //    and matches the same account the username identifies.
        var localAccount: SteamLocalLibraryAccount?
        if let text = await localLoader(), let account = SteamLocalLibraryParser.parse(text) {
            localAccount = account
            if Self.matches(account, username: username) {
                let snapshot = SteamLibrarySnapshot(
                    username: username,
                    displayName: account.personaName.isEmpty ? username : account.personaName,
                    games: account.games,
                    fetchedAt: Date(),
                    source: .steamClient)
                save(snapshot)
                return snapshot
            }
        }

        let signedIn = localAccount?.accountName.isEmpty == false
            ? localAccount?.accountName
            : (localAccount?.personaName.isEmpty == false ? localAccount?.personaName : nil)
        throw SteamLibraryError.steamDBUnavailable(username, signedInAs: signedIn)
    }

    func cachedSnapshot(matching raw: String) -> SteamLibrarySnapshot? {
        guard let username = Self.normalizeAccount(raw),
              let data = try? Data(contentsOf: cacheURL),
              let snapshot = try? Self.decoder.decode(SteamLibrarySnapshot.self, from: data),
              snapshot.username.lowercased() == username.lowercased() else { return nil }
        return snapshot
    }

    private func save(_ snapshot: SteamLibrarySnapshot) {
        defaults.set(snapshot.username, forKey: Self.usernameDefaultsKey)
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

    private static func fetchRemote(_ url: URL) async -> (status: Int?, body: String?) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 9
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            let body = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            return (status, body)
        } catch {
            return (nil, nil)
        }
    }
}

@MainActor
final class SteamLibraryModel: ObservableObject {
    let client: SteamLibraryClient
    @Published var usernameInput: String
    @Published private(set) var snapshot: SteamLibrarySnapshot?
    @Published private(set) var excludedAppIDs: Set<Int> = []
    @Published private(set) var isLoading = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var statusTone: StatusTone = .neutral
    @Published private(set) var errorMessage: String?

    private var task: Task<Void, Never>?
    private var asked = false
    private var loadedFromCache = false
    /// Filtered once per snapshot/exclusion change, not on every SwiftUI body pass.
    private var visibleGames: [SteamLibraryGame] = []

    init(client: SteamLibraryClient = .shared) {
        self.client = client
        self.usernameInput = client.savedUsername
        if let cached = client.cachedSnapshot(matching: usernameInput) {
            snapshot = cached
            loadedFromCache = true
            rebuildVisibleGames()
            setLoadedStatus(cached, cached: true)
        }
    }

    /// App IDs macSteam unlocks itself (including nested DLC). They are not
    /// Steam-owned, so Your Games must not list them.
    nonisolated static func macSteamAddedAppIDs(from config: MacsteamConfig) -> Set<Int> {
        Set(config.apps).union(config.appParents.keys)
    }

    /// `Your Games` is only real, owned Steam games; family-shared copies and
    /// games added/unlocked by macSteam are filtered out.
    var games: [SteamLibraryGame] { visibleGames }

    private func rebuildVisibleGames() {
        visibleGames = (snapshot?.games ?? []).filter { game in
            !game.isFamilyShared && !excludedAppIDs.contains(game.appID)
        }
    }

    func updateExcludedAppIDs(_ ids: Set<Int>) {
        guard excludedAppIDs != ids else { return }
        excludedAppIDs = ids
        rebuildVisibleGames()
        if let snapshot, errorMessage == nil, !isLoading {
            setLoadedStatus(snapshot, cached: loadedFromCache)
        }
    }

    var loadedUsername: String? { snapshot?.username }
    var displayName: String? { snapshot?.displayName }
    var sourceLabel: String? { snapshot?.source.title }
    var canLoad: Bool {
        !isLoading && !usernameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func appearing() {
        guard !asked else { return }
        asked = true
        if snapshot == nil, canLoad { load() }
    }

    func load() {
        let raw = usernameInput
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = SteamLibraryError.emptyUsername.errorDescription
            statusMessage = nil
            statusTone = .bad
            return
        }
        task?.cancel()
        isLoading = true
        errorMessage = nil
        statusMessage = snapshot == nil ? "Loading your Steam library…" : "Refreshing your Steam library…"
        statusTone = .neutral
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.client.load(username: raw)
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
        switch loaded.source {
        case .steamDB:
            statusMessage = "\(prefix) \(count) owned \(noun) from SteamDB for \(who)."
            statusTone = .ok
        case .steamClient:
            statusMessage = "\(prefix) \(count) owned \(noun) from your signed-in Steam client for \(who). SteamDB blocked the automated request, so this is the fallback source."
            statusTone = .ok
        }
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

    /// Builds the rows for a Games tab. `All` keeps macSteam's configured order
    /// and appends Steam-library games not already in macSteam, de-duplicating
    /// by AppID; `Your Games` is the Steam library and `macSteam Games` is the
    /// configured list. Search matches names or App IDs.
    static func entries(tab: GamesTab,
                        macGames: [(appID: Int, name: String)],
                        steamGames: [SteamLibraryGame],
                        query: String) -> [Entry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func matches(name: String, appID: Int) -> Bool {
            trimmed.isEmpty || name.lowercased().contains(trimmed) || String(appID).contains(trimmed)
        }
        let macEntries = macGames.map {
            Entry(appID: $0.appID, name: $0.name, isMacSteam: true, isFamilyShared: false)
        }
        switch tab {
        case .macSteamGames:
            return macEntries.filter { matches(name: $0.name, appID: $0.appID) }
        case .yourGames:
            let macIDs = Set(macGames.map(\.appID))
            return steamGames
                .filter { !$0.isFamilyShared && !macIDs.contains($0.appID) }
                .map { Entry(appID: $0.appID, name: $0.name, isMacSteam: false,
                             isFamilyShared: false) }
                .filter { matches(name: $0.name, appID: $0.appID) }
        case .all:
            let macIDs = Set(macGames.map(\.appID))
            let macFiltered = macEntries.filter { matches(name: $0.name, appID: $0.appID) }
            let steamFiltered = steamGames
                .filter { !$0.isFamilyShared && !macIDs.contains($0.appID) }
                .map { Entry(appID: $0.appID, name: $0.name, isMacSteam: false,
                             isFamilyShared: false) }
                .filter { matches(name: $0.name, appID: $0.appID) }
            return macFiltered + steamFiltered
        }
    }
}
