import Foundation

/// The part of an Accessibility element EdgeDeck reads. The app wraps a live `AXUIElement` (each
/// property is one call into Notification Center); tests use `AXSnapshot`, a saved tree.
public protocol AXNodeLike {
    var role: String? { get }
    var subrole: String? { get }
    var identifier: String? { get }
    var description: String? { get }
    var value: String? { get }
    var children: [Self] { get }
}

/// A saved Accessibility tree: what `EDGEDECK_AX_DUMP` writes and the tests read back.
public struct AXSnapshot: AXNodeLike, Codable, Equatable {
    public var role: String?
    public var subrole: String?
    public var identifier: String?
    public var description: String?
    public var value: String?
    public var children: [AXSnapshot]

    public init(role: String? = nil, subrole: String? = nil, identifier: String? = nil, description: String? = nil,
                value: String? = nil, children: [AXSnapshot] = []) {
        self.role = role
        self.subrole = subrole
        self.identifier = identifier
        self.description = description
        self.value = value
        self.children = children
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        subrole = try c.decodeIfPresent(String.self, forKey: .subrole)
        identifier = try c.decodeIfPresent(String.self, forKey: .identifier)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        value = try c.decodeIfPresent(String.self, forKey: .value)
        children = try c.decodeIfPresent([AXSnapshot].self, forKey: .children) ?? []
    }

    /// Copies a live tree, at most `depth` levels down.
    public init<N: AXNodeLike>(_ node: N, depth: Int = BannerTree.maxDepth) {
        self.init(role: node.role, subrole: node.subrole, identifier: node.identifier, description: node.description,
                  value: node.value, children: depth > 0 ? node.children.map { AXSnapshot($0, depth: depth - 1) } : [])
    }
}

public struct ParsedBanner: Equatable, Sendable {
    public var app: String
    public var title: String
    public var subtitle: String
    public var body: String
}

/// How macOS lays out a notification banner in Notification Center's Accessibility tree (ADR 0006):
/// a group with subrole `AXNotificationCenter…` whose children are static texts identified `title`,
/// `subtitle` and `body`, and whose description is "App, title, subtitle, body". None of it is
/// documented, so everything that depends on those names is here, where a saved tree can test it.
public enum BannerTree {
    public static let maxDepth = 10

    public struct Scan<N> {
        /// Banners on screen: their id (macOS's identifier, else the description) and element.
        public var banners: [(id: String, node: N)] = []
        /// Banner-like groups (subrole `AXNotificationCenter…`) with no `title` inside and no banner
        /// below them: what a macOS that renamed the identifiers would leave behind.
        public var unrecognised = 0
    }

    /// Looks for banners in Notification Center's windows. Widget windows and the menu bar are skipped.
    public static func scan<N: AXNodeLike>(windows: [N]) -> Scan<N> {
        var scan = Scan<N>()
        for window in windows where window.role == "AXWindow" {
            collect(in: window, depth: 0, into: &scan)
        }
        return scan
    }

    private static func collect<N: AXNodeLike>(in element: N, depth: Int, into scan: inout Scan<N>) {
        guard depth < maxDepth else { return }
        for child in element.children {
            let identifier = child.identifier
            if child.role == "AXMenuBar" || identifier?.hasPrefix("widget") == true { continue }
            guard child.subrole?.hasPrefix("AXNotificationCenter") == true else {
                collect(in: child, depth: depth + 1, into: &scan)
                continue
            }
            if child.children.contains(where: { $0.identifier == "title" }) {
                scan.banners.append((identifier ?? child.description ?? "", child))
            } else {
                let before = scan.banners.count
                collect(in: child, depth: depth + 1, into: &scan)
                if scan.banners.count == before { scan.unrecognised += 1 }
            }
        }
    }

    /// Reads the app, title, subtitle and body of a banner; nil when it has neither title nor body.
    public static func parse<N: AXNodeLike>(_ banner: N) -> ParsedBanner? {
        var fields: [String: String] = [:]
        for child in banner.children {
            guard let key = child.identifier, let value = child.value else { continue }
            fields[key] = value
        }
        let title = fields["title"] ?? ""
        let subtitle = fields["subtitle"] ?? ""
        let body = fields["body"] ?? ""
        guard !(title.isEmpty && body.isEmpty) else { return nil }

        // The description is "<App>, <title>, <subtitle>, <body>"; strip the known
        // suffix rather than splitting on commas, since app names can contain them.
        let description = banner.description ?? ""
        let suffix = [title, subtitle, body].filter { !$0.isEmpty }.joined(separator: ", ")
        let app: String
        if description.hasSuffix(", " + suffix) {
            app = String(description.dropLast(suffix.count + 2))
        } else {
            app = description.components(separatedBy: ", ").first ?? "Notification"
        }
        return ParsedBanner(app: app.isEmpty ? "Notification" : app, title: title, subtitle: subtitle, body: body)
    }
}

/// Whether mirroring works, as far as EdgeDeck can tell. "No banner on screen" is normal and says
/// nothing, so the only sign that macOS changed the tree is banner-like groups it can't read.
public enum NotificationHealth: Equatable, Sendable {
    case unknown
    case ok
    case needsAccessibility
    case notificationCenterMissing
    case unreadableBanners

    /// What the Notifications Widget says in place of "No notifications"; nil when all is well.
    public var message: String? {
        switch self {
        case .unknown, .ok: nil
        case .needsAccessibility: "Allow Accessibility to see notifications"
        case .notificationCenterMissing: "Notification Center isn't running"
        case .unreadableBanners: "Can't read macOS banners (macOS may have changed)"
        }
    }

    /// A sentence for the log.
    public var detail: String {
        switch self {
        case .unknown: "not checked yet"
        case .ok: "reading Notification Center"
        case .needsAccessibility: "Accessibility is not granted to EdgeDeck"
        case .notificationCenterMissing: "Notification Center (com.apple.notificationcenterui) is not running"
        case .unreadableBanners: "banner-like elements are on screen but none has the title/subtitle/body layout EdgeDeck reads"
        }
    }
}

/// Turns each poll's result into a `NotificationHealth`, calling a problem only once it has lasted a
/// few polls (a banner is briefly empty while it animates in, and Notification Center restarts).
public struct HealthTracker {
    public static let confirmAfter = 3

    public private(set) var health = NotificationHealth.unknown
    private var streak = 0

    public init() {}

    @discardableResult
    public mutating func record(trusted: Bool, running: Bool, banners: Int, unrecognised: Int) -> NotificationHealth {
        guard trusted else {
            streak = 0
            return set(.needsAccessibility)
        }
        let problem: NotificationHealth? = !running ? .notificationCenterMissing
            : (banners == 0 && unrecognised > 0) ? .unreadableBanners : nil
        guard let problem else {
            streak = 0
            return set(.ok)
        }
        streak += 1
        return streak >= Self.confirmAfter ? set(problem) : health
    }

    private mutating func set(_ new: NotificationHealth) -> NotificationHealth {
        health = new
        return new
    }
}
