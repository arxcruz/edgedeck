import XCTest
@testable import EdgeMarkets

final class MarketsTests: XCTestCase {
    func testAlertFiresOnceWhenReached() {
        let rises = PriceAlert(level: 200, rises: true)
        XCTAssertFalse(rises.isReached(by: 199.99))
        XCTAssertTrue(rises.isReached(by: 200))
        XCTAssertTrue(PriceAlert(level: 150, rises: false).isReached(by: 149))
        XCTAssertFalse(PriceAlert(level: 150, rises: false).isReached(by: 151))
        XCTAssertFalse(PriceAlert(level: 200, rises: true, triggered: true).isReached(by: 250))
    }

    func testArmingRefusesALevelAlreadyPast() {
        XCTAssertEqual(PriceAlert.refusal(level: 200, rises: true, price: 205)?.hasPrefix("Already above 200"), true)
        XCTAssertEqual(PriceAlert.refusal(level: 150, rises: false, price: 150)?.hasPrefix("Already below 150"), true)
        XCTAssertNil(PriceAlert.refusal(level: 200, rises: true, price: 190))
        XCTAssertNil(PriceAlert.refusal(level: 150, rises: false, price: 160))
        XCTAssertNotNil(PriceAlert.refusal(level: 200, rises: true, price: nil))
        XCTAssertNotNil(PriceAlert.refusal(level: 0, rises: true, price: 1))
    }

    func testFlippingAPairInvertsItsAlert() {
        let pair = CurrencyPair(from: "BRL", to: "EUR", alert: PriceAlert(level: 0.2, rises: true))
        XCTAssertEqual(pair.ticker, "BRLEUR=X")
        let flipped = pair.flipped
        XCTAssertEqual(flipped.ticker, "EURBRL=X")
        XCTAssertEqual(flipped.alert?.level ?? 0, 5, accuracy: 0.0001)
        XCTAssertEqual(flipped.alert?.rises, false)
        XCTAssertEqual(flipped.flipped.alert?.level ?? 0, 0.2, accuracy: 0.0001)
    }

    func testChartParsingReadsPriceChangeAndMarketHours() throws {
        let json = """
        {"chart":{"result":[{"meta":{"regularMarketPrice":110,"chartPreviousClose":100,"shortName":"Apple Inc.",
        "currency":"USD","currentTradingPeriod":{"regular":{"start":1000,"end":2000}}}}],"error":null}}
        """.data(using: .utf8)!
        let open = try YahooFeed.parseChart(json, now: Date(timeIntervalSince1970: 1500))
        XCTAssertEqual(open.price, 110)
        XCTAssertEqual(open.changePercent ?? 0, 10, accuracy: 0.0001)
        XCTAssertEqual(open.name, "Apple Inc.")
        XCTAssertTrue(open.marketOpen)
        XCTAssertFalse(try YahooFeed.parseChart(json, now: Date(timeIntervalSince1970: 2500)).marketOpen)
    }

    func testChartWithoutAPriceIsAnError() {
        let json = #"{"chart":{"result":null,"error":{"code":"Not Found"}}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try YahooFeed.parseChart(json))
    }

    func testSearchParsingSkipsCurrenciesAndFillsNames() throws {
        let json = """
        {"quotes":[{"symbol":"PETR4.SA","shortname":"PETROBRAS PN","exchDisp":"Sao Paulo","quoteType":"EQUITY"},
        {"symbol":"BRLEUR=X","shortname":"BRL/EUR","quoteType":"CURRENCY"},{"exchDisp":"x"}]}
        """.data(using: .utf8)!
        let hits = try YahooFeed.parseSearch(json)
        XCTAssertEqual(hits, [SearchHit(symbol: "PETR4.SA", name: "PETROBRAS PN", exchange: "Sao Paulo")])
    }

    func testCadenceSlowsWhileMarketsAreClosedAndFlagsStaleQuotes() {
        XCTAssertEqual(Cadence.interval(chosen: 60, anyMarketOpen: true), 60)
        XCTAssertEqual(Cadence.interval(chosen: 60, anyMarketOpen: false), 900)
        XCTAssertEqual(Cadence.interval(chosen: 900, anyMarketOpen: false), 900)
        let now = Date()
        XCTAssertFalse(Cadence.isStale(Quote(price: 1, fetched: now.addingTimeInterval(-300)), interval: 300, now: now))
        XCTAssertTrue(Cadence.isStale(Quote(price: 1, fetched: now.addingTimeInterval(-700)), interval: 300, now: now))
    }
}

final class AlertStorageTests: XCTestCase {
    func testAlertFromOlderConfigDecodesAsArmed() throws {
        let alert = try JSONDecoder().decode(PriceAlert.self, from: #"{"level":5,"rises":true}"#.data(using: .utf8)!)
        XCTAssertFalse(alert.triggered)
        XCTAssertFalse(alert.isPulsing)
    }

    func testTriggeredAlertPulsesUntilAcknowledged() {
        var alert = PriceAlert(level: 5, rises: true, triggered: true)
        XCTAssertTrue(alert.isPulsing)
        alert.acknowledged = true
        XCTAssertFalse(alert.isPulsing)
        XCTAssertTrue(alert.triggered)
    }
}

final class QuoteProviderTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!)
    }

    private func provider(status: Int = 200, body: Data, headers: [String: String]? = nil) -> YahooProvider {
        YahooProvider { url in
            (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
    }

    // These read real responses saved from Yahoo. When one fails after Yahoo changes its format,
    // re-save the fixture (see Fixtures/README.md) and fix the parser: that is the early warning.
    func testRealEquityChartStillParses() async throws {
        let quote = try await provider(body: fixture("chart-equity")).quote(for: "AAPL")
        XCTAssertGreaterThan(quote.price, 0)
        XCTAssertNotNil(quote.previousClose)
        XCTAssertNotNil(quote.name)
        XCTAssertEqual(quote.currency, "USD")
    }

    func testRealCurrencyChartStillParses() async throws {
        let quote = try await provider(body: fixture("chart-currency")).quote(for: "BRLEUR=X")
        XCTAssertGreaterThan(quote.price, 0)
        XCTAssertEqual(quote.currency, "EUR")
        XCTAssertNotNil(quote.changePercent)
    }

    func testRealSearchStillParses() async throws {
        let hits = try await provider(body: fixture("search")).search("petrobras")
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { !$0.symbol.isEmpty && !$0.name.isEmpty })
    }

    func testUnknownSymbolIsNotFound() async throws {
        let body = try fixture("chart-unknown")
        await assertFails(try await provider(status: 404, body: body).quote(for: "NOSUCH"), with: .notFound)
    }

    func testRateLimitCarriesRetryAfter() async {
        let p = provider(status: 429, body: Data(), headers: ["Retry-After": "120"])
        await assertFails(try await p.quote(for: "AAPL"), with: .rateLimited(retryAfter: 120))
    }

    func testCrumbOrKeyRequirementIsReportedAsRejected() async {
        await assertFails(try await provider(status: 401, body: Data("{}".utf8)).quote(for: "AAPL"), with: .rejected(status: 401))
        await assertFails(try await provider(status: 403, body: Data("{}".utf8)).search("x"), with: .rejected(status: 403))
    }

    func testChangedFormatIsUnreadableNotWrong() async {
        await assertFails(try await provider(body: Data(#"{"finance":{"result":[]}}"#.utf8)).quote(for: "AAPL"), with: .unreadable)
        await assertFails(try await provider(body: Data("<html>consent</html>".utf8)).search("x"), with: .unreadable)
    }

    func testServerErrorsAndNoNetwork() async {
        await assertFails(try await provider(status: 503, body: Data()).quote(for: "AAPL"), with: .server(status: 503))
        let offline = YahooProvider { _ in throw URLError(.notConnectedToInternet) }
        await assertFails(try await offline.quote(for: "AAPL"), with: .offline)
    }

    func testRetryDelayBacksOffAndRespectsRateLimits() {
        let interval: TimeInterval = 300
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 1, failure: .offline, interval: interval), 60)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 2, failure: .offline, interval: interval), 120)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 3, failure: .server(status: 500), interval: interval), 240)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 9, failure: .offline, interval: interval), 300)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 1, failure: .offline, interval: 30), 30)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 1, failure: .rateLimited(retryAfter: nil), interval: interval), 300)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 1, failure: .rateLimited(retryAfter: 900), interval: interval), 900)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 1, failure: .rateLimited(retryAfter: 99999), interval: interval), 3600)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 1, failure: .unreadable, interval: interval), 300)
        XCTAssertEqual(Cadence.retryDelay(afterFailures: 5, failure: .rejected(status: 401), interval: interval), 300)
    }

    private func assertFails<T>(_ call: @autoclosure () async throws -> T, with expected: FeedFailure,
                                file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await call()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? FeedFailure, expected, file: file, line: line)
        }
    }
}
