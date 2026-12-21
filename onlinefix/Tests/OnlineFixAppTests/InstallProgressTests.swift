import Foundation
import Testing
@testable import OnlineFixApp

@Suite(.serialized)
struct InstallProgressTests {
    @Test @MainActor
    func progressWindowTracksStepsAndStopsOnFailure() {
        let model = InstallProgressModel(title: "Installing Test",
                                         subtitle: "App 1", status: "Starting")
        model.report("Downloading fix.rar… 42% (5.0 MB)", fraction: 0.20)
        #expect(model.fraction == 0.20)
        #expect(model.status.contains("42%"))
        #expect(model.lines.count >= 2)
        model.finish("Installed")
        #expect(model.finished && !model.failed)
        #expect(model.fraction == 1)
        #expect(model.error == nil)

        let failed = InstallProgressModel(title: "Installing Test",
                                          subtitle: "App 1", status: "Starting")
        failed.report("Extracting fix.rar… 0%", fraction: 0.32)
        failed.fail("Extraction failed: bad password")
        #expect(failed.failed && failed.finished)
        #expect(failed.error == "Extraction failed: bad password")
        #expect(failed.lines.last?.text.contains("FAILED") == true)
        #expect(failed.fraction == 0.32)
    }

    @Test
    func progressRelayParsesToolPercentages() {
        #expect(InstallProgressRelay.fraction(for: "Downloading fix.rar… 50% (5.5 MB)") == 0.21)
        #expect(InstallProgressRelay.fraction(for: "Extracting fix.rar… 100%") == 0.62)
        #expect(InstallProgressRelay.fraction(for: "Downloaded fix.rar (11.0 MB).") == 0.31)
        #expect(InstallProgressRelay.fraction(for: "Looking for Game on online-fix.me…") == 0.04)
        #expect(InstallProgressRelay.fraction(for: "Copying OnlineFix64.dll (1 of 4)…") == 0.295)
        #expect(InstallProgressRelay.fraction(for: "Building the fix for Game…") == 0.16)
        #expect(InstallProgressRelay.fraction(for: "nothing to map") == nil)
    }
}
