import XCTest
@testable import MacsteamApp

final class StoreCurrencyTests: XCTestCase {
    // MARK: StoreCurrency

    func testCurrencyCodesAreUniqueUpperCaseISO() {
        let codes = StoreCurrency.allCases.map(\.code)
        XCTAssertEqual(Set(codes).count, codes.count, "every currency needs its own code")
        for currency in StoreCurrency.allCases {
            XCTAssertEqual(currency.rawValue, currency.code)
            XCTAssertEqual(currency.id, currency.code)
            XCTAssertEqual(currency.code.count, 3, "\(currency) code should be 3 letters")
            XCTAssertEqual(currency.code, currency.code.uppercased())
            XCTAssertFalse(currency.name.isEmpty)
            XCTAssertEqual(currency.title, "\(currency.code) — \(currency.name)")
        }
        // A few known codes and names.
        XCTAssertEqual(StoreCurrency.usd.code, "USD")
        XCTAssertEqual(StoreCurrency.usd.name, "US Dollar")
        XCTAssertEqual(StoreCurrency.eur.name, "Euro")
        XCTAssertEqual(StoreCurrency.jpy.name, "Japanese Yen")
        XCTAssertEqual(StoreCurrency(rawValue: "TRY")?.name, "Turkish Lira")
        XCTAssertNil(StoreCurrency(rawValue: "usd"), "codes are matched exactly")
        for expected in ["USD", "EUR", "GBP", "JPY", "CNY", "TWD", "KRW", "BRL", "CHF", "TRY", "ZAR", "UAH"] {
            XCTAssertNotNil(StoreCurrency(rawValue: expected), "missing \(expected)")
        }
    }

    func testCurrentRoundTripRestoresPreviousValue() {
        let defaults = UserDefaults.standard
        let previous = StoreCurrency.current
        defer {
            if previous == .usd {
                defaults.removeObject(forKey: StoreCurrency.defaultsKey)
            } else {
                defaults.set(previous.rawValue, forKey: StoreCurrency.defaultsKey)
            }
        }

        StoreCurrency.current = .eur
        XCTAssertEqual(StoreCurrency.current, .eur)
        XCTAssertEqual(defaults.string(forKey: StoreCurrency.defaultsKey), "EUR")

        // Garbage in UserDefaults falls back to USD.
        defaults.set("not-a-currency", forKey: StoreCurrency.defaultsKey)
        XCTAssertEqual(StoreCurrency.current, .usd)

        defaults.set("JPY", forKey: StoreCurrency.defaultsKey)
        XCTAssertEqual(StoreCurrency.current, .jpy)
    }

    func testSettingCurrentPostsDidChangeOnlyWhenTheValueChanges() {
        let defaults = UserDefaults.standard
        let previous = StoreCurrency.current
        defer {
            if previous == .usd {
                defaults.removeObject(forKey: StoreCurrency.defaultsKey)
            } else {
                defaults.set(previous.rawValue, forKey: StoreCurrency.defaultsKey)
            }
        }

        StoreCurrency.current = .usd
        let counter = PostCounter()
        let token = NotificationCenter.default.addObserver(
            forName: StoreCurrency.didChange, object: nil, queue: nil) { _ in counter.post() }
        defer { NotificationCenter.default.removeObserver(token) }

        StoreCurrency.current = .usd
        XCTAssertEqual(counter.count, 0, "re-picking the same currency is not a change")

        StoreCurrency.current = .gbp
        XCTAssertEqual(counter.count, 1)
        StoreCurrency.current = .jpy
        XCTAssertEqual(counter.count, 2)
        StoreCurrency.current = .jpy
        XCTAssertEqual(counter.count, 2)
    }

    // MARK: StoreCurrencyRates.parse

    func testParseDecodesOpenExchangeRatesBody() throws {
        let body = """
        {
          "result": "success",
          "provider": "https://www.exchangerate-api.com",
          "time_last_update_unix": 1700000000,
          "base_code": "USD",
          "rates": { "USD": 1, "EUR": 0.92, "JPY": 150, "GBP": 0.79 }
        }
        """
        let rates = try StoreCurrencyRates.parse(Data(body.utf8))

        XCTAssertEqual(rates.rate(for: "EUR"), 0.92)
        XCTAssertEqual(rates.rate(for: "JPY"), 150)
        XCTAssertEqual(rates.rate(for: "USD"), 1)
        XCTAssertEqual(rates.fetchedAt.timeIntervalSince1970, 1_700_000_000, accuracy: 0.001)
        XCTAssertTrue(rates.isUsable)
    }

    func testParseToleratesPlainRatesObject() throws {
        let rates = try StoreCurrencyRates.parse(Data(#"{"rates": {"eur": 0.92, "SEK": 10.5}}"#.utf8))

        XCTAssertEqual(rates.rate(for: "EUR"), 0.92, "codes are upper-cased while parsing")
        XCTAssertEqual(rates.rate(for: "sek"), 10.5)
        XCTAssertEqual(rates.rate(for: "USD"), 1, "USD is always 1, even when missing")
        XCTAssertEqual(rates.fetchedAt.timeIntervalSinceNow, 0, accuracy: 60)
        XCTAssertTrue(rates.isUsable)
    }

    func testParseThrowsForBadInput() {
        let bad = [
            "not json at all",
            "[1, 2, 3]",
            #"{"hello": "world"}"#,
            #"{"result": "success"}"#,
            #"{"result": "success", "rates": {"USD": 1}}"#,
            #"{"result": "success", "rates": {}}"#,
            #"{"rates": {"EUR": -1, "GBP": 0}}"#,
        ]
        for body in bad {
            XCTAssertThrowsError(try StoreCurrencyRates.parse(Data(body.utf8)), body) { error in
                XCTAssertNotNil((error as? LocalizedError)?.errorDescription,
                                "parse errors should read well in the UI")
            }
        }

        XCTAssertThrowsError(
            try StoreCurrencyRates.parse(Data(#"{"result": "error", "error-type": "unsupported-code"}"#.utf8))
        ) { error in
            XCTAssertEqual(error as? StoreCurrencyRates.ParseError, .apiError("unsupported-code"))
            XCTAssertTrue(error.localizedDescription.contains("unsupported-code"))
        }
    }

    func testFallbackOnlyKnowsUSD() {
        let fallback = StoreCurrencyRates.usdFallback
        XCTAssertEqual(fallback.rate(for: "USD"), 1)
        XCTAssertEqual(fallback.rate(for: "usd"), 1)
        XCTAssertNil(fallback.rate(for: "EUR"))
        XCTAssertNil(fallback.rate(for: ""))
        XCTAssertFalse(fallback.isUsable)
    }

    func testRateLookupIsCaseInsensitiveAndIgnoresUnusableRates() {
        let rates = StoreCurrencyRates(rates: ["USD": 1, "EUR": 0.92, "BAD": -2, "NAN": .nan],
                                       fetchedAt: Date())
        XCTAssertEqual(rates.rate(for: "eur"), 0.92)
        XCTAssertEqual(rates.rate(for: "EUR"), 0.92)
        XCTAssertNil(rates.rate(for: "NAN"))
        XCTAssertNil(rates.rate(for: "BAD"))
        XCTAssertNil(rates.rate(for: "XYZ"))
    }

    func testCacheFileRoundTrips() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoreCurrencyTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("currency-rates.json")

        XCTAssertNil(StoreCurrencyRates.load(from: url), "no cache file yet")

        let original = StoreCurrencyRates(rates: ["USD": 1, "EUR": 0.92, "JPY": 150.5],
                                          fetchedAt: Date(timeIntervalSince1970: 1_700_000_000))
        original.save(to: url)

        let loaded = try XCTUnwrap(StoreCurrencyRates.load(from: url))
        XCTAssertEqual(loaded.rates, original.rates)
        XCTAssertEqual(loaded.fetchedAt.timeIntervalSince1970, 1_700_000_000, accuracy: 0.001)
        XCTAssertTrue(loaded.isUsable)
        // Same shape parse() accepts (parse() stamps "now" when there is no
        // time_last_update_unix).
        let reparsed = try StoreCurrencyRates.parse(Data(contentsOf: url))
        XCTAssertEqual(reparsed.rates, original.rates)
    }

    func testCorruptCacheFileIsIgnored() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoreCurrencyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("currency-rates.json")

        try Data("garbage".utf8).write(to: url)
        XCTAssertNil(StoreCurrencyRates.load(from: url))

        try Data(#"{"rates": {"USD": 1}, "fetchedAt": 0}"#.utf8).write(to: url)
        XCTAssertNil(StoreCurrencyRates.load(from: url), "a cache without non-USD rates is no use")
    }

    // MARK: StorePriceFormatter

    private let sampleRates = StoreCurrencyRates(
        rates: ["USD": 1, "EUR": 0.92, "JPY": 150, "GBP": 0.79],
        fetchedAt: Date())

    func testFormatsUSD() {
        let text = StorePriceFormatter.string(usdCents: 500, currency: .usd, rates: sampleRates)
        XCTAssertEqual(text, "$5.00")

        let odd = StorePriceFormatter.string(usdCents: 499, currency: .usd, rates: .usdFallback)
        XCTAssertEqual(odd, "$4.99")
    }

    func testFormatsEUR() {
        let text = StorePriceFormatter.string(usdCents: 500, currency: .eur, rates: sampleRates)
        XCTAssertEqual(text, "€4.60")
    }

    func testFormatsJPYWithNoDecimalPlaces() {
        let text = StorePriceFormatter.string(usdCents: 500, currency: .jpy, rates: sampleRates)
        XCTAssertEqual(text, "¥750")
        XCTAssertFalse(text.contains("."), "yen is shown in whole units")
    }

    func testFormatsGBP() {
        XCTAssertEqual(
            StorePriceFormatter.string(usdCents: 500, currency: .gbp, rates: sampleRates),
            "£3.95")
    }

    func testFreeWinsOverCents() {
        XCTAssertEqual(
            StorePriceFormatter.string(usdCents: 0, isFree: true, currency: .jpy, rates: sampleRates),
            "Free")
        XCTAssertEqual(
            StorePriceFormatter.string(usdCents: 1999, isFree: true, currency: .eur, rates: .usdFallback),
            "Free")
        XCTAssertEqual(
            StorePriceFormatter.string(usdCents: 0, currency: .eur, rates: sampleRates),
            "Free",
            "zero cents is free without the flag")
    }

    func testMissingRateFallsBackToUSDWithSuffix() {
        // GBP has no rate in the fallback; EUR's rate is present.
        let gbp = StorePriceFormatter.string(usdCents: 499, currency: .gbp, rates: .usdFallback)
        XCTAssertTrue(gbp.contains("$4.99"), gbp)
        XCTAssertTrue(gbp.contains("USD"), gbp)

        let unknown = StorePriceFormatter.string(usdCents: 499, currency: .tryCode, rates: sampleRates)
        XCTAssertTrue(unknown.contains("$4.99"), unknown)
        XCTAssertTrue(unknown.contains("USD"), unknown)
        XCTAssertFalse(unknown.contains("₺"), "no lira sign without a rate: \(unknown)")

        let usd = StorePriceFormatter.string(usdCents: 499, currency: .usd, rates: .usdFallback)
        XCTAssertEqual(usd, "$4.99", "USD itself needs no suffix")
    }

    func testNegativeAndUnusableInputsNeverCrashOrShowGarbage() {
        XCTAssertEqual(StorePriceFormatter.string(usdCents: -100, currency: .eur, rates: sampleRates), "Free")
        XCTAssertEqual(StorePriceFormatter.string(usdCents: 500, currency: .eur, rates: StoreCurrencyRates(rates: ["EUR": .nan], fetchedAt: Date())), "$5.00 USD")
        XCTAssertEqual(StorePriceFormatter.string(usdCents: 500, currency: .eur, rates: StoreCurrencyRates(rates: ["EUR": .infinity], fetchedAt: Date())), "$5.00 USD")
        XCTAssertEqual(StorePriceFormatter.string(usdCents: 500, currency: .eur, rates: StoreCurrencyRates(rates: ["EUR": 0], fetchedAt: Date())), "$5.00 USD")
        XCTAssertEqual(StorePriceFormatter.usdAmount(cents: -5, rate: 2), 0)
        XCTAssertEqual(StorePriceFormatter.usdAmount(cents: 500, rate: .nan), 0)
        XCTAssertEqual(StorePriceFormatter.usdAmount(cents: 500, rate: -1), 0)
    }

    func testUSDAmountConvertsAndRoundsToTheCent() {
        XCTAssertEqual(StorePriceFormatter.usdAmount(cents: 500, rate: 0.92), Decimal(string: "4.60"))
        XCTAssertEqual(StorePriceFormatter.usdAmount(cents: 500, rate: 1), 5)
        XCTAssertEqual(StorePriceFormatter.usdAmount(cents: 0, rate: 0.92), 0)
        // 499 cents * 0.79 = $3.9421 → $3.94
        XCTAssertEqual(StorePriceFormatter.usdAmount(cents: 499, rate: 0.79), Decimal(string: "3.94"))
    }
}

/// Success body with EUR 0.92 and JPY 150, for fetch closures off the main actor.
private let successBodyText = """
{"result": "success", "time_last_update_unix": 1700000000,
 "rates": {"USD": 1, "EUR": 0.92, "JPY": 150}}
"""

@MainActor
final class StoreCurrencyModelTests: XCTestCase {
    private var directory: URL?
    private var cacheURL: URL!
    private var previousCurrency: StoreCurrency!

    override func setUp() async throws {
        try await super.setUp()
        previousCurrency = StoreCurrency.current
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoreCurrencyModelTests-\(UUID().uuidString)", isDirectory: true)
        self.directory = directory
        cacheURL = directory.appendingPathComponent("currency-rates.json")
    }

    override func tearDown() async throws {
        StoreCurrency.current = previousCurrency
        if let directory { try? FileManager.default.removeItem(at: directory) }
        try await super.tearDown()
    }


    private func makeModel(
        fetch: @escaping @Sendable (URL) async throws -> Data
    ) -> StoreCurrencyModel {
        StoreCurrencyModel(cacheURL: cacheURL, userAgent: "macSteam/test", fetch: fetch)
    }

    func testStartsWithFallbackWhenThereIsNoCache() {
        let model = makeModel { _ in throw URLError(.notConnectedToInternet) }

        XCTAssertEqual(model.rates, .usdFallback)
        XCTAssertFalse(model.isLoading)
        XCTAssertNil(model.lastError)
        XCTAssertEqual(model.currency, StoreCurrency.current)
    }

    func testLoadsCachedRatesFromDisk() {
        let cached = StoreCurrencyRates(rates: ["USD": 1, "EUR": 0.9], fetchedAt: Date())
        cached.save(to: cacheURL)

        let model = makeModel { _ in throw URLError(.notConnectedToInternet) }

        XCTAssertEqual(model.rates.rates["EUR"], 0.9)
    }

    func testRefreshFetchesParsesAndCaches() async throws {
        let directory = try XCTUnwrap(self.directory)
        let model = makeModel { url in
            XCTAssertEqual(url, StoreCurrencyModel.ratesURL)
            return Data(successBodyText.utf8)
        }

        await model.refreshRates()

        XCTAssertNil(model.lastError)
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.rates.rate(for: "EUR"), 0.92)
        XCTAssertEqual(model.rates.rate(for: "JPY"), 150)
        XCTAssertEqual(model.rates.fetchedAt.timeIntervalSinceNow, 0, accuracy: 60,
                       "the cache is timed from the fetch")

        // The cache is written off the main actor right after the refresh returns.
        var cached: StoreCurrencyRates?
        for _ in 0..<100 {
            cached = StoreCurrencyRates.load(
                from: directory.appendingPathComponent("currency-rates.json"))
            if cached != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let onDisk = try XCTUnwrap(cached, "rates should have been cached")
        XCTAssertEqual(onDisk.rates["EUR"], 0.92)

        if model.currency != .eur { model.setCurrency(.eur) }
        XCTAssertEqual(model.format(usdCents: 500), "€4.60")
        XCTAssertEqual(model.format(usdCents: 500, isFree: true), "Free")
    }

    func testFreshRatesAreNotFetchedAgainUnlessForced() async {
        let counter = FetchCounter()
        let model = makeModel { _ in
            await counter.increment()
            return Data(successBodyText.utf8)
        }

        await model.refreshRates()
        await model.refreshRates()
        let afterTwo = await counter.value
        XCTAssertEqual(afterTwo, 1, "fresh (< 12 h) rates are reused")

        await model.refreshRates(force: true)
        let afterForce = await counter.value
        XCTAssertEqual(afterForce, 2)
    }

    func testStaleRatesAreRefreshed() async {
        let counter = FetchCounter()
        let old = StoreCurrencyRates(rates: ["USD": 1, "EUR": 0.5],
                                     fetchedAt: Date().addingTimeInterval(-13 * 60 * 60))
        old.save(to: cacheURL)
        let model = makeModel { _ in
            await counter.increment()
            return Data(successBodyText.utf8)
        }

        await model.refreshRates()

        let fetches = await counter.value
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(model.rates.rate(for: "EUR"), 0.92, "stale rates are replaced")
    }

    func testFailureKeepsUsableRatesAndReportsWhy() async throws {
        let cached = StoreCurrencyRates(rates: ["USD": 1, "EUR": 0.9],
                                        fetchedAt: Date().addingTimeInterval(-13 * 60 * 60))
        cached.save(to: cacheURL)
        let model = makeModel { _ in throw URLError(.cannotConnectToHost) }

        await model.refreshRates(force: true)

        XCTAssertFalse(model.isLoading)
        XCTAssertNotNil(model.lastError)
        XCTAssertEqual(model.rates.rate(for: "EUR"), 0.9, "stale rates stay usable")
        if model.currency != .eur { model.setCurrency(.eur) }
        XCTAssertEqual(model.format(usdCents: 500), "€4.50", model.format(usdCents: 500))

        // A later successful refresh clears the error.
        let recovered = makeModel { _ in Data(successBodyText.utf8) }
        await recovered.refreshRates(force: true)
        XCTAssertNil(recovered.lastError)
        XCTAssertEqual(recovered.rates.rate(for: "EUR"), 0.92)
    }

    func testMalformedResponseDoesNotReplaceRates() async {
        let cached = StoreCurrencyRates(rates: ["USD": 1, "EUR": 0.9], fetchedAt: Date())
        cached.save(to: cacheURL)
        let model = makeModel { _ in Data("<html>service unavailable</html>".utf8) }

        await model.refreshRates(force: true)

        XCTAssertEqual(model.rates.rates, cached.rates)
        XCTAssertNotNil(model.lastError)
    }

    func testConcurrentRefreshesShareOneRequest() async {
        let counter = FetchCounter()
        let model = makeModel { _ in
            await counter.increment()
            try await Task.sleep(nanoseconds: 100_000_000)
            return Data(successBodyText.utf8)
        }

        async let first: Void = model.refreshRates()
        async let second: Void = model.refreshRates()
        _ = await (first, second)

        let fetches = await counter.value
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(model.rates.rate(for: "EUR"), 0.92)
        XCTAssertFalse(model.isLoading)
    }

    func testSetCurrencyUpdatesThePropertyAndDefaults() {
        StoreCurrency.current = .usd
        let model = makeModel { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(model.currency, .usd)

        model.setCurrency(.jpy)

        XCTAssertEqual(model.currency, .jpy)
        XCTAssertEqual(StoreCurrency.current, .jpy)
        XCTAssertEqual(model.format(usdCents: 500), "$5.00 USD",
                       "yen is not known without rates, so USD is shown")
    }
}

/// Counts fetches for the model tests.
private actor FetchCounter {
    private(set) var value = 0

    func increment() {
        value += 1
    }
}

/// Counts didChange notifications for the synchronous test.
private final class PostCounter: @unchecked Sendable {
    private(set) var count = 0

    func post() { count += 1 }
}
