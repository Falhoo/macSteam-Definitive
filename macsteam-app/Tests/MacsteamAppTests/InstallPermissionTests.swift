import XCTest
import Foundation
@testable import MacsteamApp

final class InstallPermissionTests: XCTestCase {
    func testPermissionPanes() {
        XCTAssertEqual(InstallPermission.appManagement.title, "App Management")
        XCTAssertEqual(InstallPermission.fullDiskAccess.title, "Full Disk Access")
        XCTAssertEqual(InstallPermission.appManagement.settingsURL.query, "Privacy_AppBundles")
        XCTAssertEqual(InstallPermission.fullDiskAccess.settingsURL.query, "Privacy_AllFiles")
        XCTAssertTrue(InstallPermission.appManagement.settingsURL.absoluteString
            .hasPrefix("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?"))
    }

    func testProtectedFileProbe() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("permission-probe-\(UUID()).txt")
        try Data("ok".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(InstallPermissionCheck.canOpen(file.path))
        XCTAssertFalse(InstallPermissionCheck.canOpen(file.path + ".missing"))
    }

    func testMissingProbeDoesNotClaimPermissionIsMissing() {
        // A Mac without the probe file cannot be checked from it, so don't block install.
        XCTAssertTrue(InstallPermissionCheck.hasFullDiskAccess(probe: "/nonexistent/\(UUID())/TCC.db"))
    }
}
