import SwiftUI

struct PricingButton<Label: View>: View {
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
        .popover(isPresented: $shown) { PricingDetails(rows: rows) }
        if feedback {
            button.buttonStyle(PressFeedback(corner: corner))
        } else {
            button.buttonStyle(.plain)
        }
    }
}

private struct PricingDetails: View {
    let rows: [DailyUsage]

    var body: some View {
        let usage = rows.totalUsage
        let p = usage.pricing
        let builtin = usage.requests - usage.unpriced - p.free - p.reported - p.clientEstimated
        let model = Set(rows.map(\.model)).count == 1 ? rows.first?.model : nil
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack(alignment: .firstTextBaseline) {
                    Text("费用明细").font(Layout.heading)
                    Spacer()
                    Text(Format.cost(usage)).font(Layout.stat)
                }
                if let model {
                    Text(model).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    if model.lowercased().hasSuffix("k3-256k") {
                        Text("Kimi Code 的 256K 版本按 Kimi K3 公开 API 单价折算。")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                }
                VStack(spacing: Layout.small) {
                    if builtin > 0 { item("动态价目表估算", "\(builtin.formatted()) 次") }
                    if p.clientEstimated > 0 { item("客户端估算", "\(p.clientEstimated.formatted()) 条") }
                    if p.reported > 0 { item("日志金额", "\(p.reported.formatted()) 条") }
                    if p.free > 0 { item("明确免费", "\(p.free.formatted()) 次") }
                    if usage.tokens.total > 0 && usage.cost > 0 {
                        item("每百万 Token", Format.dollars(usage.cost * 1_000_000 / Double(usage.tokens.total)))
                    }
                }
                if p.explained > 0 {
                    Divider()
                    if p.longRequests > 0 {
                        let allMatched = p.explained == usage.requests - usage.unpriced
                        VStack(spacing: Layout.small) {
                            item(allMatched ? "普通档估算" : "加价前小计", preciseUSD(usage.cost - p.surcharge))
                            item("长上下文加价 · \(p.longRequests.formatted()) 次", "+" + preciseUSD(p.surcharge))
                            item("分档后合计", preciseUSD(usage.cost))
                        }
                        Text("按单次请求的含缓存输入判断档位。普通档不含长上下文加价，合计已包含加价。")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                        Divider()
                    }
                    if p.explained != usage.requests {
                        Text("缓存与加价拆分仅覆盖与内置单价一致的 \(p.explained.formatted()) 条记录。")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                    VStack(spacing: Layout.small) {
                        item("其中缓存读写费用", preciseUSD(p.cacheCost))
                        item("缓存命中节省估算", Format.dollars(p.cacheSavings))
                    }
                    Text("缓存读写已计入总价。节省额按同档普通输入与缓存读取的差价估算。")
                        .font(Layout.detail).foregroundStyle(Color(.muted))
                    if let model, let date = rows.first?.day, let rate = RateCard.lookup(model, prompt: 0, at: date) {
                        let tier = RateCard.lookup(model, prompt: 1_000_000, at: date)
                        Divider()
                        let timed = RateCard.timeRates(model)
                        let changes = rows.contains { row in
                            let end = Calendar.current.date(byAdding: .day, value: 1, to: row.day)!.addingTimeInterval(
                                -1)
                            return RateCard.lookup(model, prompt: 0, at: row.day) != rate
                                || RateCard.lookup(model, prompt: 0, at: end) != rate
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
                                    priceRow("非高峰", timed.offPeak)
                                    priceRow("高峰", timed.peak)
                                } else {
                                    priceRow("普通", rate)
                                    if let tier, tier != rate { priceRow("长上下文", tier) }
                                }
                            }.font(Layout.detail).monospacedDigit()
                        }
                        Group {
                            if timed != nil {
                                Text("高峰按周一至周五 UTC 01:00–04:00、06:00–10:00 估算，未校正法定节假日。")
                            } else if changes {
                                Text("所选日期跨越调价时间，已按每次请求的发生时间分别计算。")
                            } else if tier != rate {
                                let limit = RateCard.contextThreshold(model).formatted()
                                Text("单次输入含缓存超过 \(limit) Token 时，整次请求采用长上下文单价。")
                            }
                            if rate.hourWrite != rate.write {
                                Text("缓存写入列为短时单价，1 小时写入为 \(rate.hourWrite.formatted()) 美元 / 百万 Token。")
                            }
                        }.font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                }
                Divider()
                let catalogNote =
                    RateCard.activeCatalog.map { "动态价目表（含 \($0.entries.count) 个模型）" }
                    ?? "内置价目表 \(RateCard.builtinRevision)"
                Text("\(catalogNote) · 按标准 API 费率折算美元。未计订阅费、加速与渠道折扣，实际扣费以账单为准。")
                    .font(Layout.detail).foregroundStyle(Color(.muted))
            }.font(.callout).padding(Layout.large)
        }
        .frame(width: 370)
        .frame(maxHeight: 460)
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
    }

    private func preciseUSD(_ value: Double) -> String {
        "$" + value.formatted(.number.precision(.fractionLength(2...9)))
    }

    private func item(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Color(.muted))
            Spacer()
            Text(value).monospacedDigit().fontWeight(.medium)
        }
    }

    private func priceRow(_ title: String, _ card: RateCard) -> some View {
        GridRow {
            Text(title)
            Text(card.input.formatted())
            Text(card.output.formatted())
            Text(card.read.formatted())
            Text(card.write.formatted())
        }
    }
}
