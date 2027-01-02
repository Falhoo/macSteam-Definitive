import Foundation
import Testing

@testable import NotProtonApp

@Suite("CrossOver installer payload")
struct CrossOverInstallerTests {
    private static func sealedBox() throws -> Data {
        try #require(Data(
            base64Encoded: CrossOverInstallerPayload.sealedBoxBase64,
            options: .ignoreUnknownCharacters
        ))
    }

    @Test("The bundled script is AES-GCM sealed and opens")
    func bundledScriptOpens() throws {
        let sealed = try Self.sealedBox()
        #expect(sealed.starts(with: Data("MSCX2".utf8)))

        let script = try CrossOverInstaller.scriptText()
        #expect(script.hasPrefix("#!/bin/bash"))
        #expect(script.contains("media.codeweavers.com/pub/crossover/cxmac/demo"))
        #expect(script.contains("tie.pub"))
    }

    @Test("The bundled script knows how to fetch Preview builds and install them beside stable")
    func bundledScriptPrefersLatestPreview() throws {
        let script = try CrossOverInstaller.scriptText()
        #expect(script.contains("www.codeweavers.com/preview/download"))
        #expect(script.contains("crossover-preview-$PREVIEW_DATE.zip"))
        #expect(script.contains("CrossOver*.app"))
        #expect(script.contains("CrossOver Preview.app"))
        #expect(script.contains("--fallback-version"))
        #expect(script.contains("--preview-cookie-file"))
        #expect(script.contains("--preview-url"))
        #expect(script.contains("--stable"))
        #expect(script.contains("crossover-preview-arm64-$PREVIEW_DATE.zip"))
        #expect(script.contains("discover_preview_url"))
    }

    @Test("Normal CrossOver and Preview map to separate channels")
    func channelVersionsAreDistinct() {
        #expect(CrossOverInstaller.stableVersion == "stable")
        #expect(CrossOverInstaller.version(for: .preview) == CrossOverInstaller.defaultVersion)
        #expect(CrossOverInstaller.version(for: .stable) == CrossOverInstaller.stableVersion)
    }

    @Test("A locally downloaded Preview archive is picked without signing in")
    func localPreviewArchiveIsSelected() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "preview-archive-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        func put(_ name: String) throws {
            try Data("preview".utf8).write(to: root.appending(path: name))
        }
        try put("crossover-preview-20261211.zip")
        try put("crossover-preview-20261223.zip")
        try put("crossover-preview-arm64-20261223.zip")
        try put("crossover-preview-arm64-20261223.zip.part")
        try put("unrelated.zip")

        let found = try #require(CrossOverInstaller.localPreviewArchive(in: [root]))
        #expect(found.lastPathComponent == "crossover-preview-arm64-20261223.zip")
    }

    @Test("Latest CrossOver selection is not pinned to 26.3")
    func latestCrossOverIsNotPinned() throws {
        #expect(CrossOverInstaller.defaultVersion == "latest")
        let preview = try #require(CrossOverInstaller.latestPreview)
        #expect(preview.date.count == 8)
        #expect(preview.version.hasPrefix("27."))
        let fallback = try #require(CrossOverInstaller.latestStableFallback)
        #expect(fallback.split(separator: ".").count == 3)
    }

    @Test("A changed authentication tag is rejected")
    func tamperedPayloadIsRejected() throws {
        var sealed = try Self.sealedBox()
        let last = sealed.index(before: sealed.endIndex)
        sealed[last] ^= 0x01

        #expect(throws: CrossOverInstaller.Failure.self) {
            try CrossOverInstaller.unseal(sealed)
        }
    }

    @Test("A truncated payload is rejected")
    func truncatedPayloadIsRejected() throws {
        let sealed = try Self.sealedBox()
        let shortened = sealed.prefix(sealed.count - 1)

        #expect(throws: CrossOverInstaller.Failure.self) {
            try CrossOverInstaller.unseal(Data(shortened))
        }
    }

    @Test("A wrong header is rejected before decryption")
    func wrongHeaderIsRejected() throws {
        var sealed = try Self.sealedBox()
        sealed.replaceSubrange(sealed.startIndex..<sealed.startIndex + 5, with: Data("OLD!!".utf8))

        #expect(throws: CrossOverInstaller.Failure.self) {
            try CrossOverInstaller.unseal(sealed)
        }
    }
}
