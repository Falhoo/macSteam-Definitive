// Achievement definitions, local stats editing and library cache refreshes.
//
// Steam keeps achievement definitions in UserGameStatsSchema_<app>.bin and the
// local unlock state in UserGameStats_<account>_<app>.bin. macSteam's existing
// cache writer turns those two files into the library cache entry and live UI
// update, so editing the stats cache and syncing it is enough to change what
// Steam shows for any game, including one that is not owned.

import Foundation

struct AchievementDefinition: Identifiable, Equatable, Sendable {
    let id: String
    let statID: UInt32
    let bit: Int
    let name: String
    let detail: String
    let hidden: Bool
    let icon: String?
}

struct AchievementOverview: Equatable, Sendable {
    let total: Int
    let unlocked: Int
}

struct AchievementEditOutcome: Equatable, Sendable {
    let overview: AchievementOverview
    let newlyUnlocked: Int
    let newlyLocked: Int
}

enum AchievementStoreError: LocalizedError, Sendable {
    case noSteamAccount
    case schemaMissing
    case schemaUnreadable
    case schemaSyncFailed
    case noAchievements
    case statsUnreadable
    case cacheRefreshFailed

    var errorDescription: String? {
        switch self {
        case .noSteamAccount:
            "No signed-in Steam account folder was found. Open Steam and sign in, then try again."
        case .schemaMissing:
            "Steam has not saved this game's achievement list on this Mac yet. Keep Steam open, launch the game once or open its library page, then try again."
        case .schemaUnreadable:
            "Steam's achievement list for this game could not be read."
        case .schemaSyncFailed:
            "Steam fetched this game's achievements, but macSteam could not rebuild its local Steam schema. Reinstall or update macSteam, then try again."
        case .noAchievements:
            "This game does not define any Steam achievements."
        case .statsUnreadable:
            "The game's local achievement progress file could not be read."
        case .cacheRefreshFailed:
            "The achievement file was changed, but Steam's achievement cache could not be refreshed. Make sure macSteam is installed correctly and Steam is available, then try again."
        }
    }
}

enum AchievementStore {
    // Same placeholder timestamp the native stats writer uses when a bit is set
    // without a recorded time. Existing unlock times are kept whenever possible.
    static let fallbackUnlockTime: Int32 = 1_191_999_600

    static func schemaURL(appID: Int, steamRoot: URL = Paths.steamRoot) -> URL {
        steamRoot.appendingPathComponent("appcache/stats/UserGameStatsSchema_\(appID).bin")
    }

    static func statsURL(appID: Int, accountID: UInt32,
                         steamRoot: URL = Paths.steamRoot) -> URL {
        steamRoot.appendingPathComponent(
            "appcache/stats/UserGameStats_\(accountID)_\(appID).bin")
    }

    static func markerURL(appID: Int) -> URL {
        Paths.configDir.appendingPathComponent("achiev-cleared").appendingPathComponent("\(appID)")
    }

    private static func libraryCacheURL(accountID: UInt32,
                                        steamRoot: URL = Paths.steamRoot) -> URL {
        steamRoot.appendingPathComponent("userdata/\(accountID)/config/librarycache",
                                         isDirectory: true)
    }

    private static func userdataAccounts(steamRoot: URL) -> [UInt32] {
        let userdata = steamRoot.appendingPathComponent("userdata", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: userdata, includingPropertiesForKeys: nil) else { return [] }
        return entries.compactMap { url -> UInt32? in
            guard let value = UInt32(url.lastPathComponent) else { return nil }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                  isDir.boolValue else { return nil }
            return value
        }.sorted()
    }

    /// Reads Steam's remembered users and picks the active account. The account
    /// number Steam uses in UserGameStats_<account>_<app>.bin is the 64-bit
    /// SteamID minus the individual-account base.
    static func signedInAccountID(steamRoot: URL) -> UInt32? {
        let url = steamRoot.appendingPathComponent("config/loginusers.vdf")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var currentID: UInt64?
        var currentRemember = false
        var currentMostRecent = false
        var currentTimestamp: UInt64 = 0
        var blocks: [(id: UInt64, mostRecent: Bool, remember: Bool, timestamp: UInt64)] = []
        func finishBlock() {
            if let id = currentID {
                blocks.append((id, currentMostRecent, currentRemember, currentTimestamp))
            }
            currentID = nil
            currentRemember = false
            currentMostRecent = false
            currentTimestamp = 0
        }
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "}" {
                finishBlock()
                continue
            }
            let pieces = line.components(separatedBy: "\"")
            if pieces.count == 3 {
                let bare = pieces[1].trimmingCharacters(in: .whitespaces)
                if bare.count >= 15, bare.allSatisfy(\.isNumber), let id = UInt64(bare) {
                    finishBlock()
                    currentID = id
                }
                continue
            }
            guard pieces.count >= 5 else { continue }
            let key = pieces[1].trimmingCharacters(in: .whitespaces)
            let value = pieces[3].trimmingCharacters(in: .whitespaces)
            if key.count >= 15, key.allSatisfy(\.isNumber), let id = UInt64(key) {
                finishBlock()
                currentID = id
            } else if key == "MostRecent" {
                currentMostRecent = value == "1"
            } else if key == "RememberPassword" {
                currentRemember = value == "1"
            } else if key.caseInsensitiveCompare("Timestamp") == .orderedSame {
                currentTimestamp = UInt64(value) ?? 0
            }
        }
        finishBlock()
        let base: UInt64 = 76_561_197_960_265_728
        let chosen = blocks.first(where: { $0.mostRecent })
            ?? blocks.filter(\.remember).max(by: { $0.timestamp < $1.timestamp })
            ?? blocks.max(by: { $0.timestamp < $1.timestamp })
        guard let chosen, chosen.id > base else { return nil }
        let account = chosen.id - base
        guard account > 0, account <= UInt64(UInt32.max) else { return nil }
        let accountID = UInt32(account)
        var isDir: ObjCBool = false
        let dir = steamRoot.appendingPathComponent("userdata/\(accountID)")
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir),
              isDir.boolValue else { return nil }
        return accountID
    }

    /// Picks the account whose stats/cache files belong to the signed-in user.
    /// Prefer Steam's active login, then an account with a library cache and
    /// existing stats for the app, then the first numeric account folder.
    static func accountID(for appID: Int, steamRoot: URL = Paths.steamRoot) -> UInt32? {
        let accounts = userdataAccounts(steamRoot: steamRoot)
        guard !accounts.isEmpty else { return nil }
        if let active = signedInAccountID(steamRoot: steamRoot), accounts.contains(active) {
            return active
        }
        let fm = FileManager.default
        let withLibrary = accounts.filter { account in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: libraryCacheURL(accountID: account, steamRoot: steamRoot).path,
                                 isDirectory: &isDir) && isDir.boolValue
        }
        let candidates = withLibrary.isEmpty ? accounts : withLibrary
        if let existing = candidates.first(where: {
            fm.fileExists(atPath: statsURL(appID: appID, accountID: $0, steamRoot: steamRoot).path)
        }) {
            return existing
        }
        if let cached = withLibrary.first { return cached }
        return candidates[0]
    }

    // MARK: - Definitions

    static func parseDefinitions(_ data: Data) throws -> [AchievementDefinition] {
        let document: SteamBKVDocument
        do {
            document = try SteamBKV.parse(data)
        } catch {
            throw AchievementStoreError.schemaUnreadable
        }
        let definitions = definitions(in: document)
        guard !definitions.isEmpty else { throw AchievementStoreError.noAchievements }
        return definitions
    }

    static func definitions(in document: SteamBKVDocument) -> [AchievementDefinition] {
        guard let stats = document.root.child("stats")?.pairs else { return [] }
        var result: [AchievementDefinition] = []

        for statPair in stats {
            let statName = statPair.key
            let statNode = statPair.value
            guard let statID = UInt32(statName), isAchievementStat(statNode) else { continue }
            guard let bits = statNode.child("bits")?.pairs else { continue }

            var nextBit = 0
            for bitPair in bits {
                let bitName = bitPair.key
                let bitNode = bitPair.value
                let bit = Int(bitName) ?? nextBit
                nextBit += 1
                guard bit >= 0, bit < 32 else { continue }
                guard let id = bitNode.child("name")?.stringValue, !id.isEmpty else { continue }

                let display = bitNode.child("display")
                let name = localizedText(display?.child("name")) ?? id
                let detail = localizedText(display?.child("desc")) ?? ""
                let hidden = (display?.child("hidden")?.int32Value
                    ?? bitNode.child("hidden")?.int32Value ?? 0) != 0
                let icon: String?
                if let displayed = display, let value = displayed.child("icon")?.stringValue {
                    icon = value
                } else {
                    icon = bitNode.child("icon")?.stringValue
                }

                result.append(AchievementDefinition(
                    id: id,
                    statID: statID,
                    bit: bit,
                    name: name,
                    detail: detail,
                    hidden: hidden,
                    icon: icon?.isEmpty == true ? nil : icon))
            }
        }

        return result.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.id < $1.id
        }
    }

    private static func isAchievementStat(_ node: SteamBKVNode) -> Bool {
        if let type = node.child("type") {
            if let text = type.stringValue {
                return text.caseInsensitiveCompare("ACHIEVEMENTS") == .orderedSame
                    || text.caseInsensitiveCompare("GROUPACHIEVEMENTS") == .orderedSame
            }
            if let raw = type.int32Value {
                return raw == 4 || raw == 5
            }
        }
        if let raw = node.child("type_int")?.int32Value {
            return raw == 4 || raw == 5
        }
        return false
    }

    private static func localizedText(_ node: SteamBKVNode?) -> String? {
        guard let node else { return nil }
        if let direct = node.stringValue, !direct.isEmpty { return direct }
        if let english = node.child("english")?.stringValue, !english.isEmpty { return english }
        if let pairs = node.pairs {
            for pair in pairs {
                if let value = pair.value.stringValue, !value.isEmpty { return value }
            }
        }
        if let token = node.child("token")?.stringValue, !token.isEmpty { return token }
        return nil
    }

    static func loadLocalDefinitions(appID: Int,
                                     steamRoot: URL = Paths.steamRoot) throws -> [AchievementDefinition] {
        let url = schemaURL(appID: appID, steamRoot: steamRoot)
        guard let data = try? Data(contentsOf: url) else {
            throw AchievementStoreError.schemaMissing
        }
        return try parseDefinitions(data)
    }

    // MARK: - Local stats

    static func currentUnlockedIDs(document: SteamBKVDocument,
                                   definitions: [AchievementDefinition]) -> Set<String> {
        var unlocked = Set<String>()
        for definition in definitions {
            guard let stat = document.root.child(String(definition.statID)) else { continue }
            let mask = UInt32(bitPattern: stat.child("data")?.int32Value ?? 0)
            let bit = UInt32(1) << UInt32(definition.bit)
            let time = stat.child("AchievementTimes")?
                .child(String(definition.bit))?.int32Value ?? 0
            let bitSet = mask & bit != 0
            if bitSet || time > 0 {
                unlocked.insert(definition.id)
            }
        }
        return unlocked
    }

    static func loadUnlockedIDs(appID: Int, definitions: [AchievementDefinition],
                                steamRoot: URL = Paths.steamRoot,
                                accountID: UInt32? = nil) -> Set<String> {
        guard let account = accountID ?? self.accountID(for: appID, steamRoot: steamRoot),
              let data = try? Data(contentsOf: statsURL(appID: appID, accountID: account,
                                                         steamRoot: steamRoot)),
              let document = try? SteamBKV.parse(data) else { return [] }
        return currentUnlockedIDs(document: document, definitions: definitions)
    }

    /// Applies the selection to a parsed stats document in place. Unlocking sets
    /// the bit and records a nonzero unlock time; locking clears both the bit and
    /// its time so Steam does not keep displaying an old unlock.
    @discardableResult
    static func applySelection(to document: inout SteamBKVDocument,
                               definitions: [AchievementDefinition],
                               selected: Set<String>,
                               timestamp: Int32) -> AchievementEditOutcome {
        let before = currentUnlockedIDs(document: document, definitions: definitions)
        let unlockTime = timestamp > 0 ? timestamp : Int32(Date().timeIntervalSince1970)

        let groups = Dictionary(grouping: definitions, by: \.statID)
        for statID in groups.keys.sorted() {
            guard let group = groups[statID] else { continue }
            let statKey = String(statID)
            var statNode = document.root.child(statKey) ?? .section([])
            if statNode.pairs == nil { statNode = .section([]) }

            var mask = UInt32(bitPattern: statNode.child("data")?.int32Value ?? 0)
            var times = statNode.child("AchievementTimes")?.pairs ?? []

            for definition in group.sorted(by: { $0.bit < $1.bit }) {
                let bitKey = String(definition.bit)
                let flag = UInt32(1) << UInt32(definition.bit)
                let index = times.firstIndex { $0.key == bitKey }

                if selected.contains(definition.id) {
                    mask |= flag
                    let existing = index.flatMap { times[$0].value.int32Value } ?? 0
                    if existing <= 0 {
                        if let index {
                            times[index].value = .int32(unlockTime)
                        } else {
                            times.append(SteamBKVPair(key: bitKey, value: .int32(unlockTime)))
                        }
                    }
                } else {
                    mask &= ~flag
                    if let index { times.remove(at: index) }
                }
            }

            statNode.setChild("data", .int32(Int32(bitPattern: mask)))
            statNode.setChild("AchievementTimes", .section(times))
            document.root.setChild(statKey, statNode)
        }

        // Steam's local cache treats these as dirty/checksum hints. Rewriting
        // the achievement bits without clearing them can make the client think
        // the file still matches its old copy.
        document.root.setChild("crc", .int32(0))
        document.root.setChild("PendingChanges", .int32(0))

        let after = currentUnlockedIDs(document: document, definitions: definitions)
        return AchievementEditOutcome(
            overview: AchievementOverview(total: definitions.count, unlocked: after.count),
            newlyUnlocked: after.subtracting(before).count,
            newlyLocked: before.subtracting(after).count)
    }

    private static func newStatsDocument() -> SteamBKVDocument {
        SteamBKVDocument(
            rootName: "cache",
            root: .section([
                SteamBKVPair(key: "crc", value: .int32(0)),
                SteamBKVPair(key: "PendingChanges", value: .int32(0)),
            ]))
    }

    /// Writes the selection straight to the user's local stats cache. Used by
    /// the UI after syncing the cache and by the tests against a temporary Steam
    /// root.
    static func writeLocalEdit(appID: Int,
                               definitions: [AchievementDefinition],
                               selected: Set<String>,
                               steamRoot: URL = Paths.steamRoot,
                               accountID: UInt32? = nil,
                               timestamp: Int32? = nil) throws -> AchievementEditOutcome {
        guard let account = accountID ?? self.accountID(for: appID, steamRoot: steamRoot) else {
            throw AchievementStoreError.noSteamAccount
        }
        let url = statsURL(appID: appID, accountID: account, steamRoot: steamRoot)
        var document: SteamBKVDocument
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url),
                  let parsed = try? SteamBKV.parse(data) else {
                throw AchievementStoreError.statsUnreadable
            }
            document = parsed
        } else {
            document = newStatsDocument()
        }
        if document.root.pairs == nil {
            throw AchievementStoreError.statsUnreadable
        }
        let now = timestamp ?? Int32(Date().timeIntervalSince1970)
        let outcome = applySelection(to: &document, definitions: definitions,
                                     selected: selected, timestamp: now)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoded = SteamBKV.encode(document)
        try encoded.write(to: url, options: .atomic)
        return outcome
    }

    // MARK: - Native cache bridge

    /// The native cache sync clears borrowed progress the first time it sees an
    /// app. Creating this app's marker first protects an owned game's own
    /// progress while still letting the sync rewrite its library cache entry.
    static func ensureMarker(appID: Int) {
        guard appID > 0 else { return }
        let marker = markerURL(appID: appID)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: marker.path) else { return }
        try? fm.createDirectory(at: marker.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        fm.createFile(atPath: marker.path, contents: Data())
    }

    /// Makes sure the binary schema and stats file exist when Steam has cached
    /// them (the native sync rebuilds the schema and bumps the library cache).
    /// Owned games keep their own stats; unowned games must let the native
    /// first-run purge clear any borrowed owner progress instead.
    private static func ensureLocalFiles(appID: Int, owned: Bool, steamRoot: URL) {
        if owned { ensureMarker(appID: appID) }
        let schema = schemaURL(appID: appID, steamRoot: steamRoot)
        let account = accountID(for: appID, steamRoot: steamRoot)
        let hasStats = account.map {
            FileManager.default.fileExists(
                atPath: statsURL(appID: appID, accountID: $0, steamRoot: steamRoot).path)
        } ?? false
        if !FileManager.default.fileExists(atPath: schema.path) || !hasStats {
            _ = AchievCache.syncNow(appID: appID)
        }
    }

    @discardableResult
    static func syncLibraryCache(appID: Int, owned: Bool) -> Bool {
        if owned { ensureMarker(appID: appID) }
        return AchievCache.syncNow(appID: appID)
    }

    // MARK: - Public async helpers used by the Games UI

    /// Lightweight card summary. Never starts a network fetch; the editor sheet
    /// does that when it actually needs a missing schema.
    static func overview(appID: Int, owned: Bool) async -> AchievementOverview? {
        await Task.detached(priority: .utility) { () -> AchievementOverview? in
            guard appID > 0 else { return nil }
            ensureLocalFiles(appID: appID, owned: owned, steamRoot: Paths.steamRoot)
            guard let definitions = try? loadLocalDefinitions(appID: appID),
                  !definitions.isEmpty else { return nil }
            let unlocked = loadUnlockedIDs(appID: appID, definitions: definitions)
            return AchievementOverview(total: definitions.count, unlocked: unlocked.count)
        }.value
    }

    static func definitions(appID: Int, owned: Bool) async throws -> [AchievementDefinition] {
        guard appID > 0 else { throw AchievementStoreError.schemaMissing }
        let local = await Task.detached(priority: .userInitiated) {
            () -> Result<[AchievementDefinition], AchievementStoreError> in
            ensureLocalFiles(appID: appID, owned: owned, steamRoot: Paths.steamRoot)
            do {
                return .success(try loadLocalDefinitions(appID: appID))
            } catch let error as AchievementStoreError {
                return .failure(error)
            } catch {
                return .failure(.schemaUnreadable)
            }
        }.value
        switch local {
        case .success(let definitions):
            return definitions
        case .failure(.schemaMissing):
            break
        case .failure(let error):
            throw error
        }

        if await AchievementSchemaFetcher.ensureSchema(appID: appID) {
            let fetched = await Task.detached(priority: .userInitiated) {
                () -> Result<[AchievementDefinition], AchievementStoreError> in
                guard syncLibraryCache(appID: appID, owned: owned) else {
                    return .failure(.schemaSyncFailed)
                }
                do {
                    return .success(try loadLocalDefinitions(appID: appID))
                } catch let error as AchievementStoreError {
                    return .failure(error)
                } catch {
                    return .failure(.schemaUnreadable)
                }
            }.value
            switch fetched {
            case .success(let definitions):
                return definitions
            case .failure(let error):
                throw error
            }
        }

        throw AchievementStoreError.schemaMissing
    }

    static func applyEdit(appID: Int,
                          owned: Bool,
                          definitions: [AchievementDefinition],
                          selected: Set<String>) async throws -> AchievementEditOutcome {
        guard !definitions.isEmpty else { throw AchievementStoreError.noAchievements }
        return try await Task.detached(priority: .userInitiated) {
            if !owned, !FileManager.default.fileExists(atPath: markerURL(appID: appID).path) {
                // Let the native first-run purge clear borrowed progress before
                // writing the selection, so the old owner's stats cannot remain.
                _ = AchievCache.syncNow(appID: appID)
            }
            let outcome = try writeLocalEdit(appID: appID, definitions: definitions,
                                             selected: selected)
            // Only persist the protection marker once the edit is safely on
            // disk, so a failed write does not suppress borrowed-progress purge.
            ensureMarker(appID: appID)
            // The native writer rebuilds the library entry, updates progress in
            // both directions, drops the stale user cache and writes the live
            // marker so Steam's open page updates.
            let synced = AchievCache.syncEditedNow(appID: appID)
                || AchievCache.syncNow(appID: appID)
            guard synced else { throw AchievementStoreError.cacheRefreshFailed }
            return outcome
        }.value
    }
}
