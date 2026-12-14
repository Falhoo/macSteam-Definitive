// The pair line the feed carries, and what the page makes of it.
import XCTest
@testable import MacsteamApp

final class ComponentsTests: XCTestCase {

    private let notes = "components: NotProton 1.3.2, MacGameFix 2.0.4\nThen the usual release notes."

    func testThePairIsReadOffTheFirstLine() {
        let pair = Components.components(in: notes)
        XCTAssertEqual(pair.notProton, "1.3.2")
        XCTAssertEqual(pair.macGameFix, "2.0.4")
        XCTAssertNil(Components.components(in: "no pair here").notProton)
    }

    func testStates() {
        let same = Components.Release(version: "0.9.0", notProton: "1.3.1", macGameFix: "2.0.4")
        let newer = Components.Release(version: "1.0.0", notProton: "1.3.2", macGameFix: "2.0.5")

        // The same pair: nothing to say.
        XCTAssertEqual(Components.state(carried: "1.3.1", release: same, component: \.notProton),
                       .current("1.3.1"))
        XCTAssertFalse(Components.state(carried: "1.3.1", release: same,
                                        component: \.notProton).isNewer)

        // A newer one, named with the app that brings it.
        XCTAssertEqual(Components.state(carried: "1.3.1", release: newer, component: \.notProton),
                       .newer(carried: "1.3.1", release: "1.3.2", app: "1.0.0"))
        XCTAssertEqual(Components.state(carried: "2.0.4", release: newer, component: \.macGameFix),
                       .newer(carried: "2.0.4", release: "2.0.5", app: "1.0.0"))

        // No answer from the feed, or no version in this build: no news.
        XCTAssertEqual(Components.state(carried: "1.3.1", release: nil, component: \.notProton),
                       .current("1.3.1"))
        XCTAssertEqual(Components.state(carried: nil, release: newer, component: \.notProton), .unknown)
    }
}
