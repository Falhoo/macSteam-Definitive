import XCTest
import Foundation
@testable import MacsteamApp

private final class HubcapMockProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.handler!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status,
                httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private final class HubcapRequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ path: String) { lock.withLock { values.append(path) } }
    var paths: [String] { lock.withLock { values } }
}

@MainActor
final class HubcapStoreTests: XCTestCase {
    private var savedProvider = LuaProvider.current

    override func setUp() {
        super.setUp()
        savedProvider = LuaProvider.current
        LuaProvider.current = .hubcap
    }

    override func tearDown() {
        LuaProvider.current = savedProvider
        super.tearDown()
    }

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hubcap-tests-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func zip(_ root: URL, name: String = "123_456.manifest", bytes: Data? = nil) throws -> Data {
        let source = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let file = source.appendingPathComponent(name)
        try (bytes ?? Data([0xd0, 0x17, 0xf6, 0x71, 0x01, 0x00])).write(to: file)
        let archive = source.appendingPathComponent("archive.zip")
        let result = Subprocess.run("/usr/bin/zip", ["-j", archive.path, file.path])
        XCTAssertEqual(result.code, 0)
        return try Data(contentsOf: archive)
    }

    private func client(_ handler: @escaping (URLRequest) throws -> (Int, Data)) -> HubcapClient {
        HubcapMockProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HubcapMockProtocol.self]
        return HubcapClient(session: URLSession(configuration: configuration))
    }

    func testHubcapKeyValidationTrimsWhitespaceWithoutExposingKeyContents() {
        let valid = "smm_" + String(repeating: "a", count: 96)

        XCTAssertEqual(HubcapCredentialStore.validatedKey("  \(valid)\n"), valid)
        XCTAssertNil(HubcapCredentialStore.validatedKey("smm_" + String(repeating: "a", count: 95)))
        XCTAssertNil(HubcapCredentialStore.validatedKey("smm_" + String(repeating: "A", count: 96)))
        XCTAssertNil(HubcapCredentialStore.validatedKey("smm_" + String(repeating: "g", count: 96)))
    }

    func testFirstRunCompletionIsScopedToTheProvidedDefaults() {
        let suiteName = "onboarding-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let standardValue = UserDefaults.standard.bool(forKey: FirstRunSignIn.doneKey)

        XCTAssertFalse(FirstRunSignIn.isDone(in: defaults))
        FirstRunSignIn.markDone(in: defaults)
        XCTAssertTrue(FirstRunSignIn.isDone(in: defaults))
        XCTAssertEqual(UserDefaults.standard.bool(forKey: FirstRunSignIn.doneKey), standardValue)
    }

    func testCEFMarkerIsBesideTheUnbundledClient() throws {
        let root = try scratch()
        let client = root.appendingPathComponent("Steam.AppBundle/Steam/Contents/MacOS")
        try FileManager.default.createDirectory(at: client, withIntermediateDirectories: true)
        try HubcapStoreBridge.enableCEFDebugging(in: client)
        let marker = client.appendingPathComponent(".cef-enable-remote-debugging")
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(marker.lastPathComponent).path))
        try HubcapStoreBridge.enableCEFDebugging(in: client)
        XCTAssertEqual(try Data(contentsOf: marker).count, 0)
        let absent = root.appendingPathComponent("uninstalled-client")
        try HubcapStoreBridge.enableCEFDebugging(in: absent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: absent.path))
    }

    func testInstalledStateComesFromAppManifestsInEveryLibrary() throws {
        let root = try scratch()
        let steam = root.appendingPathComponent("Steam")
        let other = root.appendingPathComponent("Games")
        for dir in [steam, other] {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        }
        try "\"libraryfolders\" { \"1\" { \"path\" \"\(other.path)\" } }".write(
            to: steam.appendingPathComponent("steamapps/libraryfolders.vdf"), atomically: true, encoding: .utf8)
        func manifest(_ library: URL, _ id: Int, flags: Int) throws {
            try "\"AppState\" { \"appid\" \"\(id)\" \"StateFlags\" \"\(flags)\" }".write(
                to: library.appendingPathComponent("steamapps/appmanifest_\(id).acf"), atomically: true, encoding: .utf8)
        }
        try manifest(steam, 620, flags: 4)        // fully installed
        try manifest(other, 400, flags: 4)        // installed on another library
        try manifest(steam, 730, flags: 1026)     // downloading / update required, not installed
        XCTAssertTrue(SteamInstallState.isFullyInstalled(appID: 620, steamRoot: steam))
        XCTAssertTrue(SteamInstallState.isFullyInstalled(appID: 400, steamRoot: steam))
        XCTAssertFalse(SteamInstallState.isFullyInstalled(appID: 730, steamRoot: steam))
        XCTAssertFalse(SteamInstallState.isFullyInstalled(appID: 999, steamRoot: steam))
        XCTAssertFalse(SteamInstallState.isFullyInstalled(appID: 0, steamRoot: steam))
    }

    @MainActor
    func testStatusReportsInstalledSoTheStoreCardCanHide() throws {
        let root = try scratch()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        try "\"AppState\" { \"StateFlags\" \"4\" }".write(
            to: root.appendingPathComponent("steamapps/appmanifest_620.acf"), atomically: true, encoding: .utf8)
        let installer = HubcapStoreInstaller(client: client { _ in (200, Data()) }, steamOwned: { _ in nil })
        XCTAssertEqual(installer.status(appID: 620, steamRoot: root)["installed"] as? Bool, true)
        XCTAssertEqual(installer.status(appID: 621, steamRoot: root)["installed"] as? Bool, false)
    }

    /// Steam can mark a game "Update Required" while its files are still on
    /// disk. The store card must reuse that install, not open steam://install
    /// and download it again over itself.
    func testUpdateRequiredGameWithFilesIsNotReinstalled() throws {
        let root = try scratch()
        let steam = root.appendingPathComponent("Steam")
        let game = steam.appendingPathComponent("steamapps/common/EscapeTheBackrooms")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: game.appendingPathComponent("Backrooms.exe"))
        let manifest = steam.appendingPathComponent("steamapps/appmanifest_1943950.acf")
        try """
        "AppState"
        {
            "appid" "1943950"
            "StateFlags" "2"
            "installdir" "EscapeTheBackrooms"
        }
        """.write(to: manifest, atomically: true, encoding: .utf8)

        XCTAssertTrue(SteamInstallState.isInstalled(
            appID: 1943950, name: "Escape the Backrooms", steamRoot: steam))
        let installer = HubcapStoreInstaller(client: client { _ in (200, Data()) }, steamOwned: { _ in nil })
        let status = installer.status(
            appID: 1943950, name: "Escape the Backrooms", steamRoot: steam)
        XCTAssertEqual(status["installed"] as? Bool, true)
    }

    /// A family-shared game can be in common/ without an appmanifest in this
    /// account's steamapps. The store page passes the title, so the folder can
    /// still be found instead of starting a second copy.
    func testFamilyCopyWithoutManifestIsFoundByName() throws {
        let root = try scratch()
        let steam = root.appendingPathComponent("Steam")
        let game = steam.appendingPathComponent("steamapps/common/EscapeTheBackrooms")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: game.appendingPathComponent("Backrooms.exe"))

        XCTAssertTrue(SteamInstallState.isInstalled(
            appID: 1943950, name: "Escape the Backrooms", steamRoot: steam))
        XCTAssertFalse(SteamInstallState.isInstalled(
            appID: 1943950, name: "", steamRoot: steam))
    }

    /// A manifest that says Uninstalled, or is actively updating, must not make
    /// an old folder look usable.
    func testUninstalledOrActivelyUpdatingGameIsNotReused() throws {
        let root = try scratch()
        let steam = root.appendingPathComponent("Steam")
        let game = steam.appendingPathComponent("steamapps/common/EscapeTheBackrooms")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: game.appendingPathComponent("Backrooms.exe"))
        let manifest = steam.appendingPathComponent("steamapps/appmanifest_1943950.acf")
        func write(flags: Int) throws {
            try """
            "AppState"
            {
                "appid" "1943950"
                "StateFlags" "\(flags)"
                "installdir" "EscapeTheBackrooms"
            }
            """.write(to: manifest, atomically: true, encoding: .utf8)
        }
        try write(flags: 1)
        XCTAssertFalse(SteamInstallState.isInstalled(
            appID: 1943950, name: "Escape the Backrooms", steamRoot: steam))
        try write(flags: 26) // update required + queued + running
        XCTAssertFalse(SteamInstallState.isInstalled(
            appID: 1943950, name: "Escape the Backrooms", steamRoot: steam))
    }
    func testStoreURLsAreScopedToSteamAppPages() {
        XCTAssertEqual(HubcapStoreBridge.storeAppID("https://store.steampowered.com/app/620/Portal_2/"), 620)
        for value in ["http://store.steampowered.com/app/620/", "https://store.steampowered.com.evil/app/620/",
                      "https://store.steampowered.com/sub/620/", "https://store.steampowered.com/app/0/",
                      "https://store.steampowered.com/app/2147483648/", "https://store.steampowered.com:444/app/620/"] {
            XCTAssertNil(HubcapStoreBridge.storeAppID(value), value)
        }
    }

    func testArchiveContainsActualRequestedDepotManifest() throws {
        let archive = try zip(scratch())
        let output = try HubcapManifestArchive.unpack(archive,
            references: [LuaManifestRef(depotID: 123, manifestGID: "456")])
        defer { try? FileManager.default.removeItem(at: output) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.appendingPathComponent("123_456.manifest").path))
    }

    func testMissingOrInvalidManifestFailsBeforeConfigChange() throws {
        let root = try scratch()
        let archive = try zip(root)
        XCTAssertThrowsError(try HubcapManifestArchive.unpack(archive,
            references: [LuaManifestRef(depotID: 123, manifestGID: "999")]))
        let invalid = try zip(root, bytes: Data("<html>not a depot manifest</html>".utf8))
        XCTAssertThrowsError(try HubcapManifestArchive.unpack(invalid, references: []))
    }

    func testInstallCommitsFilesAndConfigBeforeActivationAndReusesDownloads() async throws {
        let root = try scratch()
        let archive = try zip(root)
        let lua = "addappid(42)\naddappid(123, 1, \"\(String(repeating: "a", count: 64))\")\nsetManifestid(123, \"456\")"
        let log = HubcapRequestLog()
        let api = client { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer smm_" + String(repeating: "0", count: 96))
            log.append(request.url!.path)
            return (200, request.url!.path.contains("/lua/") ? Data(lua.utf8) : archive)
        }
        let store = ConfigStore(configFile: root.appendingPathComponent("config.yaml"), backupDir: root.appendingPathComponent("backups"))
        let depot = root.appendingPathComponent("depotcache")
        var activations = 0
        let installer = HubcapStoreInstaller(client: api, store: store,
            luaDirectory: root.appendingPathComponent("lua"), depotCache: depot, apiKey: { "smm_" + String(repeating: "0", count: 96) }, activate: { appID in
                XCTAssertEqual(appID, 42)
                XCTAssertTrue(store.config.apps.contains(42))
                XCTAssertTrue(FileManager.default.fileExists(atPath: depot.appendingPathComponent("123_456.manifest").path))
                activations += 1
                if activations == 1 { throw HubcapStoreError(message: "Simulated delayed Steam refresh") }
            }, steamOwned: { _ in false })
        do { try await installer.install(appID: 42); XCTFail("Expected activation failure") } catch {}
        XCTAssertEqual(log.paths.count, 2)
        try await installer.install(appID: 42)
        XCTAssertEqual(log.paths.count, 2, "Retry must not consume additional Hubcap downloads")
        XCTAssertEqual(activations, 2)
        XCTAssertEqual(Set(log.paths), ["/api/v1/lua/42", "/api/v1/manifest/42"])
    }

    func testInstallWithSteamClosedCommitsConfigWithoutActivation() async throws {
        let root = try scratch()
        let archive = try zip(root)
        let lua = "addappid(43)\naddappid(123, 1, \"\(String(repeating: "a", count: 64))\")\nsetManifestid(123, \"456\")"
        let api = client { request in
            (200, request.url!.path.contains("/lua/") ? Data(lua.utf8) : archive)
        }
        let store = ConfigStore(configFile: root.appendingPathComponent("config.yaml"), backupDir: root.appendingPathComponent("backups"))
        let installer = HubcapStoreInstaller(client: api, store: store,
            luaDirectory: root.appendingPathComponent("lua"), depotCache: root.appendingPathComponent("depotcache"),
            apiKey: { "smm_" + String(repeating: "0", count: 96) },
            activate: { _ in XCTFail("Steam is closed; activation must not block adding") },
            steamOwned: { _ in nil })
        try await installer.install(appID: 43, steamRunning: false)
        XCTAssertTrue(store.config.apps.contains(43), "the config write adds the game while Steam is closed")
        XCTAssertEqual(installer.status(appID: 43, steamRoot: root)["configured"] as? Bool, true)
    }

    func testWrongAppLuaNeverUpdatesConfiguration() async throws {
        let root = try scratch()
        let archive = try zip(root)
        let api = client { request in
            (200, request.url!.path.contains("/lua/") ? Data("addappid(99)".utf8) : archive)
        }
        let store = ConfigStore(configFile: root.appendingPathComponent("config.yaml"), backupDir: root.appendingPathComponent("backups"))
        let installer = HubcapStoreInstaller(client: api, store: store, luaDirectory: root.appendingPathComponent("lua"),
            depotCache: root.appendingPathComponent("depotcache"), apiKey: { "smm_" + String(repeating: "0", count: 96) }, activate: { _ in XCTFail("Must not activate") }, steamOwned: { _ in nil })
        do { try await installer.install(appID: 42); XCTFail("Must reject mismatched Lua") }
        catch { XCTAssertTrue(error.localizedDescription.contains("different game")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("config.yaml").path))
    }

    func testFailedDownloadLeavesExistingConfigurationUntouched() async throws {
        let root = try scratch()
        let config = root.appendingPathComponent("config.yaml")
        let original = "Apps:\n  - 100\nPackageIds:\n  - 20200\n"
        try original.write(to: config, atomically: true, encoding: .utf8)
        let api = client { _ in (429, Data()) }
        let store = ConfigStore(configFile: config, backupDir: root.appendingPathComponent("backups"))
        let installer = HubcapStoreInstaller(client: api, store: store, luaDirectory: root.appendingPathComponent("lua"),
            depotCache: root.appendingPathComponent("depotcache"), apiKey: { "smm_" + String(repeating: "0", count: 96) }, activate: { _ in XCTFail("Must not activate") }, steamOwned: { _ in nil })
        do { try await installer.install(appID: 42); XCTFail("Must reject rate limiting") }
        catch { XCTAssertTrue(error.localizedDescription.lowercased().contains("limit")) }
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), original)
    }
    @MainActor
    func testStatusFlagsUnconfiguredSteamFamilyOwnedGame() async throws {
        let root = try scratch()
        let store = ConfigStore(
            configFile: root.appendingPathComponent("config.yaml"),
            backupDir: root.appendingPathComponent("backups"))
        let installer = HubcapStoreInstaller(
            client: client { _ in (200, Data()) }, store: store,
            steamOwned: { $0 == 220440 })

        let family = await installer.statusWithSteamOwnership(
            appID: 220440, name: "DMC: Devil May Cry", steamRoot: root)
        XCTAssertEqual(family["steamOwned"] as? Bool, true)
        XCTAssertEqual(family["configured"] as? Bool, false)
        XCTAssertEqual(family["installed"] as? Bool, false)

        let other = await installer.statusWithSteamOwnership(
            appID: 620, name: "Portal 2", steamRoot: root)
        XCTAssertNil(other["steamOwned"], "an unowned game stays addable")

        try store.mutate { $0.addApp(220440) }
        let configured = await installer.statusWithSteamOwnership(
            appID: 220440, name: "DMC: Devil May Cry", steamRoot: root)
        XCTAssertEqual(configured["configured"] as? Bool, true)
        XCTAssertNil(configured["steamOwned"],
                     "a configured macSteam game reads as subscribed because macSteam unlocks it")
    }

    @MainActor
    func testInstallRefusesSteamFamilyOwnedGameBeforeDownloading() async throws {
        let root = try scratch()
        let config = root.appendingPathComponent("config.yaml")
        let store = ConfigStore(
            configFile: config, backupDir: root.appendingPathComponent("backups"))
        var downloads = 0
        let api = client { _ in
            downloads += 1
            return (200, Data())
        }
        let installer = HubcapStoreInstaller(
            client: api, store: store,
            luaDirectory: root.appendingPathComponent("lua"),
            depotCache: root.appendingPathComponent("depotcache"),
            apiKey: { "smm_" + String(repeating: "0", count: 96) },
            activate: { _ in XCTFail("Must not activate a family-owned game") },
            steamOwned: { $0 == 220440 })

        do {
            try await installer.install(appID: 220440, name: "DMC: Devil May Cry")
            XCTFail("Steam Family owned game must not be added")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Steam library"))
            XCTAssertTrue(error.localizedDescription.contains("Family"))
        }
        XCTAssertEqual(downloads, 0, "must stop before requesting Lua or manifests")
        XCTAssertFalse(store.config.apps.contains(220440))
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
    }

}
