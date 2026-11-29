import XCTest
@testable import EdgeNotifications

final class BannerTreeTests: XCTestCase {
    private func fixture(_ name: String) throws -> [AXSnapshot] {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!
        return try JSONDecoder().decode([AXSnapshot].self, from: Data(contentsOf: url))
    }

    private func text(_ id: String, _ value: String) -> AXSnapshot { AXSnapshot(role: "AXStaticText", identifier: id, value: value) }

    private func banner(description: String, title: String = "", subtitle: String = "", body: String = "") -> AXSnapshot {
        AXSnapshot(role: "AXGroup", subrole: "AXNotificationCenterBanner", description: description,
                   children: [text("title", title), text("subtitle", subtitle), text("body", body)].filter { !($0.value ?? "").isEmpty })
    }

    private func window(_ children: AXSnapshot...) -> AXSnapshot { AXSnapshot(role: "AXWindow", children: children) }

    func testFindsTheBannerAndSkipsWidgetsAndTheMenuBar() throws {
        let scan = BannerTree.scan(windows: try fixture("banner"))
        XCTAssertEqual(scan.banners.map(\.id), ["A1B2C3D4-0000-4000-8000-000000000001"])
        XCTAssertEqual(scan.unrecognised, 0)
    }

    func testParsesAppTitleSubtitleAndBody() throws {
        let scan = BannerTree.scan(windows: try fixture("banner"))
        let parsed = try XCTUnwrap(BannerTree.parse(scan.banners[0].node))
        XCTAssertEqual(parsed, ParsedBanner(app: "Slack", title: "Alice", subtitle: "#general", body: "Lunch at noon?"))
    }

    func testReadsARealMacOSBanner() throws {
        // Captured from macOS 27: the banner sits inside a scroll area, beside a widgets overlay.
        let scan = BannerTree.scan(windows: try fixture("banner-real"))
        XCTAssertEqual(scan.banners.map(\.id), ["493ACC7C-D90E-4E31-84A3-595ABFF76CF3"])
        XCTAssertEqual(scan.unrecognised, 0)
        XCTAssertEqual(BannerTree.parse(scan.banners[0].node),
                       ParsedBanner(app: "Script Editor", title: "EdgeDeck test", subtitle: "Fixture subtitle", body: "Fixture body"))
    }

    func testAnEmptyScreenIsNormalAndNotSuspicious() throws {
        let scan = BannerTree.scan(windows: try fixture("no-banner"))
        XCTAssertTrue(scan.banners.isEmpty)
        XCTAssertEqual(scan.unrecognised, 0)
    }

    func testRenamedIdentifiersLeaveBannerLikeGroupsNobodyCanRead() throws {
        let scan = BannerTree.scan(windows: try fixture("banner-renamed"))
        XCTAssertTrue(scan.banners.isEmpty)
        XCTAssertEqual(scan.unrecognised, 1)
    }

    func testAContainerWithBannersInsideIsNotCountedAsUnreadable() {
        let stack = AXSnapshot(role: "AXGroup", subrole: "AXNotificationCenterAlertStack",
                               children: [banner(description: "Mail, Bob, Hi", title: "Bob", body: "Hi")])
        let scan = BannerTree.scan(windows: [window(stack)])
        XCTAssertEqual(scan.banners.count, 1)
        XCTAssertEqual(scan.unrecognised, 0)
    }

    func testOnlyWindowsAreSearchedAndOnlyTenLevelsDown() {
        var deep = banner(description: "App, T", title: "T")
        for _ in 0..<BannerTree.maxDepth { deep = AXSnapshot(role: "AXGroup", children: [deep]) }
        XCTAssertTrue(BannerTree.scan(windows: [window(deep)]).banners.isEmpty)
        let shallow = AXSnapshot(role: "AXGroup", children: [banner(description: "App, T", title: "T")])
        XCTAssertEqual(BannerTree.scan(windows: [window(shallow)]).banners.count, 1)
        XCTAssertTrue(BannerTree.scan(windows: [AXSnapshot(role: "AXMenuBar", children: [shallow])]).banners.isEmpty)
    }

    func testAppNamesMayContainCommas() throws {
        let node = banner(description: "Foo, Inc., Report ready, All done", title: "Report ready", body: "All done")
        XCTAssertEqual(BannerTree.parse(node)?.app, "Foo, Inc.")
    }

    func testTitleOnlyBodyOnlyAndNeither() {
        XCTAssertEqual(BannerTree.parse(banner(description: "Notes, Hello", title: "Hello"))?.body, "")
        XCTAssertEqual(BannerTree.parse(banner(description: "Notes, Text", body: "Text"))?.title, "")
        XCTAssertNil(BannerTree.parse(banner(description: "Notes")))
    }

    func testADescriptionThatDoesNotEndWithTheTextFallsBackToItsFirstPart() {
        let node = banner(description: "Slack, something else entirely", title: "Alice", body: "Hi")
        XCTAssertEqual(BannerTree.parse(node)?.app, "Slack")
        XCTAssertEqual(BannerTree.parse(banner(description: "", title: "Alice"))?.app, "Notification")
    }

    func testASnapshotOfATreeIsTheTree() throws {
        let tree = try fixture("banner")
        XCTAssertEqual(tree.map { AXSnapshot($0) }, tree)
        let data = try JSONEncoder().encode(tree)
        XCTAssertEqual(try JSONDecoder().decode([AXSnapshot].self, from: data), tree)
    }
}

final class NotificationHealthTests: XCTestCase {
    func testStartsUnknownAndSaysNothing() {
        XCTAssertEqual(HealthTracker().health, .unknown)
        XCTAssertNil(NotificationHealth.unknown.message)
        XCTAssertNil(NotificationHealth.ok.message)
    }

    func testAnEmptyScreenIsHealthy() {
        var tracker = HealthTracker()
        XCTAssertEqual(tracker.record(trusted: true, running: true, banners: 0, unrecognised: 0), .ok)
    }

    func testMissingAccessibilityIsReportedAtOnce() {
        var tracker = HealthTracker()
        XCTAssertEqual(tracker.record(trusted: false, running: true, banners: 0, unrecognised: 0), .needsAccessibility)
        XCTAssertNotNil(NotificationHealth.needsAccessibility.message)
    }

    func testUnreadableBannersAreReportedOnlyWhenTheyLast() {
        var tracker = HealthTracker()
        for _ in 1..<HealthTracker.confirmAfter {
            XCTAssertEqual(tracker.record(trusted: true, running: true, banners: 0, unrecognised: 1), .unknown)
        }
        XCTAssertEqual(tracker.record(trusted: true, running: true, banners: 0, unrecognised: 1), .unreadableBanners)
    }

    func testABlipDoesNotCountAndAReadableBannerRecovers() {
        var tracker = HealthTracker()
        _ = tracker.record(trusted: true, running: true, banners: 0, unrecognised: 1)
        _ = tracker.record(trusted: true, running: true, banners: 0, unrecognised: 1)
        XCTAssertEqual(tracker.record(trusted: true, running: true, banners: 1, unrecognised: 1), .ok)
        _ = tracker.record(trusted: true, running: true, banners: 0, unrecognised: 1)
        XCTAssertEqual(tracker.health, .ok)
        for _ in 0..<HealthTracker.confirmAfter { _ = tracker.record(trusted: true, running: true, banners: 0, unrecognised: 1) }
        XCTAssertEqual(tracker.health, .unreadableBanners)
        XCTAssertEqual(tracker.record(trusted: true, running: true, banners: 0, unrecognised: 0), .ok)
    }

    func testNotificationCenterMissingIsReportedOnlyWhenItLasts() {
        var tracker = HealthTracker()
        _ = tracker.record(trusted: true, running: false, banners: 0, unrecognised: 0)
        XCTAssertEqual(tracker.health, .unknown)
        _ = tracker.record(trusted: true, running: true, banners: 0, unrecognised: 0)
        for _ in 0..<HealthTracker.confirmAfter { _ = tracker.record(trusted: true, running: false, banners: 0, unrecognised: 0) }
        XCTAssertEqual(tracker.health, .notificationCenterMissing)
    }
}
