// The DLL preferences live in a NotProton plugin row now, because a launch-option
// value is split by Steam at every `;` and Wine then took its own steam_api64.dll.
import XCTest
@testable import OnlineFixApp

final class PluginOverridesTests: XCTestCase {

    private let appID = 9_999_001

    override func tearDown() {
        _ = PluginOverrides.clear(appID: appID)
        super.tearDown()
    }

    func testNamesComeOutOfTheAssignments() {
        XCTAssertEqual(
            PluginOverrides.names(from: ["WINEDLLOVERRIDES=steam_api64=n", "WINEDLLOVERRIDES=winmm=n,b"]),
            ["steam_api64", "winmm"])
        XCTAssertEqual(PluginOverrides.names(from: []), [])
    }

    func testARowIsWrittenAndReadBack() {
        let names = ["steam_api64", "onlinefix64", "winmm"]
        XCTAssertFalse(PluginOverrides.has(appID: appID, names: names))

        XCTAssertTrue(PluginOverrides.apply(appID: appID, names: names))
        let file = PluginOverrides.file(appID: appID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(PluginOverrides.has(appID: appID, names: names))

        // Order does not matter, a missing name does.
        XCTAssertTrue(PluginOverrides.has(appID: appID, names: names.reversed()))
        XCTAssertFalse(PluginOverrides.has(appID: appID, names: ["steam_api64"]))

        // The file is what NotProton's reader expects: a plugin id, the app, the
        // overrides, and the row switched on.
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        XCTAssertTrue(text.contains("[NOTPROTON_ONLINEFIX_\(appID)]"))
        XCTAssertTrue(text.contains("apps = \(appID)"))
        XCTAssertTrue(text.contains("overrides = steam_api64;onlinefix64;winmm"))
        XCTAssertTrue(text.contains("on = 1"))

        // Removing it takes the row away.
        XCTAssertTrue(PluginOverrides.clear(appID: appID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(PluginOverrides.has(appID: appID, names: names))
    }

    func testAnEmptyListIsNothingToDo() {
        XCTAssertTrue(PluginOverrides.has(appID: appID, names: []))
        XCTAssertTrue(PluginOverrides.apply(appID: appID, names: []))
        XCTAssertFalse(FileManager.default.fileExists(atPath: PluginOverrides.file(appID: appID).path))
    }

    func testPruneKeepsWhatIsStillInstalled() {
        let keep = appID, drop = appID + 1
        _ = PluginOverrides.apply(appID: keep, names: ["steam_api64"])
        _ = PluginOverrides.apply(appID: drop, names: ["steam_api64"])
        defer { _ = PluginOverrides.clear(appID: drop) }

        PluginOverrides.prune(keep: [keep])
        XCTAssertTrue(FileManager.default.fileExists(atPath: PluginOverrides.file(appID: keep).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: PluginOverrides.file(appID: drop).path))
    }
}
