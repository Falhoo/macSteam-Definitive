import Foundation

/// Steam is pinned to the one client build macSteam supports, so a macSteam
/// update and a Steam update are the same event: after macSteam changes (Sparkle
/// relaunch, a fresh DMG or a hand-built copy) the deployed dylib and the Steam
/// build are put back in step before anything else runs.
enum SteamReleaseCoordinator {
    static func synchronize() throws {
        // Never install into Steam on a first launch, or undo an intentional uninstall.
        guard SteamInstaller.deployedDylibVersion() != nil,
              FileManager.default.fileExists(atPath: Paths.steamApp.path) else { return }

        let marker = Paths.configDir.appendingPathComponent("steam-release.version")
        let bundled = SteamInstaller.bundledDylibVersion() ?? "development"
        let expected = "\(bundled):\(MacCrab.supportedVersion)"
        let recorded = try? String(contentsOf: marker, encoding: .utf8)
        // Only a readable, different build is a wrong build: an unknown version (no
        // package dir yet) is handled by repairIfReplaced below, not by pinning.
        var wrongBuild = false
        if case .unsupported = MacCrab.status() { wrongBuild = true }

        if wrongBuild || recorded != expected {
            try SteamInstaller.writeUpdateBlock()
            if wrongBuild { try MacCrab.pinToSupported() }
            // Pinning replaces the bundle and a new macSteam brings a new dylib, so
            // either way the injection goes back in.
            let injected = FileManager.default.fileExists(atPath: Paths.steamAppInjectedDylib.path)
            if wrongBuild || !injected || SteamInstaller.deployedDylibVersion() != bundled {
                guard let dylib = Bundle.main.url(forResource: "macsteam", withExtension: "dylib") else {
                    throw StepFailure(step: "Update Steam integration",
                                      detail: "Bundled macsteam.dylib is missing.")
                }
                try SteamInstaller.install(sourceDylib: dylib)
            }
            try Paths.ensureDir(Paths.configDir)
            try expected.write(to: marker, atomically: true, encoding: .utf8)
        } else {
            try SteamInstaller.writeUpdateBlock()
            if !SteamInstaller.repairIfReplaced(), case .notInstalled = SteamInstaller.status() {
                // Steam replaced itself and macOS would not let us write it back; the
                // caller shows the App Management alert.
                throw StepFailure(step: "Repair Steam",
                                  detail: "Steam replaced itself and macSteam could not be written back.")
            }
        }
    }
}
