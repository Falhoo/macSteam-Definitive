// Steam.app installer
import Foundation

enum SteamInstaller {

    enum Status: Equatable {
        case notInstalled          // pristine Valve bundle
        case installed             // macsteam injected, runtime stripped
        case outdated(bundled: String, deployed: String) // dylib needs update
        case needsOnlineFix        // macSteam is in, its separate OnlineFix dylib is not
        case steamMissing          // /Applications/Steam.app absent
        case foreign               // patched by something else (unknown state)
    }

    struct PermissionDenied: Error {}

    // MARK: - Status

    static func status() -> Status {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Paths.steamApp.path) else { return .steamMissing }

        // Checked here as well as at install: a Steam update replaces the app bundle
        // and a fresh Steam install never went through the install at all, while
        // games that ask for the client API need the link to exist before they start.
        ensureClientBridge()

        let dylibPresent = fm.fileExists(atPath: Paths.steamAppInjectedDylib.path)
        let insertsUs = insertedLibraries().contains(Paths.steamAppInjectedDylib.path)

        if dylibPresent && insertsUs {
            let bundled = bundledDylibVersion()
            let deployed = deployedDylibVersion()
            if let bundled, let deployed, bundled != deployed {
                return .outdated(bundled: bundled, deployed: deployed)
            }
            // OnlineFix routing is part of macsteam.dylib, so a Steam.app from an
            // older build just needs Install run again.
            return .installed
        }
        if lsEnvironmentInsert() != nil { return .foreign }
        return .notInstalled
    }

    /// Steam replaces its own bundle when it updates the client, and the replacement
    /// carries neither macSteam's dylib nor the injection list: the app looks installed
    /// but nothing is loaded, and every game runs without the fixes. A version file left
    /// behind by an earlier install is the evidence that this bundle used to carry us,
    /// so the install is put back without asking.
    @discardableResult
    static func repairIfReplaced() -> Bool {
        guard deployedDylibVersion() != nil else { return false }
        // Missing file, or present but no longer named in the injection list. Asking
        // status() would also stop at .foreign, which is what a bundle whose plist
        // still names a dylib that is gone looks like.
        let present = FileManager.default.fileExists(atPath: Paths.steamAppInjectedDylib.path)
        guard !present || !insertedLibraries().contains(Paths.steamAppInjectedDylib.path) else { return false }
        guard let dylib = Bundle.main.url(forResource: "macsteam", withExtension: "dylib") else { return false }
        do {
            // NotProton's dylib goes back first, so the injection list written by the
            // install below can name it again instead of dropping it as missing.
            restoreNotProtonDylib()
            try install(sourceDylib: dylib)
            AppLog.write("Steam was replaced by an update; macSteam is injected again.", category: "install")
            return true
        } catch {
            AppLog.write("Steam was replaced by an update and the repair failed: \(error.localizedDescription)", category: "install")
            return false
        }
    }

    /// Wine's `lsteamclient` loads the client's own bridge with `dlopen` at
    /// `<STEAM_COMPAT_CLIENT_INSTALL_PATH>/steamclient.dylib`, and Steam sets that
    /// variable to the support folder — while the library itself lives inside
    /// Steam.AppBundle. Without the link the name resolves to nothing, and every
    /// game that loads `steamclient64.dll` (OnlineFix's `SteamOverlay64.dll` does,
    /// and so does anything asking for the client API) dies in `steamclient_init`
    /// on an assertion before its first frame: "unable to load native steamclient
    /// library". Steam's updates replace the app bundle and leave the link alone,
    /// so it is only re-made when it is gone.
    @discardableResult
    static func ensureClientBridge() -> Bool {
        let fm = FileManager.default
        let link = Paths.steamRoot.appendingPathComponent("steamclient.dylib")
        let target = Paths.steamRoot.appendingPathComponent("Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib")
        let linkPath = link.path(percentEncoded: false)
        let targetPath = target.path(percentEncoded: false)
        guard fm.fileExists(atPath: targetPath) else { return false }
        if let destination = try? fm.destinationOfSymbolicLink(atPath: linkPath) {
            if destination == targetPath { return true }
            // A link to somewhere else is not ours to move: Steam may have made it.
            return true
        }
        // A real file there is Valve's own; leave it.
        if fm.fileExists(atPath: linkPath) { return true }
        do {
            try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: targetPath)
            AppLog.write("linked steamclient.dylib beside the client for lsteamclient", category: "install")
            return true
        } catch {
            AppLog.write("could not link steamclient.dylib: \(error.localizedDescription)", category: "install")
            return false
        }
    }

    /// Puts NotProton's dylib back after Steam replaced its bundle. The copy comes
    /// from the payload the app ships, which is also what NotProton's build record
    /// describes, so its own checks stay satisfied.
    private static func restoreNotProtonDylib() {
        let fm = FileManager.default
        let destination = Paths.steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib")
        guard !fm.fileExists(atPath: destination.path) else { return }
        guard let source = Bundle.main.url(forResource: "payload/notproton", withExtension: "dylib")
                ?? notProtonPayloadDylib() else { return }
        try? fm.removeItem(at: destination)
        guard (try? fm.copyItem(at: source, to: destination)) != nil else { return }
        _ = Subprocess.run("/usr/bin/codesign", ["-f", "-s", "-", destination.path])
    }

    private static func notProtonPayloadDylib() -> URL? {
        guard let bundle = Bundle.main.url(forResource: "NotProtonApp_NotProtonApp", withExtension: "bundle") else {
            return nil
        }
        let candidate = bundle.appendingPathComponent("Contents/Resources/payload/notproton.dylib")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }


    /// The install again, as root. Only the steps that write into Steam.app are
    /// repeated here; the parts that write to the player's own folders already work.
    private static func installElevated(sourceDylib: URL) throws {
        let fm = FileManager.default
        Subprocess.killSteam()

        let notproton = notProtonPayloadDylib()
        let cloud = Paths.steamAppCloudRedirectDylib
        let cloudSource = Bundle.main.url(forResource: "cloud_redirect", withExtension: "dylib")
        let onlinefixSource = bundledOnlineFixDylib()

        restoreNotProtonDylib()
        if let cloudSource, !fm.fileExists(atPath: cloud.path) {
            try? fm.copyItem(at: cloudSource, to: cloud)
        }

        // Paths are written into the script rather than passed to it: "do shell script
        // ... with administrator privileges" re-quotes its command, and quoted
        // arguments do not survive that.
        let mac = sourceDylib.path
        var copies = ["cp -f \"\(mac)\" /Applications/Steam.app/Contents/MacOS/macsteam.dylib"]
        if let cloudSource { copies.append("cp -f \"\(cloudSource.path)\" /Applications/Steam.app/Contents/MacOS/cloud_redirect.dylib") }
        if let onlinefixSource { copies.append("cp -f \"\(onlinefixSource.path)\" /Applications/Steam.app/Contents/MacOS/onlinefix.dylib") }
        if let notproton { copies.append("cp -f \"\(notproton.path)\" /Applications/Steam.app/Contents/MacOS/notproton.dylib") }
        copies.append("for f in /Applications/Steam.app/Contents/MacOS/*.dylib; do /usr/bin/codesign -f -s - \"$f\"; done")

        let plist = Paths.steamAppInfoPlist.path
        // The list is decided from the files about to be copied, not the ones already
        // in the bundle: on a first install nothing is there yet, and on a reinstall
        // the destination may hold an older build.
        let insert = (insertList(sources: [(Paths.steamAppInjectedDylib, sourceDylib),
                                           (Paths.steamAppCloudRedirectDylib, cloudSource),
                                           (Paths.steamAppOnlineFixDylib, onlinefixSource),
                                           (Paths.steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib"),
                                            notproton)])).joined(separator: ":")
        var plistLines: [String] = []
        for (key, value) in [("DYLD_INSERT_LIBRARIES", insert),
                              ("ONLINEFIX_SIG", Paths.onlineFixRuntimeDir.path),
                              ("ONLINEFIX_CONFIG", Paths.onlineFixRoutingFile.path),
                              ("ONLINEFIX_LOG", Paths.onlineFixLogFile.path)] {
            plistLines.append("/usr/libexec/PlistBuddy -c 'Delete :LSEnvironment:\(key)' \"\(plist)\" >/dev/null 2>&1 || true")
            plistLines.append("/usr/libexec/PlistBuddy -c 'Add :LSEnvironment:\(key) string \(value)' \"\(plist)\"")
        }
        plistLines.append("/usr/bin/codesign -f -s - \"/Applications/Steam.app/Contents/MacOS/steam_osx\"")
        plistLines.append("/usr/bin/codesign -f -s - \"/Applications/Steam.app\"")

        let script = (["#!/bin/sh", "set -e"] + copies + plistLines).joined(separator: "\n") + "\n"
        let file = FileManager.default.temporaryDirectory.appending(path: "macsteam-install-\(UUID().uuidString).sh")
        try script.write(to: file, atomically: true, encoding: .utf8)
        try? Paths.ensureDir(Paths.configDir)
        try? script.write(to: Paths.configDir.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: file) }

        let command = "do shell script \"sh \(file.path)\" with administrator privileges"
        AppLog.write("elevated command: \(command)", category: "install")
        let result = Subprocess.run("/usr/bin/osascript", [
            "-e", "do shell script \"sh \(file.path)\" with administrator privileges",
        ])
        if result.code != 0 {
            throw StepFailure(step: "Install as administrator", detail: result.stderr)
        }

        if let version = bundledDylibVersion() {
            try? Paths.ensureDir(Paths.configDir)
            try? version.write(to: Paths.configDir.appendingPathComponent("dylib.version"),
                               atomically: true, encoding: .utf8)
        }
        try? writeUpdateBlock()
        registerBundle()
    }

    /// The injection list built from where each dylib is coming *from*, in load
    /// order: macSteam first, CloudRedirect's runtime next, then NotProton's.
    ///
    /// The destination path is what goes into `LSEnvironment`, but the architecture
    /// is read from the source, because on a first install the destination does not
    /// exist yet. An entry whose source is missing is left out.
    /// Test seam for `insertList`: the launcher's architecture is passed in so the
    /// rule can be exercised without a Steam installed.
    static func insertListForTesting(sources: [(destination: URL, source: URL?)],
                                     launcherIntelOnly: Bool) -> [String] {
        insertList(sources: sources, launcherIntelOnly: launcherIntelOnly)
    }

    private static func insertList(sources: [(destination: URL, source: URL?)]) -> [String] {
        insertList(sources: sources, launcherIntelOnly: steamLauncherIsIntelOnly())
    }

    private static func insertList(sources: [(destination: URL, source: URL?)],
                                   launcherIntelOnly: Bool) -> [String] {
        var paths: [String] = []
        var skipped: [String] = []
        for (destination, source) in sources {
            guard let source, FileManager.default.fileExists(atPath: source.path) else { continue }
            let archs = architectures(of: source.path)
            if launcherIntelOnly && !archs.contains("x86_64") {
                skipped.append(source.lastPathComponent)
                continue
            }
            paths.append(destination.path)
        }
        if !skipped.isEmpty {
            AppLog.write("left out of Steam's injection list (arm64-only, Steam runs Intel): "
                         + skipped.joined(separator: ", "), category: "install")
        }
        return paths
    }

    static func bundledDylibVersion() -> String? {
        guard let url = Bundle.main.url(forResource: "macsteam.dylib", withExtension: "version") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func deployedDylibVersion() -> String? {
        // The file itself is the truth: a copy put in place by hand (install.sh run
        // in a terminal, or a build moved into place) leaves the marker behind, and
        // the window then offered an update that was already installed.
        if let bundled = bundledDylibVersion(),
           let mine = Bundle.main.url(forResource: "macsteam", withExtension: "dylib"),
           let theirs = try? Data(contentsOf: Paths.steamAppInjectedDylib),
           let ours = try? Data(contentsOf: mine), theirs == ours {
            let marker = Paths.configDir.appendingPathComponent("dylib.version")
            let recorded = (try? String(contentsOf: marker, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if recorded != bundled {
                try? Paths.ensureDir(Paths.configDir)
                try? bundled.write(to: marker, atomically: true, encoding: .utf8)
            }
            return bundled
        }
        let url = Paths.configDir.appendingPathComponent("dylib.version")
        return try? String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func updateBlockEnabled() -> Bool {
        FileManager.default.fileExists(atPath: Paths.steamCfgRoot.path)
    }

    // MARK: - Install

    static func install(sourceDylib: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Paths.steamApp.path) else {
            throw StepFailure(step: "Locate Steam", detail: "/Applications/Steam.app not found. Install Steam first.")
        }
        guard fm.fileExists(atPath: sourceDylib.path) else {
            throw StepFailure(step: "Locate payload", detail: "Bundled macsteam.dylib is missing.")
        }
        ensureClientBridge()
        // App Management permission follows the app's signature, so a freshly built
        // macSteam loses it and cannot write the bundle at all. Root is not subject to
        // that check, so the same copies, plist writes and signatures run through an
        // authorised shell instead of the install failing outright.
        do {
            try ensureModifiable()
        } catch is PermissionDenied {
            try installElevated(sourceDylib: sourceDylib)
            return
        }

        Subprocess.killSteam()
        // A Steam update removes NotProton's dylib along with everything else; it
        // belongs in the injection list this install writes, so put it back first.
        restoreNotProtonDylib()

        do {
            try replaceInPlace(from: sourceDylib, to: Paths.steamAppInjectedDylib)

            // Write the deployed version so update checks can compare against it.
            if let version = bundledDylibVersion() {
                try? Paths.ensureDir(Paths.configDir)
                let versionFile = Paths.configDir.appendingPathComponent("dylib.version")
                try? version.write(to: versionFile, atomically: true, encoding: .utf8)
            }
        } catch {
            throw StepFailure(step: "Copy payload", detail: error.localizedDescription)
        }

        try deploySignatures()
        try CloudRedirectRuntime.install()
        try deployOnlineFix()
        _ = CloudRedirect.configure()

        try plistSet(":LSEnvironment:DYLD_INSERT_LIBRARIES", mergedInsertList())
        try configureOnlineFixEnvironment()

        // Sign inner-to-outer so each seal covers the one below.
        try adhocSign(Paths.steamAppInjectedDylib)
        try adhocSign(Paths.steamAppExecutable)
        try adhocSign(Paths.steamApp)

        try writeUpdateBlock()

        registerBundle()
    }

    // MARK: - Update block (steam.cfg)

    static func writeUpdateBlock() throws {
        let body = "BootStrapperInhibitUpdateOnLaunch=enable\n"
        for url in [Paths.steamCfgRoot, Paths.steamCfgInner] {
            do {
                try Paths.ensureDir(url.deletingLastPathComponent())
                try body.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                if url == Paths.steamCfgRoot {
                    throw StepFailure(step: "Write steam.cfg", detail: error.localizedDescription)
                }
            }
        }
    }

    static func enableUpdateBlock() throws {
        try writeUpdateBlock()
    }

    static func disableUpdateBlock() throws {
        let fm = FileManager.default
        for url in [Paths.steamCfgRoot, Paths.steamCfgInner] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    // MARK: - LSEnvironment read

    static func lsEnvironmentInsert() -> String? {
        let out = Subprocess.run("/usr/libexec/PlistBuddy",
                      ["-c", "Print :LSEnvironment:DYLD_INSERT_LIBRARIES", Paths.steamAppInfoPlist.path])
        guard out.code == 0 else { return nil }
        let v = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    private static func insertedLibraries() -> [String] {
        lsEnvironmentInsert()?.split(separator: ":").map(String.init) ?? []
    }

    /// The CPU architectures a Mach-O file at `path` carries, or none when it is
    /// missing or not a Mach-O.
    static func architectures(of path: String) -> Set<String> {
        let out = Subprocess.run("/usr/bin/lipo", ["-archs", path])
        guard out.code == 0 else { return [] }
        return Set(out.stdout.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
    }

    /// Whether Steam's own launcher runs as x86_64 only.
    ///
    /// Steam ships this bundle as an x86_64 process on Apple Silicon (it runs under
    /// Rosetta), and it only becomes universal once its own self-update has replaced
    /// the launcher. An arm64-only dylib in `LSEnvironment` cannot be loaded into an
    /// x86_64 process: dyld aborts the launch before Steam draws anything, which is
    /// exactly how a working Steam ends up not starting at all. The check therefore
    /// follows the launcher's own slice rather than assuming either one.
    static func steamLauncherIsIntelOnly() -> Bool {
        let archs = architectures(of: Paths.steamAppExecutable.path)
        guard !archs.isEmpty else { return true }   // unreadable: the safe answer
        return !archs.contains("arm64")
    }

    /// The dylibs that may go in the injection list, and the reason for anything
    /// left out, so a refused library is reported instead of silently killing Steam.
    /// `launcherIntelOnly` is passed in so this can be exercised without a Steam
    /// installed; the callers use `steamLauncherIsIntelOnly()`.
    static func injectableDylibs(_ candidates: [URL],
                                 launcherIntelOnly: Bool = steamLauncherIsIntelOnly())
        -> (paths: [String], skipped: [String]) {
        var paths: [String] = []
        var skipped: [String] = []
        for url in candidates {
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let archs = architectures(of: url.path)
            if launcherIntelOnly && !archs.contains("x86_64") {
                skipped.append(url.lastPathComponent)
                continue
            }
            paths.append(url.path)
        }
        return (paths, skipped)
    }

    private static func mergedInsertList() -> String {
        // macSteam's dylib first, then CloudRedirect's runtime, then anything else
        // already in the list (NotProton's dylib, for the combined app).
        // onlinefix.dylib is deliberately not injected: its hook on Steam's launch
        // path did not survive alongside the other dylibs, so OnlineFix routing
        // lives inside macsteam.dylib again.
        // NotProton's dylib is named outright as well: after a Steam update it came
        // back to the bundle but was not in the list any more, and "keep what the list
        // already has" cannot reintroduce it.
        //
        // Every entry is arch-checked against the launcher. CloudRedirect's macOS
        // transport is arm64-only by design, so on an Intel-launcher Steam it is left
        // out (Cloud Saves then reports why) instead of aborting Steam's launch.
        let notproton = Paths.steamApp.appendingPathComponent("Contents/MacOS/notproton.dylib")
        let candidates = [Paths.steamAppInjectedDylib,
                          Paths.steamAppCloudRedirectDylib,
                          notproton]
        let (ours, skipped) = injectableDylibs(candidates)
        if !skipped.isEmpty {
            AppLog.write("left out of Steam's injection list (arm64-only, Steam runs Intel): "
                         + skipped.joined(separator: ", "), category: "install")
        }
        let existing = insertedLibraries().filter {
            !ours.contains($0)
                && !candidates.map(\.path).contains($0)
                && $0 != Paths.steamAppOnlineFixDylib.path
                && injectableDylibs([URL(fileURLWithPath: $0)]).paths.contains($0)
        }
        return (ours + existing).joined(separator: ":")
    }

    // MARK: - Shell primitives

    private static func plistSet(_ keyPath: String, _ value: String) throws {
        let set = Subprocess.run("/usr/libexec/PlistBuddy",
                      ["-c", "Set \(keyPath) \(value)", Paths.steamAppInfoPlist.path])
        if set.code != 0 {
            let add = Subprocess.run("/usr/libexec/PlistBuddy",
                          ["-c", "Add \(keyPath) string \(value)", Paths.steamAppInfoPlist.path])
            if add.code != 0 {
                throw StepFailure(step: "Patch Info.plist", detail: add.stderr.isEmpty ? set.stderr : add.stderr)
            }
        }
    }

    private static func adhocSign(_ url: URL) throws {
        let out = Subprocess.run("/usr/bin/codesign", ["-f", "-s", "-", url.path])
        if out.code != 0 {
            throw StepFailure(step: "Sign \(url.lastPathComponent)", detail: out.stderr)
        }
    }

    private static func registerBundle() {
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/"
            + "LaunchServices.framework/Support/lsregister"
        _ = Subprocess.run(lsregister, ["-f", Paths.steamApp.path])
    }

    /// OnlineFix's dylib and the per-build profiles it resolves its hooks from.
    /// Bundled by scripts/build-onlinefix.sh; absent in builds that skip it.
    static func bundledOnlineFixDylib() -> URL? {
        Bundle.main.resourceURL?.appendingPathComponent("onlinefix.dylib")
    }

    private static func onlineFixInjected() -> Bool {
        FileManager.default.fileExists(atPath: Paths.steamAppOnlineFixDylib.path)
            && insertedLibraries().contains(Paths.steamAppOnlineFixDylib.path)
    }

    /// Puts OnlineFix's dylib in Steam.app beside macSteam's. It is a separate
    /// injection, not part of macsteam.dylib: it owns its own hooks, game list and
    /// signature profiles, and can be updated or removed on its own.
    static func deployOnlineFix() throws {
        let fm = FileManager.default
        guard let bundled = bundledOnlineFixDylib(),
              fm.fileExists(atPath: bundled.path) else { return }

        let dest = Paths.steamAppOnlineFixDylib
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: bundled, to: dest)
        try adhocSign(dest)
        try deployOnlineFixProfiles()
    }

    /// The runtime folder the dylib points at with ONLINEFIX_SIG, one JSON per
    /// Steam build it knows.
    private static func deployOnlineFixProfiles() throws {
        let fm = FileManager.default
        guard let resources = Bundle.main.resourceURL else { return }
        let source = resources.appendingPathComponent("runtime", isDirectory: true)
        let profiles = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "json" } ?? []
        guard !profiles.isEmpty else { return }

        try Paths.ensureDir(Paths.onlineFixRuntimeDir)
        for profile in profiles {
            let target = Paths.onlineFixRuntimeDir.appendingPathComponent(profile.lastPathComponent)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: profile, to: target)
        }
    }

    /// ONLINEFIX_SIG/CONFIG/LOG travel to Steam in LSEnvironment, the same way the
    /// injection list does, so a Finder launch sees them too.
    private static func configureOnlineFixEnvironment() throws {
        guard bundledOnlineFixDylib() != nil else { return }
        try Paths.ensureDir(Paths.onlineFixSupportDir)
        try Paths.ensureDir(Paths.onlineFixRuntimeDir)
        // CONFIG is the routed subset, not the manager's whole list: a game set
        // to keep its real AppID must reach Steam as itself.
        OnlineFixRoutingFile.writeFromManager()
        try plistSet(":LSEnvironment:ONLINEFIX_SIG", Paths.onlineFixRuntimeDir.path)
        try plistSet(":LSEnvironment:ONLINEFIX_CONFIG", Paths.onlineFixRoutingFile.path)
        try plistSet(":LSEnvironment:ONLINEFIX_LOG", Paths.onlineFixLogFile.path)
    }

    // MARK: - Signatures


    private static func deploySignatures() throws {
        guard let bundledSigs = Bundle.main.url(forResource: "signatures", withExtension: nil) else {
            throw StepFailure(step: "Deploy signatures", detail: "Bundled signatures missing from app.")
        }
        let dest = Paths.signaturesDir
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try Paths.ensureDir(dest)
        let enumerator = fm.enumerator(at: bundledSigs, includingPropertiesForKeys: nil)
        while let src = enumerator?.nextObject() as? URL {
            guard src.hasDirectoryPath == false else { continue }
            let rel = src.path.replacingOccurrences(of: bundledSigs.path + "/", with: "")
            let target = dest.appendingPathComponent(rel)
            try Paths.ensureDir(target.deletingLastPathComponent())
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: src, to: target)
        }
    }

    /// Copies `source` over `target` in place, the way `cp -f` does.
    ///
    /// `FileManager.copyItem` refuses a destination that already exists, and
    /// `removeItem` followed by `copyItem` is refused outright for anything inside
    /// Steam.app: macOS treats removing a file from a signed bundle as invalidating
    /// it, while overwriting the file's own bytes is allowed (as the user). So the
    /// copy truncates the destination and writes into it, and leaves the signing step
    /// that follows to reseal the bundle.
    static func replaceInPlace(from source: URL, to target: URL) throws {
        let data = try Data(contentsOf: source)
        let fd = open(target.path, O_WRONLY | O_TRUNC | O_CREAT, 0o755)
        guard fd >= 0 else {
            let code = errno
            if code == EACCES || code == EPERM { throw PermissionDenied() }
            throw StepFailure(step: "Copy \(target.lastPathComponent)",
                              detail: String(cString: strerror(code)))
        }
        defer { close(fd) }
        var written = 0
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            while written < raw.count {
                let n = write(fd, base + written, raw.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    let code = errno
                    if code == EACCES || code == EPERM { throw PermissionDenied() }
                    throw StepFailure(step: "Copy \(target.lastPathComponent)",
                                      detail: String(cString: strerror(code)))
                }
                written += n
            }
        }
        _ = fsync(fd)
    }

    // MARK: - Preflight

    /// Whether this process may replace a file that is already inside Steam.app.
    ///
    /// Creating a *new* file there proves nothing: App Management lets that through
    /// and only refuses a change to a file the bundle's signature covers, which is
    /// every dylib the installer has to replace. It has to be an in-place overwrite
    /// as well: an atomic write renames a new file over the old one, and macOS
    /// refuses that for a sealed bundle even as root, while `cp` (truncate and write)
    /// succeeds as the user. So the probe opens Steam's own launcher and rewrites its
    /// first byte with the value that is already there, which is exactly the
    /// operation the install then performs.
    static func ensureModifiable() throws {
        let probe = Paths.steamAppExecutable
        let fd = open(probe.path, O_RDWR)
        guard fd >= 0 else {
            let code = errno
            if code == EACCES || code == EPERM {
                throw PermissionDenied()
            }
            throw StepFailure(step: "Check Steam.app access",
                              detail: String(cString: strerror(code)))
        }
        defer { close(fd) }

        var byte: UInt8 = 0
        guard pread(fd, &byte, 1, 0) == 1 else {
            throw StepFailure(step: "Check Steam.app access",
                              detail: "Could not read \(probe.lastPathComponent).")
        }
        if pwrite(fd, &byte, 1, 0) != 1 {
            let code = errno
            if code == EACCES || code == EPERM {
                throw PermissionDenied()
            }
            throw StepFailure(step: "Check Steam.app access",
                              detail: String(cString: strerror(code)))
        }
        if fsync(fd) != 0 {
            throw StepFailure(step: "Check Steam.app access",
                              detail: String(cString: strerror(errno)))
        }
    }
}
