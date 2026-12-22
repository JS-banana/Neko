import SwiftUI

extension Metric {
    func orderedModels(_ models: [String: Usage]) -> [String] {
        models.keys.sorted {
            let a = value(models[$0]!), b = value(models[$1]!)
            return a == b ? $0 < $1 : a > b
        }
    }
}

struct Breakdown: View {
    private struct Row: Identifiable {
        let id: String
        let agent: Agent?
        let usage: Usage
        let children: [DailyUsage]
    }

    let rows: [DailyUsage]
    let metric: Metric
    var client: Agent?
    @Environment(AppModel.self) private var app

    private var models: Bool { app.selection.byModel || client != nil }
    private var groupedRows: [Row] {
        let sets = Dictionary(grouping: rows.filter { $0.usage.requests > 0 }) { models ? $0.model : $0.agent.title }
        return sets.map { name, items in
            let agents = Set(items.map(\.agent))
            return Row(
                id: name, agent: agents.count == 1 ? agents.first : nil,
                usage: items.totalUsage, children: items)
        }.sorted {
            let lhs = metric.value($0.usage), rhs = metric.value($1.usage)
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
    }

    var body: some View {
        let overall = rows.totalUsage
        let groups = groupedRows
        let total = metric.value(overall)
        Surface(inset: 0) {
            VStack(spacing: 0) {
                ForEach(groups) { row in
                    if row.id != groups.first?.id { Divider().padding(.leading, 64).padding(.trailing, Layout.large) }
                    let hasShare = total > 0 && (metric == .tokens || row.usage.hasPrice)
                    let share = hasShare ? metric.value(row.usage) / total : 0
                    VStack(alignment: .leading, spacing: Layout.medium) {
                        HStack(spacing: Layout.medium) {
                            if models {
                                ModelMark(model: row.id, size: Layout.symbol)
                                    .frame(width: Layout.iconTile)
                            } else {
                                MarkTile(agent: row.agent)
                            }
                            VStack(alignment: .leading, spacing: Layout.medium) {
                                HStack(spacing: Layout.small) {
                                    Text(row.id).font(Layout.value).lineLimit(1).truncationMode(.middle)
                                    if hasShare {
                                        Text(Format.percent(share)).font(Layout.detail)
                                            .monospacedDigit().foregroundStyle(Color(.muted))
                                            .fixedSize()
                                    }
                                }
                                if hasShare {
                                    GeometryReader { geometry in
                                        Capsule().fill(.primary.opacity(0.09))
                                            .overlay(alignment: .leading) {
                                                Capsule().fill(row.agent?.tint ?? Color.accentColor)
                                                    .frame(width: geometry.size.width * min(1, max(0, share)))
                                            }
                                    }.frame(height: 5).accessibilityHidden(true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            values(row.usage)
                        }
                        .padding(.trailing, Layout.medium * 2)
                        .help("\(row.id) · \(Format.requests(row.usage)) · \(row.usage.tokens.total.formatted()) Token")
                        if models {
                            VStack(alignment: .leading, spacing: Layout.medium) {
                                HStack {
                                    Text("\(row.usage.tokens.total.formatted()) Token").textSelection(.enabled)
                                    Spacer()
                                    PricingButton(rows: row.children) {
                                        Label("费用明细", systemImage: "info.circle").foregroundStyle(
                                            Color.accentColor)
                                    }
                                }.foregroundStyle(Color(.muted)).font(Layout.detail)
                                if row.agent == nil {
                                    let clients = Dictionary(grouping: row.children, by: \.agent)
                                    ForEach(Agent.allCases) { agent in
                                        if let items = clients[agent] {
                                            let usage = items.totalUsage
                                            PricingButton(rows: items) {
                                                HStack(spacing: Layout.small) {
                                                    AgentMark(agent: agent, size: Layout.compactSymbol)
                                                    Text(agent.title)
                                                    Spacer()
                                                    values(usage, detail: true)
                                                }
                                            }
                                        }
                                    }
                                }
                                TokenComposition(tokens: row.usage.tokens)
                            }.padding(.leading, Layout.iconTile + Layout.medium)
                        } else {
                            let models = Dictionary(grouping: row.children, by: \.model)
                            let totals = models.mapValues(\.totalUsage)
                            ForEach(metric.orderedModels(totals), id: \.self) { name in
                                if let usage = totals[name], let children = models[name] {
                                    PricingButton(rows: children) {
                                        HStack(spacing: Layout.medium) {
                                            ModelMark(model: name)
                                            Text(name).font(.system(.callout, design: .monospaced))
                                                .lineLimit(1).truncationMode(.middle).help(name)
                                            Spacer(minLength: 0)
                                            Text(
                                                "\(usage.requests.formatted()) "
                                                    + (usage.aggregates > 0 ? "条" : "次")
                                            ).font(Layout.detail)
                                            values(usage, detail: true)
                                            Image(systemName: "info.circle").frame(width: Layout.medium)
                                        }
                                        .frame(minHeight: 20)
                                        .padding(.leading, Layout.iconTile + Layout.medium)
                                        .foregroundStyle(Color(.muted))
                                    }
                                    .accessibilityLabel(
                                        "\(name) · \(usage.tokens.total.formatted()) Token · \(Format.cost(usage)) · 费用明细"
                                    )
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Layout.large)
                    .padding(.vertical, Layout.regular)
                }
            }
        }
    }

    private func values(_ usage: Usage, detail: Bool = false) -> some View {
        Group {
            Text(Format.cost(usage))
                .frame(width: Layout.amountWidth, alignment: .trailing)
            Text(Format.tokens(usage.tokens.total))
                .foregroundStyle(Color(.muted))
                .frame(width: Layout.tokenWidth, alignment: .trailing)
        }
        .font(detail ? Layout.detail.monospacedDigit() : Layout.value)
        .lineLimit(1).minimumScaleFactor(0.75)
    }
}
