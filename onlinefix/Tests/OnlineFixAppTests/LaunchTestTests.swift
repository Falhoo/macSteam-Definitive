import Foundation
import Testing
@testable import OnlineFixApp

@Suite
struct LaunchTestTests {

    @Test
    func missingFixFilesHaveASafeRepair() {
        #expect(LaunchTest.classify("err:module:import_dll Library OnlineFix64.dll not found") == .missingDLL)
        #expect(LaunchTest.classify("Failed to get OnlineFix interface") == .onlineFixInterface)
        #expect(LaunchTest.classify("Application load error 3:0000065432") == .drmStub)
        #expect(LaunchTest.classify("failed to load steamoverlay64.dll, error code: 126") == .overlay)
        #expect(LaunchTest.classify("Failed to load \u{201c} from the list") == .dllList)
        #expect(LaunchTest.classify("UnityCrashHandler64.exe started") == .crashHandler)
    }

    @Test
    func baseGameFailuresAreNotRepairable() {
        #expect(LaunchTest.classify("Unhandled exception at 0x1234") == .gameCrash)
        #expect(LaunchTest.classify("0xc000007b") == .wrongBitness)
        #expect(LaunchTest.classify("err:module:import_dll Library msvcp140.dll not found") == .missingRuntime)
        #expect(!LaunchTest.Issue.gameCrash.repairable)
        #expect(!LaunchTest.Issue.wrongBitness.repairable)
        #expect(!LaunchTest.Issue.missingRuntime.repairable)
        #expect(LaunchTest.Issue.overlay.repairable)
    }

    @Test
    func benignWineNoiseIsNotAFailure() {
        #expect(LaunchTest.classify("err:cxcompatdb:verify_file invalid signature") == .none)
        #expect(LaunchTest.classify("err:kerberos:no Kerberos support") == .none)
        #expect(LaunchTest.classify("") == .none)
    }

    /// The runner prints the whole environment it gives the game, and that line names
    /// Wine's VC++ runtime overrides. Reading it as a missing runtime claimed every
    /// game needs one; the line is about the overrides, not about a failed load.
    @Test
    func theEnvironmentDumpIsNotAMissingRuntime() {
        let dump = "WINEDLLOVERRIDES=concrt140=n,b;msvcp140=n,b;msvcp140_1=n,b;"
            + "vcruntime140=n,b;vcruntime140_1=n,b;steamclient=n;steamclient64=n;lsteamclient=b"
        #expect(LaunchTest.classify(dump) == .none)
        #expect(!LaunchTest.namesAMissingRuntime(dump))
        #expect(LaunchTest.namesAMissingRuntime(
            "err:module:import_dll Library msvcp140.dll not found"))
        #expect(LaunchTest.namesAMissingRuntime("exit code 0xc0000135"))
    }

    /// A game whose fix never loaded is worth repairing: the fix is whole and Wine was
    /// never told to take its DLLs from the game folder.
    @Test
    func aFixThatWasNeverLoadedIsRepairable() {
        #expect(LaunchTest.Issue.fixNotLoaded.repairable)
        #expect(LaunchTest.Issue.fixNotLoaded.title.contains("Wine"))
    }

    @Test
    func aStableWindowIsReportedAsOpened() {
        let result = LaunchTest.Result(
            appID: 1, name: "Game", at: Date(), outcome: .launched,
            windowSeconds: 18, runtimeSeconds: 38, exitStatus: nil, issue: .none,
            issueDetail: "", evidence: [], logPaths: [], repairs: [],
            online: LaunchTest.OnlineEvidence(hookActive: true, matchmaking: true,
                                              photonFailure: nil, line: "launch"))
        #expect(result.opened)
        #expect(result.message.contains("18 seconds"))
        #expect(result.message.contains("Spacewar (480) confirmed"))
        #expect(result.message.contains("Live online play is not confirmed"))
    }

    @Test
    func keepRealAppIDIsNotReportedAsSpacewar() {
        let result = LaunchTest.Result(
            appID: 1, name: "Game", at: Date(), outcome: .launched,
            windowSeconds: 18, runtimeSeconds: 38, exitStatus: nil, issue: .none,
            issueDetail: "", evidence: [], logPaths: [], repairs: [],
            online: LaunchTest.OnlineEvidence(hookActive: true, matchmaking: true,
                                              photonFailure: nil,
                                              line: "launch game=1 session=480 keep-id=1"))
        #expect(!result.message.contains("Spacewar (480) confirmed"))
        #expect(result.message.contains("keeps its own AppID"))
    }

    /// Older recipes may still contain a retired `launchTest` object. Decoding must
    /// ignore it rather than fail or bring a failed test back into the UI.
    @Test
    func aLegacyLaunchTestFieldIsIgnoredOnDecode() throws {
        let older: [String: Any] = [
            "appID": 2,
            "name": "Game",
            "installedAt": "2026-01-01T00:00:00Z",
            "packageName": "p",
            "findings": [],
            "entries": [],
            "removed": [],
            "keepRealAppID": false,
            "photonSwap": false,
            "picoPark2": false,
            "wineDLLs": [],
            "notes": [],
            "launchTest": ["outcome": "failed", "issueDetail": "old test"]
        ]
        let data = try JSONSerialization.data(withJSONObject: older)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(FixRecipe.self, from: data)
        #expect(decoded.appID == 2)
        #expect(decoded.name == "Game")
    }

    @Test
    func outcomeMessageDoesNotCarryRetiredTestFields() {
        let outcome = FixService.Outcome(installed: true, testNote: "Install finished.")
        #expect(outcome.message.contains("OnlineFix installed"))
        #expect(outcome.message.contains("Install finished."))
        #expect(!outcome.message.contains("OnlineFix launch test"))
    }
}
