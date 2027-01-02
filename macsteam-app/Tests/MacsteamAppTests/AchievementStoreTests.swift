import XCTest
import Foundation
@testable import MacsteamApp

final class AchievementStoreTests: XCTestCase {
    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("achievement-tests-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func makeSteamRoot() throws -> URL {
        let root = try scratch()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("appcache/stats"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("userdata/12345"), withIntermediateDirectories: true)
        return root
    }

    private func schemaDocument() -> SteamBKVDocument {
        SteamBKVDocument(rootName: "2215430", root: .section([
            SteamBKVPair(key: "stats", value: .section([
                SteamBKVPair(key: "1", value: .section([
                    SteamBKVPair(key: "type", value: .string("ACHIEVEMENTS")),
                    SteamBKVPair(key: "bits", value: .section([
                        SteamBKVPair(key: "0", value: .section([
                            SteamBKVPair(key: "name", value: .string("FIRST_STEP")),
                            SteamBKVPair(key: "display", value: .section([
                                SteamBKVPair(key: "name", value: .section([
                                    SteamBKVPair(key: "english", value: .string("First Step")),
                                ])),
                                SteamBKVPair(key: "desc", value: .section([
                                    SteamBKVPair(key: "english", value: .string("Open the game.")),
                                ])),
                                SteamBKVPair(key: "hidden", value: .int32(0)),
                                SteamBKVPair(key: "icon", value: .string("first.png")),
                            ])),
                        ])),
                        SteamBKVPair(key: "1", value: .section([
                            SteamBKVPair(key: "name", value: .string("SECRET")),
                            SteamBKVPair(key: "display", value: .section([
                                SteamBKVPair(key: "name", value: .section([
                                    SteamBKVPair(key: "english", value: .string("Secret")),
                                ])),
                                SteamBKVPair(key: "desc", value: .section([
                                    SteamBKVPair(key: "english", value: .string("Find the secret.")),
                                ])),
                                SteamBKVPair(key: "hidden", value: .int32(1)),
                            ])),
                        ])),
                    ])),
                ])),
                SteamBKVPair(key: "2", value: .section([
                    SteamBKVPair(key: "type", value: .string("INT")),
                ])),
            ])),
        ]))
    }

    func testBinaryRoundTripPreservesTypes() throws {
        let document = SteamBKVDocument(rootName: "root", root: .section([
            SteamBKVPair(key: "text", value: .string("hello")),
            SteamBKVPair(key: "int", value: .int32(-7)),
            SteamBKVPair(key: "float", value: .float(1.5)),
            SteamBKVPair(key: "u64", value: .uint64(42)),
            SteamBKVPair(key: "i64", value: .int64(-42)),
            SteamBKVPair(key: "nested", value: .section([
                SteamBKVPair(key: "child", value: .int32(3)),
            ])),
        ]))
        let encoded = SteamBKV.encode(document)
        let decoded = try SteamBKV.parse(encoded)
        XCTAssertEqual(decoded.rootName, "root")
        XCTAssertEqual(decoded.root.child("text")?.stringValue, "hello")
        XCTAssertEqual(decoded.root.child("int")?.int32Value, -7)
        XCTAssertEqual(decoded.root.child("float")?.floatValue, 1.5)
        XCTAssertEqual(decoded.root.child("u64")?.uint64Value, 42)
        XCTAssertEqual(decoded.root.child("i64")?.int64Value, -42)
        XCTAssertEqual(decoded.root.child("nested")?.child("child")?.int32Value, 3)
    }

    func testDefinitionsParseAchievementsAndSkipNonAchievementStats() throws {
        let data = SteamBKV.encode(schemaDocument())
        let definitions = try AchievementStore.parseDefinitions(data)
        XCTAssertEqual(definitions.map(\.id), ["FIRST_STEP", "SECRET"])
        XCTAssertEqual(definitions[0].name, "First Step")
        XCTAssertEqual(definitions[0].detail, "Open the game.")
        XCTAssertEqual(definitions[0].statID, 1)
        XCTAssertEqual(definitions[0].bit, 0)
        XCTAssertFalse(definitions[0].hidden)
        XCTAssertEqual(definitions[0].icon, "first.png")
        XCTAssertTrue(definitions[1].hidden)
        XCTAssertNil(definitions[1].icon)
    }

    func testApplySelectionSetsBitAndTimeAndLocksCleanly() {
        let definitions = AchievementStore.definitions(in: schemaDocument())
        var document = SteamBKVDocument(rootName: "cache", root: .section([
            SteamBKVPair(key: "crc", value: .int32(123456)),
            SteamBKVPair(key: "PendingChanges", value: .int32(1)),
        ]))

        let unlocked = AchievementStore.applySelection(
            to: &document, definitions: definitions,
            selected: ["FIRST_STEP"], timestamp: 1_700_000_000)
        XCTAssertEqual(unlocked.overview, AchievementOverview(total: 2, unlocked: 1))
        XCTAssertEqual(unlocked.newlyUnlocked, 1)
        XCTAssertEqual(unlocked.newlyLocked, 0)

        let stat = document.root.child("1")
        XCTAssertEqual(stat?.child("data")?.int32Value, 1)
        XCTAssertEqual(stat?.child("AchievementTimes")?.child("0")?.int32Value, 1_700_000_000)
        XCTAssertEqual(AchievementStore.currentUnlockedIDs(document: document, definitions: definitions),
                       ["FIRST_STEP"])
        XCTAssertEqual(document.root.child("crc")?.int32Value, 0)
        XCTAssertEqual(document.root.child("PendingChanges")?.int32Value, 0)

        let both = AchievementStore.applySelection(
            to: &document, definitions: definitions,
            selected: ["FIRST_STEP", "SECRET"], timestamp: 1_700_000_100)
        XCTAssertEqual(both.overview.unlocked, 2)
        XCTAssertEqual(both.newlyUnlocked, 1)
        XCTAssertEqual(statTime(&document, bit: "0"), 1_700_000_000,
                       "an existing unlock time should not be replaced")
        XCTAssertEqual(statTime(&document, bit: "1"), 1_700_000_100)

        let locked = AchievementStore.applySelection(
            to: &document, definitions: definitions,
            selected: [], timestamp: 1_700_000_200)
        XCTAssertEqual(locked.overview.unlocked, 0)
        XCTAssertEqual(locked.newlyLocked, 2)
        XCTAssertEqual(document.root.child("1")?.child("data")?.int32Value, 0)
        XCTAssertEqual(document.root.child("1")?.child("AchievementTimes")?.pairs?.count, 0)
    }

    private func statTime(_ document: inout SteamBKVDocument, bit: String) -> Int32? {
        document.root.child("1")?.child("AchievementTimes")?.child(bit)?.int32Value
    }

    func testWriteLocalEditCreatesAndRoundTripsStatsFile() throws {
        let root = try makeSteamRoot()
        let schemaURL = AchievementStore.schemaURL(appID: 2215430, steamRoot: root)
        try SteamBKV.encode(schemaDocument()).write(to: schemaURL)
        let definitions = try AchievementStore.loadLocalDefinitions(appID: 2215430, steamRoot: root)

        let outcome = try AchievementStore.writeLocalEdit(
            appID: 2215430, definitions: definitions,
            selected: ["SECRET"], steamRoot: root, timestamp: 1_700_000_000)
        XCTAssertEqual(outcome.overview, AchievementOverview(total: 2, unlocked: 1))

        let statsURL = AchievementStore.statsURL(appID: 2215430, accountID: 12345, steamRoot: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: statsURL.path))
        XCTAssertEqual(AchievementStore.loadUnlockedIDs(
            appID: 2215430, definitions: definitions, steamRoot: root, accountID: 12345), ["SECRET"])

        // A second edit keeps the existing stat section and writes the new selection.
        _ = try AchievementStore.writeLocalEdit(
            appID: 2215430, definitions: definitions,
            selected: ["FIRST_STEP"], steamRoot: root, timestamp: 1_700_000_001)
        XCTAssertEqual(AchievementStore.loadUnlockedIDs(
            appID: 2215430, definitions: definitions, steamRoot: root, accountID: 12345), ["FIRST_STEP"])
        let parsed = try SteamBKV.parse(Data(contentsOf: statsURL))
        XCTAssertEqual(parsed.rootName, "cache")
        XCTAssertEqual(parsed.root.child("1")?.child("data")?.int32Value, 1)
    }

    func testAccountLookupPrefersFolderWithStatsFile() throws {
        let root = try makeSteamRoot()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("userdata/99999"), withIntermediateDirectories: true)
        let stats = AchievementStore.statsURL(appID: 77, accountID: 12345, steamRoot: root)
        try Data().write(to: stats)
        XCTAssertEqual(AchievementStore.accountID(for: 77, steamRoot: root), 12345)
        XCTAssertNil(AchievementStore.accountID(for: 77, steamRoot: try scratch()))
    }

    func testMissingFilesReturnUsefulErrors() throws {
        let root = try makeSteamRoot()
        XCTAssertThrowsError(try AchievementStore.loadLocalDefinitions(appID: 55, steamRoot: root)) { error in
            XCTAssertEqual((error as? AchievementStoreError)?.errorDescription,
                           AchievementStoreError.schemaMissing.errorDescription)
        }
        XCTAssertThrowsError(try AchievementStore.parseDefinitions(Data([0x00, 0x01]))) { error in
            XCTAssertEqual((error as? AchievementStoreError)?.errorDescription,
                           AchievementStoreError.schemaUnreadable.errorDescription)
        }
        let emptySchema = SteamBKVDocument(rootName: "1", root: .section([
            SteamBKVPair(key: "stats", value: .section([])),
        ]))
        XCTAssertThrowsError(try AchievementStore.parseDefinitions(SteamBKV.encode(emptySchema))) { error in
            XCTAssertEqual((error as? AchievementStoreError)?.errorDescription,
                           AchievementStoreError.noAchievements.errorDescription)
        }
    }
    func testInvalidUTF8StringBytesRoundTrip() throws {
        var bytes: [UInt8] = [0]
        bytes.append(contentsOf: "root".utf8)
        bytes.append(0)
        bytes.append(1)
        bytes.append(contentsOf: "name".utf8)
        bytes.append(0)
        for byte in "Besch".utf8 { bytes.append(byte) }
        bytes.append(0xfc)
        for byte in "tzerinstinkt".utf8 { bytes.append(byte) }
        bytes.append(0)
        bytes.append(8)
        bytes.append(8)

        let document = try SteamBKV.parse(Data(bytes))
        XCTAssertEqual(document.root.child("name")?.stringValue,
                       "Besch\u{00fc}tzerinstinkt")
        XCTAssertEqual(SteamBKV.encode(document), Data(bytes))
    }

    func testSignedInAccountUsesMostRecentRememberedUser() throws {
        let root = try scratch()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("config"), withIntermediateDirectories: true)
        let newer: UInt64 = 76_561_197_960_265_728 + 222
        let older: UInt64 = 76_561_197_960_265_728 + 111
        let login = """
        "users"
        {
            "\(older)"
            {
                "AccountName" "old"
                "RememberPassword" "1"
                "Timestamp" "100"
            }
            "\(newer)"
            {
                "AccountName" "new"
                "MostRecent" "1"
                "RememberPassword" "1"
                "Timestamp" "200"
            }
        }
        """
        try login.write(to: root.appendingPathComponent("config/loginusers.vdf"),
                        atomically: true, encoding: .utf8)
        for id in [111, 222] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("userdata/\(id)"),
                withIntermediateDirectories: true)
        }
        XCTAssertEqual(AchievementStore.signedInAccountID(steamRoot: root), 222)

        let noMostRecent = login.replacingOccurrences(
            of: "\"MostRecent\" \"1\"", with: "\"MostRecent\" \"0\"")
        try noMostRecent.write(to: root.appendingPathComponent("config/loginusers.vdf"),
                               atomically: true, encoding: .utf8)
        XCTAssertEqual(AchievementStore.signedInAccountID(steamRoot: root), 222)
    }

    func testBit31RoundTrip() {
        let definition = AchievementDefinition(
            id: "TOP_BIT", statID: 9, bit: 31, name: "Top Bit", detail: "",
            hidden: false, icon: nil)
        let definitions = [definition]
        var document = SteamBKVDocument(rootName: "cache", root: .section([
            SteamBKVPair(key: "crc", value: .int32(0)),
            SteamBKVPair(key: "PendingChanges", value: .int32(0)),
        ]))
        let outcome = AchievementStore.applySelection(
            to: &document, definitions: definitions, selected: ["TOP_BIT"], timestamp: 100)
        XCTAssertEqual(outcome.overview.unlocked, 1)
        XCTAssertEqual(document.root.child("9")?.child("data")?.int32Value, Int32.min)
        let encoded = SteamBKV.encode(document)
        let decoded = try! SteamBKV.parse(encoded)
        XCTAssertEqual(AchievementStore.currentUnlockedIDs(document: decoded,
                                                           definitions: definitions),
                       ["TOP_BIT"])
    }

}
