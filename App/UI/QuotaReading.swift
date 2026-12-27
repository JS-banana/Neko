import SwiftUI

extension Format {
    static func reset(_ date: Date?, now: Date) -> String {
        guard let date else { return L10n.text("未提供重置时间") }
        guard let minutes = Int(exactly: ceil(date.timeIntervalSince(now) / 60)) else { return L10n.text("重置时间无效") }
        if minutes <= 60 {
            let count = max(1, minutes)
            return L10n.text("\(count) 分钟后重置")
        }
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        let days =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: now),
                to: calendar.startOfDay(for: date)
            ).day ?? 0
        let time = clock(date)
        switch days {
        case 0: return L10n.text("今天 \(time) 重置")
        case 1: return L10n.text("明天 \(time) 重置")
        case 2...6:
            let day = calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
            return L10n.text("\(day) \(time) 重置")
        default:
            let day = shortDate(date)
            return L10n.text("\(day) \(time) 重置")
        }
    }

    static func observed(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(now, inSameDayAs: date) { return clock(date) }
        return "\(shortDate(date)) \(clock(date))"
    }

    static func age(_ date: Date, now: Date) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed >= 0 && elapsed < 60 { return L10n.text("刚刚") }
        if elapsed >= 60 && elapsed < 3600 {
            let minutes = Int(elapsed / 60)
            return L10n.text("\(minutes) 分钟前")
        }
        return observed(date, now: now)
    }

    static func money(_ value: Double, _ currency: String) -> String {
        let symbol = currency == "USD" ? "$" : currency == "CNY" ? "¥" : currency + " "
        return symbol + value.formatted(.number.locale(L10n.locale).precision(.fractionLength(2)))
    }
}

struct PlanBadge: View {
    let name: String
    let local: LocalService?
    private var colors: (Color, Color) {
        switch (local, name) {
        case (.codex, "Pro 100"): (Color(.tier100Text), Color(.tier100))
        case (.codex, "Pro 200"): (.white, Color(.tier200))
        case (.codex, "Pro 500"): (.white, Color(.tier500))
        case (.claude, _), (.hud, _): (Color(.claudePlanText), Color(.claudePlan))
        default: (Color(.muted), Color(.inset))
        }
    }

    var body: some View {
        Text(name).font(.system(size: 12, weight: .semibold)).monospacedDigit()
            .foregroundStyle(colors.0)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Layout.small).padding(.vertical, 3)
            .background(colors.1, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if local == .codex && name == "Pro 500" {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color(.tier100Text), lineWidth: 0.8)
                }
            }
            .accessibilityLabel(L10n.text("套餐 \(name)"))
    }
}

struct QuotaTitle: View {
    let row: Connection
    var chevron = true
    var compact = false
    var selected = false

    var body: some View {
        HStack(spacing: Layout.small) {
            if compact {
                if let agent = row.agent {
                    AgentMark(agent: agent)
                } else if row.api?.provider == .bigModel || row.api?.provider == .glmPlan {
                    Image(.zhipu).resizable().scaledToFit().frame(width: Layout.symbol, height: Layout.symbol)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "key.horizontal").frame(width: Layout.symbol).accessibilityHidden(true)
                }
            } else {
                MarkTile(agent: row.agent, size: 28, fallback: "key.horizontal")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Layout.small) {
                    title
                    badge
                }.fixedSize()
                VStack(alignment: .leading, spacing: Layout.tiny) {
                    title
                    badge
                }
            }
            if chevron {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : Color(.muted)).accessibilityHidden(true)
            }
            if let alias = row.alias {
                Text(alias).font(Layout.detail).foregroundStyle(Color(.muted))
                    .lineLimit(1).truncationMode(.middle).help(alias)
            }
        }
    }

    private var title: some View {
        Text(row.service).font(.system(size: 14, weight: .semibold)).lineLimit(1)
    }

    @ViewBuilder private var badge: some View {
        if !row.paused, let plan = row.quota?.planName {
            PlanBadge(name: plan, local: row.local)
        } else if row.api != nil {
            Label("API", systemImage: "key.horizontal").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(.muted))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(.muted).opacity(0.5)))
                .accessibilityLabel("通过 API 密钥接入")
        }
    }
}

struct AccountSummary: View {
    let row: Connection
    let now: Date
    var showHeader = true
    var compact = false
    var selected = false
    var inMenuBar = false
    var error: String?
    var busy = false
    @State private var progress = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? Layout.small : Layout.medium) {
            if showHeader {
                HStack(spacing: Layout.small) {
                    QuotaTitle(row: row, chevron: !compact, compact: compact, selected: selected).layoutPriority(1)
                    Spacer(minLength: 0)
                    if progress { ProgressView().controlSize(.small) }
                    if !compact && inMenuBar {
                        Image(systemName: "menubar.rectangle")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .help("正在顶部菜单栏显示")
                            .accessibilityLabel("正在顶部菜单栏显示")
                    }
                    if compact, let error {
                        Image(systemName: "network.slash")
                            .foregroundStyle(Color(.muted)).help(error).accessibilityLabel(error)
                    }
                    if let quota = row.quota, !row.paused {
                        if compact && quota.isStale(at: now) {
                            Image(systemName: "clock").foregroundStyle(Color(.muted))
                                .accessibilityLabel("上次观测")
                        }
                        Text(Format.age(quota.observed, now: now)).font(Layout.detail)
                            .monospacedDigit().foregroundStyle(Color(.muted)).lineLimit(1)
                    }
                }
            } else if progress {
                ProgressView().controlSize(.small)
            }
            if row.paused {
                Label("已暂停", systemImage: "pause.circle")
            } else if row.api?.needsLegacyKey == true {
                Label("等待迁移钥匙串密钥", systemImage: "key.horizontal")
            } else if let quota = row.quota {
                let windows = row.windows(at: now, inPopover: compact)
                let allowances = quota.activeAllowances(at: now)
                ForEach(windows) { window in reading(window, quota: quota) }
                ForEach(allowances.indices, id: \.self) { i in
                    let item = allowances[i]
                    LabeledContent(item.displayName) {
                        Text("剩余 \(item.remaining.formatted())").font(Layout.value)
                    }
                    if item.reset != nil {
                        Text(Format.reset(item.reset, now: now)).font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                }
                ForEach(quota.balances.indices, id: \.self) { index in
                    let balance = quota.balances[index]
                    HStack(alignment: .lastTextBaseline) {
                        Text("可用余额").font(Layout.label).foregroundStyle(Color(.muted))
                        Spacer()
                        Text(Format.money(balance.total, balance.currency))
                            .font(Layout.menuStat).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .accessibilityLabel("\(balance.currency) \(balance.total.formatted())")
                    }
                }
                if let label = quota.balanceLabel {
                    LabeledContent("余额") {
                        Text(label).monospacedDigit()
                    }
                }
                if windows.isEmpty && allowances.isEmpty && quota.balances.isEmpty && quota.balanceLabel == nil {
                    note(L10n.text("额度已过期，等待更新"), symbol: "clock")
                } else if !compact && (quota.isStale(at: now) || row.conflict) {
                    note(L10n.text("上次观测于 \(Format.observed(quota.observed, now: now))"), symbol: "clock")
                }
                if row.conflict { note(L10n.text("当前账号待核对，请刷新额度。"), symbol: "person.crop.circle.badge.questionmark") }
            } else if busy {
                note(L10n.text("正在查询额度…"), symbol: "arrow.clockwise")
            } else if row.local == .claude {
                note(L10n.text("等待 Claude Code 回复后提供额度"), symbol: "clock")
            } else if error == nil {
                if row.canRefresh {
                    note(L10n.text("等待刷新"), symbol: "clock")
                } else if row.options.queryApproved == false {
                    note(L10n.text("仅本机快照 · 暂无额度"), symbol: "clock")
                } else {
                    note(row.canQuery ? L10n.text("连接后查询额度") : L10n.text("等待本机快照"), symbol: "clock")
                }
            }
            if !compact, let error, !(row.quota == nil && busy) {
                Label(error, systemImage: "network.slash")
                    .font(Layout.detail).foregroundStyle(Color(.muted))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .task(id: busy) {
            if busy { try? await Task.sleep(for: Layout.loadingDelay) }
            if !Task.isCancelled { progress = busy }
        }
    }

    private func note(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(Layout.detail).foregroundStyle(Color(.muted))
    }

    private func reading(_ window: Quota.Window, quota: Quota) -> some View {
        WindowReading(
            window: window, now: now, style: row.options.style, compact: compact
        )
        .id(ReadingIdentity(quota: quota, window: window, now: now))
    }
}

private struct WindowReading: View {
    let window: Quota.Window
    let now: Date
    let style: QuotaStyle
    let compact: Bool
    @Environment(\.nekoReduceMotion) private var reduceMotion
    private var warning: Color? {
        if window.remaining < 5 { return Color(.inkCritical) }
        if window.remaining < 15 { return Color(.inkAmber) }
        return nil
    }
    private var exhausted: Bool { window.remaining == 0 }
    private var ratio: Double { window.remaining / 100 }
    private var percent: String { Format.percent(ratio) }
    private var reset: String { Format.reset(window.reset, now: now) }

    var body: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: Layout.tiny) {
                    HStack(spacing: Layout.small) {
                        Text(window.displayName).font(Layout.label).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 40, alignment: .leading)
                        if style == .bars {
                            track.frame(minWidth: 68, maxWidth: .infinity).frame(height: 9)
                        } else {
                            Spacer(minLength: 0)
                            ring
                        }
                        HStack(spacing: Layout.tiny) {
                            warningIcon
                            if L10n.isChinese {
                                Text("剩余").font(Layout.detail).foregroundStyle(Color(.muted))
                                number
                            } else {
                                number
                                Text("剩余").font(Layout.detail).foregroundStyle(Color(.muted))
                            }
                        }.fixedSize()
                    }
                    if window.reset != nil { resetTime }
                }
            } else {
                VStack(alignment: .leading, spacing: Layout.tiny) {
                    HStack(spacing: Layout.medium) {
                        Text(window.displayName).font(Layout.label)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 44, alignment: .leading)
                        if style == .bars { track.frame(height: 8) } else { Spacer(minLength: 0) }
                    }
                    HStack(spacing: 0) {
                        resetTime
                        Spacer(minLength: Layout.tiny)
                        ring
                        warningIcon.padding(.trailing, Layout.tiny)
                        if L10n.isChinese {
                            Text("剩余").font(Layout.detail).foregroundStyle(Color(.muted))
                                .padding(.trailing, Layout.small)
                            number
                        } else {
                            number
                            Text("剩余").font(Layout.detail).foregroundStyle(Color(.muted))
                                .padding(.leading, Layout.tiny)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.displayName)
        .accessibilityValue(
            L10n.joinClauses([
                L10n.text("剩余 \(percent)"),
                reset,
                exhausted ? L10n.text("额度已用尽") : warning != nil ? L10n.text("额度偏低") : "",
            ])
        )
    }

    @ViewBuilder private var warningIcon: some View {
        if window.remaining < 5 {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color(.inkCritical))
                .accessibilityHidden(true)
        } else if window.remaining < 15 {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color(.inkLow))
                .accessibilityHidden(true)
        }
    }

    private var number: some View {
        Text(percent).font(Layout.value).frame(minWidth: 40, alignment: .trailing)
            .foregroundStyle(
                window.remaining < 5
                    ? Color(.inkCritical)
                    : warning != nil ? Color(.inkLow) : Color.primary
            )
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.74)
            .contentTransition(.identity)
            .reveal(on: window.remaining, reduced: reduceMotion)
            .layoutPriority(1)
    }

    private var resetTime: some View {
        HStack(spacing: Layout.tiny) {
            Image(systemName: "clock.arrow.circlepath").imageScale(.small)
            Text(reset)
        }
        .font(Layout.detail).foregroundStyle(Color(.muted)).monospacedDigit()
        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }

    private var ring: some View {
        QuotaRing(progress: style == .ring ? 1 : 0, ratio: ratio, size: 18, tint: warning ?? .accentColor)
            .animation(reduceMotion ? nil : Layout.expand, value: style)
            .animation(reduceMotion ? nil : Layout.readingChange, value: window.remaining)
    }

    private var track: some View {
        QuotaTrack(ratio: ratio, warning: warning)
            .animation(reduceMotion ? nil : Layout.readingChange, value: window.remaining)
    }
}

// The slot widens before the ring becomes visible. Reversing the same
// animation fades it out first, even when clicks interrupt each other.
private struct QuotaRing: View, Animatable {
    @Environment(\.colorSchemeContrast) private var contrast
    var progress: CGFloat
    var ratio: Double
    let size: CGFloat
    let tint: Color
    var animatableData: AnimatablePair<CGFloat, Double> {
        get { .init(progress, ratio) }
        set { (progress, ratio) = (newValue.first, newValue.second) }
    }

    var body: some View {
        let stroke = max(2, size / 10)
        let width = (size + Layout.medium) * min(1, progress * 1.4)
        let trackOpacity = contrast == .increased ? 0.32 : (ratio == 0 ? 0.24 : 0.20)
        ZStack {
            Circle().stroke(tint.opacity(trackOpacity), lineWidth: stroke)
            Circle().trim(from: 0, to: ratio).stroke(
                tint,
                style: StrokeStyle(lineWidth: stroke, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
        }
        .padding(stroke / 2).frame(width: size, height: size)
        .opacity(min(1, max(0, (progress - 0.7) / 0.3)))
        .frame(width: width, alignment: .leading).clipped().accessibilityHidden(true)
    }
}

struct QuotaTrack: View, Animatable {
    @Environment(\.colorSchemeContrast) private var contrast
    var ratio: Double
    var warning: Color?
    var animatableData: Double {
        get { ratio }
        set { ratio = newValue }
    }

    var body: some View {
        let trackOpacity = contrast == .increased ? 0.32 : (ratio == 0 && warning != nil ? 0.24 : 0.20)
        Canvas { context, size in
            let segments = max(1, Int(size.width / 6))
            let step = size.width / CGFloat(segments)
            var path = Path()
            for i in 0..<segments {
                let rect = CGRect(x: CGFloat(i) * step, y: 0, width: max(1, step - 2), height: size.height)
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: 2, height: 2))
            }
            let tint = warning ?? Color.accentColor
            context.fill(path, with: .color(tint.opacity(trackOpacity)))
            let end = CGPoint(x: size.width * ratio, y: 0)
            context.clip(to: Path(CGRect(x: 0, y: 0, width: end.x, height: size.height)))
            context.fill(
                path,
                with: warning != nil
                    ? .color(tint)
                    : .linearGradient(
                        Gradient(colors: [Color(.quotaStart), .accentColor]), startPoint: .zero, endPoint: end))
        }.accessibilityHidden(true)
    }
}
