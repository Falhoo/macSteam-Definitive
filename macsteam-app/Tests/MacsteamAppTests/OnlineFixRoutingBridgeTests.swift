import XCTest
@testable import MacsteamApp
import OnlineFixApp

@MainActor
final class OnlineFixRoutingBridgeTests: XCTestCase {
    private func entry(_ id: Int, name: String, keepRealAppID: Bool = true) -> RoutingEntry {
        RoutingEntry(appID: id, name: name, hasFix: true,
                     keepRealAppID: keepRealAppID,
                     startupAppID: true, overlayAppID: false,
                     inputAppID: true, statsAppID: false)
    }

    func testSteamFamilyOwnedEntryKeepsRoutingOptionsWithoutJoiningApps() {
        var cfg = MacsteamConfig()
        let entries = [
            entry(220440, name: "DMC: Devil May Cry"),
            entry(4000, name: "Garry's Mod", keepRealAppID: false),
        ]

        let changed = OnlineFixRoutingBridge.merge(
            entries, into: &cfg, excludingNewApps: [220440], writeRoutingFile: false)

        XCTAssertTrue(changed)
        XCTAssertFalse(cfg.apps.contains(220440), "a Steam Family copy must not be added again")
        XCTAssertTrue(cfg.apps.contains(4000))
        XCTAssertEqual(cfg.onlineFixGames[220440]?.keepRealAppID, true)
        XCTAssertEqual(cfg.onlineFixGames[4000]?.keepRealAppID, false)
        XCTAssertEqual(cfg.onlineFixGames[4000]?.overlayAppID, false)
        XCTAssertEqual(cfg.appNames[4000], "Garry's Mod")
    }

    func testProtectedNewAppsUsesSubscriptionAndDefersUnknownAnswers() {
        let entries = [
            entry(220440, name: "DMC: Devil May Cry"),
            entry(4000, name: "Garry's Mod"),
        ]

        XCTAssertEqual(
            OnlineFixRoutingBridge.protectedNewApps(
                entries, configuredApps: [4000], subscribed: [220440]),
            [220440])
        XCTAssertEqual(
            OnlineFixRoutingBridge.protectedNewApps(
                entries, configuredApps: [], subscribed: [220440]),
            [220440])
        XCTAssertEqual(
            OnlineFixRoutingBridge.protectedNewApps(
                entries, configuredApps: [], subscribed: nil),
            [220440, 4000],
            "when Steam cannot be asked, no new app is appended automatically")
        XCTAssertEqual(
            OnlineFixRoutingBridge.protectedNewApps(
                entries, configuredApps: [], subscribed: []),
            [])
    }
}
