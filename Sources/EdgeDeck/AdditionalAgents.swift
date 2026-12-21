import AppKit
import EdgeAgents

/// EdgeDeck's connection to Codex and Antigravity on this Mac: the logic is in `AgentConnection`.
enum AdditionalAgentConnection {
    typealias Kind = AgentKind

    private static let live = AgentConnection(
        home: FileManager.default.homeDirectoryForCurrentUser,
        root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EdgeDeck/agents", isDirectory: true))

    static var root: URL { live.root }
    static var statuslineSnapshot: URL { live.statuslineSnapshot }
    static func events(_ kind: Kind) -> URL { live.events(kind) }
    static func installed(_ kind: Kind) -> Bool { live.installed(kind) }
    static func connected(_ kind: Kind) -> Bool { live.connected(kind) }
    static func connect(_ kind: Kind) throws -> String { try live.connect(kind) }
    static func disconnect(_ kind: Kind) throws -> String { try live.disconnect(kind) }
}

enum AdditionalAgentReader {
    /// A rollout file untouched for this long belongs to no live Codex Session.
    private static let rolloutLifetime: TimeInterval = 3600

    /// The Antigravity statusline snapshot's Quotas, read when it was last written. The snapshot is only
    /// written while Antigravity is connected and running, so it may be days old.
    static func antigravityQuota() -> [AgentQuotaUsage] {
        let url = AdditionalAgentConnection.statuslineSnapshot
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              let bytes = try? Data(contentsOf: url) else { return [] }
        return AntigravityQuota.parse(bytes, readAt: modified)
    }

    /// Codex writes rollout files even for conversations that began before Connect.
    /// Read only metadata and event kinds; prompt and transcript bodies are ignored.
    static func codexRollouts(now: Date = Date()) -> [CodexRollout] {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        let fm = FileManager.default
        let days = [now, now.addingTimeInterval(-86_400)]
        let folders = days.map { date in
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return base.appendingPathComponent(String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
        }
        var found: [String: CodexRollout] = [:]
        for folder in Set(folders) {
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for url in files where url.pathExtension == "jsonl" {
                guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      now.timeIntervalSince(modified) < rolloutLifetime,
                      let rollout = rollout(at: url, modified: modified) else { continue }
                if found[rollout.id].map({ $0.updated < modified }) ?? true { found[rollout.id] = rollout }
            }
        }
        return Array(found.values)
    }

    /// The newest Codex Quota in any rollout file, for when EdgeDeck has no Last reading yet (first
    /// launch, or Codex last ran days ago). Walks the dated folders newest first and stops at the first
    /// file that has one; gives up after `limit` files.
    static func newestCodexQuota(limit: Int = 200) -> AgentQuotaUsage? {
        let fm = FileManager.default
        let base = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        func children(_ url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        var checked = 0
        for year in children(base) {
            for month in children(year) {
                for day in children(month) {
                    let files = children(day).filter { $0.pathExtension == "jsonl" }.compactMap { url in
                        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (url, $0) }
                    }.sorted { $0.1 > $1.1 }
                    for (url, modified) in files {
                        if let quota = rollout(at: url, modified: modified)?.quota { return quota }
                        checked += 1
                        if checked >= limit { return nil }
                    }
                }
            }
        }
        return nil
    }

    /// Reads a rollout's first line and its last 256 KB.
    private static func rollout(at url: URL, modified: Date) -> CodexRollout? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var head = Data()
        while head.count < 1_048_576 && !head.contains(0x0A) {
            let chunk = handle.readData(ofLength: 16_384)
            if chunk.isEmpty { break }
            head.append(chunk)
        }
        let size = handle.seekToEndOfFile()
        handle.seek(toFileOffset: size > 262_144 ? size - 262_144 : 0)
        let tail = handle.readDataToEndOfFile()
        return CodexRollout.parse(head: head, tail: tail, modified: modified)
    }

    static func events(_ kind: AdditionalAgentConnection.Kind) -> [AgentEvent] {
        guard let bytes = try? Data(contentsOf: AdditionalAgentConnection.events(kind)),
              let content = String(data: bytes.suffix(2_000_000), encoding: .utf8) else { return [] }
        return AgentEvent.latest(in: content)
    }
}
