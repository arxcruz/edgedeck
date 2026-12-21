import AppKit
import EdgeAgents
import SwiftUI

private final class AIQuotaPageState: ObservableObject {
    @Published var showingQuotas = ProcessInfo.processInfo.environment["EDGEDECK_SNAPSHOT_AI_QUOTAS"] == "1"
    @Published var angle: Double = ProcessInfo.processInfo.environment["EDGEDECK_SNAPSHOT_AI_QUOTAS"] == "1" ? 180 : 0
}

/// Live coding agent sessions, plus available local usage summaries.
struct AIWidget: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIModel
    let widget: WidgetConfig
    @StateObject private var quotaPage = AIQuotaPageState()

    private let rowHeight: CGFloat = 64
    private let spacing: CGFloat = 8

    private var visible: Bool {
        model.currentPage.widgets.contains { $0.id == widget.id } && model.guest.current == nil && !model.player.isOpen
    }

    private var hasUsage: Bool {
        !ai.quotaRows.isEmpty || (ai.openCodeUsage?.messages ?? 0) > 0
    }

    private var tapToFlip: Bool {
        model.config.ai.quotaPresentation == .tapToFlip && hasUsage
    }

    var body: some View {
        Group {
            if tapToFlip {
                FlipCard(angle: quotaPage.angle, front: sessionsFace, back: quotasFace)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        quotaPage.showingQuotas.toggle()
                        withAnimation(.easeInOut(duration: 0.4)) { quotaPage.angle += 180 }
                    }
            } else {
                standardFace
            }
        }
        .onAppear { ai.setVisible(widget.id, visible) }
        .onChange(of: visible) { _, now in ai.setVisible(widget.id, now) }
        .onChange(of: model.config.ai.quotaPresentation) { _, _ in
            quotaPage.angle = quotaPage.showingQuotas ? 180 : 0
        }
        .onDisappear { ai.setVisible(widget.id, false) }
    }

    private var standardFace: some View {
        Tile(title: widget.title ?? "AI Agents", symbol: WidgetKind.ai.symbol, accent: Theme.accent(for: .ai)) {
            VStack(spacing: 10) {
                if ai.needsConnect && !ai.profiles.isEmpty { connectBanner }
                if model.config.ai.quotaPresentation == .split && hasUsage {
                    viewPicker
                    if quotaPage.showingQuotas {
                        fittedUsage
                    } else { sessions }
                } else if hasUsage {
                    // Together: only the Quota rows that fit in under half the space, so Sessions keep room;
                    // the rest are on the other layouts.
                    GeometryReader { geo in
                        VStack(spacing: 10) {
                            usage(maxRows: max(1, Int((geo.size.height * 0.45 - 20) / 31)))
                            sessions
                        }
                    }
                } else {
                    sessions
                }
            }
        }
    }

    private var sessionsFace: some View {
        Tile(title: widget.title ?? "AI Agents", symbol: WidgetKind.ai.symbol, accent: Theme.accent(for: .ai)) {
            VStack(spacing: 10) {
                if ai.needsConnect && !ai.profiles.isEmpty { connectBanner }
                sessions
            }
        }
    }

    private var quotasFace: some View {
        Tile(title: "AI Quotas", symbol: "chart.bar.fill", accent: Theme.accent(for: .ai)) {
            fittedUsage
        }
    }

    private var viewPicker: some View {
        HStack(spacing: 8) {
            viewChoice("Sessions", symbol: "rectangle.stack.fill", selected: !quotaPage.showingQuotas) {
                quotaPage.showingQuotas = false
            }
            viewChoice("Quotas", symbol: "chart.bar.fill", selected: quotaPage.showingQuotas) {
                quotaPage.showingQuotas = true
            }
            Spacer(minLength: 0)
        }
    }

    private func viewChoice(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(selected ? Color.black : Color.white)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(selected ? Theme.accent(for: .ai) : Theme.tileRaised, in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }

    private var connectBanner: some View {
        Button { ai.connectEditorOpen = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "link.badge.plus").font(.system(size: 18, weight: .semibold))
                Text("Connect Claude for plan usage and tool details")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text("Connect").font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Theme.accent(for: .ai), in: Capsule())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 48)
            .background(Theme.accent(for: .ai).opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    /// The Quotas alone (Separate, or the back of Tap to flip): rows grow with the space, like the
    /// Launcher's buttons, up to 2.5× their size. A tall tile puts each row's bars under its name, at
    /// full width, when that lets them grow more. With too many rows to fit they scroll at normal size.
    private var fittedUsage: some View {
        GeometryReader { geo in
            let rows = CGFloat(max(1, ai.quotaRows.count + ((ai.openCodeUsage?.messages ?? 0) > 0 ? 1 : 0)))
            let (w, h) = (geo.size.width, geo.size.height)
            // One line: a row is about 30 pt tall (plus 6 apart) and needs 360 pt of width.
            // Stacked: about 58 pt tall and 270 pt wide. 20 pt of padding around the block.
            let oneLine = min((h - 4) / (rows * 36 + 14), w / 360)
            let stackedScale = min((h - 4) / (rows * 60 + 14), w / 270)
            let stacked = stackedScale > max(1, oneLine)
            let scale = min(2.5, max(1, stacked ? stackedScale : oneLine))
            ScrollView { usage(scale: scale, stacked: stacked) }
                .scrollDisabled(scale > 1)
        }
    }

    /// Claude, Codex, Antigravity's model families, then OpenCode; at most `maxRows` of them, drawn
    /// `scale` times their normal size, `stacked` with the bars under the name.
    private func usage(maxRows: Int = .max, scale: CGFloat = 1, stacked: Bool = false) -> some View {
        let showOpenCode = (ai.openCodeUsage?.messages ?? 0) > 0
        let quotaRows = Array(ai.quotaRows.prefix(maxRows))
        let claudeRows = ai.quotaRows.filter { $0.tool == .claude }.count
        return TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(spacing: (stacked ? 10 : 6) * scale) {
                ForEach(quotaRows) { row in
                    quotaRow(row, title: row.tool == .claude && claudeRows <= 1 && ai.profiles.count <= 1 ? "Claude" : row.usage.name,
                             now: context.date, scale: scale, stacked: stacked)
                }
                if showOpenCode && quotaRows.count < maxRows, let oc = ai.openCodeUsage {
                    let today = Text("Today  \(Self.tokens(oc.tokens)) tokens · \(oc.messages) replies" + (model.config.ai.showCost ? String(format: " · $%.2f", oc.cost) : ""))
                        .font(.system(size: 13 * scale, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                    rowLayout(stacked: stacked, scale: scale) {
                        rowName(OpenCodeIcon(size: 22 * scale), "OpenCode", scale: scale, fixedWidth: !stacked)
                    } detail: {
                        today
                        Spacer(minLength: 0)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(10 * scale)
            .background(Theme.tileRaised.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func quotaRow(_ row: QuotaRow, title: String, now: Date, scale: CGFloat, stacked: Bool) -> some View {
        rowLayout(stacked: stacked, scale: scale) {
            Group {
                switch row.tool {
                case .claude: rowName(AppIcon(image: AppLocator.icon(for: "com.anthropic.claudefordesktop"), size: 22 * scale), title, scale: scale, fixedWidth: !stacked)
                case .codex: rowName(VendorGlyph(codex: true, size: 22 * scale), title, scale: scale, fixedWidth: !stacked)
                case .antigravity: rowName(VendorGlyph(codex: false, size: 22 * scale), title, scale: scale, fixedWidth: !stacked)
                }
            }
        } detail: {
            ForEach(row.usage.shown(now: now), id: \.label) { window in
                LimitBar(window: window, now: now, scale: scale)
            }
        }
    }

    /// The icon and name of a row.
    private func rowName(_ icon: some View, _ title: String, scale: CGFloat, fixedWidth: Bool) -> some View {
        HStack(spacing: 10 * scale) {
            icon
            Text(title)
                .font(.system(size: 14 * scale, weight: .bold, design: .rounded))
                .lineLimit(1)
                .frame(width: fixedWidth ? 74 * scale : nil, alignment: .leading)
            if !fixedWidth { Spacer(minLength: 0) }
        }
    }

    /// A row's name beside its details, or above them.
    @ViewBuilder
    private func rowLayout(stacked: Bool, scale: CGFloat, @ViewBuilder name: () -> some View, @ViewBuilder detail: () -> some View) -> some View {
        if stacked {
            VStack(alignment: .leading, spacing: 4 * scale) {
                name()
                HStack(spacing: 10 * scale) { detail() }
            }
        } else {
            HStack(spacing: 10 * scale) {
                name()
                detail()
            }
        }
    }

    @ViewBuilder
    private var sessions: some View {
        if ai.sessions.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 30))
                Text("No agents running").font(.system(size: 16, weight: .medium, design: .rounded))
                Text("Claude, OpenCode, Codex and Antigravity sessions show up here").font(.system(size: 13, design: .rounded))
            }
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geo in
                let fitsAll = CGFloat(ai.sessions.count) * (rowHeight + spacing) - spacing <= geo.size.height
                let perPage = max(1, Int((geo.size.height - 44 + spacing) / (rowHeight + spacing)))
                Pager(items: ai.sessions, perPage: fitsAll ? ai.sessions.count : perPage) { page in
                    VStack(spacing: spacing) {
                        ForEach(page) { AgentRow(session: $0, height: rowHeight) }
                    }
                }
            }
        }
    }

    static func tokens(_ n: Int) -> String {
        switch n {
        case 1_000_000...: String(format: "%.1fM", Double(n) / 1_000_000)
        case 1_000...: String(format: "%.0fk", Double(n) / 1_000)
        default: "\(n)"
        }
    }
}

/// Icon and title close together, for a small trailing detail.
private struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) { configuration.icon; configuration.title }
    }
}

/// One Quota window: used percentage and when it resets. A window whose reset has passed says
/// "reset"; a Stale one is dimmed and says how old it is.
private struct LimitBar: View {
    let window: ShownQuotaWindow
    let now: Date
    var scale: CGFloat = 1

    var body: some View {
        let value = window.used / 100
        let color = Theme.load(value)
        VStack(alignment: .leading, spacing: 3 * scale) {
            HStack(spacing: 4 * scale) {
                Text(window.label).foregroundStyle(Theme.secondaryText).fixedSize()
                Text("\(Int(window.used.rounded()))%").foregroundStyle(.white).fixedSize()
                Spacer(minLength: 0)
                Group {
                    if window.isReset {
                        Text("reset")
                    } else if let since = window.staleSince {
                        Text(Self.age(now.timeIntervalSince(since)))
                    } else if let resets = window.resets {
                        // "↻ 21:30" today, else "↻ Mon" (no window is longer than a week): short enough not to be cut off.
                        Label(Calendar.current.isDateInToday(resets) ? resets.formatted(date: .omitted, time: .shortened)
                                : resets.formatted(.dateTime.weekday(.abbreviated)), systemImage: "arrow.clockwise")
                            .labelStyle(CompactLabel())
                    }
                }
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
            }
            .font(.system(size: 12 * scale, weight: .semibold, design: .rounded))
            .monospacedDigit()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(color).frame(width: max(6 * scale, geo.size.width * min(value, 1)))
                }
            }
            .frame(height: 6 * scale)
        }
        .opacity(window.staleSince == nil ? 1 : 0.5)
    }

    /// "3h ago", "4d ago".
    static func age(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds / 3600)
        return hours < 24 ? "\(max(1, hours))h ago" : "\(hours / 24)d ago"
    }
}

private struct AgentRow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIModel
    let session: AgentSession
    let height: CGFloat

    var body: some View {
        let color = Color(hex: session.state.color)
        let needsYou = session.state.needsYou
        Button { ai.focus(session) } label: {
            HStack(spacing: 12) {
                Group {
                    if session.tool == .claude {
                        AppIcon(image: AppLocator.icon(for: "com.anthropic.claudefordesktop"), size: 36)
                    } else if session.tool == .opencode {
                        OpenCodeIcon(size: 36)
                    } else {
                        VendorGlyph(codex: session.tool == .codex, size: 36)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(session.project.isEmpty ? "—" : session.project)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        if let profile = session.profile {
                            Text(profile)
                                .font(.system(size: 11, weight: .heavy, design: .rounded))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                HStack(spacing: 6) {
                    Image(systemName: session.state.symbol).font(.system(size: 13, weight: .bold))
                    Text(session.state.label).font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(1)
                }
                .foregroundStyle(session.state == .idle ? Theme.secondaryText : color)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(color.opacity(session.state == .idle ? 0.12 : 0.2), in: Capsule())
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    Text(Self.elapsed(since: session.since, now: context.date))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 36, alignment: .trailing)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(Theme.tileRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                if needsYou {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    private var subtitle: String {
        var parts: [String] = []
        if let title = session.title, !title.isEmpty { parts.append(title) }
        if let agent = session.agent, !agent.isEmpty { parts.append(agent) }
        if case .needsYou(let tool?) = session.state { parts.append("approve \(tool)") }
        if let context = session.contextPercent { parts.append("context \(Int(context.rounded()))%") }
        if model.config.ai.showCost, let cost = session.cost {
            // Claude on a plan isn't billed per token: its cost is an estimate at API prices.
            parts.append((session.tool == .claude ? "≈" : "") + String(format: "$%.2f", cost))
        }
        if parts.isEmpty {
            let label = switch session.tool {
            case .claude: "Claude Code"
            case .opencode: "OpenCode"
            case .codex: "Codex"
            case .antigravity: "Antigravity"
            }
            parts.append(label)
        }
        return parts.joined(separator: " · ")
    }

    static func elapsed(since: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(since)))
        switch s {
        case ..<10: return "now"
        case ..<60: return "\(s)s"
        case ..<3600: return "\(s / 60)m"
        case ..<86_400: return "\(s / 3600)h"
        default: return "\(s / 86_400)d"
        }
    }
}

/// OpenCode has no app icon to borrow; a terminal-style badge stands in.
private struct OpenCodeIcon: View {
    let size: CGFloat

    var body: some View {
        Text("oc")
            .font(.system(size: size * 0.42, weight: .heavy, design: .monospaced))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [Color(hex: "#3A3A3C"), Color(hex: "#1C1C1E")], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(Color.white.opacity(0.2)))
    }
}

// MARK: Connect editor

/// Full-screen agent connections and their connect / disconnect controls.
struct ConnectEditor: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: WidgetKind.ai.symbol).foregroundStyle(Theme.accent(for: .ai))
                Text("Connect agents").font(.system(size: 20, weight: .bold, design: .rounded))
                Text("Connect local agent hooks for live Session details. Existing settings are backed up. Nothing leaves this Mac.")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                Spacer()
                Button {
                    ai.connectEditorOpen = false
                    ai.connectionMessage = nil
                } label: {
                    Text("Done")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(width: 110, height: 44)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(PressableStyle())
            }

            if ai.profiles.isEmpty {
                Text("No Claude Code profiles found (looked for ~/.claude and ~/.claude-*).")
                    .foregroundStyle(Theme.secondaryText)
            }

            HStack(spacing: 14) {
                Button { model.addClaudeFolder() } label: {
                    Label("Add folder…", systemImage: "folder.badge.plus")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(Theme.tileRaised, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
                Text("Using CLAUDE_CONFIG_DIR? Start a session once and it appears here, or tap Add folder… (opens on the Mac's screen).")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 560), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(ai.profiles) { profile in
                    ProfileCard(profile: profile, status: ai.connectionStatus[profile.key])
                }
                if let status = ai.openCodeStatus { OpenCodeCard(status: status) }
                ForEach(AdditionalAgentConnection.Kind.allCases, id: \.self) { kind in
                    if let connected = ai.additionalStatus[kind] {
                        HStack(spacing: 14) {
                            Text(kind == .codex ? "Codex" : "Antigravity")
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                            Text(connected ? "Connected" : "Hooks available")
                                .foregroundStyle(Theme.secondaryText)
                            Spacer()
                            Button(connected ? "Disconnect" : "Connect") {
                                let done = connected ? ai.disconnectAdditional(kind) : ai.connectAdditional(kind)
                                // Codex's Quota needs no Connect; Disconnect is how its row is removed.
                                if done && kind == .codex { model.configStore.update { $0.ai.hideCodexQuota = connected } }
                            }
                            .buttonStyle(PressableStyle())
                        }
                        .padding(18)
                        .background(Theme.tileRaised, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }

            if !ai.hiddenProfiles.isEmpty {
                HStack(spacing: 10) {
                    Text("Hidden:")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                    ForEach(ai.hiddenProfiles) { profile in
                        Button { model.showProfile(profile) } label: {
                            Label("Show \(profile.name)", systemImage: "eye")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 44)
                                .background(Theme.tileRaised, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }

            toastSetting
            costSetting
            quotaPresentationSetting

            if let message = ai.connectionMessage {
                Text(message)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.tileRaised, in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .onAppear { ai.refreshProfiles() }
    }

    // Settings here are app-wide, not per Widget: they're about Sessions, so two AI Widgets can't disagree.

    private var toastSetting: some View {
        setting(on: model.config.ai.toastOnNeedsYou, symbol: AgentState.needsYou(nil).symbol, color: AgentState.needsYou(nil).color,
                title: "Toast when a Session needs you", detail: "Requires a connected agent and a reliable permission signal.") {
            $0.ai.toastOnNeedsYou.toggle()
        }
    }

    private var costSetting: some View {
        setting(on: model.config.ai.showCost, symbol: "dollarsign.circle.fill", color: "#30D158",
                title: "Show cost", detail: "Each Session's cost so far. Claude's (≈) is an estimate at API prices; connected profiles only.") {
            $0.ai.showCost.toggle()
        }
    }

    private var quotaPresentationSetting: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Quota layout", systemImage: "rectangle.on.rectangle")
                .font(.system(size: 17, weight: .bold, design: .rounded))
            HStack(spacing: 8) {
                quotaOption(.inline, title: "Together", detail: "Sessions + quotas")
                quotaOption(.split, title: "Separate", detail: "Switch with buttons")
                quotaOption(.tapToFlip, title: "Tap to flip", detail: "Flip whole widget")
            }
        }
        .padding(14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(Theme.tileRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func quotaOption(_ mode: AIQuotaPresentation, title: String, detail: String) -> some View {
        let selected = model.config.ai.quotaPresentation == mode
        return Button {
            model.configStore.update { $0.ai.quotaPresentation = mode }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .bold, design: .rounded))
                Text(detail).font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(selected ? Color.black.opacity(0.65) : Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? .black : .white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(selected ? Theme.accent(for: .ai) : Theme.tile, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    private func setting(on: Bool, symbol: String, color: String, title: String, detail: String,
                         toggle: @escaping (inout AppConfig) -> Void) -> some View {
        Button {
            model.configStore.update(toggle)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color(hex: color))
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(detail)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 8)
                Text(on ? "On" : "Off")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(on ? .black : .white)
                    .frame(width: 88, height: 44)
                    .background(on ? Theme.accent(for: .ai) : Theme.tile, in: Capsule())
            }
            .padding(14)
            .frame(maxWidth: 560, alignment: .leading)
            .background(Theme.tileRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

private struct ProfileCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIModel
    let profile: ClaudeProfile
    let status: ClaudeConnection.Status?

    var body: some View {
        let connected = status?.connected ?? false
        HStack(spacing: 14) {
            AppIcon(image: AppLocator.icon(for: "com.anthropic.claudefordesktop"), size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.name).font(.system(size: 17, weight: .bold, design: .rounded))
                Text(profile.directory.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                HStack(spacing: 8) {
                    Check(label: "Statusline", on: status?.statusline ?? false)
                    Check(label: "Hooks", on: status?.hooks ?? false)
                    if status?.settingsExists == false { Check(label: "no settings.json yet", on: false) }
                }
            }
            Spacer(minLength: 8)
            Button { model.hideProfile(profile) } label: {
                pill(status?.hooks == true || status?.statusline == true ? "Disconnect & hide" : "Hide", fill: Theme.tile, text: Theme.secondaryText)
            }
            .buttonStyle(PressableStyle())
            if connected {
                Button { ai.disconnect(profile) } label: { pill("Disconnect", fill: Theme.tile, text: .white) }
                    .buttonStyle(PressableStyle())
            } else {
                Button { ai.connect(profile) } label: {
                    pill(status?.statusline == true || status?.hooks == true ? "Reconnect" : "Connect", fill: Theme.accent(for: .ai), text: .black)
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(14)
        .background(Theme.tileRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(connected ? Color(hex: "#30D158").opacity(0.6) : .clear, lineWidth: 1.5))
    }

    private func pill(_ title: String, fill: Color, text: Color) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(text)
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
    }
}

private struct OpenCodeCard: View {
    @EnvironmentObject var ai: AIModel
    let status: OpenCodeConnection.Status

    var body: some View {
        let connected = status == .connected
        HStack(spacing: 14) {
            OpenCodeIcon(size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text("OpenCode").font(.system(size: 17, weight: .bold, design: .rounded))
                Text(OpenCodeConnection.pluginURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                Check(label: status == .outdated ? "Plugin (outdated)" : "Plugin", on: connected)
            }
            Spacer(minLength: 8)
            if connected {
                Button { ai.disconnectOpenCode() } label: { pill("Disconnect", fill: Theme.tile, text: .white) }
                    .buttonStyle(PressableStyle())
            } else {
                Button { ai.connectOpenCode() } label: {
                    pill(status == .outdated ? "Reconnect" : "Connect", fill: Theme.accent(for: .ai), text: .black)
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(14)
        .background(Theme.tileRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(connected ? Color(hex: "#30D158").opacity(0.6) : .clear, lineWidth: 1.5))
    }

    private func pill(_ title: String, fill: Color, text: Color) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(text)
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
    }
}

private struct Check: View {
    let label: String
    let on: Bool

    var body: some View {
        Label(label, systemImage: on ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(on ? Color(hex: "#30D158") : Theme.secondaryText)
    }
}


/// The Codex or Antigravity app's own icon, or the two-letter mark when that app isn't installed.
struct VendorGlyph: View {
    let codex: Bool
    let size: CGFloat

    var body: some View {
        if let image = AppLocator.icon(for: codex ? "com.openai.codex" : "com.google.antigravity") {
            AppIcon(image: image, size: size)
        } else {
            Text(codex ? "Cx" : "Ag")
                .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
                .frame(width: size, height: size)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: size / 4))
        }
    }
}
