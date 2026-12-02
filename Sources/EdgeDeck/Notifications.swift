import AppKit
import ApplicationServices
import EdgeNotifications
import os

struct EdgeNotification: Identifiable, Equatable {
    let id: String
    let app: String
    let title: String
    let subtitle: String
    let body: String
    let date: Date

    var contentKey: String { [app, title, subtitle, body].joined(separator: "\u{1F}") }
}

/// Logger, not NSLog: NSLog's text is stored as <private>, which would hide why mirroring stopped.
private let notificationsLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "EdgeDeck", category: "notifications")

/// A live Accessibility element as `BannerTree` reads it; each property is one call into Notification Center.
struct LiveNode: AXNodeLike {
    let element: AXUIElement
    var role: String? { AX.value(element, kAXRoleAttribute) }
    var subrole: String? { AX.value(element, kAXSubroleAttribute) }
    var identifier: String? { AX.value(element, kAXIdentifierAttribute) }
    var description: String? { AX.value(element, kAXDescriptionAttribute) }
    var value: String? { AX.value(element, kAXValueAttribute) }
    var children: [LiveNode] { AX.children(element).map(LiveNode.init) }
}

/// Mirrors the banners macOS shows by reading Notification Center through the
/// Accessibility API (ADR 0006). How a banner sits in the tree is `BannerTree`'s business.
final class NotificationWatcher: ObservableObject {
    @Published private(set) var items: [EdgeNotification] = []
    @Published private(set) var toast: EdgeNotification?
    /// Whether reading Notification Center works; the Widget says so when it doesn't.
    @Published private(set) var health = NotificationHealth.unknown
    private var healthTracker = HealthTracker()

    var settings = NotificationSettings()
    /// Notifications that get no Toast of their own (still listed), e.g. a terminal's
    /// "Claude needs your permission" while that Session's Needs-you Toast is up.
    var suppressesToast: (EdgeNotification) -> Bool = { _ in false }

    /// Banners currently on screen, keyed by notification id, so a tap can press the real one.
    private var liveBanners: [String: AXUIElement] = [:]
    private var seenIDs = Set<String>()
    private var recentContent: [String: Date] = [:]
    private var timer: Timer?
    private var toastTimer: Timer?
    private var primed = false

    private var lastBanner = Date.distantPast
    /// How long after a banner the poll stays quick, for a follow-up banner or a tap.
    private static let burst: TimeInterval = 5

    func start() {
        poll()
    }

    /// Every poll is a round of Accessibility calls into Notification Center, so idle polls
    /// are slow (`pollSeconds`) and only speed up while banners are around.
    private func schedule() {
        let quick = !liveBanners.isEmpty || Date().timeIntervalSince(lastBanner) < Self.burst
        let interval = quick ? min(0.5, settings.pollSeconds) : settings.pollSeconds
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in self?.poll() }
    }

    func liveBanner(for notification: EdgeNotification) -> AXUIElement? {
        liveBanners[notification.id]
    }

    func remove(_ notification: EdgeNotification) {
        items.removeAll { $0.id == notification.id }
        if toast?.id == notification.id { toast = nil }
    }

    func clearAll() {
        items.removeAll()
        toast = nil
    }

    func dismissToast() { toast = nil }

    /// Closes the macOS banner too, if it's still on screen.
    func close(_ notification: EdgeNotification) {
        if let banner = liveBanners[notification.id] {
            if let close = AX.actions(banner).first(where: { $0.contains("Name:Close") }) {
                AX.perform(banner, close)
            } else if let button = AX.children(banner).first(where: { (AX.value($0, kAXIdentifierAttribute) as String?) == "xmark" }) {
                AX.perform(button, kAXPressAction)
            }
        }
        remove(notification)
    }

    private func poll() {
        defer { schedule() }
        let trusted = AXIsProcessTrusted()
        let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        guard trusted, let center else {
            recordHealth(trusted: trusted, running: center != nil, banners: 0, unrecognised: 0)
            return
        }

        let app = AXUIElementCreateApplication(center.processIdentifier)
        let windows = AX.children(app).map(LiveNode.init)
        let scan = BannerTree.scan(windows: windows)
        let banners = scan.banners.map { ($0.id, $0.node.element) }
        recordHealth(trusted: true, running: true, banners: banners.count, unrecognised: scan.unrecognised)
        dumpIfAsked(windows, found: banners.count + scan.unrecognised)

        var live: [String: AXUIElement] = [:]
        var fresh: [EdgeNotification] = []
        for (id, element) in banners {
            live[id] = element
            guard !seenIDs.contains(id), let notification = parse(element, id: id) else { continue }
            seenIDs.insert(id)
            // Re-delivered or re-rendered banners (e.g. when Notification Center is opened)
            // get new ids; suppress identical content seen in the last 10 minutes.
            if let seen = recentContent[notification.contentKey], Date().timeIntervalSince(seen) < 600 { continue }
            recentContent[notification.contentKey] = notification.date
            if settings.ignoreApps.contains(where: { $0.caseInsensitiveCompare(notification.app) == .orderedSame }) { continue }
            fresh.append(notification)
        }
        liveBanners = live
        if !live.isEmpty { lastBanner = Date() }

        // Whatever is already on screen at launch goes into the list without a toast.
        defer { primed = true }
        guard !fresh.isEmpty else { return }
        items.insert(contentsOf: fresh.reversed(), at: 0)
        if items.count > settings.maxItems { items.removeLast(items.count - settings.maxItems) }
        if primed, let newest = fresh.last, !suppressesToast(newest) { showToast(newest) }
        pruneMemory()
    }

    private func parse(_ banner: AXUIElement, id: String) -> EdgeNotification? {
        guard let parsed = BannerTree.parse(LiveNode(element: banner)) else { return nil }
        return EdgeNotification(id: id, app: parsed.app, title: parsed.title, subtitle: parsed.subtitle, body: parsed.body, date: Date())
    }

    private func recordHealth(trusted: Bool, running: Bool, banners: Int, unrecognised: Int) {
        let new = healthTracker.record(trusted: trusted, running: running, banners: banners, unrecognised: unrecognised)
        guard new != health else { return }
        health = new
        notificationsLog.notice("\(new.detail, privacy: .public)")
    }

    /// `EDGEDECK_AX_DUMP=<file>` saves Notification Center's tree whenever a banner (or something that
    /// looks like one) is on screen, to capture a fixture for the tests. It holds the banner's text.
    private func dumpIfAsked(_ windows: [LiveNode], found: Int) {
        guard found > 0, let path = ProcessInfo.processInfo.environment["EDGEDECK_AX_DUMP"] else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(windows.map { AXSnapshot($0) }) { try? data.write(to: URL(fileURLWithPath: path)) }
    }

    private func showToast(_ notification: EdgeNotification) {
        toast = notification
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: settings.toastSeconds, repeats: false) { [weak self] _ in
            if self?.toast?.id == notification.id { self?.toast = nil }
        }
    }

    private func pruneMemory() {
        let cutoff = Date().addingTimeInterval(-600)
        recentContent = recentContent.filter { $0.value > cutoff }
        if seenIDs.count > 2000 { seenIDs = Set(liveBanners.keys) }
    }
}
