// Restarts Steam from the store card.
//
// A game added while Steam runs only gets its achievement list once the client
// has fetched it, and a library page draws only the list its cache held when the
// page was opened. So the card's "Restart" button loads the game's library page
// in the running client first — that is what makes Steam fetch the achievements —
// then quits Steam through its own `steam://exit` (as the menu does, so the client
// writes its cache on the way out), starts it again and comes back to that page.

import AppKit
import Foundation

enum SteamRestarter {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _restarting = false

    /// True from the moment a restart is asked for until Steam is back, so the
    /// store bridge keeps waiting for it instead of deciding Steam has gone for
    /// good.
    static var isRestarting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _restarting
    }

    /// Claims the restart, or says another one is already running.
    private static func begin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if _restarting { return false }
        _restarting = true
        return true
    }

    private static func end() {
        lock.lock()
        defer { lock.unlock() }
        _restarting = false
    }

    static func restart(appID: Int?, name: String = "") async {
        guard begin() else { return }
        defer { end() }

        // Let the store page's reply reach it before the page goes away.
        try? await Task.sleep(for: .milliseconds(250))

        guard let appID, appID > 0 else {
            _ = await launchAndShow(appID: nil, name: "", quitting: false)
            return
        }

        // Its page first, while Steam is still up: opening the page is what makes
        // the client read the game, ask Valve about it and write its own
        // achievement files, which the page needs when it comes back after the
        // restart.
        _ = await show(appID: appID, name: name, phase: "before")
        try? await Task.sleep(for: .milliseconds(400))

        // Then the cache entry, with those files now on disk.
        AchievCache.syncNow(appID: appID)
        note("app \(appID): list in the cache: \(AchievCache.hasList(appID: appID) ? "yes" : "no")")

        _ = await launchAndShow(appID: appID, name: name, quitting: true)
    }

    /// Opens a game's page in Steam's library without quitting or relaunching the
    /// client. Launches Steam if it is closed, waits for its UI to come up, and
    /// asks the live client to navigate to the game's library page.
    @discardableResult
    static func openLibrary(appID: Int, name: String = "") async -> Bool {
        await openLibrary(
            appID: appID, name: name,
            isSteamRunning: { steamIsRunning() },
            launchSteam: { await startSteam() },
            showPage: { await show(appID: appID, name: name, phase: "open library") },
            fallback: { url in Subprocess.run("/usr/bin/open", [url]).code == 0 })
    }

    /// Same flow with its environment passed in, so tests can cover both sides
    /// without starting or touching the real Steam client.
    @MainActor
    static func openLibrary(
        appID: Int, name: String = "",
        isSteamRunning: () -> Bool,
        launchSteam: () async -> Bool,
        showPage: () async -> Bool,
        fallback: (String) -> Bool) async -> Bool
    {
        guard appID > 0 else { return false }
        if !isSteamRunning(), !(await launchSteam()) { return false }
        if await showPage() { return true }
        // A direct steam:// URL is a fallback for clients that did not accept the
        // UI-realm request. It still only opens the page; it never restarts Steam.
        return fallback("steam://nav/games/details/\(appID)")
    }

    /// Quits Steam and starts it again without opening anything. Kept for the
    /// remaining repair paths that need a clean client restart.
    static func restartOnly() async {
        guard begin() else { return }
        defer { end() }

        // Let the store page's reply reach it before the page goes away.
        try? await Task.sleep(for: .milliseconds(250))
        _ = Subprocess.run("/usr/bin/open", ["steam://exit"])
        let exited = await waitForExit(seconds: 20)
        note("plain restart: Steam quit \(exited ? "by itself" : "by force")")
        if !exited {
            Subprocess.killSteam()
            _ = await waitForExit(seconds: 10)
        }
        _ = await startSteam()
    }

    /// Quits Steam, does `work`, and starts Steam again: a fix that is switched on
    /// in the game's launch options cannot be changed while Steam runs, since
    /// Steam writes those options over on its way out and in.
    static func withSteamClosed(_ work: @escaping @Sendable () async -> Void) async {
        guard begin() else { return }
        defer { end() }

        // Let the store page's reply reach it before the page goes away.
        try? await Task.sleep(for: .milliseconds(250))
        _ = Subprocess.run("/usr/bin/open", ["steam://exit"])
        let exited = await waitForExit(seconds: 20)
        note("fix: Steam quit \(exited ? "by itself" : "by force")")
        if !exited {
            Subprocess.killSteam()
            _ = await waitForExit(seconds: 10)
        }
        await work()
        _ = await startSteam()
    }

    /// Appends one line to macSteam's log, so a restart can be followed.
    private static func note(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "\(formatter.string(from: Date())) [restart] \(text)\n"
        guard let data = line.data(using: .utf8),
              let handle = FileHandle(forWritingAtPath: Paths.appLog.path) else { return }
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    }

    /// Quits Steam (when asked), starts it again and opens the game's page.
    private static func launchAndShow(appID: Int?, name: String, quitting: Bool) async -> Bool {
        if quitting {
            // Quit the way the menu does: Steam://exit closes the client itself,
            // so it writes its own library cache on the way out. A killed client
            // skips that write, and the achievements then only show one start
            // later. A TERM alone is ignored, so this is the graceful route.
            _ = Subprocess.run("/usr/bin/open", ["steam://exit"])
            let exited = await waitForExit(seconds: 20)
            note("Steam quit \(exited ? "by itself" : "by force")")
            if !exited {
                Subprocess.killSteam()
                _ = await waitForExit(seconds: 10)
            }
            // Written again now that the client is gone: its own cache writes
            // have finished, so this is the entry its next start reads.
            if let appID, appID > 0, !AchievCache.hasList(appID: appID) {
                AchievCache.syncNow(appID: appID)
            }
        }

        guard await startSteam() else { return false }
        guard let appID, appID > 0 else { return true }
        return await show(appID: appID, name: name, phase: "after")
    }

    /// Starts Steam the way its icon does, and waits until its process is there.
    private static func startSteam() async -> Bool {
        _ = Subprocess.run("/usr/bin/open", [Paths.steamApp.path])
        var started = await waitForStart(seconds: 120)
        if !started {
            // One retry: launching while the old client was still finishing its
            // own shutdown is the one way this is known to be ignored.
            _ = Subprocess.run("/usr/bin/open", [Paths.steamApp.path])
            started = await waitForStart(seconds: 60)
        }
        return started
    }

    /// Puts the game's library page on screen.
    ///
    /// Two things made this miss: the request used to be a `steam://` URL handed to
    /// LaunchServices after a fixed wait, and the window it should open into is
    /// drawn a moment after the process appears — asked for any earlier, the page
    /// is dropped. So the client itself is asked, once its own window is on screen.
    /// The ask is only repeated while the window's text has not moved: a second
    /// landing on the same page costs nothing, and the whole thing is over in a
    /// second instead of the four the fixed waits used to take.
    private static func show(appID: Int, name: String, phase: String) async -> Bool {
        let deadline = Date().addingTimeInterval(90)
        var ready = false
        while Date() < deadline {
            let text = await SteamUICompat.windowText()
            // The library's own furniture: the window is drawn and the UI mounted.
            if text.contains("LIBRARY") || text.contains("Home | Games and Software") {
                ready = true
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard ready else {
            note("app \(appID): the client's window never came up; the game is in the library")
            return false
        }
        for _ in 0..<3 {
            _ = await SteamUICompat.openAppPage(appID: appID)
            let navigationDeadline = Date().addingTimeInterval(4)
            var consecutiveMatches = 0
            while Date() < navigationDeadline {
                if await SteamUICompat.visibleLibraryAppID() == appID {
                    consecutiveMatches += 1
                    if consecutiveMatches == 2 {
                        note("app \(appID)\(name.isEmpty ? "" : " (\(name))"): library page rendered (\(phase))")
                        return true
                    }
                } else {
                    consecutiveMatches = 0
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        note("app \(appID)\(name.isEmpty ? "" : " (\(name))"): library page was requested but not confirmed (\(phase))")
        return false
    }

    /// Opens a game's library page when the request comes from Steam's own
    /// store page. That page only exists inside a running Steam client, so the
    /// bridge must not probe for or try to launch the client first.
    @discardableResult
    static func openLibraryFromSteamStore(appID: Int, name: String = "") async -> Bool {
        await openLibrary(
            appID: appID, name: name,
            isSteamRunning: { true },
            launchSteam: { false },
            showPage: { await show(appID: appID, name: name, phase: "open library") },
            fallback: { url in Subprocess.run("/usr/bin/open", [url]).code == 0 })
    }

    /// Whether the Steam client is running right now. Opening a game's library
    /// page after adding only needs Steam up so its live UI can show the page.
    ///
    /// The store bridge is a child of Steam, and `pgrep` there can miss the
    /// client it was started by, which sent "Open in Library" into a 180-second
    /// launch wait. Launch Services sees the running app from both processes, so
    /// ask it first and keep pgrep only as a fallback.
    static func steamIsRunning() -> Bool {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam").isEmpty {
            return true
        }
        if NSWorkspace.shared.runningApplications.contains(where: {
            $0.bundleIdentifier == "com.valvesoftware.steam"
                || $0.executableURL?.lastPathComponent == "steam_osx"
        }) {
            return true
        }
        return Subprocess.run("/usr/bin/pgrep", ["-x", "steam_osx"]).code == 0
    }

    private static func waitForExit(seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if !steamIsRunning() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return !steamIsRunning()
    }

    private static func waitForStart(seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if steamIsRunning() { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return steamIsRunning()
    }
}
