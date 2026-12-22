import Foundation

/// Asks an Agent tool's own command-line program how much of its plan is used. The program signs in and
/// talks to its provider by itself; EdgeDeck sends no prompt and never sees a credential.
public struct QuotaCheck: Sendable {
    public enum Tool: Equatable, Sendable {
        /// `configDir` is the Profile's folder, nil for the default `~/.claude`; `name` titles its row.
        case claude(name: String, configDir: URL?)
        case codex
        case antigravity
    }

    public let tool: Tool
    public let home: URL

    public init(_ tool: Tool, home: URL) {
        self.tool = tool
        self.home = home
    }

    // MARK: Which program

    /// Where command-line tools live. An app opened from the Finder doesn't get the shell's PATH.
    var searchFolders: [String] {
        let own = [".local/bin", ".npm-global/bin", ".bun/bin", ".volta/bin"].map { home.appendingPathComponent($0).path }
        return own.prefix(1) + ["/opt/homebrew/bin", "/usr/local/bin"] + own.dropFirst()
    }

    var candidates: [String] {
        let (name, bundled): (String, [String]) = switch tool {
        case .claude: ("claude", [home.appendingPathComponent(".claude/local/claude").path])
        case .codex: ("codex", ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                                "/Applications/Codex.app/Contents/Resources/codex"])
        case .antigravity: ("agy", [])
        }
        return searchFolders.map { $0 + "/" + name } + bundled
    }

    public var executable: URL? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// The program's environment: settings of an agent that happened to launch EdgeDeck are left out, so
    /// the answer is always about this tool's own sign-in.
    func environment(_ base: [String: String]) -> [String: String] {
        var environment = base.filter { entry in
            !["CLAUDE", "ANTHROPIC_", "CODEX_"].contains { entry.key.hasPrefix($0) }
        }
        environment["PATH"] = (searchFolders + [base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        if case .claude(_, let configDir) = tool {
            environment["DISABLE_AUTOUPDATER"] = "1"
            if let configDir { environment["CLAUDE_CONFIG_DIR"] = configDir.path }
        }
        return environment
    }

    // MARK: The question

    var arguments: [String] {
        switch tool {
        case .claude:
            // No tools, MCP servers, hooks or saved session: only the control request below is answered.
            ["--print", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json",
             "--no-session-persistence", "--tools", "", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
             "--setting-sources", "", "--settings", #"{"disableAllHooks":true}"#]
        case .codex: ["app-server"]
        case .antigravity: ["usage", "--json"]
        }
    }

    var input: [String] {
        switch tool {
        case .claude: [
            #"{"type":"control_request","request_id":"start","request":{"subtype":"initialize"}}"#,
            #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage","skip_behaviors":true}}"#,
        ]
        case .codex: [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"edgedeck","title":"EdgeDeck","version":"1"}}}"#,
            #"{"method":"initialized"}"#,
            #"{"id":2,"method":"account/rateLimits/read","params":{}}"#,
        ]
        case .antigravity: []
        }
    }

    /// Whether a line of output is the answer (an error counts: nothing better will follow).
    func isAnswer(_ line: [String: Any]) -> Bool {
        switch tool {
        case .claude: (line["response"] as? [String: Any])?["request_id"] as? String == "usage"
        case .codex: (line["id"] as? NSNumber)?.intValue == 2 && line["method"] == nil
        case .antigravity: line["command"] != nil
        }
    }

    // MARK: The answer

    /// The Quotas in the answer; empty when signed out, without a plan, or not understood.
    func parse(_ answer: [String: Any], readAt: Date) -> [AgentQuotaUsage] {
        switch tool {
        case .claude(let name, _):
            guard let result = (answer["response"] as? [String: Any])?["response"] as? [String: Any],
                  let limits = result["rate_limits"] as? [String: Any] else { return [] }
            return usage(name, plan: result["subscription_type"], readAt: readAt, [("five_hour", "5h"), ("seven_day", "Week")].compactMap { key, label in
                guard let window = limits[key] as? [String: Any] else { return nil }
                return Self.window(label, used: window["utilization"], resets: (window["resets_at"] as? String).flatMap(Self.date))
            })
        case .codex:
            guard let limits = (answer["result"] as? [String: Any])?["rateLimits"] as? [String: Any] else { return [] }
            return usage("Codex", plan: limits["planType"], readAt: readAt, ["primary", "secondary"].compactMap { key in
                guard let window = limits[key] as? [String: Any],
                      let label = [300: "5h", 10_080: "Week"][(window["windowDurationMins"] as? NSNumber)?.intValue ?? 0] else { return nil }
                return Self.window(label, used: window["usedPercent"],
                                   resets: (window["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
            })
        case .antigravity:
            guard let data = (answer["command"] as? [String: Any])?["data"] as? [String: Any],
                  let groups = data["groups"] as? [[String: Any]] else { return [] }
            var buckets: [String: Any] = [:]
            for bucket in groups.flatMap({ $0["buckets"] as? [[String: Any]] ?? [] }) {
                if let id = bucket["id"] as? String { buckets[id] = bucket }
            }
            return AntigravityQuota.families(buckets, readAt: readAt, asked: true)
        }
    }

    private func usage(_ name: String, plan: Any?, readAt: Date, _ windows: [AgentQuotaWindow]) -> [AgentQuotaUsage] {
        windows.isEmpty ? [] : [AgentQuotaUsage(name: name, windows: windows, readAt: readAt, plan: plan as? String, asked: true)]
    }

    private static func window(_ label: String, used: Any?, resets: Date?) -> AgentQuotaWindow? {
        // A plan can go slightly over its limit: nothing is left, and the window still shows.
        guard let used = (used as? NSNumber)?.doubleValue, used >= 0 else { return nil }
        return AgentQuotaWindow(label: label, used: min(100, used), resets: resets)
    }

    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// Claude Code answers from its saved copy when it can't reach the account, so its answer is only as
    /// new as that copy.
    private func answeredAt(_ now: Date) -> Date {
        guard case .claude(_, let configDir) = tool,
              let data = try? Data(contentsOf: (configDir ?? home).appendingPathComponent(".claude.json")),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let saved = json["cachedUsageUtilization"] as? [String: Any],
              let milliseconds = (saved["fetchedAtMs"] as? NSNumber)?.doubleValue else { return now }
        return min(now, Date(timeIntervalSince1970: milliseconds / 1000))
    }

    // MARK: Running it

    /// Runs the check in `directory` and waits for it, `timeout` seconds at most. Empty when there is no
    /// answer. Never call it on the main thread.
    public func run(in directory: URL, timeout: TimeInterval = 45) -> [AgentQuotaUsage] {
        guard let executable,
              let answer = Self.ask(executable, arguments: arguments, input: input,
                                    environment: environment(ProcessInfo.processInfo.environment),
                                    directory: directory, timeout: timeout, isAnswer: isAnswer) else { return [] }
        return parse(answer, readAt: answeredAt(Date()))
    }

    /// Starts a program, writes `input` a line at a time, and returns the first JSON line that is the
    /// answer. The program has ended by the time this returns.
    static func ask(_ executable: URL, arguments: [String], input: [String], environment: [String: String],
                    directory: URL, timeout: TimeInterval, isAnswer: ([String: Any]) -> Bool) -> [String: Any]? {
        let process = Process()
        let (stdin, stdout) = (Pipe(), Pipe())
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        // Writing to a program that already quit must fail, not kill EdgeDeck with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return nil }
        defer {
            try? stdin.fileHandleForWriting.close()
            if ended.wait(timeout: .now() + 2) == .timedOut {
                process.terminate()
                if ended.wait(timeout: .now() + 1) == .timedOut {
                    kill(process.processIdentifier, SIGKILL)
                    ended.wait()
                }
            }
        }
        if !input.isEmpty {
            try? stdin.fileHandleForWriting.write(contentsOf: Data((input.joined(separator: "\n") + "\n").utf8))
        }

        let output = stdout.fileHandleForReading.fileDescriptor
        let deadline = Date().addingTimeInterval(timeout)
        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            // Waits on the pipe itself: a helper the program leaves behind can hold it open for ever.
            let left = deadline.timeIntervalSinceNow
            var descriptor = pollfd(fd: output, events: Int16(POLLIN), revents: 0)
            guard left > 0 else { return nil }
            let ready = poll(&descriptor, 1, Int32((left * 1000).rounded(.up)))
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { return nil }
            let count = read(output, &chunk, chunk.count)
            if count > 0 { pending.append(contentsOf: chunk[0..<count]) }
            while let end = count > 0 ? pending.firstIndex(of: 0x0A) : (pending.isEmpty ? nil : pending.endIndex) {
                let line = Data(pending[pending.startIndex..<end])
                pending = end < pending.endIndex ? Data(pending[pending.index(after: end)...]) : Data()
                if let json = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], isAnswer(json) { return json }
            }
            if count <= 0 { return nil }
        }
    }
}

/// When a tool may be asked again.
public struct QuotaCheckSchedule: Equatable, Sendable {
    public static let interval: TimeInterval = 5 * 60
    /// A widget coming on screen asks sooner, but not on every Page turn.
    public static let appearInterval: TimeInterval = 60
    public static let longestWait: TimeInterval = 30 * 60

    private var asked: Date?
    private var failures = 0

    public init() {}

    public mutating func finished(at now: Date, answered: Bool) {
        asked = now
        failures = answered ? 0 : failures + 1
    }

    /// Every 5 minutes, and as soon as a window of `reading` resets. Each check in a row without an answer
    /// (signed out, offline) doubles the wait, up to half an hour.
    public func isDue(_ now: Date, reading: [AgentQuotaUsage], appeared: Bool = false) -> Bool {
        guard let asked, asked <= now else { return true }
        let waited = now.timeIntervalSince(asked)
        guard failures == 0 else {
            return waited >= min(Self.longestWait, Self.interval * pow(2, Double(min(failures, 10) - 1)))
        }
        if waited >= (appeared ? Self.appearInterval : Self.interval) { return true }
        return reading.flatMap(\.windows).contains { window in
            window.resets.map { $0 > asked && $0 <= now } ?? false
        }
    }
}
