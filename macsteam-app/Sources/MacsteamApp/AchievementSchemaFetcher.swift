// Fetches an achievement schema that Steam has not cached yet.
//
// Steam exposes GetFriendAchievementsForApp to its own UI. Asking it about a
// public reviewer's achievements makes the client fetch and store that game's
// schema alongside the querycache files, without needing a Web API key.

import Foundation

enum AchievementSchemaFetcher {
    private static let steamIDBase: UInt64 = 76_561_197_960_265_728

    static func ensureSchema(appID: Int) async -> Bool {
        guard appID > 0 else { return false }
        if schemaAvailable(appID: appID) { return true }

        let reviewers = await reviewerSteamIDs(appID: appID)
        guard !reviewers.isEmpty else { return false }

        for reviewer in reviewers.prefix(6) {
            guard !Task.isCancelled else { return false }
            if await requestAchievements(appID: appID, steamID: reviewer) {
                for _ in 0..<12 {
                    if schemaAvailable(appID: appID) { return true }
                    guard !Task.isCancelled else { return false }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        return schemaAvailable(appID: appID)
    }

    private static func schemaAvailable(appID: Int) -> Bool {
        let binary = AchievementStore.schemaURL(appID: appID)
        if let data = try? Data(contentsOf: binary),
           let document = try? SteamBKV.parse(data),
           !AchievementStore.definitions(in: document).isEmpty {
            return true
        }
        let userdata = Paths.steamRoot.appendingPathComponent("userdata", isDirectory: true)
        guard let accounts = try? FileManager.default.contentsOfDirectory(
            at: userdata, includingPropertiesForKeys: nil) else { return false }
        let prefix = "achievements_\(appID)_schema-"
        for account in accounts where UInt32(account.lastPathComponent) != nil {
            let cache = account.appendingPathComponent("querycache/achievements", isDirectory: true)
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: cache, includingPropertiesForKeys: nil) else { continue }
            if files.contains(where: { $0.lastPathComponent.hasPrefix(prefix) }) {
                return true
            }
        }
        return false
    }

    private static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 8
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }

    private static func reviewerSteamIDs(appID: Int) async -> [String] {
        guard let url = URL(string:
            "https://steamcommunity.com/app/\(appID)/reviews/?browsefilter=mostrecent&p=1") else {
            return []
        }
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
                + "(KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session().data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return [] }

        var ids: [String] = []
        let patterns = [
            #"steamcommunity\.com/profiles/(\d{15,20})"#,
            #"data-miniprofile="(\d{1,10})""#,
        ]
        for (index, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in regex.matches(in: html, range: range) {
                guard let capture = Range(match.range(at: 1), in: html) else { continue }
                let text = String(html[capture])
                let steamID: String
                if index == 0 {
                    steamID = text
                } else if let account = UInt64(text), account > 0, account <= UInt64(UInt32.max) {
                    steamID = String(steamIDBase + account)
                } else {
                    continue
                }
                if !ids.contains(steamID) { ids.append(steamID) }
                if ids.count >= 6 { break }
            }
            if ids.count >= 6 { break }
        }
        return ids
    }

    private static func requestAchievements(appID: Int, steamID: String) async -> Bool {
        let expression = """
        (function(){
          try {
            if (typeof SteamClient === 'undefined' || !SteamClient.Apps ||
                typeof SteamClient.Apps.GetFriendAchievementsForApp !== 'function') {
              return Promise.resolve('{"result":-2}');
            }
            return SteamClient.Apps.GetFriendAchievementsForApp("\(appID)", "\(steamID)")
              .then(function(r){ return JSON.stringify({result: r && r.result}); })
              .catch(function(){ return '{"result":-1}'; });
          } catch (e) { return '{"result":-1}'; }
        })()
        """
        guard let value = await SteamUICompat.evaluateInSharedContext(expression, awaitPromise: true) else {
            return false
        }
        return value.contains("\"result\":1")
    }
}
