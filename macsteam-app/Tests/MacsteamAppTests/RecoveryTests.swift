import XCTest
@testable import MacsteamApp

final class RecoveryTests: XCTestCase {
    func testOnlyReleasePinnedSteamIsAccepted() {
        XCTAssertEqual(MacCrab.compatibleVersions, [PinnedManifest.version])
        XCTAssertFalse(MacCrab.compatibleVersions.contains("1797451042"))
    }

    func testBridgeplaySwitchKeepsCompanionLibrariesOnce() {
        let mac = "/Steam/macsteam.dylib", cloud = "/Steam/cloud_redirect.dylib"
        let engine = "/Steam/notproton.dylib"
        XCTAssertEqual(BridgeplaySteam.mergedLibraries(companions: [mac, cloud, engine], current: [engine, mac]),
                       [mac, cloud, engine])
    }

    func testBridgeplayMigrationDoesNotMoveNotProton() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = BridgeplayFiles(notProton: root.appendingPathComponent("notproton"),
                                    bridgeplay: root.appendingPathComponent("bridgeplay"))
        try FileManager.default.createDirectory(at: files.notProton, withIntermediateDirectories: true)
        let tools = files.notProton.appendingPathComponent("tools")
        try "notproton-26-stable".write(to: tools, atomically: true, encoding: .utf8)
        XCTAssertTrue(try files.keepApart())
        XCTAssertTrue(FileManager.default.fileExists(atPath: tools.path))
        XCTAssertEqual(try String(contentsOf: files.bridgeplay.appendingPathComponent(BridgeplayFiles.markerName), encoding: .utf8), "done\n")
    }

    func testBridgeplayMigrationRefusesLegacyEngine() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = BridgeplayFiles(notProton: root.appendingPathComponent("notproton"),
                                    bridgeplay: root.appendingPathComponent("bridgeplay"))
        try FileManager.default.createDirectory(at: files.notProton, withIntermediateDirectories: true)
        try "notproton-winehq-11".write(to: files.notProton.appendingPathComponent("tools"), atomically: true, encoding: .utf8)
        XCTAssertFalse(try files.keepApart())
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.bridgeplay.path))
    }
}
