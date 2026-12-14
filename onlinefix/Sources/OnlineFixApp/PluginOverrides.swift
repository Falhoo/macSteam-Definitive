// The DLL preferences, as a NotProton plugin row instead of launch options.
//
// NotProton's runner reads its own plugin rows before it starts Wine and exports
// whatever `overrides` line it finds there, so a list of DLL names can be handed
// over without Steam's parser ever seeing it. That matters: Steam splits a launch
// option line at every `;`, and an unquoted `WINEDLLOVERRIDES=a=n;b=n;c=n` loses
// everything after the first name — Wine then takes its own `steam_api64.dll`
// instead of OnlineFix's and the game dies in `steamclient_init`.
//
// A row is per game and lives in NotProton's plugin folder, which nothing else
// rewrites. Steam is not involved at all, so no restart is needed for a change to
// land: the next launch of that game is enough.
import Foundation

enum PluginOverrides {

    /// One file per game, named so NotProton's reader keeps it in order with the
    /// rest and so a stale file is obvious.
    static func file(appID: Int) -> URL {
        Paths.notProtonPlugins.appendingPathComponent("onlinefix-\(appID).conf")
    }

    /// `WINEDLLOVERRIDES=a=n;b=n` entries back to bare DLL names.
    static func names(from assignments: [String]) -> [String] {
        assignments.compactMap { assignment in
            guard let eq = assignment.firstIndex(of: "=") else { return nil }
            let value = assignment[assignment.index(after: eq)...]
            let name = value.split(separator: "=").first.map(String.init) ?? String(value)
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    private static func row(_ appID: Int, names: [String]) -> String {
        """
        # macSteam writes this file for app \(appID) and removes it with the fix; edits do not last.
        [NOTPROTON_ONLINEFIX_\(appID)]
        label = OnlineFix
        group = OnlineFix
        apps = \(appID)
        overrides = \(names.joined(separator: ";"))
        on = 1

        """
    }

    /// True when the row is there and names exactly these DLLs.
    static func has(appID: Int, names: [String]) -> Bool {
        guard !names.isEmpty else { return true }
        guard let text = try? String(contentsOf: file(appID: appID), encoding: .utf8) else { return false }
        let wanted = names.map { $0.lowercased() }.sorted()
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("overrides") else { continue }
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let value = trimmed[trimmed.index(after: eq)...]
            let have = value.split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty }
                .sorted()
            return have == wanted
        }
        return false
    }

    @discardableResult
    static func apply(appID: Int, names: [String]) -> Bool {
        guard !names.isEmpty else { return true }
        try? Paths.fm.createDirectory(at: Paths.notProtonPlugins, withIntermediateDirectories: true)
        do {
            try row(appID, names: names).write(to: file(appID: appID), atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    /// Takes the row away, and the empty plugin folder with it.
    @discardableResult
    static func clear(appID: Int) -> Bool {
        let url = file(appID: appID)
        guard Paths.fm.fileExists(atPath: url.path) else { return true }
        try? Paths.fm.removeItem(at: url)
        return true
    }

    /// Rows for games that are no longer installed, so the folder does not grow.
    static func prune(keep appIDs: Set<Int>) {
        guard let names = try? Paths.fm.contentsOfDirectory(atPath: Paths.notProtonPlugins.path) else { return }
        for name in names where name.hasPrefix("onlinefix-") && name.hasSuffix(".conf") {
            let digits = name.dropFirst("onlinefix-".count).dropLast(".conf".count)
            guard let id = Int(digits), !appIDs.contains(id) else { continue }
            try? Paths.fm.removeItem(at: Paths.notProtonPlugins.appendingPathComponent(name))
        }
    }
}
