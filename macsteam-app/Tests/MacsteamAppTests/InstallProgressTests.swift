import XCTest
@testable import MacsteamApp

final class InstallProgressTests: XCTestCase {
    func testNotProtonStagesAreFullDescriptions() {
        XCTAssertEqual(InstallModel.notProtonStage("Staging components"),
                       "Staging NotProton components and compatibility tools…")
        XCTAssertEqual(InstallModel.notProtonStage("Installing signatures"),
                       "Installing the Steam signature databases for NotProton…")
        XCTAssertEqual(InstallModel.notProtonStage("Setting up compatibility tool"),
                       "Setting up the NotProton compatibility tool with CrossOver…")
        XCTAssertEqual(InstallModel.notProtonStage("Downloading 2 files (12 MB)"),
                       "Downloading 2 files (12 MB)…")
        XCTAssertEqual(InstallModel.notProtonStage("Unknown step"),
                       "NotProton: Unknown step…")
    }

    func testMacSteamStagesAreFullDescriptions() {
        XCTAssertEqual(InstallModel.macSteamStage("Quitting Steam"),
                       "Closing Steam so the bundle can be refreshed…")
        XCTAssertEqual(InstallModel.macSteamStage("Installing the clean Steam"),
                       "Installing the refreshed Steam bundle…")
        XCTAssertEqual(InstallModel.macSteamStage("Downloading 3 client files from Valve (42 MB)"),
                       "Downloading 3 client files from Valve (42 MB)…")
        XCTAssertEqual(InstallModel.macSteamStage(""),
                       "Updating the Steam bundle…")
    }
}
