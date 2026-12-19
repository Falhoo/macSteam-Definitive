// Client version pin and repair
import Foundation
import CryptoKit

enum MacCrab {

    static let supportedVersion = PinnedManifest.version

    /// The only build macSteam installs on. macSteam owns the Steam build: a newer
    /// client can break the hooks, and Steam's own updater is blocked so it stays put.
    static let compatibleVersions: Set<String> = [supportedVersion]

    static let localServerURL = "http://localhost:1666"

    enum Status: Equatable {
        case supported                 // already on the supported build
        case unsupported(String)       // on a different build (version shown)
        case unknown                   // manifest missing or unreadable
        case steamMissing              // inner client package dir absent
    }

    // MARK: - Detection

    static func status() -> Status {
        guard FileManager.default.fileExists(atPath: Paths.packageDir.path) else {
            return .steamMissing
        }
        guard let version = detectedVersion() else { return .unknown }
        return compatibleVersions.contains(version) ? .supported : .unsupported(version)
    }

    static func detectedVersion() -> String? {
        let fm = FileManager.default
        // Steam prefers the signed variants over the plain manifest, so they say what is really installed.
        let names = [
            "steam_client_signed-2_osx.manifest",
            "steam_client_signed_osx.manifest",
            "steam_client_osx.manifest",
        ]
        for name in names {
            let url = Paths.packageDir.appendingPathComponent(name)
            guard fm.fileExists(atPath: url.path),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            if let v = parseVersion(text) { return v }
        }
        if let entries = try? fm.contentsOfDirectory(atPath: Paths.packageDir.path) {
            for name in entries where name.hasPrefix("steam_client_") && name.hasSuffix(".manifest") {
                let url = Paths.packageDir.appendingPathComponent(name)
                if let text = try? String(contentsOf: url, encoding: .utf8),
                   let v = parseVersion(text) { return v }
            }
        }
        return nil
    }

    private static func parseVersion(_ text: String) -> String? {
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\"version\"") else { continue }
            let quoted = trimmed.split(separator: "\"").map(String.init)
            if let value = quoted.last(where: { $0 != "version" && !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                let v = value.trimmingCharacters(in: .whitespaces)
                if v != "version" { return v }
            }
        }
        return nil
    }

    // MARK: - Full path (downgrade / repair)

    static func repair(progress: (@Sendable (String) -> Void)? = nil) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Paths.steamAppExecutable.path) else {
            throw StepFailure(step: "Locate Steam", detail: "/Applications/Steam.app not found.")
        }
        guard fm.fileExists(atPath: Paths.packageDir.path) else {
            throw StepFailure(step: "Locate package",
                          detail: "The client package dir is missing. "
                                + "Open Steam once so it unbundles, then try again.")
        }
        try SteamInstaller.ensureModifiable()
        let versionBeforeUpdate = detectedVersion()
        let binaryBeforeUpdate = steamClientBinaryDigest()

        progress?("Stopping Steam")
        killSteam()

        // The forced update runs Steam's outer launcher. Keep it native so the
        // pinned client is started as arm64 rather than under Rosetta.
        try SteamInstaller.ensureNativeBootstrapper()

        // Only the launch-time check: BootStrapperInhibitAll would stop the forced
        // update below from running. Restore the complete block even if any later
        // download, server, updater, or verification step fails.
        progress?("Blocking update on launch")
        try SteamInstaller.writeLaunchInhibitOnly()
        do {
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macsteam-client-packages-\(UUID().uuidString)",
                                        isDirectory: true)
            try Paths.ensureDir(stagingDir)
            defer { try? FileManager.default.removeItem(at: stagingDir) }
            try PackageFetcher.stageFromValve(in: stagingDir, progress: progress)

            progress?("Starting local package server")
            let server = PackageServer(root: stagingDir)
            try server.start()
            defer { server.stop() }

            progress?("Running client update")
            let args = [
                "-forcesteamupdate",
                "-forcepackagedownload",
                "-overridepackageurl", localServerURL,
                "-exitsteam",
            ]
            // Steam may return 254 for -exitsteam. The installed manifest is meaningful
            // here because the offered manifest and payload lived outside Steam's package
            // directory and only the updater can have changed the installed copy.
            let result = runOuter(args)
            // The updater relaunches the client when it finishes; a running client then
            // updates itself to the newest build. Never leave it running.
            killSteam()

            progress?("Verifying build")
            guard let version = detectedVersion() else {
                throw StepFailure(step: "Verify build",
                                  detail: "Steam's updater returned \(result.code), but no installed "
                                        + "client manifest could be read afterward.")
            }
            if version != supportedVersion {
                throw StepFailure(step: "Verify build",
                                  detail: "Steam's updater returned \(result.code), but its installed "
                                        + "client manifest reports build \(version), not the supported "
                                        + "build \(supportedVersion).")
            }
            guard let binaryAfterUpdate = steamClientBinaryDigest() else {
                throw StepFailure(step: "Verify build",
                                  detail: "Steam's installed client manifest reports the supported "
                                        + "build, but the client executable is missing or unreadable.")
            }
            if versionBeforeUpdate != supportedVersion,
               let binaryBeforeUpdate,
               binaryBeforeUpdate == binaryAfterUpdate {
                throw StepFailure(step: "Verify build",
                                  detail: "Steam's installed manifest reports the supported build, "
                                        + "but the client executable did not change during the update.")
            }

            killSteam()
            try SteamInstaller.writeUpdateBlock()
            progress?("Done")
        } catch {
            let repairError = error
            do {
                try SteamInstaller.writeUpdateBlock()
            } catch let restoreError {
                throw StepFailure(step: "Restore Steam update block",
                                  detail: "Repair failed: \(repairError.localizedDescription). "
                                        + "The full update block could not be restored: "
                                        + "\(restoreError.localizedDescription)")
            }
            throw repairError
        }
    }

    // MARK: - Stock repair (clean bundle + pinned build)

    static func repairToStock(progress: (@Sendable (String) -> Void)? = nil) throws {
        if steamIsRunning() {
            progress?("Quitting Steam so it can be repaired")
            killSteam()
        }

        try SteamBundleInstaller.downloadAndReplace(progress: progress)

        progress?("Unpacking the fresh client")
        _ = runOuter(["-exitsteam"])

        try repair(progress: progress)

        // This is an intentional return to an unmodified Valve bundle. Clearing
        // these install markers keeps launch-time synchronization from injecting
        // macSteam back into it.
        clearIntegrationMarkers(in: Paths.configDir)

        progress?("Steam has been repaired")
    }

    // MARK: - Uninstall (clean bundle, no pin)

    static func uninstallToStock(progress: (@Sendable (String) -> Void)? = nil) throws {
        if steamIsRunning() {
            progress?("Quitting Steam so it can be removed")
            killSteam()
        }

        try SteamBundleInstaller.downloadAndReplace(progress: progress)

        progress?("Clearing macSteam settings")
        try? SteamInstaller.disableUpdateBlock()
        // The version markers are what tell the next launch macSteam used to be
        // installed; without removing them the launch coordinator would put it back.
        clearIntegrationMarkers(in: Paths.configDir)

        progress?("macSteam has been removed")
    }

    // MARK: - Install preflight

    static func ensurePristineBundle(progress: (@Sendable (String) -> Void)? = nil) throws {
        if SteamBundleInstaller.isPristineValveBundle(Paths.steamApp) { return }
        if SteamBundleInstaller.hasLoadableInjectedLibraries(Paths.steamApp) { return }
        if steamIsRunning() {
            progress?("Quitting Steam")
            killSteam()
        }
        try SteamBundleInstaller.downloadAndReplace(progress: progress)
    }

    static func pinToSupported(progress: (@Sendable (String) -> Void)? = nil) throws {
        if !FileManager.default.fileExists(atPath: Paths.packageDir.path) {
            progress?("Unpacking the client")
            _ = runOuter(["-exitsteam"])
        }
        try repair(progress: progress)
    }

    static func clearIntegrationMarkers(in configDir: URL) {
        for name in ["dylib.version", "steam-release.version"] {
            try? FileManager.default.removeItem(at: configDir.appendingPathComponent(name))
        }
    }

    private static func steamClientBinaryDigest() -> String? {
        let executable = Paths.innerClientMacOS.appendingPathComponent("steam_osx")
        guard let data = try? Data(contentsOf: executable, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Launch

    @discardableResult
    private static func runOuter(_ args: [String]) -> Subprocess.Result {
        Subprocess.run(Paths.steamAppExecutable.path, args)
    }

    private static func killSteam() {
        Subprocess.killSteam()
        Thread.sleep(forTimeInterval: 0.5)
    }

    private static func steamIsRunning() -> Bool {
        Subprocess.run("/usr/bin/pgrep", ["-x", "steam_osx"]).code == 0
    }
}
