// Upload-folder names on online-fix.me: a title's trailing "?" is typed in the
// game's name, not in the folder, so "RV There Yet?" lives under "RV There Yet".
import Foundation
import Testing
@testable import OnlineFixApp

private func listingHTML(_ names: String...) -> String {
    "<html><body><a href=\"../\">../</a>"
        + names.map { name in "<a href=\"\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)\">\(name)</a>" }
            .joined()
        + "</body></html>"
}

@Suite(.serialized)
struct FixSourceProbeTests {
    @Test
    func exactFixIsFoundWithoutSearchingAnotherTitle() async {
        let old = FixSource.listingTransport
        defer { FixSource.listingTransport = old }
        let calls = Box<[String]>([])
        FixSource.listingTransport = { request in
            // URL.path keeps the directory separator; decode the encoded name separately.
            let path = (request.url!.path.removingPercentEncoding ?? request.url!.path)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            calls.update { $0.append(path) }
            if path == "uploads/portal 2/fix repair" {
                let page = listingHTML("Portal2_Fix_Repair.zip")
                return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                       httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            if path == "uploads/portal 2" {
                let page = listingHTML("Fix Repair/", "Portal.2.Build.rar")
                return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                       httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 404,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let result = await FixSource.probe(name: "Portal 2")
        #expect(result.state == .available)
        #expect(result.folder?.lowercased() == "portal 2")
        #expect(calls.snapshot.allSatisfy { $0.hasPrefix("uploads/portal 2") })
        #expect(calls.snapshot.count == 2)
    }

    @Test
    func punctuationDifferenceIsFoundAfterServerError() async {
        let old = FixSource.listingTransport
        defer { FixSource.listingTransport = old }
        FixSource.listingTransport = { request in
            let path = (request.url!.path.removingPercentEncoding ?? request.url!.path)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            if path == "uploads/rv there yet?" {
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: 500,
                                               httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            if path == "uploads/rv there yet" {
                let page = listingHTML("Fix Repair/")
                return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                       httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            if path == "uploads/rv there yet/fix repair" {
                let page = listingHTML("RVThereYet_Fix_Repair_Steam_Generic.rar")
                return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                       httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 401,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let result = await FixSource.probe(name: "RV There Yet?")
        #expect(result.state == .available)
        #expect(result.folder == "RV There Yet")
    }

    @Test
    func closeTitleFolderIsUsedWithoutAsking() async {
        let old = FixSource.listingTransport
        defer { FixSource.listingTransport = old }
        FixSource.listingTransport = { request in
            let path = (request.url!.path.removingPercentEncoding ?? request.url!.path)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            if path == "uploads/game" {
                let page = listingHTML("Fix Repair/")
                return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                       httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            if path == "uploads/game/fix repair" {
                let page = listingHTML("Game_Fix_Repair_Steam.rar")
                return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                       httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 401,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let result = await FixSource.probe(name: "The Game")
        #expect(result.state == .available)
        #expect(result.folder == "Game")
        #expect(FixSource.isCloseName("RV There Yet", to: "RV There Yet?"))
        #expect(!FixSource.isCloseName("Portal 2", to: "Portal"))
    }

    @Test
    func missingListingIsDefinitiveButHTTPFailureIsRetryable() async {
        let old = FixSource.listingTransport
        defer { FixSource.listingTransport = old }
        let mode = Box("missing")
        FixSource.listingTransport = { request in
            let code = mode.snapshot == "missing" ? 404 : 503
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: code,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let noFix = await FixSource.probe(name: "No OnlineFix Here")
        #expect(noFix.state == .unavailable)
        #expect(noFix.message != nil)
        mode.set("failed")
        let failed = await FixSource.probe(name: "Temporary Lookup Failure")
        #expect(failed.state == .error)
        #expect(failed.message?.contains("503") == true)
        mode.set("missing")
        let retry = await FixSource.probe(name: "Temporary Lookup Failure")
        #expect(retry.state == .unavailable)
    }

    @Test
    func fullGameArchiveWithoutFixIsNotAnAvailableFix() async {
        let old = FixSource.listingTransport
        defer { FixSource.listingTransport = old }
        FixSource.listingTransport = { request in
            let page = listingHTML("Game.Build.rar", "readme.txt")
            return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                   httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let result = await FixSource.probe(name: "Full Game Only")
        #expect(result.state == .unavailable)
        #expect(!result.available)
        #expect(result.message?.contains("no OnlineFix archive") == true)
    }

    @Test
    func gdkOnlyPackageIsMarkedAsGdkNotAvailableForNormalInstall() async {
        let old = FixSource.listingTransport
        defer { FixSource.listingTransport = old }
        FixSource.listingTransport = { request in
            let page = request.url!.path.lowercased().contains("fix")
                ? listingHTML("Game_Fix_GDK.zip")
                : listingHTML("Fix Repair/")
            return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                   httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let result = await FixSource.probe(name: "GDK Game")
        #expect(result.state == .gdkOnly)
        #expect(result.available)
        #expect(result.gdk)
    }

    @Test
    func fixFolderErrorFailsTheProbeInsteadOfClaimingNoFix() async {
        let old = FixSource.listingTransport
        defer { FixSource.listingTransport = old }
        FixSource.listingTransport = { request in
            let code = request.url!.path.lowercased().contains("fix") ? 503 : 200
            let page = code == 200 ? listingHTML("Fix Repair/") : ""
            return (Data(page.utf8), HTTPURLResponse(url: request.url!, statusCode: code,
                                                   httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let result = await FixSource.probe(name: "Folder Check Fails")
        #expect(result.state == .error)
        #expect(result.message?.contains("503") == true)
    }
}

private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func update(_ body: (inout T) -> Void) {
        lock.lock(); defer { lock.unlock() }; body(&value)
    }
    func set(_ newValue: T) {
        lock.lock(); defer { lock.unlock() }; value = newValue
    }
    var snapshot: T {
        lock.lock(); defer { lock.unlock() }; return value
    }
}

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
}
