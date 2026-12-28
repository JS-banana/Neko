import Foundation

/// The dashboard owns the selection. Retain only the report and usage statistics needed
/// by the receipt, never a live snapshot or its account observations.
nonisolated struct ShareSource: Sendable {
    let selection: UsageSelection
    let report: Report
    let issuedAt: Date
    let scannedAt: Date?
    let incomplete: Bool
    let dateLabel: String
    let issuedLabel: String
    let filename: String
    let activeDays: Int
    let span: Int
    let streak: Int
    let history: Usage
    let historyDays: Int

    init(snapshot: Snapshot, selection: UsageSelection, now: Date) {
        self.selection = selection
        let report = selection.report(in: snapshot.days, now: now, rateCardRevision: snapshot.rateCardRevision)
        self.report = report
        issuedAt = now
        scannedAt = snapshot.scannedAt
        incomplete = snapshot.incomplete
        let range = report.selection
        var calendar = Calendar.current
        calendar.timeZone = report.timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = report.timeZone
        func format(_ date: Date, _ pattern: String) -> String {
            formatter.dateFormat = pattern
            return formatter.string(from: date)
        }
        let single = range.lowerBound == range.upperBound
        let sameYear = calendar.isDate(range.lowerBound, equalTo: range.upperBound, toGranularity: .year)
        let end = format(range.upperBound, sameYear ? "MM.dd" : "yyyy.MM.dd")
        dateLabel = format(range.lowerBound, "yyyy.MM.dd") + (single ? "" : " – " + end)
        issuedLabel = format(now, "yyyy.MM.dd HH:mm")
        let dates =
            format(range.lowerBound, "yyyy-MM-dd") + (single ? "" : "_" + format(range.upperBound, "yyyy-MM-dd"))
        let clientTag = selection.client.map { "-\($0.rawValue)" } ?? ""
        filename = "Neko-Receipt\(clientTag)-\(dates)"

        // A historical receipt must not derive its streak or daily average from later usage.
        var days = Set<Date>()
        var total = Usage()
        for row in snapshot.days where row.day <= range.upperBound && row.usage.requests > 0 {
            guard selection.client == nil || selection.client == row.agent else { continue }
            days.insert(row.day)
            total = total + row.usage
        }
        history = total
        historyDays = days.count
        activeDays = days.filter(range.contains).count
        span = (calendar.dateComponents([.day], from: range.lowerBound, to: range.upperBound).day ?? 0) + 1
        var cursor = range.upperBound
        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        streak = count
    }

    var subtitle: String { dateLabel + "  ·  " + (selection.client?.title ?? L10n.text("全部客户端")) }

    func updated(with snapshot: Snapshot, now: Date) -> ShareSource {
        var original = selection
        if report.timeZone != TimeZone.current {
            original.changeTimeZone(from: report.timeZone, to: .current)
        }
        return ShareSource(snapshot: snapshot, selection: original, now: now)
    }

    func hasUpdate(_ snapshot: Snapshot) -> Bool {
        snapshot.scannedAt != scannedAt || snapshot.rateCardRevision != report.rateCardRevision
            || snapshot.incomplete != incomplete || report.timeZone != TimeZone.current
    }

    func averageRatio(_ metric: Metric) -> Double? {
        guard !incomplete, activeDays > 0, historyDays > activeDays, metric.value(history) > 0 else { return nil }
        // A free active day belongs in the denominator. An unpriced one makes costs incomparable.
        guard metric != .cost || history.unpriced == 0 else { return nil }
        let current = metric.value(report.total) / Double(activeDays)
        let ratio = current / (metric.value(history) / Double(historyDays))
        return ratio.isFinite && ratio >= 0.05 ? ratio : nil
    }
}

nonisolated struct ShareOptions: Equatable, Sendable {
    var metric: Metric
    var hideCost = false
    var hideModels = false
    var effectiveMetric: Metric { hideCost ? .tokens : metric }

    mutating func selectMetric(_ value: Metric) {
        guard !hideCost else { return }
        metric = value
    }
}

/// All renditions, including the accessible description, use the same redacted fields.
nonisolated struct ShareReceipt: Equatable, Sendable {
    struct Row: Equatable, Identifiable, Sendable {
        let id: String
        let label: String
        let value: String
        var detail: String?

        init(_ label: String, _ value: String, detail: String? = nil, id: String? = nil) {
            self.id = id ?? label
            self.label = label
            self.value = value
            self.detail = detail
        }
    }

    struct AgentGroup: Equatable, Identifiable, Sendable {
        let agent: Agent
        let valueText: String
        let models: [Row]
        let hiddenModelCount: Int
        let hiddenModelsLabel: String?
        let hiddenModelsValueText: String?
        var id: Agent { agent }
        var title: String { agent.title }
    }

    struct TrendBar: Equatable, Identifiable, Sendable {
        enum Kind: Equatable, Sendable {
            case empty, zero, unpriced, partial, value
        }
        let id: Int
        let label: String
        let kind: Kind
        let fraction: Double
        let isPeak: Bool
    }

    let heading: String
    let tagline: String
    let metaRows: [Row]
    let heroEyebrow: String
    let heroValue: String
    let heroFootnote: String
    let kpiRows: [Row]
    let trendTitle: String
    let trendDetail: String
    let trendBars: [TrendBar]
    let trendLegend: String?
    let breakdownLeftHeader: String
    let breakdownRightHeader: String
    let breakdownSummaryHeader: String
    let groups: [AgentGroup]
    let hiddenAgentCount: Int
    let hiddenAgentsLabel: String?
    let hiddenAgentsValueText: String?
    let emptyBreakdownMessage: String?
    let summaryRows: [Row]
    let pricingNotice: String?
    let suggestedFilename: String
    let footerPrimary: String
    let footerSecondary: String
    let stubHeadline: String
    let stubStamp = "— NEKO —"
    let previewTitle: String

    init(source: ShareSource, options: ShareOptions) {
        footerPrimary = L10n.text("Neko · macOS 本机 AI 用量统计")
        footerSecondary = L10n.text("本机生成 · 不含对话内容")
        stubHeadline = L10n.text("猫猫已核账 · 留作纪念")
        previewTitle = L10n.text("Neko AI 用量小票")
        let report = source.report
        let usage = report.total
        let metric = options.effectiveMetric
        let single = source.span == 1
        var calendar = Calendar.current
        calendar.timeZone = report.timeZone
        if single {
            let day = report.selection.lowerBound
            if day == report.today {
                heading = L10n.text("今日 AI 用量小票")
            } else if day == calendar.date(byAdding: .day, value: -1, to: report.today) {
                heading = L10n.text("昨日 AI 用量小票")
            } else {
                heading = L10n.text("单日 AI 用量小票")
            }
        } else {
            heading =
                switch report.period {
                case .week: L10n.text("近 7 天 AI 用量小票")
                case .month: L10n.text("近 30 天 AI 用量小票")
                case .all: L10n.text("累计 AI 用量小票")
                default: L10n.text("区间 AI 用量小票")
                }
        }
        tagline =
            usage.requests > 0
            ? (single ? L10n.text("猫猫又记下了忙碌的一天。") : L10n.text("每一次对话，猫猫都认真记账。"))
            : L10n.text("猫猫在键盘边打盹。")
        var meta = [
            Row(single ? L10n.text("日期") : L10n.text("周期"), source.dateLabel),
            Row(L10n.text("出具时间"), source.issuedLabel),
        ]
        if let client = source.selection.client { meta.append(Row(L10n.text("客户端"), client.title)) }
        metaRows = meta
        suggestedFilename = source.filename

        let uncertain = source.incomplete && usage.requests == 0
        let costTitle = Self.costTitle(usage)
        let cost = uncertain ? "—" : Self.formatCost(usage)
        let disclaimer = uncertain ? L10n.text("部分来源未能读取") : Self.costDisclaimer(usage)
        let tokens = uncertain ? "—" : Self.formatTokens(usage.tokens.total)
        if metric == .cost {
            heroEyebrow = costTitle
            heroValue = cost
            heroFootnote = disclaimer
        } else {
            heroEyebrow = L10n.text("总 Token 用量")
            heroValue = tokens
            heroFootnote = uncertain ? L10n.text("部分来源未能读取") : L10n.text("\(usage.tokens.total) Token")
        }
        var kpis = [
            single
                ? Row(L10n.text("连续活跃"), L10n.text("\(source.streak) 天"))
                : Row(L10n.text("活跃天数"), L10n.text("\(source.activeDays) / \(source.span) 天")),
            Row(usage.aggregates > 0 ? L10n.text("有效记录") : L10n.text("有效请求"), Self.number(usage.requests)),
        ]
        if let ratio = source.averageRatio(metric) {
            kpis.append(
                Row(L10n.text("对比活跃日均"), String(format: "%.1f×", locale: Locale(identifier: "en_US_POSIX"), ratio)))
        } else if !single && source.streak > 0 {
            kpis.append(Row(L10n.text("连续活跃"), L10n.text("\(source.streak) 天")))
        }
        kpiRows = uncertain ? [] : kpis
        trendTitle = report.monthly ? L10n.text("按月走势") : L10n.text("每日走势")
        (trendBars, trendDetail, trendLegend) = Self.trend(report, metric: metric, calendar: calendar)

        breakdownLeftHeader = options.hideModels ? L10n.text("客户端") : L10n.text("客户端 / 模型")
        breakdownRightHeader = metric.title
        breakdownSummaryHeader = L10n.text("\(breakdownLeftHeader)（\(breakdownRightHeader)）")
        (groups, hiddenAgentCount, hiddenAgentsLabel, hiddenAgentsValueText) = Self.breakdown(
            report.rows, metric: metric, hideModels: options.hideModels)
        emptyBreakdownMessage = usage.requests > 0 ? nil : L10n.text("当前周期暂无已收录的 AI 用量记录。")

        var summary: [Row] = []
        if metric == .cost {
            summary.append(Row(L10n.text("总 Token"), tokens))
        } else if !options.hideCost {
            summary.append(Row(costTitle, cost, detail: disclaimer))
        }
        let counts = usage.tokens
        if !uncertain {
            summary.append(Row(L10n.text("输入"), Self.formatTokens(counts.input)))
            summary.append(Row(L10n.text("输出"), Self.formatTokens(counts.output)))
            if counts.read > 0 { summary.append(Row(L10n.text("缓存读取"), Self.formatTokens(counts.read))) }
            if counts.write > 0 { summary.append(Row(L10n.text("缓存写入"), Self.formatTokens(counts.write))) }
            if counts.reasoning > 0 { summary.append(Row(L10n.text("推理"), Self.formatTokens(counts.reasoning))) }
            if let hit = counts.hitRate {
                summary.append(
                    Row(
                        L10n.text("缓存命中率"),
                        hit.formatted(.percent.locale(Self.locale).precision(.fractionLength(0...1)))))
            }
        }
        summaryRows = summary
        var notes: [String] = []
        if metric == .cost && usage.partial {
            notes.append(L10n.text("* 表示仅计已知费用，另有 \(usage.unpriced) 条记录缺价。"))
        }
        if source.incomplete { notes.append(L10n.text("部分本机来源未能完整读取，仅统计已收录的记录。")) }
        pricingNotice = notes.isEmpty ? nil : notes.joined(separator: "\n")
    }

    func plainTextSummary() -> String {
        var lines: [String] = [heading]
        func append(_ row: Row) {
            lines.append("\(row.label) · \(row.value)")
            if let detail = row.detail { lines.append(detail) }
        }
        for row in metaRows { append(row) }
        lines += ["", "\(heroEyebrow) · \(heroValue)", heroFootnote, ""]
        for row in kpiRows { append(row) }
        if !trendBars.isEmpty, !trendDetail.isEmpty { lines.append("\(trendTitle) · \(trendDetail)") }
        if let emptyBreakdownMessage { lines.append(emptyBreakdownMessage) }
        if !groups.isEmpty {
            lines += ["", breakdownSummaryHeader]
            for group in groups {
                lines.append("• \(group.title)  \(group.valueText)")
                for model in group.models { lines.append("  - \(model.label)  \(model.value)") }
                if let label = group.hiddenModelsLabel, let extra = group.hiddenModelsValueText {
                    lines.append("  - \(label)  \(extra)")
                }
            }
            if let label = hiddenAgentsLabel, let extra = hiddenAgentsValueText {
                lines.append("• \(label)  \(extra)")
            }
        }
        lines.append("")
        for row in summaryRows { append(row) }
        if let pricingNotice { lines.append(pricingNotice) }
        lines += ["", footerPrimary]
        return lines.joined(separator: "\n")
    }

    private static let locale = Locale(identifier: "en_US")
    private static func number(_ value: Int) -> String { value.formatted(.number.locale(locale)) }

    private static func costTitle(_ usage: Usage) -> String {
        if usage.unpriced > 0 { return usage.partial ? L10n.text("已知费用") : L10n.text("暂无报价") }
        if usage.pricing.reported == usage.requests && usage.requests > 0 { return L10n.text("日志记录金额") }
        if usage.pricing.clientEstimated == usage.requests && usage.requests > 0 { return L10n.text("客户端估算费用") }
        if usage.pricing.reported + usage.pricing.clientEstimated > 0 { return L10n.text("折算总费用") }
        return L10n.text("API 估算费用")
    }

    private static func costDisclaimer(_ usage: Usage) -> String {
        if usage.requests > 0 && !usage.hasPrice { return L10n.text("当前模型暂缺公开费率") }
        if usage.partial { return L10n.text("含 \(usage.unpriced) 条缺价记录 · 仅计已知金额 · 非实际账单") }
        if usage.requests > 0 && usage.pricing.reported == usage.requests { return L10n.text("来自本机用量记录 · 非实际账单") }
        return L10n.text("API 等价估算 · 非实际账单")
    }

    private static func trend(_ report: Report, metric: Metric, calendar: Calendar) -> ([TrendBar], String, String?) {
        guard report.selection.lowerBound != report.selection.upperBound, report.total.requests > 0 else {
            return ([], "", nil)
        }
        let values = report.points.map(\.usage)
        let peakIndex = values.indices.max { metric.value(values[$0]) < metric.value(values[$1]) }
        let peak = peakIndex.map { metric.value(values[$0]) } ?? 0
        let monthStyle = Date.FormatStyle(locale: L10n.locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).year()
        let bars = values.indices.map { index -> TrendBar in
            let usage = values[index]
            let value = metric.value(usage)
            let kind: TrendBar.Kind
            if usage.requests == 0 {
                kind = .empty
            } else if metric == .cost && !usage.hasPrice {
                kind = .unpriced
            } else if metric == .cost && usage.partial {
                kind = .partial
            } else {
                kind = value == 0 ? .zero : .value
            }
            let day = report.points[index].day
            let label: String
            if report.monthly && !L10n.isChinese {
                label = day.formatted(monthStyle)
            } else {
                let parts = calendar.dateComponents([.year, .month, .day], from: day)
                label = report.monthly ? "\(parts.year! % 100)/\(parts.month!)" : "\(parts.month!)/\(parts.day!)"
            }
            return TrendBar(
                id: index, label: label, kind: kind, fraction: peak > 0 ? value / peak : 0,
                isPeak: peak > 0 && index == peakIndex)
        }
        var detail = ""
        if let peakIndex, peak > 0 {
            let prefix = metric == .cost && report.total.unpriced > 0 ? L10n.text("已知峰值") : L10n.text("峰值")
            detail = prefix + " " + format(values[peakIndex], metric: metric)
        }
        var legend: [String] = []
        if bars.contains(where: { $0.kind == .unpriced }) { legend.append(L10n.text("虚线表示缺价")) }
        if bars.contains(where: { $0.kind == .partial }) { legend.append(L10n.text("空心柱仅计已知费用")) }
        if bars.contains(where: { $0.kind == .zero }) { legend.append(L10n.text("横线表示零费用")) }
        return (bars, detail, legend.isEmpty ? nil : legend.joined(separator: " · "))
    }

    private static func breakdown(_ rows: [DailyUsage], metric: Metric, hideModels: Bool) -> (
        [AgentGroup], Int, String?, String?
    ) {
        func score(_ usage: Usage) -> Double {
            metric == .cost && !usage.hasPrice ? -1 : metric.value(usage)
        }
        let byAgent = Dictionary(grouping: rows.filter { $0.usage.requests > 0 }, by: \.agent)
        let totals = byAgent.mapValues(\.totalUsage)
        let ranked = totals.keys.sorted {
            let a = score(totals[$0]!), b = score(totals[$1]!)
            return a == b ? $0.rawValue < $1.rawValue : a > b
        }
        let limit = ranked.count >= 4 ? 2 : 3
        let groups = ranked.prefix(5).map { agent in
            var models: [Row] = []
            var hiddenCount = 0
            var hiddenLabel: String?
            var other: String?
            if !hideModels {
                let byModel = Dictionary(grouping: byAgent[agent]!, by: \.model).mapValues(\.totalUsage)
                let sorted = byModel.keys.sorted {
                    let a = score(byModel[$0]!), b = score(byModel[$1]!)
                    return a == b ? $0 < $1 : a > b
                }
                models = sorted.prefix(limit).map {
                    Row(L10n.modelName($0), format(byModel[$0]!, metric: metric), id: $0)
                }
                let hidden = sorted.dropFirst(limit)
                hiddenCount = hidden.count
                if !hidden.isEmpty {
                    hiddenLabel = L10n.text("另有 \(hiddenCount) 个模型")
                    other = format(hidden.reduce(Usage()) { $0 + byModel[$1]! }, metric: metric)
                }
            }
            return AgentGroup(
                agent: agent, valueText: format(totals[agent]!, metric: metric), models: models,
                hiddenModelCount: hiddenCount, hiddenModelsLabel: hiddenLabel, hiddenModelsValueText: other)
        }
        let more = ranked.dropFirst(5)
        let moreLabel = more.isEmpty ? nil : L10n.text("另有 \(more.count) 个客户端")
        let remainder = more.isEmpty ? nil : format(more.reduce(Usage()) { $0 + totals[$1]! }, metric: metric)
        return (groups, more.count, moreLabel, remainder)
    }

    private static func format(_ usage: Usage, metric: Metric) -> String {
        if metric == .tokens { return formatTokens(usage.tokens.total) }
        return formatCost(usage) + (usage.partial ? "*" : "")
    }

    private static func formatCost(_ usage: Usage) -> String {
        if usage.requests > 0 && !usage.hasPrice { return "—" }
        let amount = max(0, usage.cost)
        if amount > 0 && amount < 0.005 { return "<$0.01" }
        if amount >= 1_000 {
            let divisor = amount >= 1_000_000 ? 1_000_000.0 : 1_000.0
            let text = (amount / divisor).formatted(.number.locale(locale).precision(.fractionLength(0...1)))
            return "$" + text + (divisor == 1_000 ? "K" : "M")
        }
        return "$" + amount.formatted(.number.locale(locale).precision(.fractionLength(2)))
    }

    private static func formatTokens(_ value: Int) -> String {
        L10n.formatTokens(value, numberLocale: locale)
    }
}

// MARK: - Isolated Temporary File Lifecycle (UUID Subdirectory Per Transfer)

nonisolated enum ShareTempFiles {
    private static let directoryName = "NekoShare"
    private static let maxAge: TimeInterval = 24 * 60 * 60

    struct TransferFile: Equatable, Sendable {
        let directoryURL: URL
        let fileURL: URL
    }

    static var defaultRootDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(directoryName, isDirectory: true)
    }

    static func writeTemporaryPNG(
        data: Data,
        baseFilename: String,
        rootDirectory: URL? = nil
    ) throws -> TransferFile {
        let fm = FileManager.default
        let root = rootDirectory ?? defaultRootDirectory
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        cleanupStaleTransfers(in: root, fileManager: fm)

        let transferDir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: transferDir, withIntermediateDirectories: true)

        let safeName = sanitizedFilename(baseFilename)
        let fileURL = transferDir.appendingPathComponent("\(safeName).png")
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            removeTransfer(at: transferDir)
            throw error
        }
        return TransferFile(directoryURL: transferDir, fileURL: fileURL)
    }

    static func removeTransfer(at directoryURL: URL?) {
        guard let directoryURL else { return }
        try? FileManager.default.removeItem(at: directoryURL)
    }

    static func cleanupDefaultStaleTransfers() {
        let fm = FileManager.default
        let root = defaultRootDirectory
        guard fm.fileExists(atPath: root.path) else { return }
        cleanupStaleTransfers(in: root, fileManager: fm)
    }

    static func sanitizedFilename(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Neko-Receipt" : cleaned
    }

    static func cleanupStaleTransfers(in directory: URL, fileManager: FileManager = .default, now: Date = .now) {
        let cutoff = now.addingTimeInterval(-maxAge)
        guard
            let entries = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )
        else { return }
        for url in entries where UUID(uuidString: url.lastPathComponent) != nil {
            guard
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate
            else { continue }
            if modified < cutoff {
                try? fileManager.removeItem(at: url)
            }
        }
    }
}
