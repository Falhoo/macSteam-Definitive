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
}
