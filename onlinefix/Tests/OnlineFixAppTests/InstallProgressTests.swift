import Foundation
import Testing
@testable import OnlineFixApp

private final class ProgressRecorder: @unchecked Sendable {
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

@Suite(.serialized)
struct InstallProgressTests {
    @Test
    func progressParsesToolPercentages() {
        #expect(OnlineFixProgress.fraction(for: "Downloading fix.rar… 50% (5.5 MB)") == 0.21)
        #expect(OnlineFixProgress.fraction(for: "Extracting fix.rar… 100%") == 0.62)
        #expect(OnlineFixProgress.fraction(for: "Downloaded fix.rar (11.0 MB).") == 0.31)
        #expect(OnlineFixProgress.fraction(for: "Looking for Game on online-fix.me…") == 0.04)
        #expect(OnlineFixProgress.fraction(for: "Copying OnlineFix64.dll (1 of 4)…") == 0.295)
        #expect(OnlineFixProgress.fraction(for: "Building the fix for Game…") == 0.16)
        #expect(OnlineFixProgress.fraction(for: "nothing to map") == nil)
        #expect(InstallProgressRelay.fraction(for: "Extracting fix.rar… 50%") == 0.47)
    }

    @Test
    func progressRelayReportsInlineUpdatesAndStopsAfterFinish() {
        let recorder = ProgressRecorder()
        let relay = InstallProgressRelay { text, fraction in
            recorder.record(text, fraction)
        }
        relay.report("Downloading fix.rar… 50% (5.5 MB)")
        relay.finish("Installed")
        relay.report("late line must be ignored")
        let updates = recorder.snapshot()
        #expect(updates.count == 2)
        #expect(updates[0].0.contains("50%"))
        #expect(updates[0].1 == 0.21)
        #expect(updates[1].0 == "Installed")
        #expect(updates[1].1 == 1.0)
    }

    @Test
    func progressRelayFailureIsTerminalAndHasNoFraction() {
        let recorder = ProgressRecorder()
        let relay = InstallProgressRelay { text, fraction in
            recorder.record(text, fraction)
        }
        relay.report("Extracting fix.rar… 0%")
        relay.fail("Extraction failed: bad password")
        relay.finish("must be ignored")
        let updates = recorder.snapshot()
        #expect(updates.count == 2)
        #expect(updates[1].0 == "✗ FAILED: Extraction failed: bad password")
        #expect(updates[1].1 == nil)
        #expect(updates.contains { $0.0.contains("must be ignored") } == false)
    }
}
