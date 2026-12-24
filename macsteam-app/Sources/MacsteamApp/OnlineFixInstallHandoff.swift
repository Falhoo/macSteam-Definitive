// The Steam store card runs in a windowless helper process (`--hubcap-store-bridge`),
// so it cannot run the visible OnlineFix operation itself. It hands the install to
// the windowed macSteam app through small files, just like FixesHandoff does for
// the Fixes pane, and relays each progress line back to the store card while the
// windowed app owns the operation.
import AppKit
import Foundation
import Darwin
import OnlineFixApp

enum OnlineFixInstallHandoff {
    static let notification = Notification.Name("com.macsteam.onlinefix-install-request")

    struct Request: Codable, Sendable {
        let id: String
        let appID: Int
        let name: String
        let folderName: String?
        let confirmed: Bool
        let createdAt: Date
    }

    struct Response: Codable, Sendable {
        let id: String
        let outcome: OnlineFixStoreOutcome?
        let error: String?
    }

    private static var directory: URL {
        Paths.configDir.appendingPathComponent("onlinefix-install", isDirectory: true)
    }

    private static func requestURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).request.json")
    }

    private static func progressURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).progress.log")
    }

    private static func responseURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).response.json")
    }

    private static let progressLock = NSLock()

    // MARK: - Store bridge (windowless helper) side

    /// Runs an OnlineFix install in the windowed app and waits for its outcome.
    /// Called from the headless store bridge when the store page's Install button
    /// is used. The actual operation (and inline progress updates) runs in the
    /// windowed macSteam process on the same machine.
    @MainActor
    static func runFromStoreBridge(appID: Int, name: String,
                                   folderName: String? = nil, confirmed: Bool,
                                   progress: @escaping @Sendable (String, Double?) -> Void)
        async -> OnlineFixStoreOutcome {
        let id = UUID().uuidString
        let request = Request(id: id, appID: appID, name: name, folderName: folderName,
                              confirmed: confirmed, createdAt: Date())
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            purgeStaleRequests()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(request).write(to: requestURL(id), options: .atomic)
        } catch {
            return OnlineFixStoreOutcome(message: nil,
                                         error: "Could not hand the install to macSteam: \(error.localizedDescription)",
                                         needsGame: false, installed: false)
        }
        DistributedNotificationCenter.default().post(
            name: notification, object: nil, userInfo: ["id": id])

        var sent = 0
        let started = Date()
        let deadline = started.addingTimeInterval(570)
        var lastAppCheck = started
        var lastNotify = started
        while Date() < deadline {
            if Task.isCancelled {
                cleanup(id)
                return OnlineFixStoreOutcome(message: nil, error: "The store page cancelled the install.",
                                             needsGame: false, installed: false)
            }
            // Relay new detail lines and their overall percentage to the card.
            let lines = progressLines(id)
            if lines.count > sent {
                for line in lines[sent...] { progress(line.text, line.fraction) }
                sent = lines.count
            }
            if let data = try? Data(contentsOf: responseURL(id)),
               let response = try? decodeResponse(data) {
                cleanup(id)
                if let outcome = response.outcome { return outcome }
                let error = response.error ?? "macSteam could not complete the OnlineFix install."
                return OnlineFixStoreOutcome(message: nil, error: error,
                                             needsGame: false, installed: false)
            }
            // If the windowed app closes or crashes mid-install, stop immediately
            // instead of leaving the card at 0% until the timeout. Re-post the
            // notification while the request is still pending in case it was missed.
            let elapsed = Date().timeIntervalSince(started)
            if Date().timeIntervalSince(lastAppCheck) >= 1.0 {
                lastAppCheck = Date()
                if !windowedAppIsRunning() {
                    // Give a just-launched app a moment to register; after that,
                    // either the install never started or the app really closed.
                    if sent == 0, elapsed < 3 {
                        // keep waiting for the windowed app
                    } else {
                        cleanup(id)
                        let message = sent == 0
                            ? "macSteam Config is not running. Open macSteam Config, then press Install again."
                            : "macSteam closed before the install finished, so the install was stopped."
                        return OnlineFixStoreOutcome(
                            message: nil, error: message,
                            needsGame: false, installed: false)
                    }
                }
                if Date().timeIntervalSince(lastNotify) >= 1.0 {
                    lastNotify = Date()
                    DistributedNotificationCenter.default().post(
                        name: notification, object: nil, userInfo: ["id": id])
                }
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
        cleanup(id)
        return OnlineFixStoreOutcome(
            message: nil,
            error: "macSteam did not finish the install within 9 minutes and stopped waiting. "
                + "Open macSteam Config and try again.",
            needsGame: false, installed: false)
    }

    // MARK: - Windowed app side

    /// Called by the windowed app on launch, activation and on the distributed
    /// notification. Processes one pending handoff request at a time.
    @MainActor
    static func consumePending() {
        guard activeID == nil else { return }
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        let requests = names.filter { $0.hasSuffix(".request.json") }.sorted()
        guard !requests.isEmpty else { return }
        for file in requests {
            let url = directory.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url),
                  let request = try? decodeRequest(data) else {
                // Remove an unreadable/stale request that can never be answered.
                try? fm.removeItem(at: url)
                continue
            }
            try? fm.removeItem(at: url)
            if Date().timeIntervalSince(request.createdAt) > 900 {
                writeResponse(id: request.id, outcome: OnlineFixStoreOutcome(
                    message: nil, error: "The install request expired before it could start.",
                    needsGame: false, installed: false))
                continue
            }
            activeID = request.id
            let id = request.id
            let progress: @Sendable (String) -> Void = { line in
                appendProgress(id, line, fraction: consumeIncomingFraction(id))
            }
            let fraction: @Sendable (Double) -> Void = { value in
                setIncomingFraction(id, value)
            }
            Task { @MainActor in
                let outcome = await OnlineFixEmbed.storeInstall(
                    appID: request.appID, name: request.name,
                    folderName: request.folderName, confirmed: request.confirmed,
                    progress: progress, fraction: fraction)
                writeResponse(id: id, outcome: outcome)
                activeID = nil
                // Let the store card's owner read the response before the next one.
                try? await Task.sleep(for: .milliseconds(50))
                consumePending()
            }
            return
        }
    }

    @MainActor private static var activeID: String?

    nonisolated(unsafe) private static var lastFraction: [String: Double] = [:]
    nonisolated(unsafe) private static var incomingFractions: [String: Double] = [:]

    private static func setIncomingFraction(_ id: String, _ value: Double) {
        progressLock.lock()
        incomingFractions[id] = min(max(value, 0), 1)
        progressLock.unlock()
    }

    /// The explicit fraction that belongs to the next progress line only. Reading
    /// it without consuming left the previous step's percentage attached to the
    /// final message, so the card rendered that stale step (for example 68%).
    private static func consumeIncomingFraction(_ id: String) -> Double? {
        progressLock.lock()
        defer { progressLock.unlock() }
        return incomingFractions.removeValue(forKey: id)
    }

    private static func appendProgress(_ id: String, _ line: String, fraction explicit: Double? = nil) {
        progressLock.lock()
        defer { progressLock.unlock() }
        let clean = line.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let fraction = explicit
            ?? OnlineFixProgress.fraction(for: clean)
            ?? lastFraction[id] ?? 0
        lastFraction[id] = fraction
        let encoded = String(format: "%.4f\t%@\n", fraction, clean)
        guard let data = encoded.data(using: .utf8) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = progressURL(id)
        let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var remaining = raw.count
            var cursor = base
            while remaining > 0 {
                let written = Darwin.write(fd, cursor, remaining)
                if written <= 0 { break }
                cursor = cursor.advanced(by: written)
                remaining -= written
            }
        }
    }

    private struct ProgressLine {
        let text: String
        let fraction: Double?
    }

    private static func progressLines(_ id: String) -> [ProgressLine] {
        guard let data = try? Data(contentsOf: progressURL(id)),
              let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { raw in
            let line = String(raw)
            if let tab = line.firstIndex(of: "\t"),
               let fraction = Double(line[..<tab]) {
                return ProgressLine(text: String(line[line.index(after: tab)...]),
                                    fraction: fraction)
            }
            return ProgressLine(text: line, fraction: OnlineFixProgress.fraction(for: line))
        }
    }

    private static func writeResponse(id: String, outcome: OnlineFixStoreOutcome) {
        progressLock.lock()
        lastFraction.removeValue(forKey: id)
        incomingFractions.removeValue(forKey: id)
        progressLock.unlock()
        let response = Response(id: id, outcome: outcome, error: outcome.error)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(response) else { return }
        try? data.write(to: responseURL(id), options: .atomic)
    }

    private static func cleanup(_ id: String) {
        try? FileManager.default.removeItem(at: requestURL(id))
        try? FileManager.default.removeItem(at: progressURL(id))
        try? FileManager.default.removeItem(at: responseURL(id))
    }

    /// Requests left behind by a crashed or closed Store page can never be
    /// answered. Drop them before writing a fresh request, so the windowed app
    /// does not spend time on an old install while the visible card waits.
    private static func purgeStaleRequests() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        let cutoff = Date().addingTimeInterval(-120)
        for file in names where file.hasSuffix(".request.json") {
            let url = directory.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url) else {
                try? fm.removeItem(at: url)
                continue
            }
            guard let request = try? decodeRequest(data),
                  request.createdAt < cutoff else { continue }
            let base = String(file.dropLast(".request.json".count))
            cleanup(base)
        }
    }

    private static func decodeRequest(_ data: Data) throws -> Request {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Request.self, from: data)
    }

    private static func decodeResponse(_ data: Data) throws -> Response {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Response.self, from: data)
    }

    /// True when a normal (windowed) macSteam process is alive. The helper itself
    /// runs with `--hubcap-store-bridge` and must not count as the windowed app.
    private static func windowedAppIsRunning() -> Bool {
        let me = getpid()
        let bundleID = Bundle.main.bundleIdentifier
        let exe = Bundle.main.executableURL?.lastPathComponent ?? "MacsteamApp"
        let candidates = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != me
        }
        if let bundleID, candidates.contains(where: { $0.bundleIdentifier == bundleID }) {
            return true
        }
        return candidates.contains { app in
            guard app.executableURL?.lastPathComponent == exe else { return false }
            return !app.isTerminated
        }
    }
}
