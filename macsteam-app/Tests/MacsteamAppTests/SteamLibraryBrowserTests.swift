import XCTest
@testable import MacsteamApp

final class SteamLibraryBrowserParsingTests: XCTestCase {
    func testUsernameNormalizationAcceptsNamesAndProfileLinks() {
        XCTAssertEqual(SteamLibraryClient.normalizeAccount("  @SomeUser "), "SomeUser")
        XCTAssertEqual(SteamLibraryClient.normalizeAccount("steamcommunity.com/id/SomeUser/"), "SomeUser")
        XCTAssertEqual(SteamLibraryClient.normalizeAccount("https://steamcommunity.com/profiles/76561198000000000"),
                       "76561198000000000")
        XCTAssertEqual(SteamLibraryClient.normalizeAccount("https://steamdb.info/calculator/SomeUser/"), "SomeUser")
        XCTAssertNil(SteamLibraryClient.normalizeAccount("   "))
        XCTAssertNil(SteamLibraryClient.normalizeAccount("not a username"))
    }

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
        XCTAssertTrue(SteamLibraryClient.matches(account!, username: "FALHOO"))
        XCTAssertTrue(SteamLibraryClient.matches(account!, username: "Falhoo"))
        XCTAssertTrue(SteamLibraryClient.matches(account!, username: "76561198000000000"))
        XCTAssertFalse(SteamLibraryClient.matches(account!, username: "someoneelse"))
    }

    func testSteamDBParserExtractsAnchorsAndCleansNames() {
        let html = """
        <a href="/app/620/">Portal 2</a>
        <a class="x" href="https://steamdb.info/app/400/">Portal &amp; Friends</a>
        <a href="/app/620/">Portal 2</a>
        <a href="/app/10/">Bad ID</a>
        <a href="/app/0/">Zero</a>
        """
        let games = SteamDBLibraryParser.parse(html)
        XCTAssertEqual(games.map(\.appID), [10, 400, 620])
        XCTAssertEqual(games.first(where: { $0.appID == 400 })?.name, "Portal & Friends")
        XCTAssertEqual(games.first(where: { $0.appID == 620 })?.name, "Portal 2")
        XCTAssertTrue(SteamDBLibraryParser.parse("").isEmpty)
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
        XCTAssertEqual(all.map(\.appID), [620, 400, 730])
        XCTAssertEqual(all.map(\.isMacSteam), [true, true, false])
        XCTAssertEqual(all.first(where: { $0.appID == 620 })?.isFamilyShared, false)

        // Your Games is owned-only: configured macSteam games (620, 400) and
        // Steam Families-shared copies are not listed, even if the client reports them.
        let yours = GamesCatalog.entries(tab: .yourGames, macGames: mac, steamGames: steam, query: "")
        XCTAssertEqual(yours.map(\.appID), [730])
        XCTAssertTrue(yours.allSatisfy { !$0.isMacSteam && !$0.isFamilyShared })

        let mine = GamesCatalog.entries(tab: .macSteamGames, macGames: mac, steamGames: steam, query: "por")
        XCTAssertEqual(mine.map(\.appID), [620, 400])
        XCTAssertTrue(mine.allSatisfy(\.isMacSteam))

        XCTAssertEqual(GamesCatalog.entries(tab: .all, macGames: mac, steamGames: steam, query: " 730 ").map(\.appID), [730])
        XCTAssertEqual(GamesCatalog.entries(tab: .yourGames, macGames: mac, steamGames: steam, query: "counter").map(\.appID), [730])
        XCTAssertEqual(GamesCatalog.entries(tab: .all, macGames: mac, steamGames: steam, query: "none").count, 0)
    }

    func testMacSteamAddedAppIDsIncludeAppsAndNestedDLC() {
        var config = MacsteamConfig()
        config.apps = [620, 400]
        config.appParents = [999: 400]
        XCTAssertEqual(SteamLibraryModel.macSteamAddedAppIDs(from: config), [620, 400, 999])
    }
}

@MainActor
final class SteamLibraryClientTests: XCTestCase {
    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("steam-library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        suiteName = "SteamLibraryTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        if let suiteName { defaults.removePersistentDomain(forName: suiteName) }
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
    }

    private func makeClient(local: @escaping SteamLibraryClient.LocalLoader,
                            fetch: @escaping SteamLibraryClient.URLFetcher) -> SteamLibraryClient {
        SteamLibraryClient(localLoader: local, fetchURL: fetch,
                           cacheURL: tempDir.appendingPathComponent("steam-library.json"),
                           defaults: defaults)
    }

    private let localJSON = """
    {"accountName":"falhoo","personaName":"Falhoo","steamID64":"76561198000000000",
     "games":[[620,"Portal 2",0],[400,"Portal",1]]}
    """

    func testSteamDBResultIsPreferredAndCached() async throws {
        var localCalled = false
        let client = makeClient(local: { localCalled = true; return nil }, fetch: { _ in
            (200, #"<a href="/app/620/">Portal 2</a><a href="/app/730/">Counter-Strike 2</a>"#)
        })
        let snapshot = try await client.load(username: "@falhoo")
        XCTAssertEqual(snapshot.source, .steamDB)
        XCTAssertEqual(snapshot.username, "falhoo")
        XCTAssertEqual(snapshot.games.map(\.appID), [730, 620])
        XCTAssertFalse(localCalled)
        XCTAssertEqual(client.savedUsername, "falhoo")
        XCTAssertEqual(client.cachedSnapshot(matching: "FALHOO")?.games.count, 2)
        XCTAssertNil(client.cachedSnapshot(matching: "someoneelse"))
    }

    func testCloudflare403FallsBackToMatchingSignedInClient() async throws {
        let client = makeClient(local: { self.localJSON }, fetch: { _ in
            (403, "<title>Just a moment...</title>")
        })
        let snapshot = try await client.load(username: "falhoo")
        XCTAssertEqual(snapshot.source, .steamClient)
        XCTAssertEqual(snapshot.displayName, "Falhoo")
        XCTAssertEqual(snapshot.games.map(\.appID), [400, 620])
        XCTAssertTrue(snapshot.games.first(where: { $0.appID == 400 })?.isFamilyShared ?? false)
    }

    func testFallbackMismatchReportsSignedInAccount() async {
        let client = makeClient(local: { self.localJSON }, fetch: { _ in
            (403, "Just a moment...")
        })
        do {
            _ = try await client.load(username: "otheruser")
            XCTFail("Expected unavailable error")
        } catch let error as SteamLibraryError {
            guard case .steamDBUnavailable(_, let signedInAs) = error else {
                return XCTFail("Wrong error: \(error)")
            }
            XCTAssertEqual(signedInAs, "falhoo")
            XCTAssertTrue(error.errorDescription?.contains("falhoo") ?? false)
            XCTAssertTrue(error.errorDescription?.contains("otheruser") ?? false)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testSteamDBEmpty200ReportsNotFoundInsteadOfFallback() async {
        let client = makeClient(local: { self.localJSON }, fetch: { _ in (200, "<html></html>") })
        do {
            _ = try await client.load(username: "falhoo")
            XCTFail("Expected notFound")
        } catch let error as SteamLibraryError {
            XCTAssertEqual(error, .notFound("falhoo"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testSteamDBBlockedWithoutLocalSteamReportsUnavailable() async {
        let client = makeClient(local: { nil }, fetch: { _ in (403, "cloudflare") })
        do {
            _ = try await client.load(username: "falhoo")
            XCTFail("Expected unavailable")
        } catch let error as SteamLibraryError {
            guard case .steamDBUnavailable(_, let signedInAs) = error else {
                return XCTFail("Wrong error: \(error)")
            }
            XCTAssertNil(signedInAs)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testInvalidAndEmptyUsernamesThrow() async {
        let client = makeClient(local: { nil }, fetch: { _ in (nil, nil) })
        do {
            _ = try await client.load(username: "   ")
            XCTFail("Expected emptyUsername")
        } catch {
            XCTAssertEqual(error as? SteamLibraryError, .emptyUsername)
        }
        do {
            _ = try await client.load(username: "bad name!")
            XCTFail("Expected invalidUsername")
        } catch {
            XCTAssertEqual(error as? SteamLibraryError, .invalidUsername)
        }
    }

    func testModelLoadsAndPublishesState() async {
        let client = makeClient(local: { self.localJSON }, fetch: { _ in (403, "Just a moment...") })
        let model = SteamLibraryModel(client: client)
        model.usernameInput = "falhoo"
        XCTAssertTrue(model.canLoad)
        model.load()
        XCTAssertTrue(model.isLoading)
        for _ in 0..<100 where model.isLoading {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isLoading)
        // 400 is family-shared in the local fixture, so owned-only filtering keeps 620.
        XCTAssertEqual(model.games.map(\.appID), [620])
        XCTAssertEqual(model.loadedUsername, "falhoo")
        XCTAssertEqual(model.sourceLabel, "Steam client")
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.statusMessage?.contains("1 owned game") ?? false)
        XCTAssertTrue(model.statusMessage?.contains("fallback") ?? false)
    }

    func testModelExcludesMacSteamAddedGamesFromYourGames() async {
        let json = """
        {"accountName":"falhoo","personaName":"Falhoo","steamID64":"76561198000000000",
         "games":[[620,"Portal 2",0],[730,"Counter-Strike 2",0],[400,"Portal",0]]}
        """
        let client = makeClient(local: { json }, fetch: { _ in (403, "Just a moment...") })
        let model = SteamLibraryModel(client: client)
        model.updateExcludedAppIDs([400, 730])
        model.usernameInput = "falhoo"
        model.load()
        for _ in 0..<100 where model.isLoading {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.games.map(\.appID), [620])
        XCTAssertTrue(model.statusMessage?.contains("1 owned game") ?? false)
    }

    func testModelErrorKeepsClearMessage() async {
        let client = makeClient(local: { nil }, fetch: { _ in (403, "Just a moment...") })
        let model = SteamLibraryModel(client: client)
        model.usernameInput = "falhoo"
        model.load()
        for _ in 0..<100 where model.isLoading {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.isLoading)
        XCTAssertTrue(model.errorMessage?.contains("SteamDB blocked") ?? false)
        XCTAssertTrue(model.games.isEmpty)
    }
}
