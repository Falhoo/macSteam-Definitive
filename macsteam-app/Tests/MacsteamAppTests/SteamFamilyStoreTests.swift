import XCTest
@testable import MacsteamApp

@MainActor
final class SteamFamilyStoreTests: XCTestCase {
    func testStoreAddRefusesSteamFamilyOwnedGame() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("store-family-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let store = ConfigStore(
            configFile: root.appendingPathComponent("config.yaml"),
            backupDir: root.appendingPathComponent("backups"))
        let model = StoreModel(store: store, onConfigChanged: {},
                               steamOwned: { $0 == 220440 })

        model.add(appID: 220440, name: "DMC: Devil May Cry")
        for _ in 0..<40 where model.addingAppID != nil {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertNil(model.addingAppID)
        XCTAssertTrue(model.detailSteamOwned)
        XCTAssertFalse(model.canAdd(appID: 220440))
        XCTAssertTrue(model.addStatus.contains("Steam library"))
        XCTAssertTrue(model.addStatus.contains("Family"))
        XCTAssertTrue(store.config.apps.isEmpty)
    }
}
