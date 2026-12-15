// NotProton's per-game options, as a page inside macSteam.
//
// NotProton's Compatibility page is a list of rows that each stand for one
// environment variable the runner reads, and the value a game uses is that
// variable's name and value written into the game's Steam launch options — the
// same `NAME=value %command%` prefix NotProton itself writes there. The rows are
// declared by the plugin files NotProton installs (`plugins/*.conf`), so the list
// is not a fixed table: a plugin that arrives with a new row adds it here too.
//
// What this does is read those declarations, work out which rows belong to a
// game, and show their value with a switch or a menu that writes the same launch
// options. The list is read fresh each time the page opens, because NotProton
// updates its plugins on its own schedule.
import Foundation

enum NotProtonCompatibility {

    struct Row: Identifiable, Equatable {
        enum Kind: Equatable {
            case toggle
            case choice([Choice])
        }

        struct Choice: Equatable {
            let value: String
            let label: String
        }

        let id: String
        /// The key this row is written under in the game's launch options.
        let variable: String
        let label: String
        let group: String
        let detail: String?
        let kind: Kind
        let defaultValue: String
        /// Which games the row is for. Empty is every game.
        let apps: [Int]
        /// The value a switch row takes when it is turned on (`on`, default `1`).
        var onValue: String = "1"

        static func == (a: Row, b: Row) -> Bool { a.id == b.id && a.variable == b.variable }
    }

    static var pluginsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/notproton/plugins",
                                          isDirectory: true)
    }

    /// Every declared row in every plugin file, in file order.
    static func allRows() -> [Row] {
        let files = (try? FileManager.default.contentsOfDirectory(at: pluginsDir,
                                                                  includingPropertiesForKeys: nil)) ?? []
        var rows: [Row] = []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where file.pathExtension == "conf" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            rows += parse(text)
        }
        return rows
    }

    static func rows(for appID: Int) -> [Row] {
        allRows().filter { $0.apps.isEmpty || $0.apps.contains(appID) }
    }

    /// The rows, grouped for display, in the order the files declare them.
    static func grouped(_ rows: [Row]) -> [(group: String, rows: [Row])] {
        var order: [String] = []
        var table: [String: [Row]] = [:]
        for row in rows {
            if table[row.group] == nil { order.append(row.group) }
            table[row.group, default: []].append(row)
        }
        return order.map { ($0, table[$0] ?? []) }
    }

    // MARK: - The declarations

    static func parse(_ text: String) -> [Row] {
        var rows: [Row] = []
        var current: String?
        var fields: [(String, String)] = []

        func flush() {
            defer { current = nil; fields = [] }
            // Both kinds of plugin row are options: a NOTPROTON_ENV_ row is written as
            // its bare variable name (NotProton strips the prefix), and any other
            // NOTPROTON_ row (a feature switch, e.g. NOTPROTON_MGF_DXR_OFF) is written
            // under its own id.
            guard let id = current, id.hasPrefix("NOTPROTON_"), id != "NOTPROTON_ENV_" else { return }
            let isEnv = id.hasPrefix("NOTPROTON_ENV_")
            let variable = isEnv ? String(id.dropFirst("NOTPROTON_ENV_".count)) : id
            guard !variable.isEmpty else { return }
            var label = variable
            var group = "NotProton"
            var detail: String?
            var choices: [Row.Choice] = []
            var def: String?
            var apps: [Int] = []
            var on = "1"
            for (key, value) in fields {
                switch key {
                case "label": label = value
                case "group": group = value
                case "description": detail = value
                case "default": def = value
                case "on": on = value
                case "choice":
                    let parts = value.split(separator: "=", maxSplits: 1).map {
                        $0.trimmingCharacters(in: .whitespaces)
                    }
                    if parts.count == 2 { choices.append(Row.Choice(value: parts[0], label: parts[1])) }
                case "apps", "needed_for", "improves":
                    let first = value.split(separator: " ").first.map(String.init) ?? ""
                    if let n = Int(first) { apps.append(n) }
                default: break
                }
            }
            let kind: Row.Kind = choices.isEmpty ? .toggle : .choice(choices)
            // A choice starts on its default value; a switch starts off.
            let defaultValue = def ?? (choices.isEmpty ? "0" : choices[0].value)
            rows.append(Row(id: id, variable: variable, label: label, group: group,
                            detail: detail, kind: kind, defaultValue: defaultValue,
                            apps: apps, onValue: on))
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                flush()
                current = String(line.dropFirst().dropLast())
                continue
            }
            guard current != nil, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            fields.append((key, value))
        }
        flush()
        return rows
    }

    // MARK: - Reading and writing one game's value

    /// The game's value for a row: what its launch options say, else the default.
    static func value(of row: Row, appID: Int) -> String {
        let options = LaunchOptions.current(appID: appID) ?? ""
        for token in options.split(separator: " ") {
            if token == "%command%" { break }
            let text = String(token)
            if text.hasPrefix(row.variable + "=") {
                return String(text.dropFirst(row.variable.count + 1))
            }
        }
        return row.defaultValue
    }

    /// True when the row is mentioned in the game's launch options at all, so the
    /// page can tell "set to the default on purpose" from "not set".
    static func isSet(row: Row, appID: Int) -> Bool {
        let options = LaunchOptions.current(appID: appID) ?? ""
        for token in options.split(separator: " ") {
            if token == "%command%" { break }
            if token.hasPrefix(row.variable + "=") { return true }
        }
        return false
    }

    /// The launch options with one variable set, or removed when `value` is nil.
    /// `%command%` is kept, and so is everything other rows and the player wrote.
    static func applying(_ value: String?, to variable: String, in options: String) -> String {
        var words = options.split(separator: " ").map(String.init)
        let prefix = variable + "="
        words.removeAll { $0.hasPrefix(prefix) }
        if let value, !value.isEmpty {
            words.insert("\(variable)=\(value)", at: 0)
        }
        if !words.contains("%command%") {
            words.append("%command%")
        }
        return words.joined(separator: " ")
    }

    /// Writes the value. False when Steam has no file for the game (it has never
    /// been launched) — the caller says so rather than pretending it stuck.
    @discardableResult
    static func set(_ value: String?, for row: Row, appID: Int) -> Bool {
        let current = LaunchOptions.current(appID: appID) ?? "%command%"
        let updated = applying(value, to: row.variable, in: current)
        guard updated != current else { return true }
        return LaunchOptions.set(updated, appID: appID)
    }
}
