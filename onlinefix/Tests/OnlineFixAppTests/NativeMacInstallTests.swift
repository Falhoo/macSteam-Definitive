// Direct native Mac installs: detect the Photon app id in the bundle, write the
// patch there, record a fix pack, and restore the game's own files on undo.
import Foundation
import Testing
@testable import OnlineFixApp

@Suite
struct NativeMacInstallTests {

    private let guid = "0f8c1e42-7d33-4b6a-9c21-5eb0a7f2d114"

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("native-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    private func guidBundle(in root: URL) throws -> URL {
        let app = root.appendingPathComponent("PhotonGame.app", isDirectory: true)
        let data = app.appendingPathComponent("Contents/Resources/Data", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let macos = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try Data("binary".utf8).write(to: macos.appendingPathComponent("PhotonGame"))
        var blob = Data("PhotonServerSettings".utf8)
        blob.append(contentsOf: [UInt8](repeating: 0, count: 8))
        blob.append(contentsOf: [0x24, 0, 0, 0])
        blob.append(Data(guid.utf8))
        blob.append(contentsOf: [0, 0, 0, 0])
        try blob.write(to: data.appendingPathComponent("resources.assets"))
        return app
    }

    private func picoBundle(in root: URL) throws -> URL {
        let app = root.appendingPathComponent("PICO PARK 2.app", isDirectory: true)
        let macos = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try Data("binary".utf8).write(to: macos.appendingPathComponent("Game"))
        let metadata = app.appendingPathComponent(
            PicoPark2Patch.dataPath + "/il2cpp_data/Metadata/global-metadata.dat")
        try FileManager.default.createDirectory(at: metadata.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(("1E1F1" + PicoPark2Patch.stockAppID + "1ms22.02.0").utf8).write(to: metadata)
        let binary = app.appendingPathComponent(PicoPark2Patch.binaryPath)
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var data = Data(repeating: 0, count: 0x1000)
        data.append(contentsOf: PicoPark2Patch.codeBefore)
        data.append(contentsOf: PicoPark2Patch.stockCode)
        data.append(contentsOf: PicoPark2Patch.codeAfter)
        try data.write(to: binary)
        let plist: [String: Any] = ["CFBundleIdentifier": PicoPark2Patch.bundleID,
                                    "CFBundleExecutable": "Game"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    private func text(_ url: URL) -> String {
        (try? String(decoding: Data(contentsOf: url), as: UTF8.self)) ?? ""
    }

    @Test
    func aPhotonMacBuildIsPatchedRecordedAndRestored() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try guidBundle(in: folder)
        let assets = app.appendingPathComponent("Contents/Resources/Data/resources.assets")

        let outcome = try FixService.installNativeMac(
            appID: 424242, name: "Photon Game", folder: folder, bundle: app, sign: { _ in })

        #expect(outcome.installed)
        #expect(!outcome.files.isEmpty)
        #expect(outcome.keepRealAppID == false)
        #expect(outcome.notes.contains { $0.contains("Photon app id") })
        #expect(text(assets).contains(PhotonIDs.realtime))
        #expect(!text(assets).contains(guid))
        let recipe = try #require(FixPack.read(in: folder))
        #expect(recipe.macBuild == true)
        #expect(recipe.picoPark2)
        #expect(recipe.keepRealAppID == false)

        let restored = try FixPack.undo(in: folder, sign: { _ in })
        #expect(restored > 0)
        #expect(text(assets).contains(guid))
        #expect(!text(assets).contains(PhotonIDs.realtime))
        #expect(!FixPack.hasPack(in: folder))
    }


    @Test
    func routingHonoursTheRecipesKeepRealChoiceForMacBuilds() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let installed = folder.appendingPathComponent("written.dat")
        try Data("fix".utf8).write(to: installed)
        var game = ManagedGame(id: 2644470, name: "PICO PARK 2")
        game.keepRealAppID = false
        let fix = FixRecord(id: 2644470, gameName: "PICO PARK 2", files: [installed.path])
        let entries = AppModel.routingEntries(games: [game], fixes: [fix])
        #expect(entries.count == 1)
        #expect(entries.first?.keepRealAppID == false)

        game.keepRealAppID = true
        let kept = AppModel.routingEntries(games: [game], fixes: [fix])
        #expect(kept.first?.keepRealAppID == true)
    }

    @Test
    func picoParkFallsBackToTheMacProfileWhenOriginalHashRejects() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try picoBundle(in: folder)
        let metadata = app.appendingPathComponent(
            PicoPark2Patch.dataPath + "/il2cpp_data/Metadata/global-metadata.dat")

        let outcome = try FixService.installNativeMac(
            appID: 2644470, name: "PICO PARK 2", folder: folder, bundle: app, sign: { _ in })

        #expect(outcome.installed)
        #expect(text(metadata).contains(PicoPark2Patch.photonAppID))
        #expect(outcome.notes.contains { $0.contains("Photon app id") })
        #expect(try FixPack.undo(in: folder, sign: { _ in }) > 0)
        #expect(text(metadata).contains(PicoPark2Patch.stockAppID))
    }
}
