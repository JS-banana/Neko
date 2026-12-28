import SwiftUI

extension EnvironmentValues {
    var nekoReduceMotion: Bool {
        accessibilityReduceMotion || Layout.previewReducedMotion
    }
}

enum Layout {
    #if DEBUG
        nonisolated static let previewReducedMotion = ProcessInfo.processInfo.environment["NEKO_MOTION"] == "reduced"
    #else
        nonisolated static let previewReducedMotion = false
    #endif
    static let minWidth: CGFloat = 868
    static let minHeight: CGFloat = 590
    static let window = CGSize(width: 1100, height: 805)
    static let tiny: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let regular: CGFloat = 16
    static let large: CGFloat = 20
    static let section: CGFloat = 24
    static let inset: CGFloat = 32
    static let corner: CGFloat = 16
    static let sidebar: CGFloat = 194
    static let maxDetail: CGFloat = 1060
    static let symbol: CGFloat = 20
    static let compactSymbol: CGFloat = 16
    static let chartHeight: CGFloat = 134
    static let amountWidth: CGFloat = 104
    static let tokenWidth: CGFloat = 96
    static let selectorWidth: CGFloat = 132
    static let hero: Font = .system(size: 54, weight: .bold).monospacedDigit()
    static let heroUnit: Font = .system(size: 25, weight: .semibold)
    static let reading: Font = .system(size: 46, weight: .bold).monospacedDigit()
    static let buttonSize: CGFloat = 32
    static let inspectorWidth: CGFloat = 304
    static let iconTile: CGFloat = 32
    static let tileCorner: CGFloat = 9
    static let stat: Font = .system(size: 22, weight: .semibold, design: .rounded).monospacedDigit()
    static let heading: Font = .system(size: 16, weight: .semibold)
    static let row: Font = .system(size: 14, weight: .medium)
    static let label: Font = .system(size: 12, weight: .medium)
    static let detail: Font = .system(size: 12)
    static let value: Font = .system(size: 14, weight: .semibold).monospacedDigit()
    static let cardInset: CGFloat = 18
    static let track: CGFloat = 6
    static let menuWidth: CGFloat = 380
    static let menuCorner: CGFloat = 13
    static let menuHero: Font = .system(size: 27, weight: .semibold, design: .rounded).monospacedDigit()
    static let menuStat: Font = .system(size: 20, weight: .semibold, design: .rounded).monospacedDigit()
    static let ease = Animation.easeInOut(duration: 0.16)
    static let press = Animation.easeOut(duration: 0.09)
    static let expand = Animation.easeInOut(duration: 0.22)
    static let readingChange = Animation.easeInOut(duration: 0.24)
    static let pulse = Animation.easeInOut(duration: 1.4)
    static let fadeDuration = 0.12
    static let advanceDuration = 0.16
    static let fade = Animation.easeOut(duration: fadeDuration)
    static let blink: Duration = .milliseconds(200)
    static let gazeStep: Duration = .milliseconds(60)
    static let gazePause: Duration = .milliseconds(520)
    static let loadingDelay: Duration = .milliseconds(180)
}

extension Agent {
    var tint: Color {
        switch self {
        case .claude: Color(.inkClay)
        case .codex: Color(.inkBlue)
        case .agy: Color(.inkTeal)
        case .pi: Color(.inkViolet)
        case .dsh: Color(.inkAzure)
        case .zcode: Color(.inkPlum)
        case .kimi: Color(.inkPink)
        case .opencode: Color(.inkSlate)
        case .hermes: Color(.inkAmber)
        case .cursor: Color(.inkIndigo)
        case .workbuddy: Color(.inkLeaf)
        case .gemini: Color(.inkSky)
        }
    }
    var logo: ImageResource {
        switch self {
        case .claude: .claudeCode
        case .codex: .codex
        case .agy: .antigravity
        case .pi: .pi
        case .dsh: .deepSeek
        case .zcode: .zCode
        case .kimi: .kimi
        case .opencode: .openCode
        case .hermes: .hermes
        case .cursor: .cursor
        case .workbuddy: .workBuddy
        case .gemini: .gemini
        }
    }
}

struct ModelMark: View {
    let model: String
    var size: CGFloat = 14
    var ink = Color(.muted)

    // The same client can use several model families, including routed models.
    private var logo: ImageResource? {
        guard var name = model.lowercased().split(separator: "/").last else { return nil }
        if name.hasPrefix("antigravity-") { name.removeFirst("antigravity-".count) }
        if name.hasPrefix("gpt-") || name.hasPrefix("codex-")
            || ["o1", "o3", "o4"].contains(name.split(separator: "-").first ?? "")
        {
            return .openAI
        }
        if name.hasPrefix("claude-") { return .claude }
        if name.hasPrefix("gemini-") || name == "helium" || name.hasPrefix("helium-") { return .gemini }
        if name.hasPrefix("deepseek-") { return .deepSeek }
        if name.hasPrefix("glm-") { return .zhipu }
        if name.hasPrefix("kimi-") || name == "k3" || name.hasPrefix("k3-") || name.hasPrefix("k3.1-") { return .kimi }
        if name.hasPrefix("minimax-") { return .minimax }
        if name.hasPrefix("hy4") || name.hasPrefix("hunyuan-") { return .hunyuan }
        if name.hasPrefix("qwen") { return .qwen }
        return nil
    }

    var body: some View {
        Group {
            if let logo {
                Image(logo).resizable().renderingMode(.template).scaledToFit()
            } else {
                Image(systemName: "cpu").font(.system(size: size - 2))
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(ink).accessibilityHidden(true)
    }
}

struct AgentMark: View {
    let agent: Agent
    var size: CGFloat = Layout.symbol

    var body: some View {
        Image(agent.logo).resizable().renderingMode(.template)
            .scaledToFit().frame(width: size, height: size)
            .foregroundStyle(agent.tint).accessibilityHidden(true)
    }
}

struct Surface<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var inset: CGFloat = Layout.cardInset
    var selected = false
    var fillHeight = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(inset)
            .frame(
                maxWidth: .infinity,
                maxHeight: fillHeight ? .infinity : nil,
                alignment: fillHeight ? .topLeading : .leading
            )
            .background(Color(.surface), in: RoundedRectangle(cornerRadius: Layout.corner))
            .overlay {
                RoundedRectangle(cornerRadius: Layout.corner)
                    .strokeBorder(
                        selected
                            ? Color.accentColor.opacity(contrast == .increased ? 1.0 : 0.78)
                            : .primary.opacity(contrast == .increased ? 0.36 : 0.08),
                        lineWidth: selected
                            ? (contrast == .increased ? 1.8 : 1.4)
                            : (contrast == .increased ? 1.0 : 0.8))
            }
            .shadow(color: .black.opacity(0.025), radius: Layout.tiny, y: 2)
    }
}

struct SectionTitle: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Layout.small) {
            Text(title).font(Layout.heading)
            if let detail { Text(detail).font(Layout.detail).foregroundStyle(Color(.muted)) }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

enum Format {
    static func date(_ day: Date, year: Bool = false) -> String {
        if L10n.isChinese {
            let date = day.formatted(.dateTime.month().day().weekday(.wide).locale(L10n.locale))
            return year ? "\(Calendar.current.component(.year, from: day))年" + date : date
        }
        if year {
            return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year().locale(L10n.locale))
        }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(L10n.locale))
    }

    static func shortDate(_ day: Date, monthly: Bool = false) -> String {
        if monthly {
            if L10n.isChinese { return "\(Calendar.current.component(.month, from: day))月" }
            return day.formatted(.dateTime.month(.abbreviated).locale(L10n.locale))
        }
        if L10n.isChinese {
            let parts = Calendar.current.dateComponents([.month, .day], from: day)
            return "\(parts.month!)/\(parts.day!)"
        }
        return day.formatted(.dateTime.month(.abbreviated).day().locale(L10n.locale))
    }

    static func range(_ dates: ClosedRange<Date>) -> String {
        let first = dates.lowerBound, last = dates.upperBound
        let sameYear = Calendar.current.isDate(first, equalTo: last, toGranularity: .year)
        if L10n.isChinese {
            if sameYear {
                return "\(Calendar.current.component(.year, from: first))年 \(shortDate(first)) – \(shortDate(last))"
            }
            let style = Date.FormatStyle.dateTime.year().month(.twoDigits).day(.twoDigits).locale(L10n.locale)
            return first.formatted(style) + " – " + last.formatted(style)
        }
        if sameYear {
            let startStyle = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(L10n.locale)
            let endStyle = Date.FormatStyle.dateTime.month(.abbreviated).day().year().locale(L10n.locale)
            return first.formatted(startStyle) + " – " + last.formatted(endStyle)
        }
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day().year().locale(L10n.locale)
        return first.formatted(style) + " – " + last.formatted(style)
    }

    static func clock(_ date: Date) -> String {
        date.formatted(
            Date.VerbatimFormatStyle(
                format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                timeZone: .current,
                calendar: .current
            )
        )
    }

    static func tokens(_ value: Int) -> String {
        L10n.formatTokens(value)
    }

    static func tokensWithUnit(_ count: Int) -> String {
        if L10n.isChinese { return tokens(count) + " Token" }
        return count == 1 ? "1 token" : "\(tokens(count)) tokens"
    }

    static func dollars(_ amount: Double) -> String {
        "$" + max(0, amount).formatted(.number.locale(L10n.locale).precision(.fractionLength(2)))
    }

    static func requests(_ usage: Usage) -> String {
        usage.aggregates > 0
            ? L10n.text("\(usage.requests) 条记录")
            : L10n.text("\(usage.requests) 次请求")
    }

    static func cost(_ usage: Usage, missing: String = "—") -> String {
        usage.requests > 0 && !usage.hasPrice ? missing : dollars(usage.cost)
    }

    static func costTitle(_ usage: Usage) -> String {
        if usage.unpriced > 0 { return usage.partial ? L10n.text("已知费用") : L10n.text("暂无报价") }
        if usage.pricing.reported == usage.requests && usage.requests > 0 { return L10n.text("日志金额") }
        if usage.pricing.clientEstimated == usage.requests && usage.requests > 0 { return L10n.text("客户端估算") }
        if usage.pricing.reported + usage.pricing.clientEstimated > 0 { return L10n.text("费用折算") }
        return usage.pricing.longRequests > 0 ? L10n.text("API 分档估算") : L10n.text("API 估算")
    }

    static func menuToday(_ value: String) -> String {
        L10n.text("今 \(value)")
    }

    static func percent(_ ratio: Double) -> String {
        ratio.formatted(.percent.locale(L10n.locale).precision(.fractionLength(0...1)))
    }
}

struct PressFeedback: ButtonStyle {
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    var corner = Layout.tileCorner
    var hover = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                .primary.opacity(configuration.isPressed ? 0.09 : (hover && hovering && enabled) ? 0.045 : 0),
                in: RoundedRectangle(cornerRadius: corner)
            )
            .onHover { if hover { hovering = $0 } }
            .opacity(enabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : Layout.press, value: hovering)
            .animation(reduceMotion ? nil : Layout.press, value: configuration.isPressed)
    }
}

struct MarkTile: View {
    let agent: Agent?
    var size: CGFloat = Layout.iconTile
    var fallback = "cpu"

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Layout.tileCorner).fill(Color(.inset))
            if let agent {
                AgentMark(agent: agent, size: size * 0.65)
            } else {
                Image(systemName: fallback).font(.system(size: size * 0.5)).foregroundStyle(Color(.muted))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

// Keep the native buttons and focus ring, moving only the selection background.
struct Segments<Value: Hashable, Label: View>: View {
    let values: [Value]
    @Binding var selection: Value
    var height: CGFloat = 27
    var disabledValue: Value? = nil
    @ViewBuilder var label: (Value) -> Label
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                let selected = value == selection
                Button {
                    selection = value
                } label: {
                    label(value)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color(.muted))
                        .frame(maxWidth: .infinity)
                        .frame(height: height - 4)
                        .contentShape(Capsule())
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Color(.selection))
                                    .overlay(
                                        Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.04))
                                    )
                                    .shadow(color: .black.opacity(0.09), radius: 1.5, y: 1)
                                    .matchedGeometryEffect(id: "selection", in: highlight)
                            }
                        }
                }
                .buttonStyle(PressFeedback(corner: height / 2))
                .disabled(value == disabledValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color(.inset), in: Capsule())
        .animation(reduceMotion ? nil : Layout.ease, value: selection)
    }
}

extension Format {
    static func tokenReading(_ count: Int) -> (number: String, unit: String) {
        let text = tokens(count)
        if L10n.isChinese, let suffix = text.last, suffix == "万" || suffix == "亿" {
            return (String(text.dropLast()), String(suffix) + " Token")
        }
        return (text, L10n.isChinese ? "Token" : (count == 1 ? "token" : "tokens"))
    }
}

struct ScanButton: View {
    @Environment(AppModel.self) private var app
    @State private var waiting = false
    @State private var completed = false
    var toolbar = false

    private var problem: Bool {
        toolbar && app.page == .overview && (app.scanError != nil || app.snapshot.incomplete)
    }
    private var title: String {
        if problem { return L10n.text("查看用量异常来源") }
        return app.refreshTitle
    }
    private var help: String {
        var lines = [problem ? title : title + " · ⌘R"]
        if problem {
            if let error = app.scanError { lines.append(error) }
            let affected = Agent.allCases.filter { app.snapshot.sources[$0]?.incomplete == true }
            if !affected.isEmpty { lines.append(L10n.list(affected.map(\.title))) }
            lines.append(L10n.text("刷新本机用量 · ⌘R"))
        }
        if toolbar && app.page == .limits { lines.append(L10n.text("重读本机快照并查询已授权的账户")) }
        if let time = app.snapshot.scannedAt {
            lines.append(L10n.text("上次扫描 \(Format.observed(time, now: app.now))"))
        }
        if let latest = app.snapshot.sources.values.compactMap(\.latest).max() {
            lines.append(L10n.text("最近用量 \(Format.observed(latest, now: app.now))"))
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button {
            if problem {
                app.showUsageSources = true
                return
            }
            app.refreshPage()
        } label: {
            ZStack {
                Image(
                    systemName: problem
                        ? "folder.badge.questionmark"
                        : (completed && !app.isRefreshing ? "checkmark" : "arrow.clockwise")
                )
                .foregroundStyle(problem ? Color(.inkAmber) : Color.primary).opacity(waiting && !problem ? 0 : 1)
                if waiting && !problem { ProgressView().controlSize(.small) }
            }
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .disabled(app.isRefreshing && !problem)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(app.isRefreshing && !problem ? L10n.text("正在刷新") : help)
        .task(id: app.isRefreshing) {
            if app.isRefreshing {
                completed = false
                try? await Task.sleep(for: Layout.loadingDelay)
                if !Task.isCancelled { waiting = true }
            } else {
                waiting = false
            }
        }
        .onChange(of: app.manualRefreshToken) { completed = true }
        .task(id: completed) {
            guard completed else { return }
            try? await Task.sleep(for: .milliseconds(850))
            if !Task.isCancelled { completed = false }
        }
    }
}

struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).font(.body).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch).controlSize(.small).tint(.accentColor)
        .frame(minHeight: Layout.section)
    }
}

struct InfoRow: View {
    let title: String
    let value: String

    init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Layout.medium) {
            Text(title).fixedSize()
            Spacer(minLength: 0)
            Text(value).foregroundStyle(Color(.muted)).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.body)
        .frame(minHeight: Layout.large)
        .accessibilityElement(children: .combine)
    }
}

// Reveal the new value in place. Drawing the outgoing number over the
// incoming one briefly creates a third, unreadable number.
extension View {
    func reveal<Value: Equatable & Sendable>(on value: Value, reduced: Bool) -> some View {
        modifier(ReadingFade(value: value, reduced: reduced))
    }
}

private struct ReadingFade<Value: Equatable & Sendable>: ViewModifier {
    let value: Value
    let reduced: Bool

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: reduced ? nil : value) { view, opacity in
            view.opacity(opacity)
        } keyframes: { _ in
            MoveKeyframe(reduced ? 1.0 : 0.55)
            LinearKeyframe(1.0, duration: Layout.fadeDuration)
        }
    }
}
