import XCTest
@testable import OnlineFixApp

final class TerrariaServerPatchTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("terraria-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func writeLauncher(_ text: String, name: String = "TerrariaServer") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private let sample = "#!/bin/bash\n# MonoKickstart Shell Script\n./TerrariaServer.bin.osx \"$@\"\n"

    func testEnableInsertsUnsetAndKeepsBackup() throws {
        let url = try writeLauncher(sample)
        let state = TerrariaServerPatch.state(in: folder)
        XCTAssertTrue(state.canPatch)
        XCTAssertFalse(state.isPatched)

        try TerrariaServerPatch.setEnabled(true, in: folder)
        let patched = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(patched.hasPrefix("#!/bin/bash\n# OnlineFix: Terraria server environment fix\n"))
        XCTAssertTrue(patched.contains("unset DYLD_INSERT_LIBRARIES STEAM_DYLD_INSERT_LIBRARIES"))

        let backup = try String(contentsOf: URL(fileURLWithPath: url.path + ".onlinefix-backup"), encoding: .utf8)
        XCTAssertEqual(backup, sample)
        XCTAssertTrue(TerrariaServerPatch.state(in: folder).isPatched)
    }

    func testDisableRestoresOriginalAndRemovesBackup() throws {
        let url = try writeLauncher(sample)
        try TerrariaServerPatch.setEnabled(true, in: folder)
        try TerrariaServerPatch.setEnabled(false, in: folder)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), sample)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path + ".onlinefix-backup"))
        XCTAssertFalse(TerrariaServerPatch.state(in: folder).isPatched)
    }

    func testUnsupportedLauncherIsNotPatched() throws {
        _ = try writeLauncher("#!/bin/sh\necho hello\n")
        XCTAssertThrowsError(try TerrariaServerPatch.setEnabled(true, in: folder))
    }

    func testMissingLauncher() {
        XCTAssertNil(TerrariaServerPatch.state(in: folder).script)
    }
}
