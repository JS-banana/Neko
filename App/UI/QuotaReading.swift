import SwiftUI

extension Format {
    static func reset(_ date: Date?, now: Date, compact: Bool = false) -> String {
        guard let date else { return "未提供重置时间" }
        guard let minutes = Int(exactly: ceil(date.timeIntervalSince(now) / 60)) else { return "重置时间无效" }
        if minutes <= 60 { return "\(max(1, minutes)) 分钟后" + (compact ? "" : "重置") }
        let calendar = Calendar.current
        let days =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: now),
                to: calendar.startOfDay(for: date)
            ).day ?? 0
        let day: String
        switch days {
        case 0: day = "今天"
        case 1: day = "明天"
        case 2...6: day = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][calendar.component(.weekday, from: date) - 1]
        default: day = shortDate(date)
        }
        return "\(day) \(clock(date))" + (compact ? "" : " 重置")
    }

    static func observed(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(now, inSameDayAs: date) { return clock(date) }
        return "\(shortDate(date)) \(clock(date))"
    }

    static func age(_ date: Date, now: Date) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed >= 0 && elapsed < 60 { return "刚刚" }
        if elapsed >= 60 && elapsed < 3600 { return "\(Int(elapsed / 60)) 分钟前" }
        return observed(date, now: now)
    }

    static func money(_ value: Double, _ currency: String) -> String {
        let symbol = currency == "USD" ? "$" : currency == "CNY" ? "¥" : currency + " "
        return symbol + value.formatted(.number.precision(.fractionLength(2)))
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
            .accessibilityLabel("套餐 " + name)
    }
}

struct QuotaTitle: View {
    let row: Connection
    var prominent = false
    var chevron = true

    var body: some View {
        HStack(spacing: Layout.small) {
            MarkTile(agent: row.agent, size: prominent ? 34 : 28, fallback: "key.horizontal")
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
                    .foregroundStyle(Color(.muted)).accessibilityHidden(true)
            }
            if let alias = row.alias {
                Text(alias).font(Layout.detail).foregroundStyle(Color(.muted))
                    .lineLimit(1).truncationMode(.middle).help(alias)
            }
        }
    }

    private var title: some View {
        Text(row.service).font(.system(size: prominent ? 17 : 14, weight: .semibold)).lineLimit(1)
    }

    @ViewBuilder private var badge: some View {
        if let plan = row.quota?.planName {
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
    var pinned = false
    var compact = false
    var error: String?
    var busy = false
    @State private var progress = false

    var body: some View {
        VStack(alignment: .leading, spacing: pinned ? (compact ? Layout.medium : Layout.large) : Layout.medium) {
            if showHeader {
                HStack(spacing: Layout.small) {
                    QuotaTitle(row: row, prominent: pinned && !compact).layoutPriority(1)
                    Spacer(minLength: 0)
                    if progress { ProgressView().controlSize(.small) }
                    if compact, let error {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(Color(.inkLow)).help(error).accessibilityLabel(error)
                    }
                    if let quota = row.quota, !row.paused, !pinned || quota.isStale(at: now) {
                        if compact && quota.isStale(at: now) {
                            Image(systemName: "clock").foregroundStyle(Color(.muted))
                                .accessibilityLabel("上次观测")
                        }
                        Text(Format.age(quota.observed, now: now)).font(Layout.detail)
                            .foregroundStyle(Color(.muted)).lineLimit(1)
                    }
                    if pinned {
                        Image(systemName: "pin.fill").font(.caption)
                            .foregroundStyle(Color(.muted)).accessibilityLabel("已置顶")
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
                if pinned, windows.count == 2 && !compact {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: Layout.section) {
                            ForEach(windows) { window in
                                reading(window, quota: quota, paired: true).frame(minWidth: 224)
                            }
                        }
                        VStack(spacing: Layout.large) {
                            ForEach(windows) { window in reading(window, quota: quota) }
                        }
                    }
                } else {
                    ForEach(windows) { window in reading(window, quota: quota) }
                }
                ForEach(allowances.indices, id: \.self) { i in
                    let item = allowances[i]
                    LabeledContent(item.name) {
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
                            .font(pinned ? Layout.menuHero : Layout.menuStat).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .accessibilityLabel("\(balance.currency) \(balance.total.formatted())")
                    }
                }
                if let label = quota.balanceLabel { LabeledContent("余额", value: label) }
                if windows.isEmpty && allowances.isEmpty && quota.balances.isEmpty && quota.balanceLabel == nil {
                    note("额度已过期，等待更新", symbol: "clock")
                } else if !compact && (quota.isStale(at: now) || row.conflict) {
                    note("上次观测于 " + Format.observed(quota.observed, now: now), symbol: "clock")
                }
                if row.conflict { note("当前账号待核对，请刷新额度。", symbol: "person.crop.circle.badge.questionmark") }
            } else if busy {
                note("正在查询额度…", symbol: "arrow.clockwise")
            } else if row.local == .claude {
                note("等待 Claude Code 回复后提供额度", symbol: "clock")
            } else if error == nil {
                if row.canRefresh {
                    note("等待刷新", symbol: "clock")
                } else if row.options.queryApproved == false {
                    note("仅本机快照 · 暂无额度", symbol: "clock")
                } else {
                    note(row.canQuery ? "连接后查询额度" : "等待本机快照", symbol: "clock")
                }
            }
            if !compact, let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(Layout.detail).foregroundStyle(Color(.inkLow))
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

    private func reading(_ window: Quota.Window, quota: Quota, paired: Bool = false) -> some View {
        WindowReading(
            window: window, now: now, style: row.options.style, prominent: pinned,
            compact: compact, paired: paired
        )
        .id(ReadingIdentity(quota: quota, window: window, now: now))
    }
}

private struct WindowReading: View {
    let window: Quota.Window
    let now: Date
    let style: QuotaStyle
    let prominent: Bool
    let compact: Bool
    let paired: Bool
    @Environment(\.nekoReduceMotion) private var reduceMotion
    private var low: Bool { window.remaining < 15 }
    private var ratio: Double { window.remaining / 100 }
    private var percent: String { Format.percent(ratio) }
    private var reset: String { Format.reset(window.reset, now: now) }

    var body: some View {
        Group {
            if prominent {
                VStack(alignment: .leading, spacing: compact ? Layout.small : Layout.medium) {
                    Text(window.name + "剩余").font(Layout.label).foregroundStyle(Color(.muted))
                    HStack(alignment: .center, spacing: 0) {
                        ring
                        number
                        Spacer(minLength: Layout.tiny)
                        if !paired { resetTime }
                    }.animation(reduceMotion ? nil : Layout.expand, value: style)
                    if paired { resetTime }
                    track.frame(height: compact ? 10 : 13).opacity(style == .bars ? 1 : 0)
                        .animation(reduceMotion ? nil : Layout.fade, value: style)
                }
            } else {
                VStack(alignment: .leading, spacing: Layout.tiny) {
                    HStack(spacing: Layout.medium) {
                        Text(window.name).font(Layout.label)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 44, alignment: .leading)
                        if style == .bars { track.frame(height: 8).transition(.opacity) } else { Spacer(minLength: 0) }
                    }
                    HStack(spacing: 0) {
                        resetTime
                        Spacer(minLength: Layout.tiny)
                        ring
                        Text("剩余").font(Layout.detail).foregroundStyle(Color(.muted)).padding(.trailing, Layout.small)
                        number
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.name)
        .accessibilityValue("剩余 \(percent)，\(reset)" + (low ? "，额度偏低" : ""))
    }

    private var number: some View {
        HStack(alignment: .lastTextBaseline, spacing: 2) {
            if low {
                Image(systemName: "exclamationmark.circle.fill").font(Layout.detail)
                    .accessibilityHidden(true)
            }
            if prominent {
                Text(percent.hasSuffix("%") ? String(percent.dropLast()) : percent)
                    .font(compact ? Layout.menuHero : Layout.reading)
                if percent.hasSuffix("%") { Text("%").font(compact ? Layout.heading : Layout.heroUnit) }
            } else {
                Text(percent).font(Layout.value).frame(minWidth: 40, alignment: .trailing)
            }
        }
        .foregroundStyle(low ? Color(.inkLow) : Color.primary)
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.74)
        .contentTransition(.identity)
        .reveal(on: window.remaining, reduced: reduceMotion)
        .layoutPriority(1)
    }

    @ViewBuilder private var resetTime: some View {
        if !compact || window.reset != nil {
            HStack(spacing: Layout.tiny) {
                Image(systemName: "clock.arrow.circlepath").imageScale(.small)
                Text(Format.reset(window.reset, now: now, compact: compact))
            }
            .font(Layout.detail).foregroundStyle(Color(.muted)).monospacedDigit()
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var ring: some View {
        let size: CGFloat = prominent ? (compact ? 29 : 48) : 18
        return QuotaRing(progress: style == .ring ? 1 : 0, ratio: ratio, size: size, low: low)
            .animation(reduceMotion ? nil : Layout.expand, value: style)
            .animation(reduceMotion ? nil : Layout.readingChange, value: window.remaining)
    }

    private var track: some View {
        QuotaTrack(ratio: ratio, low: low)
            .animation(reduceMotion ? nil : Layout.readingChange, value: window.remaining)
    }
}

// The slot widens before the ring becomes visible. Reversing the same
// animation fades it out first, even when clicks interrupt each other.
private struct QuotaRing: View, Animatable {
    var progress: CGFloat
    var ratio: Double
    let size: CGFloat
    let low: Bool
    var animatableData: AnimatablePair<CGFloat, Double> {
        get { .init(progress, ratio) }
        set { (progress, ratio) = (newValue.first, newValue.second) }
    }

    var body: some View {
        let stroke = max(2, size / 10)
        let width = (size + Layout.medium) * min(1, progress * 1.4)
        ZStack {
            Circle().stroke(.primary.opacity(0.09), lineWidth: stroke)
            Circle().trim(from: 0, to: ratio).stroke(
                low ? Color(.inkLow) : Color.accentColor,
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
    var ratio: Double
    var low = false
    var animatableData: Double {
        get { ratio }
        set { ratio = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let segments = max(1, Int(size.width / 6))
            let step = size.width / CGFloat(segments)
            var path = Path()
            for i in 0..<segments {
                let rect = CGRect(x: CGFloat(i) * step, y: 0, width: max(1, step - 2), height: size.height)
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: 2, height: 2))
            }
            context.fill(path, with: .color(.primary.opacity(0.09)))
            let end = CGPoint(x: size.width * ratio, y: 0)
            context.clip(to: Path(CGRect(x: 0, y: 0, width: end.x, height: size.height)))
            context.fill(
                path,
                with: low
                    ? .color(Color(.inkLow))
                    : .linearGradient(
                        Gradient(colors: [Color(.quotaStart), .accentColor]), startPoint: .zero, endPoint: end))
        }.accessibilityHidden(true)
    }
}
