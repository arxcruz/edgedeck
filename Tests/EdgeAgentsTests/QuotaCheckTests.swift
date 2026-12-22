import XCTest
@testable import EdgeAgents

final class QuotaCheckTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
    private func json(_ text: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any] }

    // MARK: Answers

    func testClaudeAnswer() {
        let check = QuotaCheck(.claude(name: "work", configDir: nil), home: home)
        let answer = json(#"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"subscription_type":"pro","rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":45,"resets_at":"2027-01-15T12:00:00.123456+00:00"},"seven_day":{"utilization":25,"resets_at":null},"seven_day_opus":null}}}}"#)
        XCTAssertTrue(check.isAnswer(answer))
        XCTAssertFalse(check.isAnswer(json(#"{"type":"control_response","response":{"request_id":"start"}}"#)))
        let usage = check.parse(answer, readAt: now)
        XCTAssertEqual(usage.map(\.name), ["work"])
        XCTAssertEqual(usage[0].plan, "pro")
        XCTAssertEqual(usage[0].windows.map(\.label), ["5h", "Week"])
        XCTAssertEqual(usage[0].windows.map(\.used), [45, 25])
        XCTAssertEqual(usage[0].windows[0].resets?.timeIntervalSince1970 ?? 0, 1_800_014_400, accuracy: 1)
        XCTAssertNil(usage[0].windows[1].resets)
    }

    func testClaudeSignedOutHasNoQuota() {
        let check = QuotaCheck(.claude(name: "work", configDir: nil), home: home)
        XCTAssertEqual(check.parse(json(#"{"response":{"request_id":"usage","response":{"rate_limits_available":false,"rate_limits":null}}}"#), readAt: now), [])
        XCTAssertEqual(check.parse(json(#"{"response":{"request_id":"usage","subtype":"error","error":"Unsupported"}}"#), readAt: now), [])
    }

    func testCodexAnswer() {
        let check = QuotaCheck(.codex, home: home)
        let answer = json(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":9,"windowDurationMins":300,"resetsAt":1800003600},"secondary":{"usedPercent":2,"windowDurationMins":10080,"resetsAt":1800600000},"planType":"plus"}}}"#)
        XCTAssertTrue(check.isAnswer(answer))
        XCTAssertFalse(check.isAnswer(json(#"{"id":1,"result":{}}"#)))
        XCTAssertFalse(check.isAnswer(json(#"{"id":2,"method":"server/request"}"#)))
        XCTAssertEqual(check.parse(answer, readAt: now), [AgentQuotaUsage(name: "Codex", windows: [
            AgentQuotaWindow(label: "5h", used: 9, resets: now.addingTimeInterval(3600)),
            AgentQuotaWindow(label: "Week", used: 2, resets: now.addingTimeInterval(600_000)),
        ], readAt: now, plan: "plus", asked: true)])
        XCTAssertEqual(check.parse(json(#"{"id":2,"error":{"code":-32600,"message":"not logged in"}}"#), readAt: now), [])
    }

    func testOverTheLimitReadsAsNothingLeft() {
        let answer = json(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":103,"windowDurationMins":300}}}}"#)
        XCTAssertEqual(QuotaCheck(.codex, home: home).parse(answer, readAt: now).first?.windows.map(\.used), [100])
    }

    func testAntigravityAnswerUsesTheStatuslineFamilies() {
        let check = QuotaCheck(.antigravity, home: home)
        let answer = json(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","remaining_fraction":1,"reset_time":"2027-01-20T10:30:35Z"},{"id":"gemini-5h","remaining_fraction":0.75}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","remaining_fraction":0.5},{"id":"3p-5h","remaining_fraction":1}]}]}}}"#)
        XCTAssertTrue(check.isAnswer(answer))
        let usage = check.parse(answer, readAt: now)
        XCTAssertEqual(usage.map(\.name), ["Gemini", "Other"])
        XCTAssertEqual(usage[0].windows.map(\.used), [25, 0])
        XCTAssertEqual(usage[1].windows.map(\.used), [0, 50])
        XCTAssertEqual(usage[0].asked, true)
    }

    // MARK: Environment

    func testEnvironmentIsTheProfilesOwn() {
        let base = ["PATH": "/usr/bin:/bin", "HOME": "/Users/someone", "CLAUDE_CONFIG_DIR": "/other", "CLAUDECODE": "1",
                    "ANTHROPIC_API_KEY": "x", "CODEX_HOME": "/other"]
        let plain = QuotaCheck(.claude(name: "default", configDir: nil), home: home).environment(base)
        XCTAssertEqual(Set(plain.keys), ["PATH", "HOME", "DISABLE_AUTOUPDATER"])
        XCTAssertTrue(plain["PATH"]!.contains("/opt/homebrew/bin"))
        XCTAssertTrue(plain["PATH"]!.hasSuffix("/usr/bin:/bin"))
        let work = QuotaCheck(.claude(name: "work", configDir: home.appendingPathComponent(".claude-work")), home: home).environment(base)
        XCTAssertEqual(work["CLAUDE_CONFIG_DIR"], "/Users/someone/.claude-work")
    }

    // MARK: Running a program

    private func ask(_ script: String, input: [String] = ["hello"], timeout: TimeInterval = 5) -> [String: Any]? {
        QuotaCheck.ask(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], input: input, environment: [:],
                       directory: FileManager.default.temporaryDirectory, timeout: timeout) { $0["answer"] != nil }
    }

    func testFindsTheAnswerAmongOtherOutput() {
        XCTAssertEqual(ask(#"read x; echo noise; echo '{"other":1}'; echo "{\"answer\":\"$x\"}"; cat >/dev/null"#)?["answer"] as? String, "hello")
        // Without a final newline.
        XCTAssertEqual(ask(#"printf '{"answer":"end"}'"#)?["answer"] as? String, "end")
    }

    func testAProgramThatQuitsAtOnceIsNoAnswer() {
        XCTAssertNil(ask("exit 1", input: [String(repeating: "x", count: 200_000)]))
    }

    func testAProgramThatHangsIsStopped() {
        let started = Date()
        XCTAssertNil(ask("trap '' TERM; while :; do sleep 0.1; done", timeout: 0.3))
        XCTAssertLessThan(Date().timeIntervalSince(started), 6)
    }

    // MARK: Schedule

    func testAsksEveryFiveMinutesOrSoonerWhenItAppears() {
        var schedule = QuotaCheckSchedule()
        XCTAssertTrue(schedule.isDue(now, reading: []))
        schedule.finished(at: now, answered: true)
        XCTAssertFalse(schedule.isDue(now.addingTimeInterval(299), reading: []))
        XCTAssertTrue(schedule.isDue(now.addingTimeInterval(300), reading: []))
        XCTAssertFalse(schedule.isDue(now.addingTimeInterval(59), reading: [], appeared: true))
        XCTAssertTrue(schedule.isDue(now.addingTimeInterval(60), reading: [], appeared: true))
    }

    func testAsksOnceAWindowResets() {
        var schedule = QuotaCheckSchedule()
        schedule.finished(at: now, answered: true)
        let reading = [AgentQuotaUsage(name: "Codex", windows: [AgentQuotaWindow(label: "5h", used: 9, resets: now.addingTimeInterval(30))], readAt: now)]
        XCTAssertFalse(schedule.isDue(now.addingTimeInterval(29), reading: reading))
        XCTAssertTrue(schedule.isDue(now.addingTimeInterval(30), reading: reading))
        schedule.finished(at: now.addingTimeInterval(31), answered: true)
        XCTAssertFalse(schedule.isDue(now.addingTimeInterval(60), reading: reading))
    }

    func testFailuresWaitLongerUpToHalfAnHour() {
        var schedule = QuotaCheckSchedule()
        schedule.finished(at: now, answered: false)
        XCTAssertFalse(schedule.isDue(now.addingTimeInterval(299), reading: [], appeared: true))
        XCTAssertTrue(schedule.isDue(now.addingTimeInterval(300), reading: []))
        schedule.finished(at: now, answered: false)
        XCTAssertFalse(schedule.isDue(now.addingTimeInterval(599), reading: []))
        for _ in 0..<20 { schedule.finished(at: now, answered: false) }
        XCTAssertFalse(schedule.isDue(now.addingTimeInterval(1799), reading: []))
        XCTAssertTrue(schedule.isDue(now.addingTimeInterval(1800), reading: []))
    }

    // MARK: Readings

    private func reading(_ used: Double, at offset: TimeInterval, asked: Bool, plan: String? = nil) -> [AgentQuotaUsage] {
        [AgentQuotaUsage(name: "Codex", windows: [AgentQuotaWindow(label: "5h", used: used, resets: nil)],
                         readAt: now.addingTimeInterval(offset), plan: plan, asked: asked ? true : nil)]
    }

    func testAnAnswerOutranksWhatIsOnDiskForAWhileAndKeepsItsPlan() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("quota-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = QuotaReadings(url: url)
        XCTAssertTrue(store.update("codex", reading(9, at: 0, asked: true, plan: "plus")))
        XCTAssertFalse(store.update("codex", reading(35, at: 60, asked: false)))
        XCTAssertTrue(store.update("codex", reading(10, at: 300, asked: true, plan: "plus")))
        XCTAssertTrue(store.update("codex", reading(12, at: 300 + 901, asked: false)))
        XCTAssertEqual(QuotaReadings(url: url)["codex"].first?.plan, "plus")
        XCTAssertEqual(QuotaReadings(url: url)["codex"].first?.windows.first?.used, 12)
    }

    func testAnAnswerReplacesASlightlyNewerDiskReadingButNotAMuchNewerOne() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("quota-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = QuotaReadings(url: url)
        store.update("codex", reading(35, at: 0, asked: false))
        XCTAssertFalse(store.update("codex", reading(9, at: -600, asked: true)))
        XCTAssertTrue(store.update("codex", reading(9, at: -30, asked: true)))
    }

    func testReadingsSavedByEarlierVersionsStillLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("quota-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"codex":[{"name":"Codex","readAt":1800000000,"windows":[{"label":"5h","used":35,"resets":1800003600}]}]}"#.utf8).write(to: url)
        let loaded = QuotaReadings(url: url)["codex"]
        XCTAssertEqual(loaded.first?.windows.first?.used, 35)
        XCTAssertNil(loaded.first?.plan)
    }

    func testWhatIsLeftOfTheAllowanceAndOfTheTime() {
        let shown = AgentQuotaUsage(name: "Claude", windows: [
            AgentQuotaWindow(label: "5h", used: 44, resets: now.addingTimeInterval(92 * 60)),
            AgentQuotaWindow(label: "Week", used: 25, resets: nil),
        ], readAt: now).shown(now: now)
        XCTAssertEqual(shown[0].left, 56)
        XCTAssertEqual(shown[0].timeLeft(now: now) ?? 0, 92.0 / 300, accuracy: 0.001)
        XCTAssertNil(shown[1].timeLeft(now: now))
    }
}
