import Foundation

/// Steam is pinned to the one client build macSteam supports, so a macSteam
/// update and a Steam update are the same event: after macSteam changes (Sparkle
/// relaunch, a fresh DMG or a hand-built copy) the deployed dylib and the Steam
/// build are put back in step before anything else runs.
enum SteamReleaseCoordinator {
    static func hasPriorInstall(deployedVersion: String?) -> Bool {
        deployedVersion != nil
    }

    static func synchronize() throws {
        // Never install into Steam on a first launch, or undo an intentional uninstall.
        guard hasPriorInstall(deployedVersion: SteamInstaller.deployedDylibVersion()),
              FileManager.default.fileExists(atPath: Paths.steamApp.path) else { return }
        // Before Steam is started or repaired: Valve's 6.0 outer launcher is
        // Intel-only and would run Steam under Rosetta, where macSteam's stub
        // x86_64 slice does nothing and added games show as unowned. The inner
        // bundle carries the universal bootstrapper; put it in place first.
        try SteamInstaller.ensureNativeBootstrapper()

        let marker = Paths.configDir.appendingPathComponent("steam-release.version")
        let bundled = SteamInstaller.bundledDylibVersion() ?? "development"
        let expected = "\(bundled):\(MacCrab.supportedVersion)"
        let recorded = try? String(contentsOf: marker, encoding: .utf8)
        let versionStatus = MacCrab.status()
        let wrongBuild: Bool
        switch versionStatus {
        case .unsupported:
            wrongBuild = true
        case .supported:
            wrongBuild = false
        case .unknown:
            throw StepFailure(step: "Check Steam version",
                              detail: "Steam's installed client manifest is missing or unreadable. "
                                    + "macSteam left the installed integration unchanged.")
        case .steamMissing:
            // The outer app exists, but the package directory may not have been
            // unbundled yet. Do not install or record a version until Steam does so.
            return
        }

        if wrongBuild || recorded != expected {
            try SteamInstaller.writeUpdateBlock()
            if wrongBuild { try MacCrab.pinToSupported() }
            guard MacCrab.status() == .supported else {
                throw StepFailure(step: "Synchronize Steam",
                                  detail: "Steam is not on supported build \(MacCrab.supportedVersion) "
                                        + "after its repair.")
            }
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
            guard SteamInstaller.deployedDylibVersion() == bundled,
                  case .installed = SteamInstaller.status() else {
                throw StepFailure(step: "Verify Steam integration",
                                  detail: "Steam's injected dylib or its version could not be verified.")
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
