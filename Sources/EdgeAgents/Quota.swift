import Foundation

public struct AgentQuotaWindow: Codable, Equatable, Sendable {
    public let label: String
    public let used: Double
    public let resets: Date?

    public init(label: String, used: Double, resets: Date?) {
        self.label = label
        self.used = used
        self.resets = resets
    }
}

/// One Agent tool's (or one Antigravity model family's) Last reading: its Quota windows as the tool
/// reported them at `readAt`.
public struct AgentQuotaUsage: Codable, Equatable, Sendable {
    public let name: String
    public let windows: [AgentQuotaWindow]
    public let readAt: Date

    public init(name: String, windows: [AgentQuotaWindow], readAt: Date) {
        self.name = name
        self.windows = windows
        self.readAt = readAt
    }

    /// How each window reads at `now`.
    public func shown(now: Date) -> [ShownQuotaWindow] {
        windows.map { ShownQuotaWindow($0, readAt: readAt, now: now) }
    }
}

/// A window of a Last reading as it reads now. Once its reset time has passed it reads unused;
/// otherwise, more than `quotaFreshness` after it was read, it is Stale.
public struct ShownQuotaWindow: Equatable, Sendable {
    public let label: String
    public let used: Double
    public let resets: Date?
    public let isReset: Bool
    /// When the reading was taken, if it is Stale; nil while fresh or once reset.
    public let staleSince: Date?

    public init(_ window: AgentQuotaWindow, readAt: Date, now: Date) {
        label = window.label
        if let reset = window.resets, reset <= now {
            used = 0; resets = nil; isReset = true; staleSince = nil
        } else {
            used = window.used; resets = window.resets; isReset = false
            staleSince = now.timeIntervalSince(readAt) > quotaFreshness ? readAt : nil
        }
    }
}

/// A Last reading older than this may no longer match the provider (use elsewhere), so it is Stale.
public let quotaFreshness: TimeInterval = 3600

/// The newest Last reading of each Agent tool, kept on disk so a row survives the tool stopping and
/// EdgeDeck relaunching. A reading only replaces an older one; an empty one never replaces anything.
public final class QuotaReadings {
    private let url: URL
    private var readings: [String: [AgentQuotaUsage]]

    public init(url: URL) {
        self.url = url
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        readings = (try? Data(contentsOf: url)).flatMap { try? decoder.decode([String: [AgentQuotaUsage]].self, from: $0) } ?? [:]
    }

    public subscript(key: String) -> [AgentQuotaUsage] { readings[key] ?? [] }

    /// Keeps `usages` as `key`'s Last reading when it is newer than the one kept. Returns whether it changed.
    @discardableResult
    public func update(_ key: String, _ usages: [AgentQuotaUsage]) -> Bool {
        let usages = usages.filter { !$0.windows.isEmpty }
        guard let newest = usages.map(\.readAt).max() else { return false }
        if let kept = readings[key]?.map(\.readAt).max(), kept >= newest { return false }
        readings[key] = usages
        save()
        return true
    }

    public func remove(_ key: String) {
        guard readings.removeValue(forKey: key) != nil else { return }
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(readings) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

public enum ClaudeQuota {
    /// The 5-hour and weekly windows of a Claude Code statusline payload's `rate_limits`. Percentages
    /// outside 0...100 are left out; a reset time in the past is kept (it then reads unused).
    public static func windows(_ limits: [String: Any], date: (Any?) -> Date?) -> [AgentQuotaWindow] {
        [("five_hour", "5h"), ("seven_day", "Week")].compactMap { key, label in
            let w = limits[key] as? [String: Any] ?? [:]
            guard let used = (w["used_percentage"] as? NSNumber)?.doubleValue, (0...100).contains(used) else { return nil }
            return AgentQuotaWindow(label: label, used: used, resets: date(w["resets_at"] ?? w["reset_at"] ?? w["resets"]))
        }
    }
}

public enum AntigravityQuota {
    /// The quota buckets of the statusline snapshot, grouped by model family with the 5-hour window first.
    /// Disabled buckets, fractions outside 0...1 and unknown key suffixes are left out, and so is every
    /// family but Gemini that hasn't been used at all.
    public static func parse(_ data: Data, readAt: Date) -> [AgentQuotaUsage] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let buckets = json["quota"] as? [String: Any] else { return [] }
        let formatter = ISO8601DateFormatter()
        var grouped: [String: [AgentQuotaWindow]] = [:]
        for key in buckets.keys.sorted() {
            guard let bucket = buckets[key] as? [String: Any],
                  bucket["disabled"] as? Bool != true,
                  let remaining = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue,
                  (0...1).contains(remaining) else { continue }
            let reset = (bucket["reset_time"] as? String).flatMap(formatter.date(from:))
            let base: String
            let label: String
            if key.hasSuffix("-5h") {
                base = String(key.dropLast(3)); label = "5h"
            } else if key.hasSuffix("-weekly") {
                base = String(key.dropLast(7)); label = "Week"
            } else { continue }
            let name: String = switch base {
            case "gemini": "Gemini"
            case "gemini-argon-wtu": "Argon"
            case "3p": "Other"
            default: base.replacingOccurrences(of: "-", with: " ").capitalized
            }
            grouped[name, default: []].append(AgentQuotaWindow(label: label, used: (1 - remaining) * 100, resets: reset))
        }
        let order = ["Gemini", "Argon", "Other"]
        return grouped
            .filter { $0.key == "Gemini" || $0.value.contains { $0.used > 0 } }
            .map { AgentQuotaUsage(name: $0.key, windows: $0.value.sorted { $0.label == "5h" && $1.label != "5h" }, readAt: readAt) }
            .sorted { (order.firstIndex(of: $0.name) ?? 99, $0.name) < (order.firstIndex(of: $1.name) ?? 99, $1.name) }
    }
}
