import Foundation

/// Why a Quote could not be fetched, in terms of what the user can do about it. Yahoo's endpoints
/// are unofficial (ADR 0004), so telling "no network" from "Yahoo changed" is what makes a break
/// diagnosable instead of a quiet stale mark.
public enum FeedFailure: Error, Equatable, Sendable {
    /// No connection, or the request timed out.
    case offline
    /// HTTP 429. `retryAfter` is the server's wish in seconds, when it gave one.
    case rateLimited(retryAfter: TimeInterval?)
    /// HTTP 401/403: the endpoint now wants a crumb, a cookie or a key.
    case rejected(status: Int)
    /// HTTP 404: Yahoo doesn't know the Symbol (or it was delisted).
    case notFound
    /// HTTP 5xx.
    case server(status: Int)
    /// A 200 whose body is not the shape we read: Yahoo changed the format.
    case unreadable

    /// A word or two for the Widget, where the price would be.
    public var label: String {
        switch self {
        case .offline: "Offline"
        case .rateLimited: "Rate limited"
        case .rejected: "Blocked by Yahoo"
        case .notFound: "Unknown Symbol"
        case .server: "Yahoo is down"
        case .unreadable: "Yahoo changed"
        }
    }

    /// A sentence for the log.
    public var detail: String {
        switch self {
        case .offline: "no connection to Yahoo Finance"
        case .rateLimited(let after): "Yahoo Finance is rate limiting us" + (after.map { " (retry after \(Int($0)) s)" } ?? "")
        case .rejected(let status): "Yahoo Finance refused the request (HTTP \(status)); it may now need a crumb or key"
        case .notFound: "Yahoo Finance doesn't know this Symbol"
        case .server(let status): "Yahoo Finance had a server error (HTTP \(status))"
        case .unreadable: "Yahoo Finance answered in a format we can't read"
        }
    }

    /// Retrying soon won't help while the reason is Yahoo's answer rather than the network.
    public var isTransient: Bool {
        switch self {
        case .offline, .server: true
        case .rateLimited, .rejected, .notFound, .unreadable: false
        }
    }

    /// The failure an HTTP status stands for; nil for a success.
    public static func from(status: Int, retryAfter: TimeInterval? = nil) -> FeedFailure? {
        switch status {
        case 200..<300: nil
        case 401, 403: .rejected(status: status)
        case 404: .notFound
        case 429: .rateLimited(retryAfter: retryAfter)
        case 500..<600: .server(status: status)
        default: .rejected(status: status)
        }
    }

    /// The failure any error thrown while fetching stands for.
    public static func from(error: Error) -> FeedFailure {
        if let failure = error as? FeedFailure { return failure }
        if error is URLError { return .offline }
        return .unreadable
    }
}

/// Where Quotes and Symbol search come from. Yahoo is the only one today; the rest of EdgeDeck
/// asks through this, so a keyed provider would be a second conformance and nothing else.
public protocol QuoteProvider: Sendable {
    func quote(for ticker: String) async throws -> Quote
    func search(_ text: String) async throws -> [SearchHit]
}

/// Yahoo Finance's public endpoints (ADR 0004) behind `QuoteProvider`.
public struct YahooProvider: QuoteProvider {
    public typealias Fetch = @Sendable (URL) async throws -> (Data, URLResponse)

    private let fetch: Fetch

    public init(fetch: @escaping Fetch) { self.fetch = fetch }

    public func quote(for ticker: String) async throws -> Quote {
        guard let url = YahooFeed.chartURL(ticker) else { throw FeedFailure.notFound }
        let data = try await get(url)
        do { return try YahooFeed.parseChart(data) } catch { throw FeedFailure.unreadable }
    }

    public func search(_ text: String) async throws -> [SearchHit] {
        guard let url = YahooFeed.searchURL(text) else { return [] }
        let data = try await get(url)
        do { return try YahooFeed.parseSearch(data) } catch { throw FeedFailure.unreadable }
    }

    private func get(_ url: URL) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await fetch(url) } catch { throw FeedFailure.from(error: error) }
        if let http = response as? HTTPURLResponse {
            let after = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            if let failure = FeedFailure.from(status: http.statusCode, retryAfter: after) { throw failure }
        }
        return data
    }
}

extension Cadence {
    /// How long to wait before asking again after `failures` failures in a row (1 for the first).
    /// A network or server hiccup is retried soon and ever slower; a rate limit waits as long as
    /// Yahoo asked (5 minutes if it didn't); a refusal or a changed format isn't hammered at all.
    public static func retryDelay(afterFailures failures: Int, failure: FeedFailure, interval: TimeInterval) -> TimeInterval {
        let soon = min(interval, 60 * pow(2, Double(max(0, min(failures, 6) - 1))))
        switch failure {
        case .offline, .server: return soon
        case .rateLimited(let after): return min(3600, max(soon, after ?? 300))
        case .rejected, .notFound, .unreadable: return interval
        }
    }
}
