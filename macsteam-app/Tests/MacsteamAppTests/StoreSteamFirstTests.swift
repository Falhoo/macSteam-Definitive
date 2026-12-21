import XCTest
@testable import MacsteamApp

@MainActor
final class StoreSteamFirstTests: XCTestCase {
    func testSteamFirstMessageMatchesTheStoreCopy() {
        XCTAssertEqual(StoreModel.steamFirstMessage,
                       "please have steam open first, it helps load achivements, trust me")
        XCTAssertNil(StoreModel.steamFirstBlockMessage(isSteamRunning: true))
        XCTAssertEqual(StoreModel.steamFirstBlockMessage(isSteamRunning: false),
                       StoreModel.steamFirstMessage)
    }

    func testStoreWelcomeIsShownOncePerDefaultsSuite() {
        let suiteName = "store-welcome-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertFalse(StoreModel.isWelcomeSeen(in: defaults))
        StoreModel.markWelcomeSeen(in: defaults)
        XCTAssertTrue(StoreModel.isWelcomeSeen(in: defaults))
    }
}
