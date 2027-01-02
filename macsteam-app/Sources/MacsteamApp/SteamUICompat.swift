// Asking Steam itself to change a game's compatibility tool.
//
// `SteamClient.Apps.SpecifyCompatTool` only exists in Steam's own UI realm (the
// `steamloopback.host` pages), not in the store page our card is injected into.
// Two ways in are tried: a direct DevTools socket to that realm, and, when Steam
// refuses that, attaching to the realm from the store page's session with
// `Target.attachToTarget`. If Steam refuses both, the caller falls back to opening
// the game's page so the player can set it in Properties.
import Foundation

enum SteamUICompat {

    /// True when Steam accepted the tool for the app.
    static func specifyCompatTool(appID: Int, tool: String) async -> Bool {
        let expression = "SteamClient.Apps.SpecifyCompatTool(\(appID), \(jsString(tool))); true"
        return await evaluate(expression)
    }

    /// Takes a forced compatibility tool off a game, so Steam starts its native
    /// build again. Steam's own Compatibility setting does this with an empty tool.
    static func clearCompatTool(appID: Int) async -> Bool {
        await specifyCompatTool(appID: appID, tool: "")
    }

    /// Replaces a game's launch options. Steam on macOS has no shell, so the
    /// `NAME=value` prefixes NotProton writes cannot run once a game is launched
    /// natively; this clears them through Steam itself, so the change survives.
    static func setLaunchOptions(appID: Int, options: String) async -> Bool {
        let expression = "SteamClient.Apps.SetAppLaunchOptions(\(appID), \(jsString(options))); true"
        return await evaluate(expression)
    }

    /// Whether Steam itself says this account already has the app, including a
    /// copy shared through Steam Families. Returns nil when Steam's UI cannot be
    /// asked, so "not owned" is distinct from "could not check".
    static func isSubscribed(appID: Int) async -> Bool? {
        guard let owned = await subscribedAppIDs([appID]) else { return nil }
        return owned.contains(appID)
    }

    /// Batch form for routing sync: one CDP round-trip asks Steam about every app.
    static func subscribedAppIDs(_ appIDs: [Int]) async -> Set<Int>? {
        let ids = Array(Set(appIDs.filter { $0 > 0 && $0 <= Int32.max })).sorted()
        guard !ids.isEmpty else { return [] }
        let list = ids.map(String.init).joined(separator: ",")
        let expression = """
        (async () => {
            if (!globalThis.SteamClient || !SteamClient.Apps
                || typeof SteamClient.Apps.GetIsSubscribedApp !== 'function') return '';
            const ids = [\(list)];
            const owned = [];
            for (const id of ids) {
                try {
                    if (await SteamClient.Apps.GetIsSubscribedApp(id)) owned.push(id);
                } catch (_) {}
            }
            return JSON.stringify(owned);
        })()
        """
        guard let text = await evaluateString(expression, awaitPromise: true) else { return nil }
        return parseSubscribedAppIDs(text, requested: ids)
    }

    static func parseSubscribedAppIDs(_ text: String, requested: [Int]) -> Set<Int>? {
        guard let data = text.data(using: .utf8),
              let values = try? JSONDecoder().decode([Int].self, from: data) else { return nil }
        return Set(values).intersection(Set(requested))
    }

    /// The live Steam library as compact JSON. Reads the client's own appStore
    /// (no Steam password or Web API key needed) and includes the account's owned
    /// games plus Steam Families-shared copies, marked with a borrowed flag. Returns
    /// nil when Steam's UI is not running or the appStore is not ready yet.
    static func steamLibrarySnapshot() async -> String? {
        let expression = """
        (() => {
            try {
                const store = globalThis.appStore;
                if (!store || !store.allApps) return '';
                const login = globalThis.loginStore;
                const users = login && Array.isArray(login.m_vecLoginUsers) ? login.m_vecLoginUsers : [];
                const account = String((login && login.accountName) || '').trim();
                const current = users.find(u => u && String(u.accountName || '').toLowerCase() === account.toLowerCase())
                    || (login && login.currentUser) || users[0] || {};
                const accountName = String(current.accountName || account || '').trim();
                const personaName = String(current.personaName || current.strPersonaName || accountName || '').trim();
                let steamID64 = '';
                try {
                    const sid = globalThis.uiStore && globalThis.uiStore.currentUserSteamID;
                    if (sid) {
                        if (typeof sid.ConvertTo64BitString === 'function') {
                            steamID64 = String(sid.ConvertTo64BitString() || '');
                        } else if (sid.m_ulSteamID) {
                            const raw = sid.m_ulSteamID;
                            if (typeof raw === 'string' || typeof raw === 'number') {
                                steamID64 = String(raw);
                            } else if (typeof raw === 'object') {
                                const low = Number(raw.low || 0) >>> 0;
                                const high = Number(raw.high || 0) >>> 0;
                                steamID64 = ((BigInt(high) << 32n) | BigInt(low)).toString();
                            }
                        }
                    }
                } catch (_) {}
                if (!steamID64 && current.steamID) steamID64 = String(current.steamID);
                const apps = Array.from(store.allApps || []);
                const games = [];
                const seen = new Set();
                for (const app of apps) {
                    if (!app || app.app_type !== 1) continue;
                    const id = Number(app.appid);
                    const name = String(app.display_name || '').trim();
                    if (!(id > 0) || !name || seen.has(id)) continue;
                    const ownerRaw = app.owner_account_id;
                    const hasOwner = ownerRaw !== undefined && ownerRaw !== null
                        && String(ownerRaw) !== '' && String(ownerRaw) !== '0';
                    const borrowed = (typeof app.BIsBorrowed === 'function' && !!app.BIsBorrowed()) || hasOwner;
                    if (app.subscribed_to === false) continue;
                    const owned = typeof app.BIsOwned === 'function'
                        ? !!app.BIsOwned()
                        : (app.visible_in_game_list !== false && app.subscribed_to !== false);
                    if (!owned && !borrowed) continue;
                    seen.add(id);
                    games.push([id, name, borrowed ? 1 : 0]);
                }
                games.sort((a, b) => String(a[1]).localeCompare(String(b[1]), undefined, { sensitivity: 'base' }));
                return JSON.stringify({ accountName, personaName, steamID64, games });
            } catch (_) {
                return '';
            }
        })()
        """
        guard let text = await evaluateString(expression, awaitPromise: false),
              !text.isEmpty else { return nil }
        return text
    }

    /// Evaluates an expression in Steam's shared UI realm (the same realm the
    /// library page and settings use). Returned values must be JSON-friendly.
    static func evaluateInSharedContext(_ expression: String,
                                        awaitPromise: Bool = true) async -> String? {
        await evaluateString(expression, awaitPromise: awaitPromise)
    }

    /// Asks Steam's own UI to open the game's Properties, on the Compatibility page
    /// when it can. That dialog has no `steam://` URL: the library page opens it
    /// through an internal message the UI listens for.
    static func openProperties(appID: Int) async -> Bool {
        let expression = "SteamClient.Messaging.PostMessage('AppProperties', '\(appID)', "
            + "'compatibility'); true"
        if await evaluate(expression) { return true }
        let plain = "SteamClient.Messaging.PostMessage('AppProperties', '\(appID)', ''); true"
        return await evaluate(plain)
    }

    /// Opens the game's own library page, through the client itself. A `steam://`
    /// URL handed to LaunchServices while Steam is still starting is dropped, which
    /// is why the page used to open only half the time; this call is made in Steam's
    /// own UI realm, so it lands once the UI is there.
    /// Returns false when the UI is not up yet: the caller asks again.
    @discardableResult
    static func openAppPage(appID: Int) async -> Bool {
        await evaluate("SteamClient.URL.ExecuteSteamURL('steam://nav/games/details/\(appID)'); true")
    }

    /// What the client's window is showing, as text: empty while Steam is still
    /// starting. The window is its own target; its body holds the page on screen.
    static func windowText() async -> String {
        guard let target = await windowTarget(), let endpoint = target.endpoint else { return "" }
        guard let reply = await roundTrip(endpoint, payload: evaluatePayload(
            "document.body ? document.body.innerText : ''")),
              let result = reply["result"] as? [String: Any],
              result["exceptionDetails"] == nil,
              let value = (result["result"] as? [String: Any])?["value"] as? String
        else { return "" }
        return value
    }

    /// The Steam shell's window URL stays on `index.html`; Steam exposes the
    /// selected client route in a lightweight tracking target instead. Confirm
    /// the requested AppID from that target rather than treating any text change
    /// in the window as a successful navigation.
    static func visibleLibraryAppID() async -> Int? {
        libraryAppID(inTrackingTargetURLs: (await allTargets()).map(\.url))
    }

    static func libraryAppID(inTrackingTargetURLs urls: [String]) -> Int? {
        let commentRegex = try! NSRegularExpression(pattern: #"<!--(.*?)-->"#,
                                                     options: [.dotMatchesLineSeparators])
        var found = Set<Int>()
        for raw in urls where raw.lowercased().hasPrefix("data:text/html,") {
            guard let decoded = raw.removingPercentEncoding else { continue }
            let fullRange = NSRange(decoded.startIndex..., in: decoded)
            for match in commentRegex.matches(in: decoded, range: fullRange) {
                guard let commentRange = Range(match.range(at: 1), in: decoded) else { continue }
                let comment = String(decoded[commentRange])
                guard comment.hasPrefix("tracking:") else { continue }
                guard let separator = comment.lastIndex(of: ":") else { continue }
                let route = comment[comment.index(after: separator)...]
                let prefix = "/library/app/"
                guard route.hasPrefix(prefix) else { continue }
                let idAndSuffix = route.dropFirst(prefix.count)
                let endOfID = idAndSuffix.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" })
                let id = endOfID.map { idAndSuffix[..<$0] } ?? idAndSuffix[...]
                let suffix = endOfID.map { idAndSuffix[$0...] } ?? idAndSuffix[idAndSuffix.endIndex...]
                guard suffix.isEmpty || suffix.first == "/" || suffix.first == "?" || suffix.first == "#",
                      !id.isEmpty,
                      id.allSatisfy({ $0.isASCII && $0.isNumber }),
                      let appID = Int(id), appID > 0 else { continue }
                found.insert(appID)
            }
        }
        return found.count == 1 ? found.first : nil
    }

    private static func evaluate(_ expression: String) async -> Bool {
        guard !Task.isCancelled else { return false }
        if await evaluateDirect(expression) { return true }
        // Do not fall through to the attached-target path when a caller cancelled
        // the direct socket request; it would issue the same Steam command again.
        guard !Task.isCancelled else { return false }
        return await evaluateAttached(expression)
    }

    // MARK: - Direct socket

    private static func evaluateDirect(_ expression: String) async -> Bool {
        guard let target = await uiTarget(), let endpoint = target.endpoint else { return false }
        guard !Task.isCancelled else { return false }
        guard let reply = await roundTrip(endpoint, payload: evaluatePayload(expression)) else {
            return false
        }
        return succeeded(reply)
    }

    // MARK: - Attach through a page Steam already lets us talk to

    private static func evaluateAttached(_ expression: String) async -> Bool {
        guard !Task.isCancelled else { return false }
        let targets = await allTargets()
        guard !Task.isCancelled else { return false }
        guard let ui = targets.first(where: { isUIRealm($0) }),
              let anchor = targets.first(where: { $0.isAttachablePage }),
              let endpoint = anchor.endpoint else { return false }

        guard let socket = makeSocket(endpoint) else { return false }
        defer { socket.cancel(with: .goingAway, reason: nil) }

        let attach: [String: Any] = [
            "id": 1,
            "method": "Target.attachToTarget",
            "params": ["targetId": ui.id, "flatten": true],
        ]
        guard await send(attach, on: socket),
              let reply = await receive(matching: 1, on: socket),
              let result = reply["result"] as? [String: Any],
              let session = result["sessionId"] as? String else { return false }

        var payload = evaluatePayload(expression)
        payload["sessionId"] = session
        guard await send(payload, on: socket),
              let answer = await receive(matching: 2, on: socket) else { return false }
        return succeeded(answer)
    }

    // MARK: - CDP plumbing

    private static func evaluateString(_ expression: String, awaitPromise: Bool) async -> String? {
        guard !Task.isCancelled else { return nil }
        if let value = await evaluateStringDirect(expression, awaitPromise: awaitPromise) {
            return value
        }
        guard !Task.isCancelled else { return nil }
        return await evaluateStringAttached(expression, awaitPromise: awaitPromise)
    }

    private static func evaluateStringDirect(_ expression: String,
                                             awaitPromise: Bool) async -> String? {
        guard let target = await uiTarget(), let endpoint = target.endpoint else { return nil }
        guard !Task.isCancelled else { return nil }
        guard let reply = await roundTrip(
            endpoint, payload: evaluatePayload(expression, awaitPromise: awaitPromise))
        else { return nil }
        return stringValue(reply)
    }

    private static func evaluateStringAttached(_ expression: String,
                                               awaitPromise: Bool) async -> String? {
        guard !Task.isCancelled else { return nil }
        let targets = await allTargets()
        guard !Task.isCancelled else { return nil }
        guard let ui = targets.first(where: { isUIRealm($0) }),
              let anchor = targets.first(where: { $0.isAttachablePage }),
              let endpoint = anchor.endpoint else { return nil }

        guard let socket = makeSocket(endpoint) else { return nil }
        defer { socket.cancel(with: .goingAway, reason: nil) }

        let attach: [String: Any] = [
            "id": 1,
            "method": "Target.attachToTarget",
            "params": ["targetId": ui.id, "flatten": true],
        ]
        guard await send(attach, on: socket),
              let reply = await receive(matching: 1, on: socket),
              let result = reply["result"] as? [String: Any],
              let session = result["sessionId"] as? String else { return nil }

        var payload = evaluatePayload(expression, awaitPromise: awaitPromise)
        payload["sessionId"] = session
        guard await send(payload, on: socket),
              let answer = await receive(matching: 2, on: socket) else { return nil }
        return stringValue(answer)
    }

    private static func stringValue(_ reply: [String: Any]) -> String? {
        if reply["error"] != nil { return nil }
        let result = reply["result"] as? [String: Any] ?? [:]
        guard result["exceptionDetails"] == nil,
              let remote = result["result"] as? [String: Any],
              remote["type"] as? String == "string",
              let value = remote["value"] as? String else { return nil }
        return value
    }

    private static func evaluatePayload(_ expression: String,
                                        awaitPromise: Bool = false) -> [String: Any] {
        var params: [String: Any] = ["expression": expression, "returnByValue": true]
        if awaitPromise { params["awaitPromise"] = true }
        return ["id": 2, "method": "Runtime.evaluate", "params": params]
    }

    private static func succeeded(_ reply: [String: Any]) -> Bool {
        if reply["error"] != nil { return false }
        let result = reply["result"] as? [String: Any] ?? [:]
        return result["exceptionDetails"] == nil
    }

    private static func makeSocket(_ endpoint: URL) -> URLSessionWebSocketTask? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 4
        let socket = URLSession(configuration: configuration).webSocketTask(with: endpoint)
        socket.resume()
        return socket
    }

    private static func send(_ payload: [String: Any], on socket: URLSessionWebSocketTask) async -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        // A text frame: Chrome's inspector answers text frames only, and stays
        // silent for the binary one this used to send.
        return (try? await socket.send(.string(String(decoding: data, as: UTF8.self)))) != nil
    }

    private static func roundTrip(_ endpoint: URL, payload: [String: Any]) async -> [String: Any]? {
        guard let socket = makeSocket(endpoint) else { return nil }
        defer { socket.cancel(with: .goingAway, reason: nil) }
        guard await send(payload, on: socket) else { return nil }
        return await receive(matching: payload["id"] as? Int ?? 2, on: socket)
    }

    private static func receive(matching id: Int,
                                on socket: URLSessionWebSocketTask) async -> [String: Any]? {
        let deadline = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { deadline.cancel() }
        return await withTaskCancellationHandler {
            await receiveMessages(matching: id, on: socket)
        } onCancel: {
            deadline.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    private static func receiveMessages(matching id: Int,
                                        on socket: URLSessionWebSocketTask) async -> [String: Any]? {
        for _ in 0..<20 {
            guard let message = try? await socket.receive() else { return nil }
            let data: Data
            switch message {
            case .data(let raw): data = raw
            case .string(let text): data = Data(text.utf8)
            @unknown default: continue
            }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let replyID = object["id"] as? Int, replyID == id else { continue }
            return object
        }
        return nil
    }

    // MARK: - Targets

    private struct Target {
        let id: String
        let title: String
        let url: String
        let endpoint: URL?

        var isAttachablePage: Bool { url.hasPrefix("http") && endpoint != nil && !isUIRealm(self) }
    }

    private static func isUIRealm(_ target: Target) -> Bool {
        target.url.contains("steamloopback.host/index.html") || target.title == "Steam"
    }

    private static func uiTarget() async -> Target? {
        let targets = await allTargets()
        return targets.first { $0.url.contains("steamloopback.host/index.html") && $0.endpoint != nil }
            ?? targets.first { $0.title == "Steam" && $0.endpoint != nil }
    }

    /// The window Steam draws its library and store pages in: titled `Steam`, and
    /// not the hidden context the client keeps for scripts.
    private static func windowTarget() async -> Target? {
        let targets = await allTargets()
        return targets.first { $0.title == "Steam" && $0.endpoint != nil }
    }

    private static func allTargets() async -> [Target] {
        guard let url = URL(string: "http://127.0.0.1:8080/json/list") else { return [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 3
        guard let (data, _) = try? await URLSession(configuration: configuration).data(from: url),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return list.compactMap { node in
            guard (node["type"] as? String) == "page",
                  let id = node["id"] as? String else { return nil }
            let socket = node["webSocketDebuggerUrl"] as? String
            return Target(id: id,
                          title: node["title"] as? String ?? "",
                          url: node["url"] as? String ?? "",
                          endpoint: socket.flatMap(URL.init(string:)))
        }
    }

    private static func jsString(_ value: String) -> String {
        var out = "\""
        for character in value {
            switch character {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            default: out.append(character)
            }
        }
        return out + "\""
    }
}
