import Foundation
import Testing
@testable import OnlineFixApp

@Suite(.serialized)
struct AutomaticInstallTests {
    private var vendor: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("vendor/photon", isDirectory: true)
    }

    private func run(_ tool: String, _ args: [String]) throws {
        let r = Shell.run(tool, args)
        guard r.code == 0 else {
            throw ManagerError("\(tool) failed: \((r.err + r.out).suffix(500))")
        }
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test @MainActor
    func stagedNativeSessionInstallsWithoutAnyWindow() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("of-auto-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let package = root.appendingPathComponent("package", isDirectory: true)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try fm.copyItem(at: vendor.appendingPathComponent("winmm.dll"),
                        to: package.appendingPathComponent("winmm.dll"))
        try fm.copyItem(at: vendor.appendingPathComponent("winmm.dll"),
                        to: package.appendingPathComponent("steam_api64.dll"))
        try write("""
        [Main]
        RealAppId=1234567
        FakeAppId=480
        PhotonIntegration=true
        """, to: package.appendingPathComponent("OnlineFix.ini"))

        let gameFolder = root.appendingPathComponent("Game", isDirectory: true)
        let bundle = gameFolder.appendingPathComponent("Game.app", isDirectory: true)
        let frameworks = bundle.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        let macos = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        try write("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleExecutable</key><string>Game</string>
        <key>CFBundleIdentifier</key><string>test.auto.game</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        </dict></plist>
        """, to: bundle.appendingPathComponent("Contents/Info.plist"))
        let apiSource = root.appendingPathComponent("native_api.c")
        try write("int SteamAPI_GetHSteamUser(void) { return 7; }\nint OnlineFix(void) { return 1; }\n",
                  to: apiSource)
        let originalAPI = frameworks.appendingPathComponent("libsteam_api.dylib")
        try run("/usr/bin/clang", ["-arch", "arm64", "-dynamiclib",
                                   "-install_name", "@rpath/libsteam_api.dylib",
                                   "-o", originalAPI.path, apiSource.path])
        let mainSource = root.appendingPathComponent("main.c")
        try write("""
        #include <stdio.h>
        int SteamAPI_GetHSteamUser(void);
        int main(void) { printf("%d\\n", SteamAPI_GetHSteamUser()); return 0; }
        """, to: mainSource)
        let originalExec = macos.appendingPathComponent("Game")
        try run("/usr/bin/clang", ["-arch", "arm64", "-o", originalExec.path, mainSource.path,
                                   "-L", frameworks.path, "-lsteam_api",
                                   "-Wl,-rpath,@executable_path/../Frameworks"])
        try run("/usr/bin/codesign", ["-f", "-s", "-", bundle.path])

        let session = try DLLToDylib.makeSession(
            appID: 424249, name: "Auto Game", packageRoot: package,
            gameFolder: gameFolder,
            outputRoot: root.appendingPathComponent("converted", isDirectory: true))
        let model = AppModel()
        let game = ManagedGame(id: 424249, name: "Auto Game")
        let recorder = InstallProgressTestRecorder()
        let relay = InstallProgressRelay { text, fraction in
            recorder.record(text, fraction)
        }
        let result = try await model.installStagedSession(session, game: game, relay: relay)
        #expect(result.installed)
        #expect(DLLToDylib.hasConversion(in: bundle))
        let dylibs = try fm.contentsOfDirectory(
            atPath: bundle.appendingPathComponent("Contents/Frameworks/OnlineFixDylibs").path)
        #expect(dylibs.contains("winmm.dylib"))
        #expect(dylibs.contains("conversion.json"))
        let updates = recorder.snapshot()
        #expect(updates.last?.1 == 1.0)
        #expect(updates.contains { $0.1 != nil && $0.1! > 0 && $0.1! < 1 })
        // The original main executable is wrapped and backed up, so uninstall can restore it.
        #expect(fm.fileExists(atPath: originalExec.path + ".onlinefix-backup"))
        #expect(fm.fileExists(atPath: originalAPI.path + ".onlinefix-backup"))
    }
}

private final class InstallProgressTestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [(String, Double?)] = []

    func record(_ text: String, _ fraction: Double?) {
        lock.lock()
        storage.append((text, fraction))
        lock.unlock()
    }

    func snapshot() -> [(String, Double?)] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
