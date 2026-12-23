import XCTest
@testable import MacsteamApp

final class SteamUICompatTests: XCTestCase {
    func testReadsAppIDFromTrackingComment() {
        let target = "data:text/html,%3Cbody%3E%3C%2Fbody%3E%3C!--tracking:abc123:/library/app/620--%3E"
        XCTAssertEqual(SteamUICompat.libraryAppID(inTrackingTargetURLs: [target]), 620)
    }

    func testSkipsMalformedOrUnrelatedTargets() {
        let targets = [
            "data:text/html,%3C!--not-tracking:/library/app/42--%3E",
            "data:text/html,%3C!--tracking:x:/library/app/123abc--%3E",
            "data:text/html,%3C!--tracking:y:/other/library/app/77--%3E",
            "data:text/html,%3Cdiv%3E/library/app/88%3C/div%3E",
            "data:text/html,%3C!--tracking:z:/library/app/620?tab=achievements--%3E",
        ]
        XCTAssertEqual(SteamUICompat.libraryAppID(inTrackingTargetURLs: targets), 620)
    }

    func testAmbiguousTrackingTargetsDoNotConfirmNavigation() {
        let targets = [
            "data:text/html,%3C!--tracking:a:/library/app/620--%3E",
            "data:text/html,%3C!--tracking:b:/library/app/621--%3E",
        ]
        XCTAssertNil(SteamUICompat.libraryAppID(inTrackingTargetURLs: targets))
    }

    func testParsesSubscribedIDsAndRejectsMalformedAnswers() {
        XCTAssertEqual(
            SteamUICompat.parseSubscribedAppIDs("[220440, 620]", requested: [220440, 4000]),
            [220440])
        XCTAssertNil(SteamUICompat.parseSubscribedAppIDs("", requested: [220440]))
        XCTAssertNil(SteamUICompat.parseSubscribedAppIDs("not json", requested: [220440]))
    }
}
