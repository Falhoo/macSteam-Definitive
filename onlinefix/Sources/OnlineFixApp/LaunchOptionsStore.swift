// The launch options are a second place the fix has to be consistent.
//
// The prefix registry only carries the DLL preference while nothing else sets
// WINEDLLOVERRIDES. NotProton exports its own value, so the same names also belong
// on the app's launch options, where Steam stores them in localconfig.vdf. The
// running app writes those through Steam's UI; this is the fallback for the command
// line and for a Steam UI that refuses the call.
import Foundation

enum LaunchOptionsStore {

    /// Adds the fix's DLL names to the app's launch options. Returns true when a
    /// Steam config was found and already carries them or now does.
    @discardableResult
    static func apply(appID: Int, assignments: [String], steamRoot: URL = Paths.steamSupport) -> Bool {
        guard !assignments.isEmpty else { return true }
        var found = false
        for file in configFiles(in: steamRoot) {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            found = true
            let current = current(appID: appID, in: text) ?? "%command%"
            let updated = mergingEnvironment("WINEDLLOVERRIDES", entries: assignments,
                                              into: current)
            guard updated != current else { continue }
            let next = setting(updated, appID: appID, in: text)
            guard next != text else { continue }
            try? next.write(to: file, atomically: true, encoding: .utf8)
        }
        return found
    }

    /// Whether every DLL override the fix needs is already in the app's launch
    /// options in a shell-safe quoted form. Extra entries are allowed here;
    /// callers that care about the exact Windows list compare `current` directly.
    static func has(appID: Int, assignments: [String], steamRoot: URL = Paths.steamSupport) -> Bool {
        guard !assignments.isEmpty else { return true }
        for file in configFiles(in: steamRoot) {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  let options = current(appID: appID, in: text) else { continue }
            // Keep quotes here: the general tokenizer strips them, and an
            // unquoted semicolon list is exactly what this check must reject.
            let words = quotedTokens(options)
            guard let variable = words.first(where: {
                $0.range(of: "WINEDLLOVERRIDES=", options: .caseInsensitive) != nil
            }), let equals = variable.firstIndex(of: "=") else { continue }
            let raw = String(variable[variable.index(after: equals)...])
            let quote = raw.first
            guard quote == "\"" || quote == "'", raw.count >= 2, raw.last == quote else { continue }
            // The tokenizer keeps spaces inside a quoted value, so this check
            // can recognize both the exact quoted forms and a bare semicolon list.
            let value = String(raw.dropFirst().dropLast())
            let have = Dictionary(environmentEntries(value).map {
                ($0.0.lowercased(), $0.1.lowercased())
            }, uniquingKeysWith: { _, last in last })
            let wanted = assignments.allSatisfy { assignment in
                let pair = environmentEntry(assignment)
                return have[pair.0.lowercased()] == pair.1.lowercased()
            }
            if wanted { return true }
        }
        return false
    }

    /// Takes these names back out when the fix is removed, leaving any other
    /// overrides the player had on the same line.
    @discardableResult
    static func clear(appID: Int, assignments: [String], steamRoot: URL = Paths.steamSupport) -> Bool {
        guard !assignments.isEmpty else { return true }
        var found = false
        for file in configFiles(in: steamRoot) {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  let current = current(appID: appID, in: text) else { continue }
            found = true
            let updated = clearingEnvironment("WINEDLLOVERRIDES", entries: assignments,
                                               from: current)
            guard updated != current else { continue }
            let next = setting(updated, appID: appID, in: text)
            guard next != text else { continue }
            try? next.write(to: file, atomically: true, encoding: .utf8)
        }
        return found
    }

    // MARK: - One compatibility variable

    /// Adds or updates `NAME=value` before `%command%`, keeping the rest of the
    /// line. Existing entries for other DLLs are preserved and the OnlineFix
    /// entries are merged in the fixed order and spelling from the CrossOver
    /// guide, so an existing custom override or launch command is not lost.
    static func mergingEnvironment(_ name: String, entries: [String],
                                   into options: String) -> String {
        var words = tokens(options)
        let prefix = "\(name)="
        var existing: [(String, String)] = []
        if let index = words.firstIndex(where: {
            $0.lowercased().hasPrefix(prefix.lowercased())
        }) {
            let raw = String(words[index].dropFirst(prefix.count))
            existing = environmentEntries(unquoted(raw))
            words.remove(at: index)
        }
        var required: [(String, String)] = []
        for entry in entries {
            let pair = environmentEntry(entry)
            guard !pair.0.isEmpty else { continue }
            if let index = required.firstIndex(where: {
                canonicalDLL($0.0) == canonicalDLL(pair.0)
            }) {
                required[index] = (pair.0, pair.1)
            } else {
                required.append(pair)
            }
        }
        let requiredKeys = Set(required.map { canonicalDLL($0.0) })
        var list = existing.filter { !requiredKeys.contains(canonicalDLL($0.0)) }
        list.append(contentsOf: required)
        let value = shellValue(list.map { "\($0.0)=\($0.1)" }.joined(separator: ";"))
        if !value.isEmpty {
            let command = words.firstIndex(of: "%command%") ?? words.count
            words.insert("\(prefix)\(value)", at: command)
        }
        if !words.contains("%command%") { words.append("%command%") }
        return words.joined(separator: " ")
    }

    static func clearingEnvironment(_ name: String, entries: [String],
                                    from options: String) -> String {
        var words = tokens(options)
        let prefix = "\(name)="
        guard let index = words.firstIndex(where: {
            $0.lowercased().hasPrefix(prefix.lowercased())
        }) else {
            return options
        }
        let drop = Set(entries.map { canonicalDLL(environmentEntry($0).0) })
        let raw = String(words[index].dropFirst(prefix.count))
        var list = environmentEntries(unquoted(raw))
        list.removeAll { drop.contains(canonicalDLL($0.0)) }
        if list.isEmpty {
            words.remove(at: index)
        } else {
            words[index] = prefix + shellValue(
                list.map { "\($0.0)=\($0.1)" }.joined(separator: ";"))
        }
        // A bare `%command%` is Steam's placeholder, not a startup parameter.
        // When taking the fix out leaves nothing else, leave the field empty.
        if words == ["%command%"] { return "" }
        return words.joined(separator: " ")
    }

    private static func canonicalDLL(_ name: String) -> String {
        var lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasSuffix(".dll") { lower.removeLast(4) }
        return lower
    }

    /// Removes one layer of shell quoting from an existing assignment value.
    private static func unquoted(_ raw: String) -> String {
        guard raw.count >= 2, let first = raw.first,
              (first == "\"" || first == "'"), raw.last == first else { return raw }
        let inner = String(raw.dropFirst().dropLast())
        guard first == "\"" else { return inner }
        var result = ""
        var escaped = false
        for character in inner {
            if escaped {
                result.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(character)
            }
        }
        if escaped { result.append("\\") }
        return result
    }

    /// Steam runs launch options through `/bin/sh -c`. A semicolon list has to be
    /// one shell word or the shell treats every entry after the first as a command.
    /// Double quotes match the exact form in the OnlineFix CrossOver guide:
    /// `WINEDLLOVERRIDES="OnlineFix64=n;SteamOverlay64=n;winmm=n,b;..." %command%`.
    private static func shellValue(_ value: String) -> String {
        let special = CharacterSet(charactersIn: " \t\n;|&<>()$`\\\"'*?[]{}~#")
        guard value.rangeOfCharacter(from: special) != nil else { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }


    /// Splits a launch-option line while preserving quote characters, so a check
    /// can tell a quoted `WINEDLLOVERRIDES="a=n;b=n"` from an unsafe bare list.
    private static func quotedTokens(_ options: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        for character in options {
            if let open = quote {
                current.append(character)
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
                current.append(character)
            } else if character == " " {
                if !current.isEmpty { result.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func environmentEntry(_ text: String) -> (String, String) {
        guard let equals = text.firstIndex(of: "=") else { return (text, "n,b") }
        return (String(text[..<equals]), String(text[text.index(after: equals)...]))
    }

    private static func environmentEntries(_ value: String) -> [(String, String)] {
        value.split(separator: ";").compactMap { part in
            let entry = String(part)
            guard !entry.isEmpty else { return nil }
            return environmentEntry(entry)
        }
    }

    // MARK: - Steam's file

    private static func configFiles(in steamRoot: URL) -> [URL] {
        let userdata = steamRoot.appendingPathComponent("userdata", isDirectory: true)
        let dirs = (try? Paths.fm.contentsOfDirectory(at: userdata,
                                                       includingPropertiesForKeys: nil)) ?? []
        return dirs.map { $0.appendingPathComponent("config/localconfig.vdf") }
    }

    static func current(appID: Int, steamRoot: URL = Paths.steamSupport) -> String? {
        for file in configFiles(in: steamRoot) {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            if let value = current(appID: appID, in: text) { return value }
        }
        return nil
    }

    static func current(appID: Int, in text: String) -> String? {
        guard let block = appBlock(in: text, appID: appID) else { return nil }
        return quotedValue("LaunchOptions", in: block)
    }

    static func setting(_ options: String, appID: Int, in text: String) -> String {
        guard let block = appBlocks(in: text).first(where: { $0.appID == appID }) else {
            return text
        }
        let body = text[block.range]
        let escaped = options
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        var result = text
        if let key = body.range(of: "\"LaunchOptions\""),
           let open = body[key.upperBound...].firstIndex(of: "\""),
           let close = closingQuote(in: body, from: open) {
            result.replaceSubrange(body.index(after: open)..<close, with: escaped)
            return result
        }
        guard let brace = body.firstIndex(of: "{") else { return text }
        let insertion = "\n\t\t\t\t\"LaunchOptions\"\t\t\"\(escaped)\""
        result.insert(contentsOf: insertion, at: text.index(after: brace))
        return result
    }

    private static func isAssignment(_ token: String) -> Bool {
        guard let equals = token.firstIndex(of: "="), equals != token.startIndex else {
            return false
        }
        let name = token[..<equals]
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
            && (name.first?.isLetter ?? false)
    }

    private static func tokens(_ options: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        for character in options {
            if let open = quote {
                current.append(character)
                if open == "\"" && character == "\\" && !escaped {
                    escaped = true
                    continue
                }
                if character == open && !escaped { quote = nil }
                escaped = false
            } else if character == "\"" || character == "'" {
                quote = character
                current.append(character)
            } else if character == " " {
                if !current.isEmpty { result.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Finds the quote that ends a VDF string, skipping an escaped quote inside
    /// the value. Launch options now contain escaped quotes of their own.
    private static func closingQuote(in text: Substring, from open: String.Index) -> String.Index? {
        var escaped = false
        var index = text.index(after: open)
        while index < text.endIndex {
            let character = text[index]
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                return index
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func quotedValue(_ key: String, in block: String) -> String? {
        guard let range = block.range(of: "\"\(key)\"") else { return nil }
        let rest = block[range.upperBound...]
        guard let open = rest.firstIndex(of: "\"") else { return nil }
        var value = ""
        var escaped = false
        for character in rest[rest.index(after: open)...] {
            if escaped {
                value.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                return value
            } else {
                value.append(character)
            }
        }
        return nil
    }

    private static func appBlock(in text: String, appID: Int) -> String? {
        block(named: "\(appID)", in: text)
    }

    struct AppBlock {
        let appID: Int
        let range: Range<String.Index>
    }

    static func appBlocks(in text: String) -> [AppBlock] {
        var out: [AppBlock] = []
        var index = text.startIndex
        while let quote = text[index...].firstIndex(of: "\"") {
            guard let close = text[text.index(after: quote)...].firstIndex(of: "\"") else {
                break
            }
            let key = text[text.index(after: quote)..<close]
            var after = text.index(after: close)
            while after < text.endIndex, text[after].isWhitespace {
                after = text.index(after: after)
            }
            if !key.isEmpty, key.allSatisfy(\.isNumber), after < text.endIndex,
               text[after] == "{", let end = matchingBrace(in: text, from: after),
               let appID = Int(key) {
                out.append(AppBlock(appID: appID,
                                    range: after..<text.index(after: end)))
            }
            index = text.index(after: close)
        }
        return out
    }

    private static func block(named key: String, in text: String) -> String? {
        guard let range = text.range(of: "\"\(key)\"") else { return nil }
        guard let open = text[range.upperBound...].firstIndex(of: "{"),
              let close = matchingBrace(in: text, from: open) else { return nil }
        return String(text[open...close])
    }

    private static func matchingBrace(in text: String, from open: String.Index) -> String.Index? {
        var depth = 0
        var index = open
        while index < text.endIndex {
            switch text[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            index = text.index(after: index)
        }
        return nil
    }
}
