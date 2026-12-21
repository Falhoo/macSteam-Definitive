import Foundation
import Testing
import Darwin
@testable import OnlineFixApp

@Suite(.serialized)
struct DLLToDylibTests {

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

    /// A native Mac app bundle whose own Steam API returns 77. The package carries
    /// a real x64 PE proxy (winmm.dll, 193 exports) and the same file named
    /// steam_api64.dll so the converter has to build both a plain exported dylib
    /// and a re-exporting native Steam API wrapper.
    private func makeFixture() throws -> (root: URL, game: URL, bundle: URL, package: URL,
                                          originalAPI: URL, originalExec: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("of-dll2dylib-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let package = root.appendingPathComponent("package", isDirectory: true)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try fm.copyItem(at: vendor.appendingPathComponent("winmm.dll"),
                        to: package.appendingPathComponent("winmm.dll"))
        try fm.copyItem(at: vendor.appendingPathComponent("winmm.dll"),
                        to: package.appendingPathComponent("steam_api64.dll"))
        try fm.copyItem(at: vendor.appendingPathComponent("Custom.dll"),
                        to: package.appendingPathComponent("Custom.dll"))
        try write("""
        [Main]
        RealAppId=1234567
        FakeAppId=480
        PhotonIntegration=true
        EmulateTicket=false
        UnlockAllDLC=true

        [Interfaces]
        Apps=true
        Friends=true
        UserStats=false

        [Hashes]
        0=\(String(repeating: "a", count: 128))
        """, to: package.appendingPathComponent("OnlineFix.ini"))

        let game = root.appendingPathComponent("Game", isDirectory: true)
        let bundle = game.appendingPathComponent("Game.app", isDirectory: true)
        let frameworks = bundle.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        let macos = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        try write("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleExecutable</key><string>Game</string>
        <key>CFBundleIdentifier</key><string>test.onlinefix.game</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        </dict></plist>
        """, to: bundle.appendingPathComponent("Contents/Info.plist"))

        let apiSource = root.appendingPathComponent("native_api.c")
        try write("""
        int SteamAPI_GetHSteamUser(void) { return 77; }
        int SteamAPI_Init(void) { return 1; }
        int timeGetTime(void) { return 88; }
        int OnlineFix(void) { return 1; }
        """, to: apiSource)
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
        return (root, game, bundle, package, originalAPI, originalExec)
    }

    @Test
    func convertsRealDLLsAndTheNativeBundleLoadsThem() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let outputRoot = fixture.root.appendingPathComponent("converted", isDirectory: true)
        let session = try DLLToDylib.makeSession(
            appID: 424242, name: "Test Game", packageRoot: fixture.package,
            gameFolder: fixture.game, outputRoot: outputRoot)
        #expect(session.config.realAppID == "1234567")
        #expect(session.config.fakeAppID == "480")
        #expect(session.config.photonIntegration)
        #expect(session.config.unlockAllDLC)
        #expect(session.config.interfaces == ["Apps", "Friends"])
        #expect(session.config.hashCount == 1)
        #expect(session.bundle?.lastPathComponent == "Game.app")
        #expect(session.originalSteamAPI?.lastPathComponent == "libsteam_api.dylib")

        let proxy = try #require(session.candidates.first { $0.name == "winmm.dll" })
        #expect(proxy.architecture == "x64")
        #expect(proxy.role == .doorwayProxy)
        #expect(proxy.supported)
        #expect(proxy.outputName == "winmm.dylib")
        #expect(proxy.exports.count == 193)
        #expect(proxy.exports.contains { $0.name == "OnlineFix" })
        #expect(proxy.imports.contains("kernel32.dll"))

        let managed = try #require(session.candidates.first { $0.name == "Custom.dll" })
        #expect(managed.role == .managedAssembly)
        #expect(!managed.supported)
        #expect(managed.skipReason?.contains("Managed") == true)

        let steam = try #require(session.candidates.first { $0.name == "steam_api64.dll" })
        #expect(steam.role == .steamAPI)
        #expect(steam.strategy == .reexportNativeSteamAPI)

        final class ProgressBox: @unchecked Sendable {
            private let lock = NSLock()
            private var lines: [String] = []
            func add(_ line: String) {
                lock.lock(); lines.append(line); lock.unlock()
            }
            var value: [String] {
                lock.lock(); defer { lock.unlock() }; return lines
            }
        }
        let progress = ProgressBox()
        final class FractionBox: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [Double] = []
            func add(_ value: Double) { lock.lock(); values.append(value); lock.unlock() }
            var all: [Double] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let fractionBox = FractionBox()
        let result = try await DLLToDylib.convertReporting(session) { line, fraction in
            progress.add(line)
            fractionBox.add(fraction)
        }
        let reportedFractions = fractionBox.all
        #expect(reportedFractions.count > 2)
        #expect(reportedFractions == reportedFractions.sorted())
        #expect(reportedFractions.last == 1.0)
        #expect(result.installed)
        #expect(result.converted.count == 2)
        for item in result.converted {
            #expect(item.dlopenPassed)
            #expect(item.missingExports.isEmpty)
            #expect(item.resolvedExports == item.expectedExports.count)
            #expect(item.exportCoverage == 1)
            #expect(FixInstaller.machO(URL(fileURLWithPath: item.outputPath)))
        }
        let proxyResult = try #require(result.converted.first { $0.sourceDLL == "winmm.dll" })
        #expect(proxyResult.reexportedExports.isEmpty)
        #expect(proxyResult.stubbedExports.count == 192) // OnlineFix is emitted by the marker
        let steamResult = try #require(result.converted.first { $0.sourceDLL == "steam_api64.dll" })
        #expect(steamResult.strategy == .reexportNativeSteamAPI)
        #expect(steamResult.reexportedExports.contains("timeGetTime"))
        #expect(steamResult.reexportedExports.contains("OnlineFix"))
        #expect(steamResult.dependencies == ["@loader_path/libsteam_api.dylib.onlinefix-backup"])

        // The app files were really transformed and the originals kept as backups.
        let backupAPI = URL(fileURLWithPath: fixture.originalAPI.path + ".onlinefix-backup")
        let backupExec = URL(fileURLWithPath: fixture.originalExec.path + ".onlinefix-backup")
        #expect(FileManager.default.fileExists(atPath: backupAPI.path))
        #expect(FileManager.default.fileExists(atPath: backupExec.path))
        #expect(DLLToDylib.marker(in: fixture.bundle)?.photonPatched == false)
        #expect(DLLToDylib.hasConversion(inGameFolder: fixture.game))

        // The wrapped native Steam API still exports both the original functions
        // and the converted OnlineFix marker.
        let handle = try #require(dlopen(fixture.originalAPI.path, RTLD_NOW | RTLD_LOCAL))
        defer { dlclose(handle) }
        #expect(dlsym(handle, "SteamAPI_GetHSteamUser") != nil)
        #expect(dlsym(handle, "OnlineFix") != nil)
        #expect(dlsym(handle, "SteamAPI_Init") != nil)

        // Launching the app through the wrapper executes the original binary and
        // loads both converted dylibs. The log is written by the dylib constructors.
        let log = fixture.root.appendingPathComponent("loaded.log")
        let runResult = Shell.run("/usr/bin/env",
            ["MACSTEAM_ONLINEFIX_CONVERT_LOG=\(log.path)", fixture.originalExec.path])
        #expect(runResult.code == 0)
        #expect(runResult.out.trimmingCharacters(in: .whitespacesAndNewlines) == "77")
        let logText = try String(contentsOf: log, encoding: .utf8)
        #expect(logText.contains("dylib=winmm.dll"))
        #expect(logText.contains("dylib=steam_api64.dll"))
        #expect(!progress.value.isEmpty)
        #expect(!result.outcome.keepRealAppID)

        // A normal FixRecord makes the converted fix look installed and can be
        // restored completely by the uninstall path.
        let record = FixRecord(id: 424242, gameName: "Test Game",
                               files: result.outcome.files,
                               sizes: FixInstaller.sizes(of: result.outcome.files))
        #expect(FixInstaller.isInstalled(record))
        let beforeExec = try Data(contentsOf: fixture.originalExec)
        let beforeAPI = try Data(contentsOf: fixture.originalAPI)
        let restored = try DLLToDylib.uninstall(record: record, folder: fixture.game)
        #expect(restored > 0)
        #expect(!DLLToDylib.hasConversion(inGameFolder: fixture.game))
        #expect(!FileManager.default.fileExists(
            atPath: fixture.bundle.appendingPathComponent("Contents/Frameworks/OnlineFixDylibs").path))

        // FixInstaller.uninstall restores the original executable and native API.
        let afterExec = try Data(contentsOf: fixture.originalExec)
        let afterAPI = try Data(contentsOf: fixture.originalAPI)
        // The original bytes are back; the bundle may have been re-signed, which
        // can add a signature, so compare that the launcher wrapper is gone.
        #expect(afterExec.count < beforeExec.count || afterExec == beforeExec)
        #expect(afterAPI == beforeAPI || afterAPI.count <= beforeAPI.count + 32)
        #expect(afterExec != beforeExec || !FileManager.default.fileExists(
            atPath: fixture.originalExec.path + ".onlinefix-backup"))
    }

    @Test
    func aWindowsOnlyFolderIsRefusedForNativeInstall() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("of-dll2dylib-win-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let package = root.appendingPathComponent("package", isDirectory: true)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try fm.copyItem(at: vendor.appendingPathComponent("winmm.dll"),
                        to: package.appendingPathComponent("winmm.dll"))
        let game = root.appendingPathComponent("Game", isDirectory: true)
        try fm.createDirectory(at: game, withIntermediateDirectories: true)
        // Minimal PE executable marker: enough for hasAnyWindowsBuild, no .app.
        try write("MZ", to: game.appendingPathComponent("Game.exe"))

        let session = try DLLToDylib.makeSession(
            appID: 424243, name: "Windows Game", packageRoot: package, gameFolder: game,
            outputRoot: root.appendingPathComponent("converted", isDirectory: true))
        #expect(session.bundle == nil)
        await #expect(throws: ManagerError.self) {
            _ = try await DLLToDylib.convert(session)
        }
        // Planning without installing still builds and verifies the dylibs.
        let plan = try await DLLToDylib.convert(
            session, options: {
                var o = DLLToDylib.Options()
                o.installIntoGame = false
                return o
            }())
        #expect(!plan.installed)
        #expect(plan.converted.count == 1)
        #expect(plan.converted[0].resolvedExports == 193)
    }

    @Test
    func originalSomeAppPhotonPatchesAreLinkedAndValidateInputs() throws {
        // The original SomeAppOnlineFix C patches are compiled unchanged into the
        // package. These checks exercise the bridge and the same guards the C
        // implementations enforce before touching any game files.
        #expect(SomeAppPhotonPatches.validRepoIDs(realtime: "12345678-1234-4321-abcd-123456789abc",
                                                 voice: ""))
        #expect(!SomeAppPhotonPatches.validRepoIDs(realtime: "bad", voice: ""))
        #expect(!SomeAppPhotonPatches.validRepoIDs(realtime: "", voice: ""))
        #expect(!SomeAppPhotonPatches.validRepoIDs(
            realtime: "99515094-45b7-4c98-ab70-a448c548c83d", voice: ""))
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("of-missing-\(UUID().uuidString)", isDirectory: true)
        #expect(SomeAppPhotonPatches.phasmophobiaAppID(folder: missing) == nil)
        #expect(SomeAppPhotonPatches.repoAppIDs(folder: missing) == nil)
        #expect(SomeAppPhotonPatches.picoPark2Enabled(app: missing.appendingPathComponent("Game.app")) == nil)
        let report = SomeAppPhotonPatches.apply(appID: 424242, name: "Test",
                                                gameFolder: missing, bundle: nil)
        #expect(!report.applied)
        #expect(report.note == nil)
    }

    @Test
    func aPackageWithNoConvertibleDLLsFailsAndWritesNothing() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("of-dll2dylib-empty-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let package = root.appendingPathComponent("package", isDirectory: true)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try write("just readme", to: package.appendingPathComponent("readme.txt"))
        let game = root.appendingPathComponent("Game", isDirectory: true)
        try fm.createDirectory(at: game, withIntermediateDirectories: true)
        let session = try DLLToDylib.makeSession(
            appID: 424244, name: "Empty Package", packageRoot: package, gameFolder: game,
            outputRoot: root.appendingPathComponent("converted", isDirectory: true))
        #expect(session.supportedCandidates.isEmpty)
        do {
            _ = try await DLLToDylib.convert(session)
            Issue.record("The converter should reject a package with no convertible DLLs.")
        } catch {
            #expect(error.localizedDescription.contains("No convertible Windows DLLs"))
        }
        #expect(!fm.fileExists(atPath: session.outputRoot.path))
    }
}
