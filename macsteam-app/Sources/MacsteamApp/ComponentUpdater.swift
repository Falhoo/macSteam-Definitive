// Independent updates for the two components macSteam ships: NotProton and
// MacGameFix. Each one follows its own GitHub release, checks its own version,
// downloads its own zip and installs it into the app's Resources — macSteam
// itself still updates through Sparkle, separately.
//
// NotProton's release ships a whole NotProton.app whose payload is the Wine
// loader and the bridge; MacGameFix's release ships a MacGameFix.app whose
// Resources are the catalog, the fixes and the NotProton plugins. The app's
// Resources already hold both in the layout build.sh assembles, so installing
// an update is merging the release's files over them.
import Foundation
import Combine
import OnlineFixApp

@MainActor
final class ComponentUpdater: ObservableObject {
    static let shared = ComponentUpdater()

    enum Component: String, CaseIterable, Identifiable {
        case notProton
        case macGameFix

        var id: String { rawValue }

        var title: String {
            switch self {
            case .notProton: return "NotProton"
            case .macGameFix: return "MacGameFix"
            }
        }

        var repo: String {
            switch self {
            case .notProton: return "NotProtonNot/NotProton"
            case .macGameFix: return "MathiasKowoll/MacGameFix"
            }
        }

        /// Info.plist key build.sh stamps with the version the build carries.
        var infoKey: String {
            switch self {
            case .notProton: return "NotProtonVersion"
            case .macGameFix: return "MacGameFixVersion"
            }
        }

        /// File written into the app's Resources when an update installs, so the
        /// version travels with the bundle it describes.
        var versionFile: String { "macsteam-component-\(rawValue).version" }

        /// The release asset that holds the component.
        func assetName(version: String) -> String {
            switch self {
            case .notProton: return "NotProton.zip"
            case .macGameFix: return "MacGameFix-\(version).zip"
            }
        }
    }

    enum State: Equatable {
        case current(String)
        case available(version: String, current: String?)
        case working(version: String)
        case installed(version: String)
        case failed(String)

        var isBusy: Bool { if case .working = self { return true } else { return false } }
        var hasUpdate: Bool { if case .available = self { return true } else { return false } }
    }

    struct Release {
        let version: String
        let assetName: String
        let assetURL: URL
    }

    @Published private(set) var states: [Component: State] = [:]
    @Published private(set) var isChecking = false

    private var releases: [Component: Release] = [:]
    private var started = false

    private init() {}

    /// Whether a newer component is downloaded and installed on its own.
    var autoUpdates: Bool {
        get {
            let d = UserDefaults.standard
            if d.object(forKey: "macsteam.componentAutoUpdate") == nil { return true }
            return d.bool(forKey: "macsteam.componentAutoUpdate")
        }
        set { UserDefaults.standard.set(newValue, forKey: "macsteam.componentAutoUpdate") }
    }

    // MARK: versions

    /// The version installed now: an update installed at runtime records itself
    /// in a file inside the app's Resources, otherwise the build's own stamped
    /// version is the answer.
    nonisolated static func installedVersion(_ c: Component) -> String? {
        if let res = Bundle.main.resourceURL,
           let stored = try? String(contentsOf: res.appendingPathComponent(c.versionFile), encoding: .utf8) {
            let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        guard let value = (Bundle.main.infoDictionary?[c.infoKey] as? String)?
            .trimmingCharacters(in: .whitespaces), !value.isEmpty, value != "unknown" else { return nil }
        return value
    }

    func state(for c: Component) -> State {
        if let state = states[c] { return state }
        if let v = Self.installedVersion(c) { return .current(v) }
        return .current("unknown")
    }

    // MARK: checking

    /// Called once at launch: looks for newer NotProton and MacGameFix, and
    /// installs them when automatic updates are on.
    func start() {
        guard !started else { return }
        started = true
        AppLog.write("component updater starting (autoInstall=\(autoUpdates))", category: "components")
        Task {
            AppLog.write("component check running", category: "components")
            await checkAll(autoInstall: autoUpdates)
        }
    }

    func checkAll(autoInstall: Bool = false) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        for c in Component.allCases {
            do {
                let release = try await Self.latestRelease(c)
                releases[c] = release
                let installed = Self.installedVersion(c)
                AppLog.write("component \(c.title): latest \(release.version), installed \(installed ?? "unknown")", category: "components")
                if let installed, Self.compare(release.version, installed) <= 0 {
                    states[c] = .current(installed)
                } else {
                    states[c] = .available(version: release.version, current: installed)
                    if autoInstall {
                        await install(c)
                    }
                }
            } catch {
                AppLog.write("component \(c.title): check failed: \(error.localizedDescription)", category: "components")
                if case .failed = states[c] { continue }
                if let installed = Self.installedVersion(c) { states[c] = .current(installed) }
            }
        }
    }

    /// The Settings row's button: install a newer version the check found.
    func update(_ c: Component) {
        guard !state(for: c).isBusy else { return }
        Task {
            if releases[c] == nil {
                guard let release = try? await Self.latestRelease(c) else {
                    states[c] = .failed("Couldn’t reach GitHub for \(c.title).")
                    return
                }
                releases[c] = release
            }
            await install(c)
        }
    }

    private func install(_ c: Component) async {
        guard let release = releases[c] else { return }
        states[c] = .working(version: release.version)
        do {
            let zip = try await Self.download(release.assetURL)
            defer { try? FileManager.default.removeItem(at: zip) }
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macsteam-\(c.rawValue)-\(UUID().uuidString)")
            let extract = dir.appendingPathComponent("x")
            try FileManager.default.createDirectory(at: extract, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }

            let r = Subprocess.run("/usr/bin/ditto", ["-x", "-k", zip.path, extract.path])
            guard r.code == 0 else {
                throw NSError(domain: "ComponentUpdater", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "The downloaded zip couldn’t be opened."])
            }
            try Self.installExtracted(c, from: extract)
            AppLog.write("component \(c.title): installed \(release.version)", category: "components")
            if let res = Bundle.main.resourceURL {
                try? release.version.write(to: res.appendingPathComponent(c.versionFile),
                                           atomically: true, encoding: .utf8)
            }
            states[c] = .installed(version: release.version)
            Self.reseal()
        } catch {
            AppLog.write("component \(c.title): install failed: \(error.localizedDescription)", category: "components")
            states[c] = .failed(error.localizedDescription)
        }
    }

    // MARK: GitHub

    static func latestRelease(_ c: Component) async throws -> Release {
        guard let url = URL(string: "https://api.github.com/repos/\(c.repo)/releases/latest") else {
            throw NSError(domain: "ComponentUpdater", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Bad release URL."])
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let assets = json["assets"] as? [[String: Any]], !assets.isEmpty else {
            throw NSError(domain: "ComponentUpdater", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "GitHub didn’t return a release for \(c.title)."])
        }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let wanted = c.assetName(version: version)
        let asset = assets.first { ($0["name"] as? String) == wanted }
            ?? assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
        guard let asset,
              let name = asset["name"] as? String,
              let link = asset["browser_download_url"] as? String,
              let assetURL = URL(string: link) else {
            throw NSError(domain: "ComponentUpdater", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "\(c.title) \(version) has no download."])
        }
        return Release(version: version, assetName: name, assetURL: assetURL)
    }

    private static func download(_ url: URL) async throws -> URL {
        let (tmp, _) = try await URLSession.shared.download(from: url)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsteam-component-\(UUID().uuidString).zip")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// Compares dotted versions; "1.3.2" beats "1.3.1".
    nonisolated static func compare(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    // MARK: installing

    /// Merges the release's files over the app's Resources.
    nonisolated static func installExtracted(_ c: Component, from dir: URL) throws {
        let fm = FileManager.default
        guard let res = Bundle.main.resourceURL else {
            throw NSError(domain: "ComponentUpdater", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "The app has no Resources folder."])
        }
        guard let app = findApp(in: dir) else {
            throw NSError(domain: "ComponentUpdater", code: 6,
                          userInfo: [NSLocalizedDescriptionKey: "The zip didn’t contain an app."])
        }

        switch c {
        case .notProton:
            // NotProton's payload lives inside its resource bundle; the runner
            // (payload/run) is patched for OnlineFix games after the update, so
            // a newer runner is kept and only the old one is a fallback.
            let srcBundle = app.appendingPathComponent(
                "Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources")
            let dstBundle = res.appendingPathComponent(
                "NotProtonApp_NotProtonApp.bundle/Contents/Resources")
            guard isDirectory(srcBundle) else {
                throw NSError(domain: "ComponentUpdater", code: 7,
                              userInfo: [NSLocalizedDescriptionKey: "NotProton’s components are missing from the download."])
            }
            let run = dstBundle.appendingPathComponent("payload/run")
            let savedRun = try? Data(contentsOf: run)
            let copy = Subprocess.run("/usr/bin/ditto", [srcBundle.path, dstBundle.path])
            guard copy.code == 0 else {
                throw NSError(domain: "ComponentUpdater", code: 8,
                              userInfo: [NSLocalizedDescriptionKey: "Couldn’t write NotProton into the app."])
            }
            var patched = false
            if let text = try? String(contentsOf: run, encoding: .utf8),
               let fixed = CompatibilityRunner.patched(text) {
                patched = true
                if fixed != text {
                    try? fixed.write(to: run, atomically: true, encoding: .utf8)
                }
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
            }
            if !patched, let savedRun {
                try? savedRun.write(to: run)
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
            }
            // Translations ship beside the bundle in macSteam's Resources.
            if let items = try? fm.contentsOfDirectory(at: srcBundle, includingPropertiesForKeys: nil) {
                for item in items where item.pathExtension == "lproj" {
                    let dst = res.appendingPathComponent(item.lastPathComponent)
                    try? fm.removeItem(at: dst)
                    try? fm.copyItem(at: item, to: dst)
                }
            }

        case .macGameFix:
            // MacGameFix's Resources are flat in macSteam's Resources: the
            // catalog, the fix scripts, the Wine modules and the NotProton plugins.
            let srcRes = app.appendingPathComponent("Contents/Resources")
            guard isDirectory(srcRes) else {
                throw NSError(domain: "ComponentUpdater", code: 9,
                              userInfo: [NSLocalizedDescriptionKey: "MacGameFix’s resources are missing from the download."])
            }
            let copy = Subprocess.run("/usr/bin/ditto", [srcRes.path, res.path])
            guard copy.code == 0 else {
                throw NSError(domain: "ComponentUpdater", code: 10,
                              userInfo: [NSLocalizedDescriptionKey: "Couldn’t write MacGameFix into the app."])
            }
        }
    }

    private nonisolated static func isDirectory(_ url: URL) -> Bool {
        var flag: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) && flag.boolValue
    }

    nonisolated static func findApp(in dir: URL) -> URL? {
        let fm = FileManager.default
        if let top = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            if let app = top.first(where: { $0.pathExtension == "app" }) { return app }
        }
        // Some archives wrap the app in a folder.
        if let en = fm.enumerator(at: dir, includingPropertiesForKeys: nil) {
            for case let url as URL in en where url.pathExtension == "app" {
                return url
            }
        }
        return nil
    }

    /// New resource files invalidate the app's ad-hoc seal; re-seal it so the
    /// bundle still checks out (nothing is signed with an identity here).
    nonisolated static func reseal() {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else { return }
        _ = Subprocess.run("/usr/bin/codesign", ["--force", "--deep", "-s", "-", app.path])
    }
}
