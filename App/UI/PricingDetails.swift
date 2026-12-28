import SwiftUI

struct PricingButton<Label: View>: View {
    let report: Report
    let rows: [DailyUsage]
    var feedback = true
    var corner: CGFloat = 6
    @ViewBuilder let label: Label
    @State private var shown = false

    var body: some View {
        let button = Button {
            shown = true
        } label: {
            label.contentShape(Rectangle())
        }
        .help("查看费用明细、单价与估算依据")
        .accessibilityHint("查看费用明细")
        .popover(isPresented: $shown) { PricingDetails(report: report, rows: rows) }
        if feedback {
            button.buttonStyle(PressFeedback(corner: corner))
        } else {
            button.buttonStyle(.plain)
        }
    }
}

private struct PricingDetails: View {
    let report: Report
    let rows: [DailyUsage]

    var body: some View {
        let catalog = report.catalog
        let usage = rows.totalUsage
        let p = usage.pricing
        let estimated = usage.requests - usage.unpriced - p.free - p.reported - p.clientEstimated
        let model = Set(rows.map(\.model)).count == 1 ? rows.first?.model : nil
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack(alignment: .firstTextBaseline) {
                    Text("费用明细").font(Layout.heading)
                    Spacer()
                    Text(Format.cost(usage)).font(Layout.stat)
                }
                if let model {
                    Text(L10n.modelName(model)).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    if model.lowercased().hasSuffix("k3-256k") {
                        Text("Kimi Code 的 256K 版本按 Kimi K3 公开 API 单价折算。")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                }
                VStack(spacing: Layout.small) {
                    if estimated > 0 { item(L10n.text("价目表估算"), L10n.text("\(estimated) 次")) }
                    if p.clientEstimated > 0 { item(L10n.text("客户端估算"), L10n.text("\(p.clientEstimated) 条")) }
                    if p.reported > 0 { item(L10n.text("日志金额"), L10n.text("\(p.reported) 条")) }
                    if usage.unpriced > 0 { item(L10n.text("缺少报价"), L10n.text("\(usage.unpriced) 条")) }
                    if p.free > 0 { item(L10n.text("明确免费"), L10n.text("\(p.free) 次")) }
                    if let average = usage.costPerMillion {
                        item(L10n.text("每百万 Token"), Format.dollars(average))
                    }
                }
                if p.explained > 0 {
                    Divider()
                    if p.longRequests > 0 {
                        let allMatched = p.explained == usage.requests - usage.unpriced
                        VStack(spacing: Layout.small) {
                            item(
                                allMatched ? L10n.text("普通档估算") : L10n.text("加价前小计"),
                                preciseUSD(usage.cost - p.surcharge))
                            item(L10n.text("长上下文加价 · \(p.longRequests) 次"), "+" + preciseUSD(p.surcharge))
                            item(L10n.text("分档后合计"), preciseUSD(usage.cost))
                        }
                        Text("按单次请求的含缓存输入判断档位。普通档不含长上下文加价，合计已包含加价。")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                        Divider()
                    }
                    if p.explained != usage.requests {
                        Text(L10n.text("缓存与加价拆分仅覆盖与价目表单价一致的 \(p.explained) 条记录。"))
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                    VStack(spacing: Layout.small) {
                        item(L10n.text("其中缓存读写费用"), preciseUSD(p.cacheCost))
                        item(L10n.text("缓存命中节省估算"), Format.dollars(p.cacheSavings))
                    }
                    Text("缓存读写已计入总价。节省额按同档普通输入与缓存读取的差价估算。")
                        .font(Layout.detail).foregroundStyle(Color(.muted))
                    if report.hasMatchingRates, p.explained == usage.requests, let model, let date = rows.first?.day,
                        let rate = RateCard.lookup(model, prompt: 0, at: date, catalog: catalog)
                    {
                        let tiers = RateCard.contextTiers(model, at: date, catalog: catalog)
                        Divider()
                        let timed = RateCard.timeRates(model, catalog: catalog)
                        let changes = rows.contains { row in
                            let end = Calendar.current.date(byAdding: .day, value: 1, to: row.day)!.addingTimeInterval(
                                -1)
                            return RateCard.lookup(model, prompt: 0, at: row.day, catalog: catalog) != rate
                                || RateCard.lookup(model, prompt: 0, at: end, catalog: catalog) != rate
                        }
                        if timed != nil || !changes {
                            Grid(alignment: .trailing, horizontalSpacing: Layout.medium, verticalSpacing: Layout.small)
                            {
                                GridRow {
                                    Text("美元 / 百万 Token").gridColumnAlignment(.leading)
                                    Text("输入")
                                    Text("输出")
                                    Text("缓存读")
                                    Text("缓存写")
                                }.foregroundStyle(Color(.muted))
                                if let timed {
                                    priceRow(L10n.text("非高峰"), timed.offPeak, model: model)
                                    priceRow(L10n.text("高峰"), timed.peak, model: model)
                                } else {
                                    priceRow(L10n.text("普通"), rate, model: model)
                                    ForEach(tiers.keys.sorted(), id: \.self) { limit in
                                        if let tier = tiers[limit] {
                                            priceRow(L10n.text("超过 \(limit)"), tier, model: model)
                                        }
                                    }
                                }
                            }.font(Layout.detail).monospacedDigit()
                        }
                        Group {
                            if timed != nil {
                                Text("高峰按周一至周五 UTC 01:00–04:00、06:00–10:00 估算，未校正法定节假日。")
                            } else if changes {
                                Text("所选日期跨越调价时间，已按每次请求的发生时间分别计算。")
                            } else if !tiers.isEmpty {
                                Text("单次输入含缓存。超过多个门槛时，整次请求按其中最高一档计价。")
                            }
                            if !changes, let hour = rate.quotedHour, hour != rate.write {
                                Text("缓存写入列为短时单价，普通档 1 小时写入为 \(hour.formatted(priceStyle)) 美元 / 百万 Token。")
                                ForEach(tiers.keys.sorted(), id: \.self) { limit in
                                    if let longer = tiers[limit]?.quotedHour, longer != hour {
                                        let threshold = limit.formatted(.number.locale(L10n.locale))
                                        Text("超过 \(threshold) 时，1 小时写入为 \(longer.formatted(priceStyle)) 美元 / 百万 Token。")
                                    }
                                }
                            }
                            if p.twelveHourWrites > 0 {
                                Text(L10n.text("其中 \(p.twelveHourWrites) 个 Token 按 12 小时写入价计算。"))
                            }
                            if p.unknownWrites > 0 {
                                Text(L10n.text("\(p.unknownWrites) 个写入 Token 未记录时长，按短时价估算。"))
                            }
                        }.font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                }
                Divider()
                let catalogNote =
                    report.hasMatchingRates
                    ? (catalog == nil ? L10n.text("内置价目表") : L10n.text("动态价目表"))
                    : L10n.text("历史价目表不可用，已隐藏单价")
                Text("\(catalogNote) · \(report.rateCardRevision) · 按标准 API 费率折算美元。未计订阅费、加速与渠道折扣，实际扣费以账单为准。")
                    .font(Layout.detail).foregroundStyle(Color(.muted))
            }.font(.callout).padding(Layout.large)
        }
        .frame(width: 400)
        .frame(maxHeight: 460)
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
    }

    private var priceStyle: FloatingPointFormatStyle<Double> { .number.locale(L10n.locale) }

    private func preciseUSD(_ value: Double) -> String {
        "$" + value.formatted(priceStyle.precision(.fractionLength(2...9)))
    }

    private func item(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Color(.muted))
            Spacer()
            Text(value).monospacedDigit().fontWeight(.medium)
        }
    }

    private func priceRow(_ title: String, _ card: RateCard, model: String) -> some View {
        GridRow {
            Text(title)
            Text(card.input.formatted(priceStyle))
            Text(card.output.formatted(priceStyle))
            Text(card.quotedRead?.formatted(priceStyle) ?? "—")
            Text(card.shortWritePrice(for: model)?.formatted(priceStyle) ?? "—")
        }
    }
}
