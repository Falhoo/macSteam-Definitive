// Runs the bundled CrossOver installer with administrator rights

import AppKit
import CryptoKit
import Foundation

/// Downloads CrossOver from CodeWeavers and installs it into /Applications by
/// running the bundle's crossover-install.sh. The script does the download, the
/// signature check and the install; the only thing asked of the user is the
/// administrator password macOS shows for `do shell script … with administrator
/// privileges`.
public enum CrossOverInstaller {

    /// The Install button asks for the latest supported CrossOver, trying the
    /// newest Preview first and falling back to the newest stable release.
    public static let defaultVersion = "latest"

    /// Skip Preview and install the newest stable release, with no sign-in.
    public static let stableVersion = "stable"

    /// What the channel prompt asks for.
    public enum Channel: Sendable {
        case preview
        case stable
    }

    public static func version(for channel: Channel) -> String {
        switch channel {
        case .preview: defaultVersion
        case .stable: stableVersion
        }
    }

    /// Asks whether to install CrossOver Preview (which needs a CodeWeavers
    /// sign-in) or the normal stable release.
    @MainActor
    public static func askChannel(present: Bool) -> Channel? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = present
            ? String(localized: "Install CrossOver Preview or Normal CrossOver?")
            : String(localized: "Which CrossOver should macSteam install?")
        alert.informativeText = String(
            localized: "CrossOver Preview is the newest build and requires a CodeWeavers sign-in. Normal CrossOver installs the latest stable release without a sign-in."
        )
        alert.addButton(withTitle: String(localized: "Install Preview…"))
        alert.addButton(withTitle: String(localized: "Install Normal Version…"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .preview
        case .alertSecondButtonReturn:
            return .stable
        default:
            return nil
        }
    }

    public static let target = URL(filePath: "/Applications/CrossOver.app", directoryHint: .isDirectory)
    public static let previewTarget = URL(
        filePath: "/Applications/CrossOver Preview.app", directoryHint: .isDirectory
    )

    /// The newest Preview build NotProton supports, derived from its pinned
    /// runner builds. Its releaseVersion is the Preview date (YYYYMMDD), while
    /// bundleVersion is the 27.x build number shown in About CrossOver.
    public static var latestPreview: (version: String, date: String)? {
        let previews = SupportedRunners.all.filter { build in
            build.releaseVersion.count == 8 && build.releaseVersion.allSatisfy(\.isNumber)
        }
        guard let newest = previews.max(by: { $0.releaseVersion < $1.releaseVersion }) else {
            return nil
        }
        return (newest.bundleVersion, newest.releaseVersion)
    }

    public static var latestPreviewDate: String? { latestPreview?.date }

    /// Stable archive to install when CodeWeavers' version feed is unreachable
    /// (for example when Cloudflare challenges the installer's curl). Derived
    /// from NotProton's pinned stable build, e.g. 26.3.0.39832 -> 26.3.0.
    public static var latestStableFallback: String? {
        let stable = SupportedRunners.all.filter { build in
            !(build.releaseVersion.count == 8 && build.releaseVersion.allSatisfy(\.isNumber))
        }
        guard let newest = stable.max(by: {
            $0.bundleVersion.compare($1.bundleVersion, options: .numeric) == .orderedAscending
        }) else { return nil }
        let parts = newest.bundleVersion.split(separator: ".").prefix(3)
        return parts.count == 3 ? parts.joined(separator: ".") : newest.releaseVersion
    }

    /// Folders a user-downloaded Preview archive may be sitting in, besides the
    /// installer's own download folder (`~/cracks`).
    public static var previewArchiveDirectories: [URL] {
        let fm = FileManager.default
        var dirs: [URL] = []
        for directory in [
            fm.urls(for: .downloadsDirectory, in: .userDomainMask).first,
            fm.urls(for: .desktopDirectory, in: .userDomainMask).first,
            fm.urls(for: .documentDirectory, in: .userDomainMask).first,
        ] {
            if let directory { dirs.append(directory) }
        }
        dirs.append(fm.homeDirectoryForCurrentUser.appending(path: "cracks", directoryHint: .isDirectory))
        return dirs
    }

    /// The best Preview zip already on disk: newest build date, ARM64/FEX ahead
    /// of the standard branch, then the most recently modified file. This is
    /// what lets a manually downloaded Preview archive install without sign-in.
    public static func localPreviewArchive(in directories: [URL] = previewArchiveDirectories) -> URL? {
        let fm = FileManager.default
        var best: (url: URL, date: Int, arm: Int, modified: Date)?
        for directory in directories {
            let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names {
                let lower = name.lowercased()
                guard lower.hasSuffix(".zip"),
                      lower.contains("crossover-preview"),
                      !lower.hasSuffix(".part")
                else { continue }
                let url = directory.appending(path: name)
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
                else { continue }
                let attributes = (try? fm.attributesOfItem(atPath: url.path)) ?? [:]
                let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
                guard size > 0 else { continue }
                let date = Self.newestDate(in: lower)
                let arm = (lower.contains("arm64") || lower.contains("aarch64")) ? 1 : 0
                let modified = (attributes[.modificationDate] as? Date) ?? .distantPast
                let better = best.map { current in
                    if date != current.date { return date > current.date }
                    if arm != current.arm { return arm > current.arm }
                    return modified > current.modified
                } ?? true
                if better { best = (url, date, arm, modified) }
            }
        }
        return best?.url
    }

    private static func newestDate(in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: "20[0-9]{6}") else { return 0 }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match -> Int? in
            guard let found = Range(match.range, in: text) else { return nil }
            return Int(text[found])
        }.max() ?? 0
    }

    /// The app in /Applications that the last install or activation touched.
    /// Preview keeps its own bundle name beside stable CrossOver.
    public static var installedApplication: URL? {
        let files = FileManager.default
        if hasCrossOverBundle(previewTarget) { return previewTarget }
        if hasCrossOverBundle(target) { return target }
        let applications = URL(filePath: "/Applications", directoryHint: .isDirectory)
        let names = ((try? files.contentsOfDirectory(atPath: applications.path)) ?? []).sorted()
        for name in names where name.hasPrefix("CrossOver") && name.hasSuffix(".app") {
            let app = applications.appending(path: name)
            if hasCrossOverBundle(app) { return app }
        }
        return nil
    }

    private static func hasCrossOverBundle(_ app: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: app.appending(path: "Contents/SharedSupport/CrossOver/share/crossover/data/tie.pub").path
        )
    }

    /// The notice shown before CrossOver is downloaded: it says the licence is
    /// activated without buying one, asks the player to buy CrossOver if they
    /// can, and points at CodeWeavers' store.
    public static let purchaseMessage = """
    this will allow you to download crossover, then crack its licence, although you can do this, please dont, if it wasnt for codeweavers, this probably wouldnt be a thing, hell, gaming on macos and linux wouldnt be a thing, if you can please pay for crossover insted of pirating it, we have thing option here for people who cant afford it but want to still be able to play games, if you're not gonna pirate anything, make it this one thing

    buy crossover:

    https://www.codeweavers.com/store
    """

    /// AES-256-GCM sealed CrossOver installer. The payload is compiled into the
    /// app binary (CrossOverInstallerPayload), not shipped as a script resource.
    private static let sealKey = SymmetricKey(data: Data([
        0x81, 0x40, 0x81, 0x06, 0xfe, 0xe8, 0xc5, 0x5f,
        0x9e, 0x2d, 0xb8, 0xe2, 0x50, 0x13, 0x1b, 0x0e,
        0xc8, 0x1e, 0xdc, 0x25, 0x0c, 0x1b, 0x4c, 0x47,
        0x69, 0x55, 0x33, 0x96, 0x72, 0xf2, 0xda, 0xc6,
    ]))
    private static let sealHeader = Data("MSCX2".utf8)

    public struct Failure: LocalizedError {
        public let detail: String

        public var errorDescription: String? { detail }
    }

    public enum Outcome: Sendable {
        case installed
        case cancelled
    }

    private enum Run: Sendable {
        case finished
        case cancelled
    }

    /// The script is AES-256-GCM sealed into the app binary: the tree is public,
    /// and a plain script that hands out an activation reads like one.
    /// `scripts/seal-resource.swift` opens and reseals it for editing.
    public static func scriptText() throws -> String {
        guard let sealed = Data(
            base64Encoded: CrossOverInstallerPayload.sealedBoxBase64,
            options: .ignoreUnknownCharacters
        ) else {
            throw Failure(detail: String(localized: "The CrossOver script is not readable."))
        }
        return try unseal(sealed)
    }

    /// Opens a sealed payload after checking its AES-GCM tag. Any modification,
    /// truncation or wrong key fails here instead of running a damaged script.
    static func unseal(_ sealed: Data) throws -> String {
        let unreadable = String(localized: "The CrossOver script is not readable.")
        guard sealed.starts(with: sealHeader) else { throw Failure(detail: unreadable) }
        let combined = sealed.dropFirst(sealHeader.count)
        guard let box = try? AES.GCM.SealedBox(combined: combined),
              let opened = try? AES.GCM.open(box, using: sealKey, authenticating: sealHeader),
              let script = String(data: opened, encoding: .utf8)
        else {
            throw Failure(detail: unreadable)
        }
        return script
    }

    /// Activates a CrossOver that is already installed: no download, no copy,
    /// just the licence, the key its bundle checks it against, and the setup
    /// module that trusts unsigned bottles.
    public static func crack(
        target: URL,
        phase: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws {
        phase(String(localized: "Activating CrossOver…"))
        let outcome = try await runAskingOnlyWhenNeeded(
            script: scriptText(),
            arguments: ["--crack-only", "--target", target.path(percentEncoded: false)],
            phase: phase
        )
        if case .cancelled = outcome {
            throw Failure(detail: String(localized: "Activation was cancelled."))
        }
    }

    public static func install(
        version: String = defaultVersion,
        phase: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> Outcome {
        let wanted = version.trimmingCharacters(in: .whitespacesAndNewlines)
        var arguments: [String] = []
        var cookieFile: URL?
        defer {
            if let cookieFile { try? FileManager.default.removeItem(at: cookieFile) }
        }
        if wanted.caseInsensitiveCompare(stableVersion) == .orderedSame
            || wanted.caseInsensitiveCompare("normal") == .orderedSame
        {
            arguments = ["--stable"]
        } else if wanted.isEmpty
            || wanted.caseInsensitiveCompare(defaultVersion) == .orderedSame
            || wanted.caseInsensitiveCompare("latest") == .orderedSame
        {
            if let preview = latestPreview {
                arguments = ["--preview", preview.date]
                if let local = localPreviewArchive() {
                    arguments += ["--preview-zip", local.path(percentEncoded: false)]
                } else {
                    // CodeWeavers gates Preview Center downloads behind a
                    // signed-in account. Reuse the app's persistent WKWebView
                    // session; if the user closes the sign-in window, the script
                    // falls back to the latest stable release.
                    let file = FileManager.default.temporaryDirectory
                        .appending(
                            path: "macsteam-codeweavers-cookies-\(UUID().uuidString).txt"
                        )
                    phase(String(localized: "Sign in to CodeWeavers to download CrossOver Preview…"))
                    if let previewURL = await CodeWeaversPreviewAuth.signIn(
                        cookieFile: file, preferredDate: preview.date
                    ) {
                        cookieFile = file
                        arguments += ["--preview-cookie-file", file.path(percentEncoded: false)]
                        arguments += ["--preview-url", previewURL.absoluteString]
                    }
                }
            }
        } else {
            arguments = ["-v", wanted]
        }
        if let fallback = latestStableFallback {
            arguments += ["--fallback-version", fallback]
        }

        if case .cancelled = try await runAskingOnlyWhenNeeded(
            script: scriptText(), arguments: arguments, phase: phase
        ) {
            return .cancelled
        }

        guard installedApplication != nil else {
            throw Failure(detail: String(localized: "The installer finished but CrossOver is not in /Applications."))
        }
        return .installed
    }

    /// The script runs as the signed-in user first: writing into an app bundle
    /// that user owns needs no password, and root is the one macOS refuses when
    /// App Management is watching. Only a run that trips over permissions is
    /// repeated with administrator rights.
    private static func runAskingOnlyWhenNeeded(
        script: String,
        arguments: [String],
        phase: @escaping @Sendable (String) -> Void
    ) async throws -> Run {
        do {
            return try await run(script: script, arguments: arguments, elevated: false, phase: phase)
        } catch let failure as Failure {
            let said = failure.detail
            let refused = said.contains("Operation not permitted")
                || said.contains("Permission denied")
                || said.contains("Read-only file system")
            guard refused else { throw failure }
        }
        return try await run(script: script, arguments: arguments, elevated: true, phase: phase)
    }

    /// Runs the script with the home folder and PATH a terminal would
    /// give it, and turns its log into the caller's progress text.
    private static func run(
        script: String,
        arguments: [String],
        elevated: Bool,
        phase: @escaping @Sendable (String) -> Void
    ) async throws -> Run {
        let files = FileManager.default
        let work = files.temporaryDirectory
            .appending(path: "NotProton-CrossOver-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }

        let scriptCopy = work.appending(path: "crossover-install.sh")
        try Data(script.utf8).write(to: scriptCopy)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: scriptCopy.path(percentEncoded: false))

        // The script keeps its download here instead of ~/cracks, so a run that
        // fails halfway leaves nothing behind outside this folder.
        let downloads = work.appending(path: "downloads", directoryHint: .isDirectory)
        try files.createDirectory(at: downloads, withIntermediateDirectories: true)

        let log = work.appending(path: "install.log")
        _ = files.createFile(atPath: log.path(percentEncoded: false), contents: Data())

        // The script ends by opening CrossOver, and it runs as root: left alone
        // that starts CrossOver as root and leaves root-owned bottles behind, so
        // an `open` that does nothing goes first on PATH. The app is opened as
        // the signed-in user once it is installed.
        let shim = work.appending(path: "bin", directoryHint: .isDirectory)
        try files.createDirectory(at: shim, withIntermediateDirectories: true)
        let stub = shim.appending(path: "open")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: stub)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path(percentEncoded: false))

        let runner = work.appending(path: "run.sh")
        let body = launcher(
            home: files.homeDirectoryForCurrentUser.path(percentEncoded: false),
            shim: shim.path(percentEncoded: false),
            script: scriptCopy.path(percentEncoded: false),
            arguments: arguments,
            elevated: elevated,
            downloads: downloads.path(percentEncoded: false),
            log: log.path(percentEncoded: false),
            owner: Int(getuid())
        )
        try Data(body.utf8).write(to: runner)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runner.path(percentEncoded: false))

        // The download is close to a gigabyte, so the log the script writes is
        // read while it runs and each stage becomes the Status view's activity.
        let monitor = Task.detached {
            var reported: String?
            while !Task.isCancelled {
                if let label = phaseLabel(log: log), label != reported {
                    reported = label
                    phase(label)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }

        let result: CommandResult
        do {
            result = try await Task.detached(priority: .userInitiated) {
                try Shell.run(
                    "/usr/bin/osascript",
                    ["-e", applescript(runner: runner.path(percentEncoded: false), elevated: elevated)]
                )
            }.value
        } catch {
            monitor.cancel()
            throw error
        }
        monitor.cancel()

        // Kept past the run: when the script fails, its log is the only account of
        // why, and the temp folder is about to go.
        keepLog(log)

        guard result.status == 0 else {
            let said = (result.stderr + logText(log)).lowercased()
            if said.contains("user canceled") || said.contains("-128") {
                return .cancelled
            }
            throw Failure(detail: detail(from: result, log: log))
        }
        return .finished
    }

    // MARK: - Shell

    /// `do shell script` gives up after two minutes by default, and the
    /// download alone can take longer than that, so the command runs inside a
    /// `with timeout` block.
    private static func applescript(runner: String, elevated: Bool) -> String {
        let command = elevated
            ? "do shell script \"'\(runner)'\" with administrator privileges"
            : "do shell script \"'\(runner)'\""
        return [
            "with timeout of 3600 seconds",
            command,
            "end timeout",
        ].joined(separator: "\n")
    }

    /// The shell osascript runs as root, with the home folder and the PATH a
    /// terminal would give the script.
    private static func launcher(
        home: String,
        shim: String,
        script: String,
        arguments: [String],
        elevated: Bool,
        downloads: String,
        log: String,
        owner: Int
    ) -> String {
        let license = #"$HOME/Library/Preferences/com.codeweavers.CrossOver.license"#
        let signature = #"$HOME/Library/Preferences/com.codeweavers.CrossOver.sha256"#

        let lines = [
            "#!/bin/bash",
            "# Started by osascript as root: put back the home folder and the PATH",
            "# the script expects from a terminal.",
            "export HOME=\(quote(home))",
            "export PATH=\(quote(shim)):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "export CROSSOVER_DIR=\(quote(downloads))",
            "export SUDO=\(elevated ? "sudo" : "")",
            "",
            "/bin/bash \(quote(script)) \(arguments.map(quote).joined(separator: " ")) >>\(quote(log)) 2>&1",
            "status=$?",
            "",
            "# The script writes these as root; hand them back to the user so",
            "# CrossOver can rewrite its own licence afterwards.",
            "chown -h \(owner) \"\(license)\" 2>/dev/null || true",
            "chown -h \(owner) \"\(signature)\" 2>/dev/null || true",
            "",
            "exit $status",
            "",
        ]
        return lines.joined(separator: "\n")
    }

    private static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    private static func keepLog(_ log: URL) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/macSteam", directoryHint: .isDirectory)
        try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        let kept = home.appending(path: "crossover-install.log")
        try? fm.removeItem(at: kept)
        try? fm.copyItem(at: log, to: kept)
    }

    // MARK: - Reading the script's progress

    private static func logText(_ log: URL) -> String {
        (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    }

    /// The last stage the script announced, in the order they happen.
    private static func phaseLabel(log: URL) -> String? {
        let text = logText(log)
        if text.contains("Installing into") {
            return String(localized: "Copying CrossOver into /Applications…")
        }
        if text.contains("Activating") { return String(localized: "Activating CrossOver…") }
        if text.contains("Verifying the code signature") {
            return String(localized: "Checking CrossOver's signature…")
        }
        if text.contains("Extracting…") {
            return String(localized: "Unpacking CrossOver…")
        }
        if text.contains("Downloading http") {
            return String(localized: "Downloading CrossOver…")
        }
        return nil
    }

    /// The script's own message for a failed run, else what osascript said.
    private static func detail(from result: CommandResult, log: URL) -> String {
        let lines = logText(log)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if let failure = lines.last(where: { $0.hasPrefix("error:") }) {
            return String(failure.dropFirst("error:".count)).trimmingCharacters(in: .whitespaces)
        }
        // A tool the script called writes its own complaint; keep it, because the
        // caller decides from this text whether to ask for administrator rights.
        if let last = lines.last(where: { !$0.isEmpty }) {
            return last
        }
        let reason = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !reason.isEmpty { return reason }
        return String(localized: "The CrossOver install failed.")
    }
}
