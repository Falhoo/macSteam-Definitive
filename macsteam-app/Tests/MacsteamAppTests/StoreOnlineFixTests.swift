import XCTest
import OnlineFixApp
@testable import MacsteamApp

@MainActor
final class StoreOnlineFixTests: XCTestCase {
    private var savedProvider: LuaProvider!

    override func setUp() async throws {
        try await super.setUp()
        savedProvider = LuaProvider.current
        LuaProvider.current = .hubcap
    }

    override func tearDown() async throws {
        LuaProvider.current = savedProvider
        try await super.tearDown()
    }

    private func model() throws -> StoreModel {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("store-onlinefix-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
        let store = ConfigStore(configFile: scratch.appendingPathComponent("config.yaml"),
                                backupDir: scratch.appendingPathComponent("backups"))
        return StoreModel(store: store, onConfigChanged: {})
    }

    private func status(inList: Bool, fixInstalled: Bool, keepReal: Bool = false) throws
        -> OnlineFixStoreStatus {
        try StoreModel.testStatus(inList: inList, fixInstalled: fixInstalled, keepReal: keepReal)
    }

    func testInstalledFixOffersInstallAgainAndUninstall() throws {
        let model = try self.model()
        model.applyOnlineStatusForTesting(try status(inList: true, fixInstalled: true),
                                          probe: nil)
        XCTAssertEqual(model.onlineInstallTitle, "Install again")
        XCTAssertTrue(model.canInstallOnlineFix)
        XCTAssertTrue(model.canUninstallOnlineFix)
    }

    func testNoFixGameIsInstallableAndInstalledSpacewarRouteOffersBothActions() throws {
        let model = try self.model()
        let noFix = StoreModel.OnlineProbe(available: false, gdk: false, folder: nil)

        model.applyOnlineStatusForTesting(try status(inList: false, fixInstalled: false), probe: noFix)
        XCTAssertEqual(model.onlineInstallTitle, "Install")
        XCTAssertTrue(model.canInstallOnlineFix,
                      "a missing OnlineFix upload must not disable Install")
        XCTAssertTrue(model.onlineInstallHelp.contains("Spacewar (480)"))

        model.applyOnlineStatusForTesting(try status(inList: true, fixInstalled: false), probe: noFix)
        XCTAssertTrue(model.onlineNoFixRouted)
        XCTAssertEqual(model.onlineInstallTitle, "Install again")
        XCTAssertTrue(model.canInstallOnlineFix)
        XCTAssertTrue(model.canUninstallOnlineFix)
    }

    func testTemporaryProbeErrorDoesNotPretendTheGameHasNoOnlineFix() throws {
        let model = try self.model()
        let failed = StoreModel.OnlineProbe(available: false, gdk: false,
                                            folder: nil, confirmed: false)
        model.applyOnlineStatusForTesting(try status(inList: true, fixInstalled: false), probe: failed)
        XCTAssertFalse(model.onlineNoFixRouted)
        XCTAssertEqual(model.onlineInstallTitle, "Install")
        XCTAssertFalse(model.canInstallOnlineFix,
                       "retry the probe rather than silently falling back to Spacewar")
        XCTAssertTrue(model.onlineStateText.contains("Could not check online-fix.me"))
    }
}
