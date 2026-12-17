// Adapted from SkillzNoLogic/macsteam-tweaked, commit 8f4e648 (AGPL-3.0).
// Bridgeplay is maintained separately at github.com/raymondchins/Bridgeplay.
import AppKit
import CryptoKit
import NotProtonApp
import SwiftUI

/// Bridgeplay, for people without CrossOver: a fork of NotProton that brings its own free Wine engine.
/// It stays its own app, with its own updates. This page installs it, keeps its files apart from
/// NotProton's, and says which of the two Steam is using.
struct BridgeplayView: View {
    @ObservedObject private var bridgeplay = BridgeplayModel.shared
    @State private var confirmingSwitch = false

    var body: some View {
        Form {
            Section("Play without CrossOver") {
                Text("Bridgeplay runs Windows games from your Mac's Steam on a free, open-source Wine engine. You don't need CrossOver or a license. It is a separate app by Raymond Chin, based on NotProton.")
                LabeledContent("Bridgeplay", value: bridgeplay.installedVersion.map { "Installed, version \($0)" } ?? "Not installed")
                LabeledContent("Steam is using", value: bridgeplay.active.title)
                HStack {
                    if bridgeplay.app == nil {
                        Button("Download and Install") { bridgeplay.install() }.disabled(bridgeplay.busy)
                    } else {
                        Button("Open Bridgeplay") { bridgeplay.open() }.disabled(bridgeplay.busy)
                    }
                    if bridgeplay.busy { ProgressView().controlSize(.small) }
                    if bridgeplay.downloading { Button("Cancel") { bridgeplay.cancel() } }
                    Link("Website", destination: URL(string: "https://bridgeplay.dev")!)
                    Link("Source", destination: URL(string: "https://github.com/raymondchins/Bridgeplay")!)
                }
                if let message = bridgeplay.message { Text(message).textSelection(.enabled) }
            }
            Section("Next step") {
                Text("Open Bridgeplay and follow its Setup Assistant. It downloads about 610 MB, sets up Rosetta and Apple's graphics, and installs itself into Steam. Then press Play on a Windows game in Steam.")
            }
            Section("Using it with the rest of this app") {
                Text("Steam can use Bridgeplay or NotProton, not both at once: whichever was installed into Steam last is the one in use. Their engines and settings are kept in separate folders, so you can switch.")
                Text("Use the switch here to preserve macSteam and CloudRedirect while changing the Windows engine. Steam quits before a switch.")
                Text("Both use the same prefix for a game. After a switch, the game may ask to rebuild it. If a game still starts with the other one, choose its tool in Steam: Properties, Compatibility.")
                Text("MacGameFix's plugin fixes and NotProton's plugins work only with NotProton.")
                if bridgeplay.hasNotProtonFiles {
                    Label("Remove Everything in Bridgeplay also deletes NotProton's files.", systemImage: "exclamationmark.triangle")
                }
                if bridgeplay.active == .bridgeplay {
                    Button("Switch Steam to NotProton…") { confirmingSwitch = true }.disabled(bridgeplay.busy)
                } else if bridgeplay.canSwitchToBridgeplay {
                    Button("Switch Steam to Bridgeplay…") { confirmingSwitch = true }.disabled(bridgeplay.busy)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { bridgeplay.refresh() }
        // Setup happens in Bridgeplay's own window, so look again on the way back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            bridgeplay.refresh()
        }
        .confirmationDialog("Switch Steam to \(other.title)?", isPresented: $confirmingSwitch) {
            Button("Switch") { bridgeplay.switchSteam(to: other) }
        } message: {
            Text("Steam will quit. macSteam's other libraries will be preserved."
                + (other == .notProton ? " NotProton needs CrossOver." : ""))
        }
    }

    private var other: BridgeplaySteam.Active { bridgeplay.active == .bridgeplay ? .notProton : .bridgeplay }
}

/// One for the app, so a download survives leaving the page.
@MainActor
final class BridgeplayModel: ObservableObject {
    static let shared = BridgeplayModel()

    @Published private(set) var app: URL?
    @Published private(set) var installedVersion: String?
    @Published private(set) var active = BridgeplaySteam.Active.none
    @Published private(set) var hasNotProtonFiles = false
    @Published private(set) var setUp = false
    @Published private(set) var downloading = false
    @Published private(set) var switching = false
    @Published private(set) var message: String?
    private var task: Task<Void, Never>?

    var busy: Bool { downloading || switching }
    /// Once its own Setup Assistant has been through: that sets up the engine, which a switch does not.
    var canSwitchToBridgeplay: Bool { app != nil && setUp && active != .bridgeplay }

    func refresh() {
        app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: BridgeplayDownload.identifier)
        installedVersion = app.flatMap {
            NSDictionary(contentsOf: $0.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        }
        hasNotProtonFiles = FileManager.default.fileExists(atPath: BridgeplayFiles.live.notProton.appendingPathComponent("runners").path)
        setUp = FileManager.default.fileExists(atPath: BridgeplayFiles.live.bridgeplay.appendingPathComponent("dylib.version").path)
        Task { active = await BridgeplaySteam.active() }
    }

    func install() {
        guard !busy else { return }
        downloading = true
        task = Task {
            defer { downloading = false; refresh() }
            do {
                message = "Downloading Bridgeplay…"
                let downloaded = try await BridgeplayDownload.fetch()
                defer { try? FileManager.default.removeItem(at: downloaded.deletingLastPathComponent()) }
                try Task.checkCancellation()
                message = "Checking its signature…"
                try await BridgeplayDownload.verify(downloaded)
                try Task.checkCancellation()
                let target = URL(fileURLWithPath: "/Applications/Bridgeplay.app")
                guard !FileManager.default.fileExists(atPath: target.path) else {
                    message = "Bridgeplay is already in Applications."; return
                }
                message = "Installing…"
                try await Task.detached { try FileManager.default.copyItem(at: downloaded, to: target) }.value
                message = "Installed in Applications. Open it to finish the setup."
            } catch is CancellationError { message = "Installation cancelled." }
            catch let error as URLError where error.code == .cancelled { message = "Installation cancelled." }
            catch { message = error.localizedDescription }
        }
    }

    func cancel() { task?.cancel() }

    func open() {
        guard let app, !busy else { return }
        Task {
            do {
                guard try BridgeplayFiles.live.keepApart() else {
                    message = "Bridgeplay's files from an older version are still in NotProton's folder, so opening it here could move NotProton's files too. Open Bridgeplay from Applications if you want it to move them."
                    return
                }
                message = "Follow Bridgeplay's Setup Assistant, then return here to switch Steam's engine."
                NSWorkspace.shared.open(app)
                refresh()
            } catch {
                message = "Bridgeplay was not opened: \(error.localizedDescription)"
            }
        }
    }

    func switchSteam(to target: BridgeplaySteam.Active) {
        guard !busy else { return }
        switching = true
        message = "Installing \(target.title) into Steam…"
        Task {
            let steam = BridgeplaySteam.steamApp
            let library = steam.appendingPathComponent("Contents/MacOS/notproton.dylib")
            let previous = BridgeplaySteam.currentInsert(in: steam)
            let previousLibrary = try? Data(contentsOf: library)
            do {
                // Both installers refuse to install while another dylib is in the list, and
                // each writes its own list back. Restore the old list if the install fails.
                _ = try await BridgeplaySteam.clearInjection()
                do {
                    if target == .bridgeplay {
                        guard let binary = app.flatMap({ Bundle(url: $0)?.executableURL }), try BridgeplayFiles.live.keepApart() else {
                            throw CrossOverDownload.failure("Bridgeplay could not be used here. Open it and follow its Status page.")
                        }
                        try await CrossOverDownload.run(binary.path, ["--install-into-steam"])
                    } else {
                        let result = await NotProtonEmbed.installIntoSteam()
                        guard result.succeeded else { throw CrossOverDownload.failure(result.message) }
                    }
                } catch { throw error }
                try await BridgeplaySteam.preserveCompanions(previous)
                message = "Steam now uses \(target.title). Start Steam again to play."
            } catch {
                do {
                    if let previousLibrary { try previousLibrary.write(to: library) }
                    await BridgeplaySteam.restoreInjection(previous)
                    message = "Switch failed; the previous engine was restored. \(error.localizedDescription)"
                } catch {
                    message = "Switch failed and restoration needs attention: \(error.localizedDescription)"
                }
            }
            switching = false
            refresh()
        }
    }
}

/// Bridgeplay's first start moves a "notproton" support folder into its own, taking it for an older
/// Bridgeplay's, and NotProton then has no engines, settings or plugins. It skips the move
/// once its marker says "done", so that is written before it can start.
nonisolated struct BridgeplayFiles {
    let notProton: URL
    let bridgeplay: URL

    static var live: BridgeplayFiles {
        let support = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return BridgeplayFiles(notProton: support.appendingPathComponent("notproton"),
                               bridgeplay: support.appendingPathComponent("bridgeplay"))
    }

    static let markerName = ".migrated-3.0.0"

    /// False, with nothing written, when a move is under way or the folder really is an older Bridgeplay's.
    @discardableResult
    func keepApart() throws -> Bool {
        let marker = bridgeplay.appendingPathComponent(Self.markerName)
        for file in [marker, notProton.appendingPathComponent(Self.markerName)] {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            return text.split(whereSeparator: \.isNewline).contains("done")
        }
        // Older Bridgeplay builds named their tools notproton-winecx-* and notproton-winehq-*.
        let tools = (try? String(contentsOf: notProton.appendingPathComponent("tools"), encoding: .utf8)) ?? ""
        guard !tools.contains("notproton-winecx"), !tools.contains("notproton-winehq") else { return false }
        try FileManager.default.createDirectory(at: bridgeplay, withIntermediateDirectories: true)
        try "done\n".write(to: marker, atomically: true, encoding: .utf8)
        return true
    }

    /// At launch, for a Bridgeplay installed outside this app.
    static func protectAtLaunch() {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: BridgeplayDownload.identifier) != nil else { return }
        _ = try? live.keepApart()
    }
}

/// Both install a library of the same name into Steam, so only its contents tell them apart.
nonisolated enum BridgeplaySteam {
    enum Active: Equatable {
        case bridgeplay, notProton, none
        var title: String {
            switch self {
            case .bridgeplay: "Bridgeplay"
            case .notProton: "NotProton"
            case .none: "Neither"
            }
        }
    }

    static var steamApp: URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: "steamAppPath") ?? "/Applications/Steam.app")
    }

    static func active() async -> Active {
        let steam = steamApp
        return await Task.detached { active(in: steam) }.value
    }

    static func active(in steam: URL) -> Active {
        let library = steam.appendingPathComponent("Contents/MacOS/notproton.dylib")
        guard let insert = currentInsert(in: steam) else { return .none }
        let loaded = insert.split(separator: ":").map(String.init)
        guard loaded.contains(library.path), let data = try? Data(contentsOf: library, options: .mappedIfSafe) else { return .none }
        return data.range(of: Data("bridgeplay-proton".utf8)) == nil ? .notProton : .bridgeplay
    }

    static func currentInsert(in steam: URL = steamApp) -> String? {
        let plist = NSDictionary(contentsOf: steam.appendingPathComponent("Contents/Info.plist"))
        let environment = plist?["LSEnvironment"] as? [String: Any]
        return environment?["DYLD_INSERT_LIBRARIES"] as? String
    }

    /// Bridgeplay and NotProton both refuse to install while another dylib is in
    /// DYLD_INSERT_LIBRARIES. Returns the old list so a failed switch can restore it.
    static func clearInjection(in steam: URL = steamApp) async throws -> String? {
        await Task.detached { Subprocess.killSteam() }.value
        guard let old = currentInsert(in: steam), !old.isEmpty else { return nil }
        let plist = steam.appendingPathComponent("Contents/Info.plist")
        try await CrossOverDownload.run("/usr/libexec/PlistBuddy", ["-c", "Delete :LSEnvironment:DYLD_INSERT_LIBRARIES", plist.path])
        try await CrossOverDownload.run("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", steam.path])
        return old
    }

    static func preserveCompanions(_ old: String?, in steam: URL = steamApp) async throws {
        let current = currentInsert(in: steam)?.split(separator: ":").map(String.init) ?? []
        let companions = old?.split(separator: ":").map(String.init).filter {
            URL(fileURLWithPath: $0).lastPathComponent != "notproton.dylib"
                && FileManager.default.fileExists(atPath: $0)
        } ?? []
        let merged = mergedLibraries(companions: companions, current: current)
        let plist = steam.appendingPathComponent("Contents/Info.plist")
        let environment = (NSDictionary(contentsOf: plist)?["LSEnvironment"] as? [String: Any]) ?? [:]
        let operation = environment["DYLD_INSERT_LIBRARIES"] == nil ? "Add" : "Set"
        let type = operation == "Add" ? " string" : ""
        try await CrossOverDownload.run("/usr/libexec/PlistBuddy", ["-c", "\(operation) :LSEnvironment:DYLD_INSERT_LIBRARIES\(type) \(merged.joined(separator: ":"))", plist.path])
        try await CrossOverDownload.run("/usr/bin/codesign", ["--force", "--sign", "-", steam.path])
    }

    static func mergedLibraries(companions: [String], current: [String]) -> [String] {
        var merged = companions.filter { URL(fileURLWithPath: $0).lastPathComponent != "notproton.dylib" }
        for path in current where !merged.contains(path) { merged.append(path) }
        return merged
    }

    static func restoreInjection(_ old: String?, in steam: URL = steamApp) async {
        guard let old, currentInsert(in: steam) != old else { return }
        let plist = steam.appendingPathComponent("Contents/Info.plist")
        _ = try? await CrossOverDownload.run("/usr/libexec/PlistBuddy", ["-c", "Delete :LSEnvironment:DYLD_INSERT_LIBRARIES", plist.path])
        _ = try? await CrossOverDownload.run("/usr/libexec/PlistBuddy", ["-c", "Add :LSEnvironment:DYLD_INSERT_LIBRARIES string \(old)", plist.path])
        _ = try? await CrossOverDownload.run("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", steam.path])
    }
}

/// Only process/error utilities from macsteam-tweaked's download helper are needed.
nonisolated enum CrossOverDownload {
    static func failure(_ text: String) -> NSError {
        NSError(domain: "BridgeplayInstaller", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }

    static func run(_ executable: String, _ args: [String]) async throws {
        try await Task.detached {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = args
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw failure(String(decoding: data, as: UTF8.self))
            }
        }.value
    }
}

nonisolated enum BridgeplayDownload {
    static let identifier = "com.bridgeplay.Bridgeplay"
    static let team = "AF38EA29BA"
    /// Bridgeplay's Sparkle key, used when GitHub's rate-limited API cannot give the hash.
    static let sparkleKey = "KrO6vVqAJozBSnfrLuyhBU/Kfhg8klI8ftl7CQ2sV98="

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL; let digest: String? }
        let assets: [Asset]
    }

    private struct Asset {
        let url: URL
        let digest: String?
        let signature: String?
    }

    /// The newest release, unpacked in a folder of its own.
    static func fetch() async throws -> URL {
        let asset: Asset
        if let api = await apiAsset() { asset = api } else { asset = try await appcastAsset() }
        let (archive, response) = try await URLSession.shared.download(from: asset.url)
        defer { try? FileManager.default.removeItem(at: archive) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw CrossOverDownload.failure("Bridgeplay could not be downloaded. Try again later.")
        }
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        if let digest = asset.digest {
            let hash = SHA256.hash(data: data)
            guard digest == "sha256:" + hash.map({ String(format: "%02x", $0) }).joined() else {
                throw CrossOverDownload.failure("The download does not match the published release. Try again.")
            }
        } else if let signature = asset.signature {
            guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: sparkleKey)!),
                  let signed = Data(base64Encoded: signature),
                  key.isValidSignature(signed, for: data) else {
                throw CrossOverDownload.failure("The download does not match Bridgeplay's signed release. Try again.")
            }
        } else {
            throw CrossOverDownload.failure("GitHub did not return a Bridgeplay release. Try again later.")
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("macSteam-Bridgeplay-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            try await CrossOverDownload.run("/usr/bin/ditto", ["-x", "-k", archive.path, work.path])
            let app = work.appendingPathComponent("Bridgeplay.app")
            guard FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/Info.plist").path) else {
                throw CrossOverDownload.failure("The archive did not contain Bridgeplay.app.")
            }
            return app
        } catch { try? FileManager.default.removeItem(at: work); throw error }
    }

    /// GitHub's API gives the published SHA-256, but its unauthenticated limit can be
    /// exhausted by other update checks. Fall back to Bridgeplay's signed appcast.
    private static func apiAsset() async -> Asset? {
        guard let latest = URL(string: "https://api.github.com/repos/raymondchins/Bridgeplay/releases/latest"),
              let (json, answer) = try? await URLSession.shared.data(from: latest),
              (answer as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONDecoder().decode(Release.self, from: json),
              let asset = release.assets.first(where: { $0.name == "Bridgeplay.zip" }) else { return nil }
        return Asset(url: asset.browser_download_url, digest: asset.digest, signature: nil)
    }

    private static func appcastAsset() async throws -> Asset {
        let url = URL(string: "https://github.com/raymondchins/Bridgeplay/releases/latest/download/appcast.xml")!
        let (data, answer) = try await URLSession.shared.data(from: url)
        guard (answer as? HTTPURLResponse)?.statusCode == 200,
              let xml = String(data: data, encoding: .utf8),
              let enclosure = xml.components(separatedBy: "<enclosure").dropFirst().first,
              let link = attribute("url", in: enclosure),
              let linkURL = URL(string: link.replacingOccurrences(of: "&amp;", with: "&")),
              linkURL.scheme == "https", linkURL.host == "github.com",
              linkURL.path.hasPrefix("/raymondchins/Bridgeplay/releases/download/"),
              let signature = attribute("sparkle:edSignature", in: enclosure) else {
            throw CrossOverDownload.failure("GitHub did not return a Bridgeplay release. Try again later.")
        }
        return Asset(url: linkURL, digest: nil, signature: signature)
    }

    private static func attribute(_ name: String, in text: String) -> String? {
        guard let range = text.range(of: name + "=\"") else { return nil }
        let rest = text[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// Bridgeplay's own Developer ID, and Apple's notarization.
    static func verify(_ app: URL) async throws {
        let requirement = "=anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        try await CrossOverDownload.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", requirement, app.path])
        try await CrossOverDownload.run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
    }
}
