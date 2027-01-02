import XCTest
@testable import MacsteamApp

final class SteamLibraryBrowserParsingTests: XCTestCase {
    func testLocalLibraryParserReadsAccountGamesAndFamilyFlag() {
        let json = """
        {"accountName":"falhoo","personaName":"Falhoo","steamID64":"76561198000000000",
         "games":[[620,"Portal 2",0],[400,"Portal",1],[620,"Portal 2 Duplicate",0],[0,"Bad",0],[10,"",0]]}
        """
        let account = SteamLocalLibraryParser.parse(json)
        XCTAssertEqual(account?.accountName, "falhoo")
        XCTAssertEqual(account?.personaName, "Falhoo")
        XCTAssertEqual(account?.steamID64, "76561198000000000")
        XCTAssertEqual(account?.games.map(\.appID), [400, 620])
        XCTAssertEqual(account?.games.first?.isFamilyShared, true)
        XCTAssertEqual(account?.games.last?.isFamilyShared, false)
        XCTAssertNil(SteamLocalLibraryParser.parse(""))
        XCTAssertNil(SteamLocalLibraryParser.parse("{}"))
    }

    func testCatalogTabsDedupeAndSearch() {
        let mac = [(appID: 620, name: "Portal 2"), (appID: 400, name: "Portal")]
        let steam = [
            SteamLibraryGame(appID: 620, name: "Portal 2", isFamilyShared: true),
            SteamLibraryGame(appID: 730, name: "Counter-Strike 2"),
            SteamLibraryGame(appID: 400, name: "Portal"),
        ]
        XCTAssertEqual(GamesTab.allCases.map(\.title), ["All", "Your Games", "macSteam Games"])
        let all = GamesCatalog.entries(tab: .all, macGames: mac, steamGames: steam, query: "")
        // Configured non-family 400 stays macSteam; family-shared 620 stays in
        // Your Games, so All lists macSteam-only 400 then the Steam entries.
        XCTAssertEqual(all.map(\.appID), [400, 620, 730])
        XCTAssertEqual(all.map(\.isMacSteam), [true, false, false])
        XCTAssertEqual(all.first(where: { $0.appID == 620 })?.isFamilyShared, true)
        XCTAssertEqual(all.first(where: { $0.appID == 400 })?.isFamilyShared, false)

        // Your Games keeps family-shared 620 and genuinely owned 730, but drops
        // configured non-family 400 that macSteam's hooks report as owned.
        let yours = GamesCatalog.entries(tab: .yourGames, macGames: mac, steamGames: steam, query: "")
        XCTAssertEqual(yours.map(\.appID), [620, 730])
        XCTAssertTrue(yours.allSatisfy { !$0.isMacSteam })
        XCTAssertEqual(yours.first(where: { $0.appID == 620 })?.isFamilyShared, true)
        XCTAssertEqual(yours.first(where: { $0.appID == 730 })?.isFamilyShared, false)

        // macSteam Games keeps the configured list separate.
        let mine = GamesCatalog.entries(tab: .macSteamGames, macGames: mac, steamGames: steam, query: "por")
        XCTAssertEqual(mine.map(\.appID), [620, 400])
        XCTAssertTrue(mine.allSatisfy(\.isMacSteam))

        XCTAssertEqual(GamesCatalog.entries(tab: .all, macGames: mac, steamGames: steam, query: " 730 ").map(\.appID), [730])
        XCTAssertEqual(GamesCatalog.entries(tab: .yourGames, macGames: mac, steamGames: steam, query: "counter").map(\.appID), [730])
        XCTAssertEqual(GamesCatalog.entries(tab: .all, macGames: mac, steamGames: steam, query: "none").count, 0)
    }

}

@MainActor
final class SteamLibraryClientTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("steam-library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
    }

    private func cacheURL() -> URL {
        tempDir.appendingPathComponent("steam-library.json")
    }

    private func makeClient(local: @escaping SteamLibraryClient.LocalLoader) -> SteamLibraryClient {
        SteamLibraryClient(localLoader: local, cacheURL: cacheURL())
    }

    private let localJSON = """
    {"accountName":"falhoo","personaName":"Falhoo","steamID64":"76561198000000000",
     "games":[[620,"Portal 2",0],[400,"Portal",1]]}
    """

    private func waitUntilLoaded(_ model: SteamLibraryModel) async {
        for _ in 0..<200 where model.isLoading {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testLocalLibraryLoadsWithoutUsernameAndIsCached() async throws {
        let client = makeClient(local: { self.localJSON })
        let snapshot = try await client.load()
        XCTAssertEqual(snapshot.source, .steamClient)
        XCTAssertEqual(snapshot.username, "falhoo")
        XCTAssertEqual(snapshot.displayName, "Falhoo")
        XCTAssertEqual(snapshot.games.map(\.appID), [400, 620])
        XCTAssertTrue(snapshot.games.first(where: { $0.appID == 400 })?.isFamilyShared ?? false)
        XCTAssertEqual(client.cachedSnapshot()?.games.count, 2)
    }

    func testMissingOrInvalidLocalSteamResponseThrows() async {
        let unavailable = makeClient(local: { nil })
        do {
            _ = try await unavailable.load()
            XCTFail("Expected steamUnavailable")
        } catch {
            XCTAssertEqual(error as? SteamLibraryError, .steamUnavailable)
        }
        let invalid = makeClient(local: { "not json" })
        do {
            _ = try await invalid.load()
            XCTFail("Expected invalidLocalResponse")
        } catch {
            XCTAssertEqual(error as? SteamLibraryError, .invalidLocalResponse)
        }
        XCTAssertNil(makeClient(local: { "{}" }).cachedSnapshot())
    }

    func testModelLoadsAndPublishesState() async {
        let client = makeClient(local: { self.localJSON })
        let model = SteamLibraryModel(client: client)
        XCTAssertTrue(model.canLoad)
        XCTAssertNil(model.snapshot)
        model.load()
        XCTAssertTrue(model.isLoading)
        await waitUntilLoaded(model)
        XCTAssertFalse(model.isLoading)
        // 400 is family-shared in the local fixture and stays in Your Games.
        XCTAssertEqual(model.games.map(\.appID), [400, 620])
        XCTAssertEqual(model.games.first?.isFamilyShared, true)
        XCTAssertEqual(model.loadedUsername, "falhoo")
        XCTAssertEqual(model.sourceLabel, "Steam client")
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.statusMessage, "Loaded 2 games from Falhoo's local Steam library.")
        XCTAssertFalse(model.showingCache)
    }

    func testModelKeepsConfiguredOwnedGamesVisible() async {
        let json = """
        {"accountName":"falhoo","personaName":"Falhoo","steamID64":"76561198000000000",
         "games":[[620,"Portal 2",0],[730,"Counter-Strike 2",0],[400,"Portal",0]]}
        """
        let client = makeClient(local: { json })
        let model = SteamLibraryModel(client: client)
        model.load()
        await waitUntilLoaded(model)
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.games.map(\.appID), [730, 400, 620])
        XCTAssertEqual(model.statusMessage, "Loaded 3 games from Falhoo's local Steam library.")
    }

    func testCachedLibraryStaysVisibleWhenSteamIsUnavailable() async throws {
        let first = makeClient(local: { self.localJSON })
        _ = try await first.load()
        let offlineClient = makeClient(local: { nil })
        let model = SteamLibraryModel(client: offlineClient)
        // The saved snapshot paints immediately, without asking for a username.
        XCTAssertEqual(model.snapshot?.games.map(\.appID), [400, 620])
        XCTAssertTrue(model.showingCache)
        model.load()
        await waitUntilLoaded(model)
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.games.map(\.appID), [400, 620])
        XCTAssertTrue(model.errorMessage?.contains("Steam isn’t running") ?? false)
        XCTAssertTrue(model.showingCache)
    }

    func testModelDropsConfiguredAppsButKeepsConfiguredFamilyGames() async {
        let client = makeClient(local: { self.localJSON })
        let model = SteamLibraryModel(client: client)
        model.updateConfiguredAppIDs(from: {
            var config = MacsteamConfig()
            config.apps = [400, 620]
            return config
        }())
        model.load()
        await waitUntilLoaded(model)
        // 400 is family-shared, so it stays; 620 is configured non-family, so it is hidden.
        XCTAssertEqual(model.games.map(\.appID), [400])
        XCTAssertEqual(model.statusMessage, "Loaded 1 game from Falhoo\'s local Steam library.")
    }

    func testModelErrorKeepsClearMessageWhenNoCacheExists() async {
        let client = makeClient(local: { nil })
        let model = SteamLibraryModel(client: client)
        model.load()
        await waitUntilLoaded(model)
        XCTAssertFalse(model.isLoading)
        XCTAssertTrue(model.errorMessage?.contains("Steam isn’t running") ?? false)
        XCTAssertTrue(model.games.isEmpty)
        XCTAssertFalse(model.showingCache)
    }

    func testAppearingAutoLoadsLocalLibrary() async {
        let client = makeClient(local: { self.localJSON })
        let model = SteamLibraryModel(client: client)
        model.appearing()
        await waitUntilLoaded(model)
        XCTAssertEqual(model.games.map(\.appID), [400, 620])
        XCTAssertNil(model.errorMessage)
    }
}
