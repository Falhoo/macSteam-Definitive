// Restarts Steam from the store card.
//
// A game added while Steam runs is only in the library after the client has read
// the new config, and that read happens at launch. So adding a game restarts
// Steam once and comes back to its page.
//
// The achievements used to need a second restart: the client only caches a game's
// schema once its library page has been opened, so the card was empty on the
// first page open after the restart. The schema now comes from the community
// (feats/achiev_schema.c) and the library cache entry is written before Steam
// starts, so the page has the list on its first show.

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

    static func restart(appID: Int?) async {
        guard begin() else { return }
        defer { end() }

        // Let the store page's reply reach it before the page goes away.
        try? await Task.sleep(for: .milliseconds(600))

        guard let appID, appID > 0 else {
            _ = await launchAndShow(appID: nil, quitting: false)
            return
        }

        // Build the game's library cache entry now, while the store page is still
        // up and before the client reads the new config. The schema comes from
        // macsteam's own copy, so this does not need Steam or its page open.
        AchievCache.syncNow(appID: appID)
        note("app \(appID): list in the cache: \(AchievCache.hasList(appID: appID) ? "yes" : "no")")

        _ = await launchAndShow(appID: appID, quitting: true)
    }

    /// Quits Steam and starts it again without opening anything: the store card
    /// uses it after a game is removed, so the client drops the title.
    static func restartOnly() async {
        guard begin() else { return }
        defer { end() }

        // Let the store page's reply reach it before the page goes away.
        try? await Task.sleep(for: .milliseconds(600))
        _ = Subprocess.run("/usr/bin/open", ["steam://exit"])
        let exited = await waitForExit(seconds: 20)
        note("plain restart: Steam quit \(exited ? "by itself" : "by force")")
        if !exited {
            Subprocess.killSteam()
            _ = await waitForExit(seconds: 10)
        }
        _ = Subprocess.run("/usr/bin/open", [Paths.steamApp.path])
        _ = await waitForStart(seconds: 120)
    }

    /// Quits Steam, does `work`, and starts Steam again: a fix that is switched on
    /// in the game's launch options cannot be changed while Steam runs, since
    /// Steam writes those options over on its way out and in.
    static func withSteamClosed(_ work: @escaping @Sendable () async -> Void) async {
        guard begin() else { return }
        defer { end() }

        // Let the store page's reply reach it before the page goes away.
        try? await Task.sleep(for: .milliseconds(600))
        _ = Subprocess.run("/usr/bin/open", ["steam://exit"])
        let exited = await waitForExit(seconds: 20)
        note("fix: Steam quit \(exited ? "by itself" : "by force")")
        if !exited {
            Subprocess.killSteam()
            _ = await waitForExit(seconds: 10)
        }
        await work()
        _ = Subprocess.run("/usr/bin/open", [Paths.steamApp.path])
        _ = await waitForStart(seconds: 120)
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
    private static func launchAndShow(appID: Int?, quitting: Bool) async -> Bool {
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
        }

        // Launch it the way its icon does.
        _ = Subprocess.run("/usr/bin/open", [Paths.steamApp.path])
        var started = await waitForStart(seconds: 120)
        if !started {
            // One retry: launching while the old client was still finishing its
            // own shutdown is the one way this is known to be ignored.
            _ = Subprocess.run("/usr/bin/open", [Paths.steamApp.path])
            started = await waitForStart(seconds: 60)
        }
        guard started else { return false }

        // The library is only there a moment after the process appears.
        try? await Task.sleep(for: .seconds(10))
        if let appID, appID > 0 {
            _ = Subprocess.run("/usr/bin/open", ["steam://nav/games/details/\(appID)"])
        }
        return true
    }

    private static func steamIsRunning() -> Bool {
        Subprocess.run("/usr/bin/pgrep", ["-x", "steam_osx"]).code == 0
    }

    private static func waitForExit(seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if !steamIsRunning() { return true }
            try? await Task.sleep(for: .milliseconds(500))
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
