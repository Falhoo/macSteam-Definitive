import XCTest
@testable import MacsteamApp

@MainActor
final class StoreSteamFirstTests: XCTestCase {
    func testStoreWelcomeIsShownOncePerDefaultsSuite() {
        let suiteName = "store-welcome-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertFalse(StoreModel.isWelcomeSeen(in: defaults))
        StoreModel.markWelcomeSeen(in: defaults)
        XCTAssertTrue(StoreModel.isWelcomeSeen(in: defaults))
    }

    func testOpenLibraryLaunchesSteamWhenClosedThenOpensTheGamePage() async {
        var steps: [String] = []
        let opened = await SteamRestarter.openLibrary(
            appID: 620, name: "Portal 2",
            isSteamRunning: { false },
            launchSteam: { steps.append("launch"); return true },
            showPage: { steps.append("show"); return true },
            fallback: { _ in steps.append("fallback"); return true })
        XCTAssertTrue(opened)
        XCTAssertEqual(steps, ["launch", "show"], "a closed Steam is launched before the library page is shown")
    }

    func testOpenLibraryUsesTheRunningSteamWithoutLaunchingIt() async {
        var steps: [String] = []
        let opened = await SteamRestarter.openLibrary(
            appID: 620,
            isSteamRunning: { true },
            launchSteam: { steps.append("launch"); return true },
            showPage: { steps.append("show"); return true },
            fallback: { _ in steps.append("fallback"); return true })
        XCTAssertTrue(opened)
        XCTAssertEqual(steps, ["show"], "a running Steam is never restarted or relaunched")
    }

    func testOpenLibraryFallsBackToTheLibraryURLWhenSteamRejectsTheUIRequest() async {
        var fallbackURL: String?
        let opened = await SteamRestarter.openLibrary(
            appID: 620,
            isSteamRunning: { true },
            launchSteam: { XCTFail("Steam is already running"); return false },
            showPage: { false },
            fallback: { fallbackURL = $0; return true })
        XCTAssertTrue(opened)
        XCTAssertEqual(fallbackURL, "steam://nav/games/details/620")
    }

    func testOpenLibraryFailsWhenSteamCannotLaunchOrOpenThePage() async {
        let opened = await SteamRestarter.openLibrary(
            appID: 620,
            isSteamRunning: { false },
            launchSteam: { false },
            showPage: { XCTFail("Steam never started"); return false },
            fallback: { _ in XCTFail("no fallback without Steam"); return true })
        XCTAssertFalse(opened)
    }
}
