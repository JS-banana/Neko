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

    var subtitle: String { dateLabel + "  ·  " + (selection.client?.title ?? "全部客户端") }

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
        let label: String
        let value: String
        var detail: String?
        var id: String { label }

        init(_ label: String, _ value: String, detail: String? = nil) {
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
    let groups: [AgentGroup]
    let hiddenAgentCount: Int
    let hiddenAgentsValueText: String?
    let emptyBreakdownMessage: String?
    let summaryRows: [Row]
    let pricingNotice: String?
    let suggestedFilename: String
    let footerPrimary = "Neko · macOS 本机 AI 用量统计"
    let footerSecondary = "本机生成 · 不含对话内容"
    let stubHeadline = "猫猫已核账 · 留作纪念"
    let stubStamp = "— NEKO —"
    let previewTitle = "Neko AI 用量小票"

    init(source: ShareSource, options: ShareOptions) {
        let report = source.report
        let usage = report.total
        let metric = options.effectiveMetric
        let single = source.span == 1
        var calendar = Calendar.current
        calendar.timeZone = report.timeZone
        if single {
            let day = report.selection.lowerBound
            if day == report.today {
                heading = "今日 AI 用量小票"
            } else if day == calendar.date(byAdding: .day, value: -1, to: report.today) {
                heading = "昨日 AI 用量小票"
            } else {
                heading = "单日 AI 用量小票"
            }
        } else {
            heading =
                switch report.period {
                case .week: "近 7 天 AI 用量小票"
                case .month: "近 30 天 AI 用量小票"
                case .all: "累计 AI 用量小票"
                default: "区间 AI 用量小票"
                }
        }
        tagline = usage.requests > 0 ? (single ? "猫猫又记下了忙碌的一天。" : "每一次对话，猫猫都认真记账。") : "猫猫在键盘边打盹。"
        var meta = [Row(single ? "日期" : "周期", source.dateLabel), Row("出具时间", source.issuedLabel)]
        if let client = source.selection.client { meta.append(Row("客户端", client.title)) }
        metaRows = meta
        suggestedFilename = source.filename

        let uncertain = source.incomplete && usage.requests == 0
        let costTitle = Self.costTitle(usage)
        let cost = uncertain ? "—" : Self.formatCost(usage)
        let disclaimer = uncertain ? "部分来源未能读取" : Self.costDisclaimer(usage)
        let tokens = uncertain ? "—" : Self.formatTokens(usage.tokens.total)
        if metric == .cost {
            heroEyebrow = costTitle
            heroValue = cost
            heroFootnote = disclaimer
        } else {
            heroEyebrow = "总 Token 用量"
            heroValue = tokens
            heroFootnote = uncertain ? "部分来源未能读取" : Self.number(usage.tokens.total) + " Token"
        }
        var kpis = [
            single ? Row("连续活跃", "\(source.streak) 天") : Row("活跃天数", "\(source.activeDays) / \(source.span) 天"),
            Row(usage.aggregates > 0 ? "有效记录" : "有效请求", Self.number(usage.requests)),
        ]
        if let ratio = source.averageRatio(metric) {
            kpis.append(Row("对比活跃日均", String(format: "%.1f×", locale: Locale(identifier: "en_US_POSIX"), ratio)))
        } else if !single && source.streak > 0 {
            kpis.append(Row("连续活跃", "\(source.streak) 天"))
        }
        kpiRows = uncertain ? [] : kpis
        trendTitle = report.monthly ? "按月走势" : "每日走势"
        (trendBars, trendDetail, trendLegend) = Self.trend(report, metric: metric, calendar: calendar)

        breakdownLeftHeader = options.hideModels ? "客户端" : "客户端 / 模型"
        breakdownRightHeader = metric.rawValue
        (groups, hiddenAgentCount, hiddenAgentsValueText) = Self.breakdown(
            report.rows, metric: metric, hideModels: options.hideModels)
        emptyBreakdownMessage = usage.requests > 0 ? nil : "当前周期暂无已收录的 AI 用量记录。"

        var summary: [Row] = []
        if metric == .cost {
            summary.append(Row("总 Token", tokens))
        } else if !options.hideCost {
            summary.append(Row(costTitle, cost, detail: disclaimer))
        }
        let counts = usage.tokens
        if !uncertain {
            summary.append(Row("输入", Self.formatTokens(counts.input)))
            summary.append(Row("输出", Self.formatTokens(counts.output)))
            if counts.read > 0 { summary.append(Row("缓存读取", Self.formatTokens(counts.read))) }
            if counts.write > 0 { summary.append(Row("缓存写入", Self.formatTokens(counts.write))) }
            if counts.reasoning > 0 { summary.append(Row("推理", Self.formatTokens(counts.reasoning))) }
            if let hit = counts.hitRate {
                summary.append(
                    Row("缓存命中率", hit.formatted(.percent.locale(Self.locale).precision(.fractionLength(0...1)))))
            }
        }
        summaryRows = summary
        var notes: [String] = []
        if metric == .cost && usage.partial {
            notes.append("* 表示仅计已知费用，另有 \(usage.unpriced) 条记录缺价。")
        }
        if source.incomplete { notes.append("部分本机来源未能完整读取，仅统计已收录的记录。") }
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
            lines += ["", "\(breakdownLeftHeader)（\(breakdownRightHeader)）"]
            for group in groups {
                lines.append("• \(group.title)  \(group.valueText)")
                for model in group.models { lines.append("  - \(model.label)  \(model.value)") }
                if let extra = group.hiddenModelsValueText {
                    lines.append("  - 另有 \(group.hiddenModelCount) 个模型  \(extra)")
                }
            }
            if let extra = hiddenAgentsValueText { lines.append("• 另有 \(hiddenAgentCount) 个客户端  \(extra)") }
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
        if usage.unpriced > 0 { return usage.partial ? "已知费用" : "暂无报价" }
        if usage.pricing.reported == usage.requests && usage.requests > 0 { return "日志记录金额" }
        if usage.pricing.clientEstimated == usage.requests && usage.requests > 0 { return "客户端估算费用" }
        if usage.pricing.reported + usage.pricing.clientEstimated > 0 { return "折算总费用" }
        return "API 估算费用"
    }

    private static func costDisclaimer(_ usage: Usage) -> String {
        if usage.requests > 0 && !usage.hasPrice { return "当前模型暂缺公开费率" }
        if usage.partial { return "含 \(usage.unpriced) 条缺价记录 · 仅计已知金额 · 非实际账单" }
        if usage.requests > 0 && usage.pricing.reported == usage.requests { return "来自本机用量记录 · 非实际账单" }
        return "API 等价估算 · 非实际账单"
    }

    private static func trend(_ report: Report, metric: Metric, calendar: Calendar) -> ([TrendBar], String, String?) {
        guard report.selection.lowerBound != report.selection.upperBound, report.total.requests > 0 else {
            return ([], "", nil)
        }
        let values = report.points.map(\.usage)
        let peakIndex = values.indices.max { metric.value(values[$0]) < metric.value(values[$1]) }
        let peak = peakIndex.map { metric.value(values[$0]) } ?? 0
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
            let parts = calendar.dateComponents([.year, .month, .day], from: report.points[index].day)
            let label = report.monthly ? "\(parts.year! % 100)/\(parts.month!)" : "\(parts.month!)/\(parts.day!)"
            return TrendBar(
                id: index, label: label, kind: kind, fraction: peak > 0 ? value / peak : 0,
                isPeak: peak > 0 && index == peakIndex)
        }
        var detail = ""
        if let peakIndex, peak > 0 {
            let prefix = metric == .cost && report.total.unpriced > 0 ? "已知峰值" : "峰值"
            detail = prefix + " " + format(values[peakIndex], metric: metric)
        }
        var legend: [String] = []
        if bars.contains(where: { $0.kind == .unpriced }) { legend.append("虚线表示缺价") }
        if bars.contains(where: { $0.kind == .partial }) { legend.append("空心柱仅计已知费用") }
        if bars.contains(where: { $0.kind == .zero }) { legend.append("横线表示零费用") }
        return (bars, detail, legend.isEmpty ? nil : legend.joined(separator: " · "))
    }

    private static func breakdown(_ rows: [DailyUsage], metric: Metric, hideModels: Bool) -> (
        [AgentGroup], Int, String?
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
            var other: String?
            if !hideModels {
                let byModel = Dictionary(grouping: byAgent[agent]!, by: \.model).mapValues(\.totalUsage)
                let sorted = byModel.keys.sorted {
                    let a = score(byModel[$0]!), b = score(byModel[$1]!)
                    return a == b ? $0 < $1 : a > b
                }
                models = sorted.prefix(limit).map { Row($0, format(byModel[$0]!, metric: metric)) }
                let hidden = sorted.dropFirst(limit)
                hiddenCount = hidden.count
                if !hidden.isEmpty { other = format(hidden.reduce(Usage()) { $0 + byModel[$1]! }, metric: metric) }
            }
            return AgentGroup(
                agent: agent, valueText: format(totals[agent]!, metric: metric), models: models,
                hiddenModelCount: hiddenCount, hiddenModelsValueText: other)
        }
        let more = ranked.dropFirst(5)
        let remainder = more.isEmpty ? nil : format(more.reduce(Usage()) { $0 + totals[$1]! }, metric: metric)
        return (groups, more.count, remainder)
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
        if value < 10_000 { return number(value) }
        let divisor = value >= 100_000_000 ? 100_000_000.0 : 10_000.0
        let amount = Double(value) / divisor
        let text = amount.formatted(.number.locale(locale).precision(.fractionLength(0...(amount >= 100 ? 1 : 2))))
        return text + (divisor == 10_000 ? "万" : "亿")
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
