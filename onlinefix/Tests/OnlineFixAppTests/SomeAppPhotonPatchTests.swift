// The original SomeAppOnlineFix C patches remain linked into OnlineFixApp and
// preserve the guards and report semantics used by native and Windows installs.
import Darwin
import Foundation
import Testing
@testable import OnlineFixApp

@Suite
struct SomeAppPhotonPatchTests {

    @Test
    func originalSomeAppPhotonPatchesAreLinkedAndValidateInputs() throws {
        #expect(SomeAppPhotonPatches.validRepoIDs(
            realtime: "12345678-1234-4321-abcd-123456789abc", voice: ""))
        #expect(!SomeAppPhotonPatches.validRepoIDs(realtime: "bad", voice: ""))
        #expect(!SomeAppPhotonPatches.validRepoIDs(realtime: "", voice: ""))
        #expect(!SomeAppPhotonPatches.validRepoIDs(
            realtime: "99515094-45b7-4c98-ab70-a448c548c83d", voice: ""))
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("of-missing-\(UUID().uuidString)", isDirectory: true)
        #expect(SomeAppPhotonPatches.phasmophobiaAppID(folder: missing) == nil)
        #expect(SomeAppPhotonPatches.repoAppIDs(folder: missing) == nil)
        #expect(SomeAppPhotonPatches.picoPark2Enabled(
            app: missing.appendingPathComponent("Game.app")) == nil)
        let report = SomeAppPhotonPatches.apply(
            appID: 424242, name: "Test", gameFolder: missing, bundle: nil)
        #expect(!report.applied)
        #expect(report.note == nil)
    }

    @Test
    func originalPicoParkPatchRejectsUnexpectedBuildAndLeavesNoBackup() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("of-pico-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("pico_park_2.app", isDirectory: true)
        try writeOriginalPicoFixture(app: app)
        let oldID = "1X/x3gHpVGj8kVdROgk35V/YofQ7JXOXiXzT753mc1DKWnu2nk9rGL5joT0KdWky"
        let metadata = app.appendingPathComponent(
            "Contents/Resources/Data/il2cpp_data/Metadata/global-metadata.dat")

        let applied = SomeAppPhotonPatches.apply(
            appID: 2644470, name: "PICO PARK 2", gameFolder: root, bundle: app)
        // The unmodified C patch refuses unknown game files before modifying anything.
        #expect(!applied.applied)
        #expect(applied.note?.contains("Game file hashes or structure do not match") == true)
        #expect(applied.note?.contains("Falling back to the generic Mac Photon patch") == true)
        #expect(applied.photonIDs.isEmpty)
        #expect(SomeAppPhotonPatches.picoPark2Enabled(app: app) == nil)
        #expect(try contains(metadata, oldID))
        #expect(!FileManager.default.fileExists(
            atPath: metadata.path + ".onlinefix-endpoint-backup.dat"))
        #expect(!FileManager.default.fileExists(
            atPath: app.appendingPathComponent("Contents/Frameworks/GameAssembly.dylib")
                .path + ".onlinefix-auth-backup.dylib"))
    }

    private func writeOriginalPicoFixture(app: URL) throws {
        let fm = FileManager.default
        let metadata = app.appendingPathComponent(
            "Contents/Resources/Data/il2cpp_data/Metadata/global-metadata.dat")
        let binary = app.appendingPathComponent("Contents/Frameworks/GameAssembly.dylib")
        try fm.createDirectory(at: metadata.deletingLastPathComponent(),
                               withIntermediateDirectories: true)
        try fm.createDirectory(at: binary.deletingLastPathComponent(),
                               withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.tecopark.picopark2"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))

        let oldID = "1X/x3gHpVGj8kVdROgk35V/YofQ7JXOXiXzT753mc1DKWnu2nk9rGL5joT0KdWky"
        let host = "ns.photonengine.io"
        let pool = 256 + 25890 * 8
        let poolSize = 9 + host.utf8.count + oldID.utf8.count
        var data = Data(count: pool + poolSize)
        put32(&data, at: 0, 0xfab11baf)
        put32(&data, at: 4, 29)
        put32(&data, at: 8, 256)
        put32(&data, at: 12, 25890 * 8)
        put32(&data, at: 16, UInt32(pool))
        put32(&data, at: 20, UInt32(poolSize))
        put32(&data, at: 256, 9)
        put32(&data, at: 256 + 2763 * 8, UInt32(oldID.utf8.count))
        put32(&data, at: 256 + 2763 * 8 + 4, UInt32(9 + host.utf8.count))
        put32(&data, at: 256 + 25889 * 8, UInt32(host.utf8.count))
        put32(&data, at: 256 + 25889 * 8 + 4, 9)
        data.replaceSubrange(pool..<(pool + 9), with: Data("unrelated".utf8))
        data.replaceSubrange((pool + 9)..<(pool + 9 + host.utf8.count), with: Data(host.utf8))
        data.replaceSubrange((pool + 9 + host.utf8.count)..<data.count, with: Data(oldID.utf8))
        try data.write(to: metadata)

        let offset = 0x39c8000 + 0x6667d4
        var executable = Data(count: offset + 64)
        executable.replaceSubrange(offset..<(offset + 4), with: Data([0x28, 0x00, 0x80, 0x52]))
        try executable.write(to: binary)
    }

    private func put32(_ data: inout Data, at offset: Int, _ value: UInt32) {
        data.replaceSubrange(offset..<(offset + 4), with: withUnsafeBytes(of: value) { Array($0) })
    }

    private func contains(_ url: URL, _ text: String) throws -> Bool {
        try Data(contentsOf: url).range(of: Data(text.utf8)) != nil
    }
}
