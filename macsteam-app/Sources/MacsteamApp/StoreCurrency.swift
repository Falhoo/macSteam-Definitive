// Store currency selection, USD exchange rates and price formatting for the
// Steam Store page.
//
// Steam's Store API only reports prices in USD. macSteam converts them to the
// currency picked in Settings, using the daily USD-base rates published by
// open.er-api.com (ExchangeRate-API's free open endpoint, no key required).
import Combine
import Foundation

// MARK: - StoreCurrency

enum StoreCurrency: String, CaseIterable, Identifiable, Sendable {
    case usd = "USD"
    case eur = "EUR"
    case gbp = "GBP"
    case cad = "CAD"
    case aud = "AUD"
    case nzd = "NZD"
    case jpy = "JPY"
    case cny = "CNY"
    case hkd = "HKD"
    case twd = "TWD"
    case krw = "KRW"
    case sgd = "SGD"
    case inr = "INR"
    case idr = "IDR"
    case myr = "MYR"
    case php = "PHP"
    case thb = "THB"
    case vnd = "VND"
    case brl = "BRL"
    case mxn = "MXN"
    case ars = "ARS"
    case clp = "CLP"
    case cop = "COP"
    case pen = "PEN"
    case sek = "SEK"
    case nok = "NOK"
    case dkk = "DKK"
    case chf = "CHF"
    case pln = "PLN"
    case czk = "CZK"
    case huf = "HUF"
    case ron = "RON"
    case tryCode = "TRY"
    case ils = "ILS"
    case aed = "AED"
    case sar = "SAR"
    case zar = "ZAR"
    case uah = "UAH"

    static let defaultsKey = "storeCurrency"
    static let didChange = Notification.Name("com.macsteam.storeCurrencyChanged")

    var id: String { rawValue }

    /// ISO 4217 code, e.g. "USD".
    var code: String { rawValue }

    /// Human readable name, e.g. "US Dollar".
    var name: String {
        switch self {
        case .usd: return "US Dollar"
        case .eur: return "Euro"
        case .gbp: return "British Pound"
        case .cad: return "Canadian Dollar"
        case .aud: return "Australian Dollar"
        case .nzd: return "New Zealand Dollar"
        case .jpy: return "Japanese Yen"
        case .cny: return "Chinese Yuan"
        case .hkd: return "Hong Kong Dollar"
        case .twd: return "New Taiwan Dollar"
        case .krw: return "South Korean Won"
        case .sgd: return "Singapore Dollar"
        case .inr: return "Indian Rupee"
        case .idr: return "Indonesian Rupiah"
        case .myr: return "Malaysian Ringgit"
        case .php: return "Philippine Peso"
        case .thb: return "Thai Baht"
        case .vnd: return "Vietnamese Dong"
        case .brl: return "Brazilian Real"
        case .mxn: return "Mexican Peso"
        case .ars: return "Argentine Peso"
        case .clp: return "Chilean Peso"
        case .cop: return "Colombian Peso"
        case .pen: return "Peruvian Sol"
        case .sek: return "Swedish Krona"
        case .nok: return "Norwegian Krone"
        case .dkk: return "Danish Krone"
        case .chf: return "Swiss Franc"
        case .pln: return "Polish Zloty"
        case .czk: return "Czech Koruna"
        case .huf: return "Hungarian Forint"
        case .ron: return "Romanian Leu"
        case .tryCode: return "Turkish Lira"
        case .ils: return "Israeli New Shekel"
        case .aed: return "UAE Dirham"
        case .sar: return "Saudi Riyal"
        case .zar: return "South African Rand"
        case .uah: return "Ukrainian Hryvnia"
        }
    }

    /// Picker label, e.g. "USD — US Dollar".
    var title: String { "\(code) — \(name)" }

    /// The currency picked in Settings, stored in UserDefaults. The setter
    /// posts `didChange` only when the value actually changes.
    static var current: StoreCurrency {
        get {
            UserDefaults.standard.string(forKey: defaultsKey)
                .flatMap(StoreCurrency.init(rawValue:)) ?? .usd
        }
        set {
            guard newValue != current else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }
}

// MARK: - StoreCurrencyRates

/// USD-base exchange rates ("1 USD = rates[code] units of code").
struct StoreCurrencyRates: Equatable, Sendable {
    var rates: [String: Double]
    var fetchedAt: Date

    static let usdFallback = StoreCurrencyRates(rates: ["USD": 1], fetchedAt: .distantPast)
    static let cacheFilename = "currency-rates.json"
    static let maxAge: TimeInterval = 12 * 60 * 60

    enum ParseError: LocalizedError, Equatable {
        case notJSON
        case apiError(String)
        case noRates

        var errorDescription: String? {
            switch self {
            case .notJSON:
                return "The exchange-rate response wasn't a JSON object."
            case .apiError(let message):
                return "The exchange-rate service answered with an error: \(message)"
            case .noRates:
                return "The exchange-rate response didn't contain any usable rates."
            }
        }
    }

    /// Decodes an open.er-api.com/v6/latest/USD body:
    /// `{ "result": "success", "time_last_update_unix": 1700000000, "rates": { "EUR": 0.92, … } }`.
    /// A plain `{ "rates": { … } }` object is accepted too, and so is
    /// macSteam's own cache file (`{ "rates": …, "fetchedAt": … }`).
    static func parse(_ data: Data) throws -> StoreCurrencyRates {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParseError.notJSON
        }
        if let result = root["result"] as? String, result.lowercased() != "success" {
            let kind = (root["error-type"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            throw ParseError.apiError(kind ?? result)
        }
        guard let raw = root["rates"] as? [String: Any] else {
            // macSteam's cache file: { "rates": { … }, "fetchedAt": … }.
            if let cached = try? decodeCache(data), cached.isUsable { return cached }
            throw ParseError.noRates
        }

        var rates: [String: Double] = [:]
        for (code, value) in raw {
            if let number = value as? NSNumber, isRate(number.doubleValue) {
                rates[code.uppercased()] = number.doubleValue
            }
        }
        guard isUsable(rates) else { throw ParseError.noRates }
        rates["USD"] = 1

        var fetchedAt = Date()
        if let unix = (root["time_last_update_unix"] as? NSNumber)?.doubleValue, unix > 0 {
            fetchedAt = Date(timeIntervalSince1970: unix)
        }
        return StoreCurrencyRates(rates: rates, fetchedAt: fetchedAt)
    }

    /// 1 USD in `code`, or nil when no rate has been fetched for it. USD is
    /// always 1. Case-insensitive.
    func rate(for code: String) -> Double? {
        let key = code.uppercased()
        if key == "USD" { return 1 }
        guard let rate = rates[key], Self.isRate(rate) else { return nil }
        return rate
    }

    /// True when there is at least one usable non-USD rate to convert with.
    var isUsable: Bool { Self.isUsable(rates) }

    private static func isRate(_ value: Double) -> Bool {
        value.isFinite && value > 0
    }

    private static func isUsable(_ rates: [String: Double]) -> Bool {
        rates.contains { $0.key.uppercased() != "USD" && isRate($0.value) }
    }

    // MARK: Cache file

    /// Writes `{ "rates": { … }, "fetchedAt": <unix seconds> }` to `url`.
    func save(to url: URL) {
        struct Cache: Encodable {
            var rates: [String: Double]
            var fetchedAt: Double
        }
        let cache = Cache(rates: rates, fetchedAt: fetchedAt.timeIntervalSince1970)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(cache) else { return }
        try? Paths.ensureDir(url.deletingLastPathComponent())
        try? data.write(to: url, options: .atomic)
    }

    /// Reads a cache file written by `save(to:)`. Returns nil when missing or
    /// unreadable.
    static func load(from url: URL) -> StoreCurrencyRates? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decodeCache(data)
    }

    static func decodeCache(_ data: Data) throws -> StoreCurrencyRates {
        struct Cache: Decodable {
            var rates: [String: Double]
            var fetchedAt: Double
        }
        let cache = try JSONDecoder().decode(Cache.self, from: data)
        var rates = cache.rates.filter { $0.key.uppercased() != "USD" && isRate($0.value) }
            .reduce(into: [String: Double]()) { $0[$1.key.uppercased()] = $1.value }
        guard isUsable(rates) else { throw ParseError.noRates }
        rates["USD"] = 1
        return StoreCurrencyRates(
            rates: rates,
            fetchedAt: Date(timeIntervalSince1970: cache.fetchedAt))
    }
}

// MARK: - StorePriceFormatter

/// Pure price formatting helpers. USD cents from the Steam Store API go in,
/// a display string for the selected currency comes out.
enum StorePriceFormatter {
    /// 1 USD in `currency`; nil when no usable rate is known for it.
    static func rate(for currency: StoreCurrency, rates: StoreCurrencyRates) -> Double? {
        if currency == .usd { return 1 }
        guard let rate = rates.rate(for: currency.code), rate.isFinite, rate > 0 else { return nil }
        return rate
    }

    /// `cents` USD cents converted at `rate` (both in whole USD units) and
    /// rounded to the cent. Negative cents or an unusable rate give 0.
    static func usdAmount(cents: Int, rate: Double) -> Decimal {
        guard cents > 0, rate.isFinite, rate > 0 else { return 0 }
        var usd = Decimal(cents) / 100 * Decimal(rate)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &usd, 2, .plain)
        return rounded
    }

    /// Formats a USD-cent price in `currency`. Zero or negative cents show
    /// "Free". When no exchange rate is known for a non-USD choice the USD
    /// price is shown with a trailing " USD".
    static func string(usdCents: Int, currency: StoreCurrency, rates: StoreCurrencyRates) -> String {
        string(usdCents: usdCents, isFree: usdCents <= 0, currency: currency, rates: rates)
    }

    /// Formats a USD-cent price in `currency`. `isFree` wins over the cents
    /// (Steam marks empty packages free). When no exchange rate is known for a
    /// non-USD choice the USD price is shown with a trailing " USD".
    static func string(
        usdCents: Int,
        isFree: Bool,
        currency: StoreCurrency,
        rates: StoreCurrencyRates
    ) -> String {
        if isFree { return "Free" }
        let cents = max(usdCents, 0)
        if let rate = rate(for: currency, rates: rates) {
            let value = Double(cents) / 100 * rate
            if let text = currencyString(value, code: currency.code) { return text }
        }
        let usd = currencyString(Double(cents) / 100, code: "USD")
            ?? String(format: "$%.2f", Double(cents) / 100)
        return currency == .usd ? usd : "\(usd) USD"
    }

    // MARK: Internals

    private static func currencyString(_ value: Double, code: String) -> String? {
        guard value.isFinite else { return nil }
        let formatter = formatter(for: code)
        return formatter.string(from: NSNumber(value: value))
    }

    private static let formatterLock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: NumberFormatter] = [:]

    private static func formatter(for code: String) -> NumberFormatter {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let existing = formatters[code] { return existing }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        // en_US only supplies the pattern ($ before the number, . as decimal
        // separator); the currency code picks the symbol (€, £, ¥, …).
        formatter.locale = Locale(identifier: "en_US")
        formatters[code] = formatter
        return formatter
    }
}

// MARK: - StoreCurrencyModel

/// Shared store-currency state: the picked currency and the cached USD rates.
@MainActor
final class StoreCurrencyModel: ObservableObject {
    static let shared = StoreCurrencyModel()
    nonisolated static let ratesURL = URL(string: "https://open.er-api.com/v6/latest/USD")!

    @Published private(set) var currency: StoreCurrency
    @Published private(set) var rates: StoreCurrencyRates
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?

    /// Where the rates are cached: `~/Library/Application Support/macsteam/currency-rates.json`.
    let cacheURL: URL
    private let fetch: @Sendable (URL) async throws -> Data
    private let userAgent: String
    private var fetchTask: Task<StoreCurrencyRates, Error>?
    private var awaitingFetch = 0
    private var currencySubscription: AnyCancellable?

    init(
        cacheURL: URL = Paths.configDir.appendingPathComponent(StoreCurrencyRates.cacheFilename),
        userAgent: String = "macSteam/0.9",
        fetch: (@Sendable (URL) async throws -> Data)? = nil
    ) {
        self.cacheURL = cacheURL
        self.userAgent = userAgent
        self.fetch = fetch ?? { try await StoreCurrencyModel.fetchRatesData($0, userAgent: userAgent) }
        self.currency = StoreCurrency.current
        self.rates = StoreCurrencyRates.load(from: cacheURL) ?? .usdFallback
        // StoreCurrency.current posts didChange after saving; follow it.
        currencySubscription = NotificationCenter.default.publisher(for: StoreCurrency.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                // `receive(on: DispatchQueue.main)` delivers on the main thread.
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.currency = StoreCurrency.current
                }
            }
    }

    /// Picks the store currency and remembers it (see `StoreCurrency.current`).
    func setCurrency(_ currency: StoreCurrency) {
        StoreCurrency.current = currency
        self.currency = StoreCurrency.current
    }

    /// Fetches fresh rates when the cached ones are missing or older than 12
    /// hours, or always with `force`. Concurrent calls share one request. On
    /// failure the previous rates stay in place and `lastError` says why.
    func refreshRates(force: Bool = false) async {
        if fetchTask == nil, !force, rates.isUsable,
           Date().timeIntervalSince(rates.fetchedAt) < StoreCurrencyRates.maxAge {
            return
        }
        let task: Task<StoreCurrencyRates, Error>
        if let running = fetchTask {
            task = running
        } else {
            let fetch = self.fetch
            let url = Self.ratesURL
            task = Task {
                try StoreCurrencyRates.parse(try await fetch(url))
            }
            fetchTask = task
            awaitingFetch = 0
            isLoading = true
            lastError = nil
        }
        awaitingFetch += 1
        let result = await task.result
        awaitingFetch -= 1
        // A forced refresh may have replaced the task this caller was waiting on.
        guard fetchTask == task else { return }
        fetchTask = nil
        apply(result)
    }

    private func apply(_ result: Result<StoreCurrencyRates, Error>) {
        switch result {
        case .success(let fetched):
            // Another caller may still be awaiting the same task, but its
            // result is already in, so loading is over.
            isLoading = false
            // Keep the service's update time for display, but time the cache
            // from now so the 12 hours of freshness start at this fetch.
            var stored = fetched
            stored.fetchedAt = Date()
            rates = stored
            lastError = nil
            let url = cacheURL
            Task.detached(priority: .utility) { stored.save(to: url) }
        case .failure(let error):
            // A caller waiting on the same (failed) task finishes the refresh.
            if awaitingFetch > 0 { return }
            isLoading = false
            if let urlError = error as? URLError, urlError.code == .cancelled { return }
            lastError = error.localizedDescription
        }
    }

    /// Formats a USD-cent price in the selected currency with the current rates.
    func format(usdCents: Int, isFree: Bool = false) -> String {
        StorePriceFormatter.string(
            usdCents: usdCents,
            isFree: isFree,
            currency: currency,
            rates: rates)
    }

    nonisolated private static func fetchRatesData(_ url: URL, userAgent: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
