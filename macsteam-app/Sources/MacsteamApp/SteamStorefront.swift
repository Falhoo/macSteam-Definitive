// Steam storefront models, parsing and client used by the unified Store UI.
// Store page details and Trending lists, parsed from Steam's public store endpoints.
// All prices are numeric USD cents; the UI converts and formats them for display.
import Foundation

struct StoreAppDetails: Sendable, Equatable {
    let appID: Int
    let name: String
    let shortDescription: String
    /// The full About text (about_the_game), as styled runs. Empty when the store has none.
    let about: [AboutRun]
    let headerURL: String?
    let developers: [String]
    let publishers: [String]
    let releaseDate: String?
    let comingSoon: Bool
    let genres: [String]
    let screenshots: [StoreScreenshot]
    let price: StorePrice?
    let metacritic: Int?
    /// Publisher-declared third-party DRM / required account. Nil when none is declared.
    var drm: ExternalDRM? = nil
}

/// Third-party DRM and account requirements declared on the store page
/// (`drm_notice` and `ext_user_account_notice`).
struct ExternalDRM: Sendable, Equatable {
    enum Severity: Int, Sendable, Equatable, Comparable {
        case info, warning, critical
        static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let hasDenuvo: Bool
    /// Recognised non-Denuvo DRM / client labels, deduplicated, in detection order.
    let otherDRM: [String]
    /// Short account name from `ext_user_account_notice`, without parenthetical notes.
    let externalAccount: String?
    /// Cleaned plain text of `drm_notice` (`<br>` shown as " · ").
    let rawDRMNotice: String?
    /// Cleaned plain text of `ext_user_account_notice`.
    let rawExternalAccountNotice: String?

    var severity: Severity {
        if hasDenuvo { return .critical }
        if rawDRMNotice != nil { return .warning }
        return .info
    }

    /// True for Denuvo or any publisher-declared DRM; false for an account-only notice.
    var isOutsideDRM: Bool { severity >= .warning }

    var badgeLabel: String {
        if hasDenuvo { return "Denuvo" }
        if let first = otherDRM.first { return first }
        if rawDRMNotice != nil { return "3rd-Party DRM" }
        if let account = externalAccount, account.count <= 24 { return account }
        return "3rd-Party Account"
    }

    var summaryText: String {
        if hasDenuvo {
            if !otherDRM.isEmpty {
                return "Uses Denuvo and \(otherDRM.joined(separator: ", ")) — requires online activation and may not run with a Steam unlock alone."
            }
            return "Uses Denuvo DRM — requires online activation and may not run with a Steam unlock alone."
        }
        if rawDRMNotice != nil {
            return "Uses 3rd-party DRM — may require separate activation or launcher software."
        }
        if let account = externalAccount {
            return "Requires a 3rd-party account (\(account))."
        }
        return "Uses 3rd-party DRM or account."
    }

    /// The store's own wording, for secondary text or a tooltip. Nil when it would
    /// only repeat the summary.
    var detailText: String? {
        var parts: [String] = []
        if let drm = rawDRMNotice { parts.append(drm) }
        if let account = rawExternalAccountNotice,
           !(severity == .info && account == externalAccount) {
            parts.append("Account: \(account)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    var accessibilitySummary: String {
        guard let detail = detailText else { return summaryText }
        return "\(summaryText) Details: \(detail.replacingOccurrences(of: "\n", with: ". "))"
    }
}

/// Result of a DRM-only store lookup. `.found(nil)` means the store declares no
/// third-party DRM; `.unavailable` means the lookup failed or the app is unknown.
enum StoreDRMLookupResult: Sendable, Equatable {
    case found(ExternalDRM?)
    case unavailable
}

struct StoreScreenshot: Sendable, Equatable {
    /// 600×338 thumbnail.
    let thumbnail: String
    /// Full resolution (usually 1920×1080).
    let full: String

    var thumbnailURL: URL? { URL(string: thumbnail) }
    var fullURL: URL? { URL(string: full) }
}

/// A price in numeric USD cents (Steam's `cc=US` currency), so the UI can convert
/// it into the user's chosen display currency.
struct StorePrice: Sendable, Equatable {
    /// Final price in USD cents. Zero for free items.
    let finalCents: Int
    /// Price before the discount in USD cents, when there is a discount.
    let initialCents: Int?
    let discountPercent: Int
    let isFree: Bool
    var hasDiscount: Bool { discountPercent > 0 }
}

/// One styled stretch of the About text. Paragraph breaks are "\n" in `text`.
struct AboutRun: Sendable, Equatable {
    enum Style: Sendable, Equatable { case body, bold, italic, heading }
    let text: String
    let style: Style
}

struct TrendingGame: Sendable, Equatable {
    let appID: Int
    let name: String
    let artURL: String?
    let price: StorePrice?
    /// Chart position for Most Played; nil for the other lists.
    let rank: Int?
}

/// The Trending lists, in picker order.
enum TrendingList: String, CaseIterable, Sendable {
    case topSellers = "Top Sellers"
    case mostPlayed = "Most Played"
    case newReleases = "New Releases"
    case specials = "Specials"
}

struct TrendingSection: Sendable, Equatable {
    let list: TrendingList
    var title: String { list.rawValue }
    /// The games shown so far; Load More appends to them.
    var games: [TrendingGame]
    var hasMore: Bool
}

struct TrendingPage: Sendable, Equatable {
    let games: [TrendingGame]
    let hasMore: Bool
}

/// One row of store search results (structured storesearch JSON or the search page HTML).
struct StoreSearchResult: Identifiable, Equatable, Sendable {
    let appID: Int
    let name: String
    let artURL: String?
    let price: StorePrice?
    let metascore: Int?
    var id: Int { appID }
}

enum StoreError: LocalizedError {
    case noStorePage
    case unavailable
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .noStorePage: "The Steam store has no page for this app."
        case .unavailable: "The Steam store didn’t respond."
        case .http(let code): "The Steam store returned HTTP \(code)."
        }
    }
}

enum StoreParsing {
    private static let maxScreenshots = 30

    static func appDetails(_ data: Data, appID: Int) -> StoreAppDetails? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = root[String(appID)] as? [String: Any],
              entry["success"] as? Bool == true,
              let app = entry["data"] as? [String: Any] else { return nil }

        let name = (app["name"] as? String).map(plainText) ?? ""
        let header = (app["header_image"] as? String).flatMap { SteamStoreClient.isAllowed($0) ? $0 : nil }
        let release = app["release_date"] as? [String: Any]
        let releaseDate = (release?["date"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let genres = (app["genres"] as? [[String: Any]] ?? []).compactMap { $0["description"] as? String }
        let screenshots = (app["screenshots"] as? [[String: Any]] ?? [])
            .compactMap { shot -> StoreScreenshot? in
                guard let thumb = shot["path_thumbnail"] as? String,
                      SteamStoreClient.isAllowed(thumb) else { return nil }
                let full = (shot["path_full"] as? String).flatMap { SteamStoreClient.isAllowed($0) ? $0 : nil }
                return StoreScreenshot(thumbnail: thumb, full: full ?? thumb)
            }
            .prefix(maxScreenshots)

        var price: StorePrice?
        if app["is_free"] as? Bool == true {
            price = StorePrice(finalCents: 0, initialCents: nil, discountPercent: 0, isFree: true)
        } else if let overview = app["price_overview"] as? [String: Any] {
            let final = (overview["final"] as? Int)
                ?? cents(fromFormatted: overview["final_formatted"] as? String)
            if let final {
                let discount = max(0, overview["discount_percent"] as? Int ?? 0)
                let initial = (overview["initial"] as? Int)
                    ?? cents(fromFormatted: overview["initial_formatted"] as? String)
                let initialCents = initial.flatMap { $0 > final ? $0 : nil }
                price = StorePrice(finalCents: max(0, final), initialCents: initialCents,
                                   discountPercent: discount, isFree: false)
            }
        }
        let metacritic = (app["metacritic"] as? [String: Any])?["score"] as? Int

        return StoreAppDetails(
            appID: appID,
            name: name,
            shortDescription: plainText(app["short_description"] as? String ?? ""),
            about: aboutRuns(app["about_the_game"] as? String ?? ""),
            headerURL: header,
            developers: app["developers"] as? [String] ?? [],
            publishers: app["publishers"] as? [String] ?? [],
            releaseDate: releaseDate,
            comingSoon: release?["coming_soon"] as? Bool ?? false,
            genres: genres,
            screenshots: Array(screenshots),
            price: price,
            metacritic: metacritic,
            drm: externalDRM(drmNotice: app["drm_notice"] as? String,
                             externalAccountNotice: app["ext_user_account_notice"] as? String))
    }

    // MARK: Third-party DRM

    /// The DRM-only appdetails response (`filters=basic,drm_notice,ext_user_account_notice`).
    static func drmOnly(_ data: Data, appID: Int) -> StoreDRMLookupResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = root[String(appID)] as? [String: Any],
              entry["success"] as? Bool == true,
              let app = entry["data"] as? [String: Any] else { return .unavailable }
        return .found(externalDRM(drmNotice: app["drm_notice"] as? String,
                                  externalAccountNotice: app["ext_user_account_notice"] as? String))
    }

    /// Nil when neither notice has any text.
    static func externalDRM(drmNotice: String?, externalAccountNotice: String?) -> ExternalDRM? {
        let drmText = drmNotice.flatMap(cleanNotice)
        let accountText = externalAccountNotice.flatMap(cleanNotice)
        guard drmText != nil || accountText != nil else { return nil }

        let denuvo = [drmText, accountText].contains { $0?.range(of: "denuvo", options: .caseInsensitive) != nil }
        var others: [String] = []
        if let drmText {
            for (label, pattern) in drmLabels
            where drmText.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
                && !others.contains(label) {
                others.append(label)
            }
        }
        return ExternalDRM(hasDenuvo: denuvo, otherDRM: others,
                           externalAccount: accountText.flatMap(accountName),
                           rawDRMNotice: drmText, rawExternalAccountNotice: accountText)
    }

    /// Ordered so the badge prefers the more specific launcher names.
    private static let drmLabels: [(String, String)] = [
        ("EA app", "\\b(ea\\s+app|ea\\s+on-?line|origin)\\b"),
        ("Ubisoft Connect", "\\b(ubisoft|uplay)\\b"),
        ("The Enigma Protector", "\\benigma\\b"),
        ("SecuROM", "\\bsecurom\\b"),
        ("StarForce", "\\bstar\\s?force\\b"),
        ("Tages", "\\btages\\b"),
        ("SolidShield", "\\bsolid\\s?shield\\b"),
        ("Arxan", "\\barxan\\b"),
        ("VMProtect", "\\bvm\\s?protect\\b"),
        ("BattlEye", "\\bbattl?eye\\b"),
        ("Easy Anti-Cheat", "\\beasy\\s?anti-?cheat\\b"),
    ]

    /// Plain text of a store notice: `<br>` becomes " · ", tags and entities are
    /// stripped and whitespace collapsed. Nil when nothing is left.
    static func cleanNotice(_ html: String) -> String? {
        let marker = "\u{1F}"
        let split = html.replacingOccurrences(of: "<br\\s*/?>", with: marker,
                                              options: [.regularExpression, .caseInsensitive])
        let segments = split.components(separatedBy: marker).compactMap { segment -> String? in
            let text = plainText(segment)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        return segments.isEmpty ? nil : segments.joined(separator: " · ")
    }

    /// "Ubisoft Connect account (Supports Linking to Steam Account)" → "Ubisoft Connect account".
    static func accountName(_ notice: String) -> String? {
        let name = notice
            .replacingOccurrences(of: "\\([^)]*\\)", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:-–—·")))
        return name.isEmpty ? nil : name
    }

    // MARK: Featured lists

    /// top_sellers, new_releases and specials from featuredcategories, keyed by their JSON names.
    static func featuredSections(_ data: Data) -> [String: [TrendingGame]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: [TrendingGame]] = [:]
        for key in ["top_sellers", "new_releases", "specials"] {
            guard let section = root[key] as? [String: Any],
                  let items = section["items"] as? [[String: Any]] else { continue }
            var seen = Set<Int>()
            var games: [TrendingGame] = []
            for item in items {
                // Type 0 is an app; others are packages and bundles.
                guard let id = item["id"] as? Int, (item["type"] as? Int ?? 0) == 0,
                      let rawName = item["name"] as? String else { continue }
                let name = plainText(rawName)
                guard !name.isEmpty, seen.insert(id).inserted else { continue }
                let art = (item["header_image"] as? String).flatMap { SteamStoreClient.isAllowed($0) ? $0 : nil }
                games.append(TrendingGame(appID: id, name: name, artURL: art,
                                          price: featuredPrice(item), rank: nil))
            }
            out[key] = games
        }
        return out
    }

    /// featuredcategories prices are already numeric USD cents.
    private static func featuredPrice(_ item: [String: Any]) -> StorePrice? {
        guard let final = item["final_price"] as? Int else { return nil }
        let finalCents = max(0, final)
        let original = item["original_price"] as? Int
        let initialCents = original.flatMap { $0 > finalCents ? $0 : nil }
        let discount = max(0, item["discount_percent"] as? Int ?? 0)
        return StorePrice(finalCents: finalCents, initialCents: initialCents,
                          discountPercent: discount, isFree: finalCents == 0)
    }

    struct Rank: Sendable, Equatable { let rank: Int; let appID: Int }

    static func mostPlayedRanks(_ data: Data) -> [Rank] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any],
              let ranks = response["ranks"] as? [[String: Any]] else { return [] }
        return ranks.compactMap { entry in
            guard let rank = entry["rank"] as? Int, let id = entry["appid"] as? Int else { return nil }
            return Rank(rank: rank, appID: id)
        }.sorted { $0.rank < $1.rank }
    }

    // MARK: Store search

    /// Parses a formatted price such as "$4.99" or "CDN$ 4.99" into cents.
    /// Only used as a fallback when the numeric field is absent; nil when no amount is present.
    static func cents(fromFormatted text: String?) -> Int? {
        guard let text else { return nil }
        let digits = text.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, let value = Int(digits) else { return nil }
        return value
    }

    /// Rows from store.steampowered.com/search/results/?infinite=1. Bundles and
    /// packages (no single app ID) are skipped. `total` is the server's total_count.
    /// Prices come from the row's numeric `data-price-final` / `data-discount` USD cents.
    static func searchResults(_ data: Data) -> (rows: [StoreSearchResult], total: Int)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let html = root["results_html"] as? String else { return nil }
        let total = root["total_count"] as? Int ?? 0
        var rows: [StoreSearchResult] = []
        var seen = Set<Int>()
        for chunk in html.components(separatedBy: "<a href=").dropFirst() {
            guard let idMatch = chunk.firstMatch(of: /data-ds-appid="(\d+)"/),
                  let appID = Int(idMatch.1),
                  let titleMatch = chunk.firstMatch(of: /<span class="title">([^<]*)<\/span>/) else { continue }
            let name = plainText(String(titleMatch.1))
            guard !name.isEmpty, seen.insert(appID).inserted else { continue }
            let price = searchPrice(chunk)
            rows.append(StoreSearchResult(appID: appID, name: name, artURL: nil,
                                          price: price, metascore: nil))
        }
        return (rows, total)
    }

    /// Numeric price of one search-page row. Free rows are recognised either by
    /// `data-price-final="0"` or by the displayed "Free" price text.
    private static func searchPrice(_ chunk: String) -> StorePrice? {
        let discount = max(0, chunk.firstMatch(of: /data-discount="(\d+)"/).flatMap { Int($0.1) } ?? 0)
        let finalCents = chunk.firstMatch(of: /data-price-final="(\d+)"/).flatMap { Int($0.1) }
        let finalText = chunk.firstMatch(of: /discount_final_price[^>]*>([^<]*)</)
            .map { plainText(String($0.1)) }

        if let finalText, finalText.range(of: "free", options: .caseInsensitive) != nil {
            return StorePrice(finalCents: 0, initialCents: nil,
                              discountPercent: discount, isFree: true)
        }
        guard let finalCents else { return nil }
        let finalValue = max(0, finalCents)
        let originalText = chunk.firstMatch(of: /discount_original_price[^>]*>([^<]*)</)
            .map { plainText(String($0.1)) }
        let originalCents = cents(fromFormatted: originalText)
        let initialCents = originalCents.flatMap { $0 > finalValue ? $0 : nil }
        return StorePrice(finalCents: finalValue, initialCents: initialCents,
                          discountPercent: discount, isFree: finalValue == 0)
    }

    /// Items from store.steampowered.com/api/storesearch/?term=…&l=english&cc=US.
    /// Prices are numeric USD cents; a null `price` stays nil. Nil when the body
    /// isn't a storesearch response.
    static func storesearch(_ data: Data) -> [StoreSearchResult]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return nil }
        var out: [StoreSearchResult] = []
        var seen = Set<Int>()
        for item in items {
            guard let appID = integer(item["id"]), appID > 0,
                  let rawName = item["name"] as? String else { continue }
            let name = plainText(rawName)
            guard !name.isEmpty, seen.insert(appID).inserted else { continue }
            let art = (item["tiny_image"] as? String)
                .flatMap { SteamStoreClient.isAllowed($0) ? $0 : nil }

            var price: StorePrice?
            if let overview = item["price"] as? [String: Any], let final = integer(overview["final"]) {
                let finalCents = max(0, final)
                let discount = max(0, integer(overview["discount_percent"]) ?? 0)
                let initial = integer(overview["initial"])
                let initialCents = initial.flatMap { $0 > finalCents ? $0 : nil }
                price = StorePrice(finalCents: finalCents, initialCents: initialCents,
                                   discountPercent: discount, isFree: finalCents == 0)
            }
            let metascore = integer(item["metascore"]).flatMap { $0 > 0 ? $0 : nil }
            out.append(StoreSearchResult(appID: appID, name: name, artURL: art,
                                         price: price, metascore: metascore))
        }
        return out
    }

    /// JSON integers sometimes arrive as numbers and sometimes as strings.
    private static func integer(_ value: Any?) -> Int? {
        switch value {
        case let int as Int: return int
        case let number as NSNumber: return number.intValue
        case let string as String: return Int(string)
        default: return nil
        }
    }

    // MARK: Tags

    /// Tag IDs per app from IStoreBrowseService/GetItems with include_tag_count,
    /// most-voted first.
    static func tagIDs(_ data: Data) -> [Int: [Int]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any],
              let items = response["store_items"] as? [[String: Any]] else { return [:] }
        var out: [Int: [Int]] = [:]
        for item in items {
            guard let appID = item["appid"] as? Int else { continue }
            if let tags = item["tags"] as? [[String: Any]] {
                let ranked = tags.compactMap { tag -> (Int, Int)? in
                    guard let id = tag["tagid"] as? Int else { return nil }
                    return (id, tag["weight"] as? Int ?? 0)
                }
                out[appID] = ranked.sorted { $0.1 > $1.1 }.map(\.0)
            } else {
                out[appID] = item["tagids"] as? [Int] ?? []
            }
        }
        return out
    }

    /// Tag ID → name, from IStoreService/GetTagList.
    static func tagNames(_ data: Data) -> [Int: String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any],
              let tags = response["tags"] as? [[String: Any]] else { return [:] }
        var out: [Int: String] = [:]
        for tag in tags {
            if let id = tag["tagid"] as? Int, let name = tag["name"] as? String, !name.isEmpty {
                out[id] = name
            }
        }
        return out
    }

    // MARK: About text

    /// Turns about_the_game HTML into styled runs: headings and bold/italic kept,
    /// paragraphs and list items as line breaks, images, video and scripts dropped.
    static func aboutRuns(_ html: String) -> [AboutRun] {
        guard !html.isEmpty else { return [] }
        var runs: [AboutRun] = []
        var bold = 0, italic = 0, heading = 0, skip = 0
        let skipped: Set<String> = ["script", "style", "video", "audio", "iframe", "noscript", "object", "svg"]

        func append(_ text: String, _ style: AboutRun.Style) {
            guard !text.isEmpty else { return }
            if let last = runs.last, last.style == style {
                runs[runs.count - 1] = AboutRun(text: last.text + text, style: style)
            } else {
                runs.append(AboutRun(text: text, style: style))
            }
        }
        func currentStyle() -> AboutRun.Style {
            heading > 0 ? .heading : bold > 0 ? .bold : italic > 0 ? .italic : .body
        }
        // A break only counts after some text, and never stacks past a blank line.
        func lineBreak(_ count: Int) {
            guard let last = runs.last else { return }
            let trailing = last.text.reversed().prefix { $0 == "\n" || $0 == " " }.filter { $0 == "\n" }.count
            if trailing < count { append(String(repeating: "\n", count: count - trailing), .body) }
        }

        func appendText(_ raw: Substring) {
            var text = decodeEntities(String(raw))
            text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            // No leading space at the start of a line.
            if runs.last.map({ $0.text.hasSuffix("\n") || $0.text.hasSuffix(" ") }) ?? true {
                text = String(text.drop { $0 == " " })
            }
            append(text, currentStyle())
        }

        var rest = Substring(html)
        while !rest.isEmpty {
            guard let open = rest.firstIndex(of: "<") else {
                if skip == 0 { appendText(rest) }
                break
            }
            if skip == 0, open > rest.startIndex { appendText(rest[..<open]) }
            guard let close = rest[open...].firstIndex(of: ">") else { break }
            let tag = rest[rest.index(after: open)..<close]
            rest = rest[rest.index(after: close)...]

            let closing = tag.hasPrefix("/")
            let name = tag.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }.lowercased()
            if skipped.contains(name) {
                if closing { skip = max(0, skip - 1) } else if !tag.hasSuffix("/") { skip += 1 }
                continue
            }
            guard skip == 0 else { continue }
            switch name {
            case "br": lineBreak(runs.last?.text.hasSuffix("\n") == true ? 2 : 1)
            case "p", "div", "blockquote": lineBreak(2)
            case "h1", "h2", "h3", "h4", "h5", "h6":
                // A blank line before a heading, a single break after it.
                lineBreak(closing ? 1 : 2)
                heading += closing ? -1 : 1
                heading = max(0, heading)
            case "strong", "b": bold = max(0, bold + (closing ? -1 : 1))
            case "em", "i", "u": italic = max(0, italic + (closing ? -1 : 1))
            case "ul", "ol": lineBreak(closing ? 2 : 1)
            case "li": if !closing { lineBreak(1); append("•  ", .body) }
            default: break
            }
        }

        // Trim trailing whitespace and empty runs.
        while let last = runs.last {
            let trimmed = String(last.text.reversed().drop { $0 == "\n" || $0 == " " }.reversed())
            if trimmed.isEmpty { runs.removeLast() } else {
                runs[runs.count - 1] = AboutRun(text: trimmed, style: last.style)
                break
            }
        }
        return runs
    }

    /// Store text can hold HTML entities and the odd tag; show it as plain text.
    static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<br\\s*/?>", with: " ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeEntities(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ input: String) -> String {
        var text = input
        let named = ["&quot;": "\"", "&apos;": "'", "&#39;": "'", "&lt;": "<", "&gt;": ">",
                     "&nbsp;": " ", "&reg;": "®", "&trade;": "™", "&copy;": "©"]
        for (entity, value) in named { text = text.replacingOccurrences(of: entity, with: value) }
        // Numeric entities, then &amp; last so "&amp;quot;" stays literal.
        if text.contains("&#") {
            var out = ""
            var rest = Substring(text)
            while let start = rest.range(of: "&#") {
                out += rest[..<start.lowerBound]
                let after = rest[start.upperBound...]
                if let end = after.firstIndex(of: ";"), after.distance(from: after.startIndex, to: end) <= 8 {
                    let body = after[..<end]
                    let scalar = body.hasPrefix("x") || body.hasPrefix("X")
                        ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
                    if let scalar, let char = Unicode.Scalar(scalar) {
                        out.unicodeScalars.append(char)
                        rest = after[after.index(after: end)...]
                        continue
                    }
                }
                out += "&#"
                rest = after
            }
            text = out + rest
        }
        return text.replacingOccurrences(of: "&amp;", with: "&")
    }
}

// MARK: - Client

/// Store page details, tags, search and Trending lists, fetched directly from
/// Steam's public store endpoints. Name/header resolution and image loading stay
/// in the existing `SteamStoreClient`.
actor SteamStorefrontClient {
    static let shared = SteamStorefrontClient()

    private static let detailsTTL: TimeInterval = 30 * 60
    private static let trendingTTL: TimeInterval = 5 * 60
    private static let tagNamesTTL: TimeInterval = 7 * 24 * 60 * 60

    private var detailsCache: [Int: (details: StoreAppDetails, fetchedAt: Date)] = [:]
    private var drmCache: [Int: (drm: ExternalDRM?, fetchedAt: Date)] = [:]
    private var inFlightDRM: [Int: Task<ExternalDRM?, Never>] = [:]

    private let session: URLSession
    private let artworkDir: URL

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.requestCachePolicy = .useProtocolCachePolicy
        cfg.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 32 << 20, directory: nil)
        cfg.timeoutIntervalForRequest = 15
        session = URLSession(configuration: cfg)

        artworkDir = Paths.configDir.appendingPathComponent("artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: artworkDir, withIntermediateDirectories: true)
    }

    // MARK: - Store page details

    /// The store page summary for one app, from store.steampowered.com/api/appdetails.
    /// Cached for half an hour. Throws when the store has no page for the app.
    func details(appID: Int) async throws -> StoreAppDetails {
        if let hit = detailsCache[appID], Date().timeIntervalSince(hit.fetchedAt) < Self.detailsTTL {
            return hit.details
        }
        var comps = URLComponents(string: "https://store.steampowered.com/api/appdetails")!
        comps.queryItems = [URLQueryItem(name: "appids", value: String(appID)),
                            URLQueryItem(name: "cc", value: "US"),
                            URLQueryItem(name: "l", value: "english")]
        let data = try await fetchJSON(comps.url!)
        guard let details = StoreParsing.appDetails(data, appID: appID) else {
            throw StoreError.noStorePage
        }
        let now = Date()
        detailsCache[appID] = (details, now)
        drmCache[appID] = (details.drm, now)
        return details
    }

    /// The third-party DRM already fetched for `appID` and still fresh, else nil.
    /// Nil also means "none declared"; use `drm(appID:)` to look it up.
    func cachedDRM(appID: Int) -> ExternalDRM? {
        let now = Date()
        if let hit = detailsCache[appID], now.timeIntervalSince(hit.fetchedAt) < Self.detailsTTL {
            return hit.details.drm
        }
        if let hit = drmCache[appID], now.timeIntervalSince(hit.fetchedAt) < Self.detailsTTL {
            return hit.drm
        }
        return nil
    }

    /// The app's declared third-party DRM, from an appdetails request filtered to
    /// basic and DRM fields. Only a successful lookup is cached, so a failure is
    /// retried next time. Concurrent lookups for the same app ID share one request.
    func drm(appID: Int) async -> ExternalDRM? {
        let now = Date()
        if let hit = detailsCache[appID], now.timeIntervalSince(hit.fetchedAt) < Self.detailsTTL {
            return hit.details.drm
        }
        if let hit = drmCache[appID], now.timeIntervalSince(hit.fetchedAt) < Self.detailsTTL {
            return hit.drm
        }
        if let existing = inFlightDRM[appID] {
            return await existing.value
        }
        let task = Task<ExternalDRM?, Never> { [self] in
            var comps = URLComponents(string: "https://store.steampowered.com/api/appdetails")!
            comps.queryItems = [URLQueryItem(name: "appids", value: String(appID)),
                                URLQueryItem(name: "cc", value: "US"),
                                URLQueryItem(name: "l", value: "english"),
                                URLQueryItem(name: "filters", value: "basic,drm_notice,ext_user_account_notice")]
            guard let data = try? await self.fetchJSON(comps.url!),
                  case .found(let drm) = StoreParsing.drmOnly(data, appID: appID) else { return nil }
            self.storeDRMCache(appID: appID, drm: drm)
            return drm
        }
        inFlightDRM[appID] = task
        let result = await task.value
        inFlightDRM[appID] = nil
        return result
    }

    private func storeDRMCache(appID: Int, drm: ExternalDRM?) {
        drmCache[appID] = (drm, Date())
    }

    // MARK: - Tags

    private struct TagNamesRecord: Codable { let names: [Int: String]; let fetchedAt: Date }
    private var tagNames: [Int: String] = [:]
    private var tagNamesFetchedAt: Date?
    private var tagNamesTask: Task<[Int: String], Never>?
    private var tagsCache: [Int: (tags: [String], fetchedAt: Date)] = [:]

    /// The app's most-voted Steam user tags, top `limit` first. Tag IDs come from
    /// IStoreBrowseService/GetItems (include_tag_count); their names from
    /// IStoreService/GetTagList, cached on disk for a week.
    func tags(appID: Int, limit: Int = 10) async throws -> [String] {
        if let hit = tagsCache[appID], Date().timeIntervalSince(hit.fetchedAt) < Self.detailsTTL {
            return hit.tags
        }
        let payload: [String: Any] = [
            "ids": [["appid": appID]],
            "context": ["language": "english", "country_code": "US"],
            "data_request": ["include_tag_count": limit],
        ]
        let json = try JSONSerialization.data(withJSONObject: payload)
        var comps = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1")!
        comps.queryItems = [URLQueryItem(name: "input_json", value: String(decoding: json, as: UTF8.self))]
        async let idsData = fetchJSON(comps.url!)
        async let names = tagNameList()
        let ids = StoreParsing.tagIDs(try await idsData)[appID] ?? []
        let lookup = await names
        try Task.checkCancellation()
        let tags = Array(ids.compactMap { lookup[$0] }.prefix(limit))
        // An empty name list (GetTagList failed) isn't cached, so the next look retries.
        if !lookup.isEmpty { tagsCache[appID] = (tags, Date()) }
        return tags
    }

    private func tagNameList() async -> [Int: String] {
        let fresh = { (date: Date?) in date.map { Date().timeIntervalSince($0) < Self.tagNamesTTL } ?? false }
        if !tagNames.isEmpty, fresh(tagNamesFetchedAt) { return tagNames }
        let file = artworkDir.appendingPathComponent("tag-names.json")
        if tagNames.isEmpty, let data = try? Data(contentsOf: file),
           let record = try? JSONDecoder().decode(TagNamesRecord.self, from: data) {
            tagNames = record.names
            tagNamesFetchedAt = record.fetchedAt
            if fresh(record.fetchedAt) { return tagNames }
        }
        if let running = tagNamesTask { return await running.value }
        let url = URL(string: "https://api.steampowered.com/IStoreService/GetTagList/v1/?language=english")!
        let task = Task<[Int: String], Never> { [session] in
            guard let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return [:] }
            return StoreParsing.tagNames(data)
        }
        tagNamesTask = task
        let fetched = await task.value
        tagNamesTask = nil
        guard !fetched.isEmpty else { return tagNames }  // keep a stale list over none
        tagNames = fetched
        tagNamesFetchedAt = Date()
        if let data = try? JSONEncoder().encode(TagNamesRecord(names: fetched, fetchedAt: Date())) {
            Self.writeAtomically(data, to: file)
        }
        return fetched
    }

    // MARK: - Search

    /// Store search rows for `query`. Uses the structured storesearch endpoint and
    /// upgrades art to resolved header images. A numeric query is also treated as
    /// an app ID and prepended when the store search doesn't return it.
    func search(_ query: String) async throws -> [StoreSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let isNumeric = trimmed.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
        let directID: Int? = isNumeric ? Int(trimmed).flatMap { $0 > 0 ? $0 : nil } : nil

        var results: [StoreSearchResult] = []
        var seen = Set<Int>()
        var searchError: Error?

        // Fill the initial grid with up to 150 results. The list endpoint is
        // paged in 25-row chunks (Steam's offset contract), then art is upgraded
        // in one metadata batch. Falls back to the small storesearch endpoint.
        for start in stride(from: 0, to: Self.trendingPageSize, by: Self.searchPageSize) {
            guard let url = Self.searchListURL(term: trimmed, start: start, count: Self.searchPageSize) else { break }
            do {
                let data = try await fetchJSON(url)
                try Task.checkCancellation()
                guard let page = StoreParsing.searchResults(data), !page.rows.isEmpty else { break }
                for row in page.rows {
                    if seen.insert(row.appID).inserted { results.append(row) }
                }
                if results.count >= Self.trendingPageSize { break }
                if page.total > 0, start + Self.searchPageSize >= page.total { break }
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                if start == 0 { searchError = error }
                break
            }
        }
        if results.isEmpty, let url = Self.searchURL(term: trimmed) {
            do {
                let data = try await fetchJSON(url)
                try Task.checkCancellation()
                for row in StoreParsing.storesearch(data) ?? [] {
                    if seen.insert(row.appID).inserted { results.append(row) }
                }
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                searchError = error
            }
        }

        if let directID, !seen.contains(directID) {
            let infos = await SteamStoreClient.shared.resolve(appIDs: [directID])
            let info = infos[directID]
            let fetched = try? await details(appID: directID)
            let name = [fetched?.name, info?.name]
                .compactMap { $0 }
                .first { !$0.isEmpty }
            if let name {
                results.insert(StoreSearchResult(
                    appID: directID,
                    name: name,
                    artURL: fetched?.headerURL ?? info?.headerURL,
                    price: fetched?.price,
                    metascore: fetched?.metacritic), at: 0)
                seen.insert(directID)
            }
        }

        let ids = results.map(\.appID)
        if !ids.isEmpty {
            let infos = await SteamStoreClient.shared.resolve(appIDs: ids)
            results = results.map { row in
                guard let header = infos[row.appID]?.headerURL, !header.isEmpty else { return row }
                return StoreSearchResult(appID: row.appID, name: row.name, artURL: header,
                                         price: row.price, metascore: row.metascore)
            }
        }

        if results.isEmpty, let searchError { throw searchError }
        return results
    }

    private static func searchURL(term: String) -> URL? {
        var comps = URLComponents(string: "https://store.steampowered.com/api/storesearch/")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "l", value: "english"),
            URLQueryItem(name: "cc", value: "US"),
        ]
        return comps?.url
    }

    /// Store search's list endpoint supports a larger, offset-addressable result
    /// page than the 25-row `storesearch` JSON. Used to fill the initial 150
    /// cards when the user searches, while keeping `storesearch` as the fallback.
    private static func searchListURL(term: String, start: Int, count: Int) -> URL? {
        var comps = URLComponents(string: "https://store.steampowered.com/search/results/")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "start", value: String(start)),
            URLQueryItem(name: "count", value: String(count)),
            URLQueryItem(name: "infinite", value: "1"),
            URLQueryItem(name: "cc", value: "US"),
            URLQueryItem(name: "l", value: "english"),
        ]
        return comps.url
    }

    // MARK: - Trending

    /// The first Load starts with a useful catalog (6 × 25 server rows), then
    /// Load More appends another 150 instead of making the user click after 12.
    static let trendingPageSize = 150
    /// Store search returns 25 rows a page, and `start` must be a multiple of 25.
    static let searchPageSize = 25
    static let trendingMaxGames = 600

    // One list's games fetched so far. Load More reads further into it, and
    // tops it up from the server when it runs short.
    private struct Feed {
        var games: [TrendingGame] = []
        var seen = Set<Int>()
        /// Search lists: the next server offset. Most Played: the next rank index.
        /// Nil when the list is exhausted.
        var cursor: Int? = 0
    }
    private var feeds: [TrendingList: Feed] = [:]
    private var feedsFetchedAt: Date?
    // A refresh bumps this; a top-up started before it drops its result.
    private var feedGeneration = 0
    private var featuredTask: Task<[String: [TrendingGame]]?, Never>?
    private var ranksTask: Task<[StoreParsing.Rank], Never>?

    /// The first page of Top Sellers, Most Played, New Releases and Specials.
    /// Lists are kept five minutes; `refresh` drops them. Throws only when every list failed.
    func trending(refresh: Bool = false) async throws -> [TrendingSection] {
        let stale = feedsFetchedAt.map { Date().timeIntervalSince($0) >= Self.trendingTTL } ?? true
        if refresh || stale { resetFeeds() }
        let size = Self.trendingPageSize
        async let topSellers = try? page(.topSellers, from: 0, count: size)
        async let mostPlayed = try? page(.mostPlayed, from: 0, count: size)
        async let newReleases = try? page(.newReleases, from: 0, count: size)
        async let specials = try? page(.specials, from: 0, count: size)
        let pages: [(TrendingList, TrendingPage?)] = [
            (.topSellers, await topSellers), (.mostPlayed, await mostPlayed),
            (.newReleases, await newReleases), (.specials, await specials),
        ]
        try Task.checkCancellation()
        let sections = pages.compactMap { list, page -> TrendingSection? in
            guard let page, !page.games.isEmpty else { return nil }
            return TrendingSection(list: list, games: page.games, hasMore: page.hasMore)
        }
        guard !sections.isEmpty else {
            resetFeeds()
            throw StoreError.unavailable
        }
        return sections
    }

    /// The next page of `list` after the `shown` games already on screen.
    func trendingMore(_ list: TrendingList, after shown: Int) async throws -> TrendingPage {
        try await page(list, from: shown, count: Self.trendingPageSize)
    }

    private func resetFeeds() {
        feeds = [:]
        feedsFetchedAt = Date()
        feedGeneration += 1
        featuredTask = nil
        ranksTask = nil
    }

    /// Pure slice used by `page` and by tests; keeps a 150-game initial page
    /// and subsequent increments identical at the model boundary.
    static func slice(_ games: [TrendingGame], from start: Int, count: Int,
                      hasMoreCursor: Bool) -> TrendingPage {
        let end = min(games.count, start + count)
        let slice = start < end ? Array(games[start..<end]) : []
        return TrendingPage(games: slice, hasMore: end < games.count || hasMoreCursor)
    }

    private func page(_ list: TrendingList, from start: Int, count: Int) async throws -> TrendingPage {
        let generation = feedGeneration
        // Bounded so a list of duplicates can't loop forever; 150 rows is six
        // search pages, with headroom for duplicate rows in server responses.
        for _ in 0..<20 {
            let feed = feeds[list] ?? Feed()
            if feed.games.count >= start + count || feed.cursor == nil { break }
            try await topUp(list, generation: generation)
        }
        try Task.checkCancellation()
        guard generation == feedGeneration else { throw CancellationError() }
        let feed = feeds[list] ?? Feed()
        return Self.slice(feed.games, from: start, count: count,
                          hasMoreCursor: feed.cursor != nil)
    }

    // Adds the next server page (or rank chunk) to the list's feed.
    private func topUp(_ list: TrendingList, generation: Int) async throws {
        let cursor = feeds[list]?.cursor ?? 0
        var found: [TrendingGame] = []
        var next: Int?
        switch list {
        case .newReleases, .topSellers, .specials:
            let filter: String
            switch list {
            case .topSellers: filter = "topsellers"
            case .newReleases: filter = "comingsoon"
            case .specials: filter = "specials"
            case .mostPlayed: filter = ""
            }
            var comps = URLComponents(string: "https://store.steampowered.com/search/results/")!
            comps.queryItems = [
                URLQueryItem(name: "query", value: ""),
                URLQueryItem(name: "filter", value: filter),
                URLQueryItem(name: "start", value: String(cursor)),
                URLQueryItem(name: "count", value: String(Self.searchPageSize)),
                URLQueryItem(name: "infinite", value: "1"),
                URLQueryItem(name: "cc", value: "US"),
                URLQueryItem(name: "l", value: "english"),
            ]
            if list == .specials {
                comps.queryItems?.append(URLQueryItem(name: "specials", value: "1"))
            }
            if let data = try? await fetchJSON(comps.url!),
               let result = StoreParsing.searchResults(data), !result.rows.isEmpty {
                let infos = await SteamStoreClient.shared.resolve(appIDs: result.rows.map(\.appID))
                found = result.rows.map { row in
                    TrendingGame(appID: row.appID, name: row.name,
                                 artURL: infos[row.appID]?.headerURL ?? row.artURL,
                                 price: row.price, rank: nil)
                }
                let advanced = cursor + Self.searchPageSize
                next = advanced < min(result.total, Self.trendingMaxGames) ? advanced : nil
            } else if cursor == 0 {
                // Search unavailable: fall back to the short featured list.
                guard let featured = await featured() else { throw StoreError.unavailable }
                let key = list == .topSellers ? "top_sellers"
                    : list == .newReleases ? "new_releases" : "specials"
                found = featured[key] ?? []
            } else {
                throw StoreError.unavailable
            }
        case .mostPlayed:
            let ranks = await mostPlayedRanks()
            guard !ranks.isEmpty else { throw StoreError.unavailable }
            let chunk = Array(ranks.dropFirst(cursor).prefix(Self.searchPageSize))
            // Most Played only lists app IDs; names and art come from GetItems.
            let infos = await SteamStoreClient.shared.resolve(appIDs: chunk.map(\.appID))
            found = chunk.compactMap { rank in
                guard let info = infos[rank.appID], !info.name.isEmpty else { return nil }
                return TrendingGame(appID: rank.appID, name: info.name, artURL: info.headerURL,
                                    price: nil, rank: rank.rank)
            }
            let advanced = cursor + chunk.count
            next = advanced < ranks.count && !chunk.isEmpty ? advanced : nil
        }
        try Task.checkCancellation()
        guard generation == feedGeneration else { throw CancellationError() }
        // Re-read: another top-up may have run while this one waited.
        var feed = feeds[list] ?? Feed()
        guard (feed.cursor ?? -1) == cursor else { return }
        for game in found where feed.seen.insert(game.appID).inserted {
            feed.games.append(game)
        }
        feed.cursor = next
        feeds[list] = feed
    }

    private func featured() async -> [String: [TrendingGame]]? {
        if let running = featuredTask { return await running.value }
        var comps = URLComponents(string: "https://store.steampowered.com/api/featuredcategories")!
        comps.queryItems = [URLQueryItem(name: "cc", value: "US"), URLQueryItem(name: "l", value: "english")]
        let url = comps.url!
        let task = Task<[String: [TrendingGame]]?, Never> { [weak self] in
            guard let self, let data = try? await self.fetchJSON(url) else { return nil }
            return StoreParsing.featuredSections(data)
        }
        featuredTask = task
        let result = await task.value
        if result == nil, featuredTask == task { featuredTask = nil }  // retry next time
        return result
    }

    private func mostPlayedRanks() async -> [StoreParsing.Rank] {
        if let running = ranksTask { return await running.value }
        let url = URL(string: "https://api.steampowered.com/ISteamChartsService/GetMostPlayedGames/v1/")!
        let task = Task<[StoreParsing.Rank], Never> { [weak self] in
            guard let self, let data = try? await self.fetchJSON(url) else { return [] }
            return StoreParsing.mostPlayedRanks(data)
        }
        ranksTask = task
        let ranks = await task.value
        if ranks.isEmpty, ranksTask == task { ranksTask = nil }
        return ranks
    }

    private func fetchJSON(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw StoreError.unavailable }
        guard http.statusCode == 200 else { throw StoreError.http(http.statusCode) }
        return data
    }

    // MARK: - Helpers

    private static func writeAtomically(_ data: Data, to url: URL) {
        try? data.write(to: url, options: .atomic)
    }
}
