// Upload-folder names on online-fix.me: a title's trailing "?" is typed in the
// game's name, not in the folder, so "RV There Yet?" lives under "RV There Yet".
import Foundation
import Testing
@testable import OnlineFixApp

@Suite
struct FixSourceTests {

    @Test
    func trailingQuestionMarkIsTriedWithoutIt() {
        let variants = FixSource.nameVariants("RV There Yet?")
        #expect(variants.contains("RV There Yet"))
        #expect(variants.contains("RV There Yet?"))
    }

    @Test
    func trailingPunctuationOtherThanQuestionMarkIsStripped() {
        #expect(FixSource.nameVariants("Who Wants to Be a Millionaire!").contains(
            "Who Wants to Be a Millionaire"))
        #expect(FixSource.nameVariants("Game: Deluxe?").contains("Game: Deluxe"))
    }

    @Test
    func separatorsAreAlsoTried() {
        let variants = FixSource.nameVariants("RV There Yet?")
        #expect(variants.contains("RV.There.Yet"))
        #expect(variants.contains("RV_There_Yet"))
    }

    @Test
    func trademarkAndCurlyApostropheAreDropped() {
        let variants = FixSource.nameVariants("Garry's Mod™")
        #expect(variants.contains("Garrys Mod"))
    }

    @Test
    func namesAreDeduplicatedAndBlankIsEmpty() {
        let variants = FixSource.nameVariants("Game")
        #expect(variants.filter { $0 == "Game" }.count == 1)
        #expect(FixSource.nameVariants("   ").isEmpty)
    }

    @Test
    func filesAreRecognisedAsFixArchives() {
        #expect(FixSource.isArchive("RVThereYet_Fix_Repair_Steam_V2_Generic.rar"))
        #expect(!FixSource.isArchive("dlllist.txt"))
    }

    @Test
    func exactNameIgnoresPunctuation() {
        #expect(FixSource.similarity("RV There Yet?", "RV There Yet") == 1)
        #expect(FixSource.similarity("Garry's Mod", "Garrys Mod") == 1)
    }

    @Test
    func editionAndSubtitleAreDroppedForSearch() {
        let edition = FixSource.similarNameCandidates("RV There Yet Deluxe Edition")
        #expect(edition.contains { $0.caseInsensitiveCompare("RV There Yet") == .orderedSame })
        #expect(FixSource.similarNameCandidates("Game: Subtitle").contains("Game"))
        #expect(FixSource.similarNameCandidates("Game - Subtitle").contains("Game"))
    }

    @Test
    func yearsLeadingTheAndSoundtrackAreDropped() {
        #expect(FixSource.similarNameCandidates("The Game").contains("Game"))
        #expect(FixSource.similarNameCandidates("Game 2024").contains("Game"))
        #expect(FixSource.similarNameCandidates("Game Soundtrack").contains("Game"))
    }

    @Test
    func relatedNamesScoreAboveUnrelatedOnes() {
        let related = FixSource.similarity("RV There Yet Soundtrack", "RV There Yet")
        let unrelated = FixSource.similarity("Elden Ring", "RV There Yet")
        #expect(related > unrelated)
        #expect(related > 0.5)
    }

    @Test
    func onlyTheGamesOwnNameCountsAsExact() {
        // "RV There Yet" for a game called "RV There Yet?" is a similar match, so
        // the app asks before installing it.
        let similar = FixSource.FolderMatch(
            name: "RV There Yet",
            url: URL(string: "https://uploads.online-fix.me:2053/uploads/RV%20There%20Yet/")!,
            score: FixSource.similarity("RV There Yet", "RV There Yet?"),
            isExact: false)
        #expect(!similar.isExact)
        #expect(similar.id == "RV There Yet")

        let same = FixSource.FolderMatch(
            name: "ELDEN RING",
            url: URL(string: "https://uploads.online-fix.me:2053/uploads/ELDEN%20RING/")!,
            score: 1,
            isExact: true)
        #expect(same.isExact)
    }

    @Test
    func probeFindsTheFixInTheNestedFixFolderAndOnlyMarksGDKWhenPresent() async {
        let game = FixSource.folderURL(named: "Example Game")
        let gameBody = "<a href=\"\(game.absoluteString)Example Game_Fix/\">Example Game_Fix/</a>"
        let fixBody = "<a href=\"Example%20Game_Fix_Repair_Steam.rar\">Example Game Fix.rar</a>"
        let probe = await FixSource.probe(name: "Example Game", fresh: true,
                                         now: Date(timeIntervalSince1970: 1)) { url in
            if url.absoluteString == game.absoluteString { return gameBody }
            if url.absoluteString.hasSuffix("Example%20Game_Fix/") { return fixBody }
            throw URLError(.fileDoesNotExist)
        }
        #expect(probe.available)
        #expect(probe.folder == "Example Game")
        #expect(!probe.gdk)
        #expect(!probe.checkFailed)
    }

    @Test
    func probeRecognisesNoOnlineFixAfterCheckingAllNameVariants() async {
        let counter = ProbeHitCounter()
        let probe = await FixSource.probe(name: "Celeste", fresh: true,
                                         now: Date(timeIntervalSince1970: 1)) { _ in
            counter.record()
            return "<html><body>empty directory</body></html>"
        }
        #expect(!probe.available)
        #expect(!probe.gdk)
        #expect(!probe.checkFailed)
        #expect(probe.folder == nil)
        #expect(counter.value >= 1)
    }

    @Test
    func temporaryProbeErrorDoesNotClaimThereIsNoOnlineFix() async {
        let failed = await FixSource.probe(name: "Temporary Error Game", fresh: true,
                                          now: Date(timeIntervalSince1970: 1)) { _ in
            throw URLError(.cannotConnectToHost)
        }
        #expect(failed.checkFailed)
        #expect(!failed.available)
        #expect(failed.folder == nil)

        let fixed = await FixSource.probe(name: "Temporary Error Game", fresh: true,
                                         now: Date(timeIntervalSince1970: 2)) { url in
            if url.path.hasSuffix("Temporary%20Error%20Game/") {
                return "<a href=\"OnlineFix.ini\">OnlineFix.ini</a>"
            }
            return "<a href=\"Game_Fix.rar\">Game_Fix.rar</a>"
        }
        #expect(fixed.available)
        #expect(!fixed.checkFailed)
    }

    @Test
    func negativeProbeIsReusedBrieflyThenRefreshed() async {
        let name = "OnlineFix Probe Cache Example"
        let hits = ProbeHitCounter()
        let first = await FixSource.probe(name: name, fresh: true,
                                          now: Date(timeIntervalSince1970: 10),
                                          cacheLifetime: 15) { _ in
            hits.record()
            return ""
        }
        let cached = await FixSource.probe(name: name,
                                           now: Date(timeIntervalSince1970: 20),
                                           cacheLifetime: 15) { _ in
            hits.record()
            return ""
        }
        let stale = await FixSource.probe(name: name,
                                          now: Date(timeIntervalSince1970: 26),
                                          cacheLifetime: 15) { _ in
            hits.record()
            return "<a href=\"OnlineFix.ini\">OnlineFix.ini</a>"
        }
        #expect(!first.available && !cached.available)
        #expect(hits.value == 1 + FixSource.nameVariants(name).count)
        #expect(stale.available)
    }

    @Test
    func probeRetriesALargeListingWithAuthBeforeCallingItNoFix() async {
        let name = "LargeListingProbeExample"
        let hits = ProbeHitCounter()
        let first = await FixSource.probe(name: name, fresh: true,
                                         now: Date(timeIntervalSince1970: 100)) { _ in
            _ = hits.record()
            throw ManagerError("online-fix.me returned HTTP 401")
        }
        #expect(first.checkFailed)
        #expect(!first.available)
        #expect(hits.value == FixSource.nameVariants(name).count)
        let retry = await FixSource.probe(name: name, fresh: true,
                                         now: Date(timeIntervalSince1970: 105),
                                         probeFetch: { _ in
            "<a href=\"OnlineFix.ini\">OnlineFix.ini</a>"
        })
        #expect(retry.available)
        #expect(!retry.checkFailed)
    }
}

private final class ProbeHitCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    @discardableResult
    func record() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
