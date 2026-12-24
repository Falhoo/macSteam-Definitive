import Foundation
import Testing
@testable import OnlineFixApp

@Suite
struct RetiredLaunchContractTests {

    /// Older recipes may still contain a retired `launchTest` object. Decoding must
    /// ignore it rather than fail or bring a failed test back into the UI.
    @Test
    func aLegacyLaunchTestFieldIsIgnoredOnDecode() throws {
        let older: [String: Any] = [
            "appID": 2,
            "name": "Game",
            "installedAt": "2026-01-01T00:00:00Z",
            "packageName": "p",
            "findings": [],
            "entries": [],
            "removed": [],
            "keepRealAppID": false,
            "photonSwap": false,
            "picoPark2": false,
            "wineDLLs": [],
            "notes": [],
            "launchTest": ["outcome": "failed", "issueDetail": "old test"]
        ]
        let data = try JSONSerialization.data(withJSONObject: older)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(FixRecipe.self, from: data)
        #expect(decoded.appID == 2)
        #expect(decoded.name == "Game")
    }

    @Test
    func outcomeMessageDoesNotCarryRetiredTestFields() {
        let outcome = FixService.Outcome(installed: true, testNote: "Install finished.")
        #expect(outcome.message.contains("OnlineFix installed"))
        #expect(outcome.message.contains("Install finished."))
        #expect(!outcome.message.contains("OnlineFix launch test"))
    }
}
