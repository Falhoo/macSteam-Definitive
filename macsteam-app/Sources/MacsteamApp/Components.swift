// The two things macSteam ships with, and whether they are still the ones it shipped.
//
// NotProton's Wine components and MacGameFix are not apps the user installs on
// their own here: both live inside macSteam, at the versions this build pinned.
// So a newer component always means a newer macSteam — there is no way to take
// one without the other, which is exactly what "pinned pair" means. What was
// missing was any way to *see* that: an update of either could only be learned by
// noticing macSteam itself was old.
//
// This reads what this build carries, what the newest release carries, and says
// which of the two the user has. The button for a newer pair is macSteam's own
// updater, because installing a component over the app that it belongs to is how
// the pair drifts apart.
import Foundation

enum Components {

    enum State: Equatable {
        /// This build does not say which version it carries (an old one, or a
        /// development build).
        case unknown
        case current(String)
        /// A newer macSteam carries a newer one.
        case newer(carried: String, release: String, app: String)

        var isNewer: Bool { if case .newer = self { return true } ; return false }
    }

    /// What build.sh stamps into this copy: the NotProton and MacGameFix versions
    /// the components below belong to.
    static func carried() -> (notProton: String?, macGameFix: String?) {
        let info = Bundle.main.infoDictionary ?? [:]
        func clean(_ key: String) -> String? {
            guard let value = (info[key] as? String)?.trimmingCharacters(in: .whitespaces),
                  !value.isEmpty, value != "unknown" else { return nil }
            return value
        }
        return (clean("NotProtonVersion"), clean("MacGameFixVersion"))
    }

    /// The newest macSteam the feed knows, and the component versions it carries.
    ///
    /// Sparkle's own appcast already names the version of every release, and the
    /// release notes carry the pair's versions on their first line (`components:
    /// NotProton 1.3.2, MacGameFix 2.0.4`), written by `scripts/release.sh`. Only the
    /// feed's newest item is read: an older one cannot be newer than what is here.
    struct Release {
        var version: String
        var notProton: String?
        var macGameFix: String?
    }

    static func newestRelease() async -> Release? {
        guard let feed = Bundle.main.infoDictionary?["SUFeedURL"] as? String,
              let url = URL(string: feed) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let xml = String(data: data, encoding: .utf8) else { return nil }

        // Sparkle items: <item> … <sparkle:shortVersionString>0.9.0</…> …
        // <description>components: NotProton 1.3.2, MacGameFix 2.0.4</description>
        guard let item = xml.components(separatedBy: "<item>").dropFirst().first else { return nil }
        guard let version = tag("sparkle:shortVersionString", in: item) else { return nil }
        let notes = tag("description", in: item) ?? ""
        let pair = components(in: notes)
        return Release(version: version, notProton: pair.notProton, macGameFix: pair.macGameFix)
    }

    static func components(in notes: String) -> (notProton: String?, macGameFix: String?) {
        func value(after label: String) -> String? {
            guard let range = notes.range(of: label + " ") else { return nil }
            let rest = notes[range.upperBound...]
            let digits = rest.prefix { $0.isNumber || $0 == "." }
            return digits.isEmpty ? nil : String(digits)
        }
        return (value(after: "NotProton"), value(after: "MacGameFix"))
    }

    private static func tag(_ name: String, in item: String) -> String? {
        guard let open = item.range(of: "<\(name)>"),
              let close = item.range(of: "</\(name)>", range: open.upperBound..<item.endIndex)
        else { return nil }
        let text = String(item[open.upperBound..<close.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Newer when the release carries a different version than this build does.
    /// Equal is the normal case, and no answer from the feed is not news.
    static func state(carried: String?, release: Release?, component: KeyPath<Release, String?>) -> State {
        guard let carried, let release, let offered = release[keyPath: component] else {
            return carried.map(State.current) ?? .unknown
        }
        return offered == carried
            ? .current(carried)
            : .newer(carried: carried, release: offered, app: release.version)
    }

    static func notProton(release: Release?) -> State {
        state(carried: carried().notProton, release: release, component: \.notProton)
    }

    static func macGameFix(release: Release?) -> State {
        state(carried: carried().macGameFix, release: release, component: \.macGameFix)
    }
}
