import SwiftUI

extension MemoryPressure {
    var tint: ColorResource {
        switch self {
        case .normal: .inkTeal
        case .warning: .inkAmber
        case .critical: .inkCritical
        }
    }
}

extension SystemMetric {
    var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: L10n.text("内存")
        case .network: L10n.text("网络")
        }
    }
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .network: "globe"
        }
    }
}

struct SystemPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if !app.showsReadings {
            Color.clear
        } else if app.preferences.enabled {
            GeometryReader { geometry in
                let compact = geometry.size.height < 650
                let plotHeight: CGFloat = compact ? 64 : 96
                let cardInset: CGFloat = compact ? Layout.large : Layout.section
                ScrollView {
                    VStack(spacing: compact ? Layout.regular : Layout.section) {
                        Surface(inset: cardInset) {
                            HStack(alignment: .top, spacing: Layout.section) {
                                processor(plotHeight)
                                Divider()
                                memory(plotHeight)
                            }
                        }
                        network(plotHeight + Layout.medium, inset: cardInset)
                    }
                    .frame(maxWidth: Layout.maxDetail)
                    .padding(.horizontal, Layout.inset)
                    .padding(.vertical, compact ? Layout.regular : Layout.inset)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            ContentUnavailableView {
                Label("系统采样已关闭", systemImage: "waveform.path.ecg.rectangle")
            } description: {
                Text("开启后仅在本机读取整机计数器，保留最近 60 秒的趋势。")
            } actions: {
                Button("开启系统采样") { app.preferences.enabled = true }
            }
        }
    }

    private func processor(_ plotHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Layout.large) {
            title(.cpu)
            HStack(alignment: .lastTextBaseline) {
                if let cpu = app.monitor.latest?.cpu {
                    reading(cpu.formatted(.number.precision(.fractionLength(0))), unit: "%")
                        .help(Format.percent(cpu / 100))
                } else {
                    Text("采样中").font(Layout.stat)
                }
                Spacer(minLength: Layout.tiny)
                Text("整机使用率").font(Layout.detail).foregroundStyle(Color(.muted))
            }.frame(height: 54)
            graph(.cpu, height: plotHeight)
        }
        .accessibilityElement(children: .contain)
        .help("相邻两次采样中，所有核心非空闲时间占比。")
    }

    private func memory(_ plotHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Layout.large) {
            HStack {
                title(.memory)
                Spacer(minLength: 0)
                if let pressure = app.monitor.latest?.pressure {
                    HStack(spacing: Layout.tiny) {
                        Circle().fill(Color(pressure.tint)).frame(width: 7, height: 7)
                        Text(Format.pressure(pressure)).font(Layout.label).foregroundStyle(Color(.muted))
                    }
                }
            }
            HStack(alignment: .lastTextBaseline) {
                if let bytes = app.monitor.latest?.memory {
                    reading(Format.gigabytes(bytes), unit: "GB", used: true)
                } else {
                    Text("采样中").font(Layout.stat)
                }
                Spacer(minLength: Layout.tiny)
                Text("共 \(Format.gigabytes(app.monitor.totalMemory)) GB")
                    .font(Layout.detail).monospacedDigit().foregroundStyle(Color(.muted))
            }.frame(height: 54)
            graph(.memory, height: plotHeight)
        }
        .accessibilityElement(children: .contain)
        .help("已用为应用内存（扣除可清除页）、联动内存和压缩器实际占用之和，不含文件缓存。压力来自系统。")
    }

    private func network(_ plotHeight: CGFloat, inset: CGFloat) -> some View {
        let sample = app.monitor.statusSample
        return Surface(inset: inset) {
            VStack(alignment: .leading, spacing: Layout.large) {
                HStack {
                    title(.network)
                    Spacer()
                    Text(
                        sample?.offline == true
                            ? L10n.text("未连接") : sample?.networkName ?? L10n.text("采样中")
                    )
                    .font(Layout.detail).foregroundStyle(Color(.muted))
                }
                if let up = sample?.upload, let down = sample?.download {
                    HStack(spacing: 36) {
                        speed(down, upload: false)
                        speed(up, upload: true)
                    }
                } else {
                    Text(
                        sample?.offline == true
                            ? L10n.text("没有活动的网络接口")
                            : (app.monitor.hasShownNetwork
                                ? L10n.text("正在恢复网速读数…") : L10n.text("正在采样网络流量…"))
                    )
                    .foregroundStyle(Color(.muted)).frame(height: 34)
                }
                graph(.network, height: plotHeight)
            }
        }
        .help("本机 Wi-Fi 与以太网实际传输速率，按经过时间计算。排除回环、VPN 隧道和虚拟桥接。")
    }

    private func title(_ metric: SystemMetric) -> some View {
        HStack(spacing: Layout.medium) {
            Image(systemName: metric.symbol).foregroundStyle(Color(.muted)).accessibilityHidden(true)
            Text(metric.title).font(Layout.heading)
        }.accessibilityAddTraits(.isHeader)
    }

    private func reading(_ string: String, unit: String, used: Bool = false) -> some View {
        let label =
            used
            ? L10n.text("已用 \(string) \(unit)")
            : (string + (unit == "%" ? "%" : " " + unit))
        return HStack(alignment: .lastTextBaseline, spacing: unit == "%" ? 2 : Layout.small) {
            Text(string).font(Layout.reading)
            Text(unit).font(Layout.heroUnit)
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func speed(_ number: Double, upload: Bool) -> some View {
        let text = Format.speed(number)
        let parts = text.split(separator: " ")
        let color = upload ? Color(.inkTeal) : Color.accentColor
        return HStack(alignment: .center, spacing: Layout.medium) {
            Image(systemName: upload ? "arrow.up" : "arrow.down").font(.system(size: 12, weight: .bold))
                .foregroundStyle(color).frame(width: Layout.symbol, height: Layout.symbol)
                .background(color.opacity(0.16), in: Circle())
            HStack(alignment: .lastTextBaseline, spacing: Layout.tiny) {
                Text(parts[0]).font(Layout.menuHero)
                Text(parts[1]).font(Layout.value)
            }
        }
        .frame(minWidth: 155, alignment: .leading)
        .monospacedDigit().lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(upload ? L10n.text("上传") : L10n.text("下载"))
        .accessibilityValue(text)
    }

    private func graph(_ metric: SystemMetric, height: CGFloat) -> some View {
        VStack(spacing: Layout.medium) {
            SystemGraph(monitor: app.monitor, metric: metric)
                .frame(height: height)
            HStack {
                Text("60 秒前")
                Spacer()
                if metric == .network { Text("30 秒前"); Spacer() }
                Text("现在")
            }.foregroundStyle(Color(.muted)).font(Layout.detail).accessibilityHidden(true)
        }
    }
}

struct SystemGraph: View {
    let monitor: SystemMonitor
    let metric: SystemMetric
    var compact = false
    @Environment(\.nekoReduceMotion) private var reduceMotion

    var body: some View {
        let samples = monitor.history
        let end = samples.last?.time ?? 0
        let budget = monitor.totalMemory
        let scale: Double
        switch metric {
        case .cpu: scale = 100
        case .memory: scale = 1
        case .network: scale = max(1, samples.map { max($0.download ?? 0, $0.upload ?? 0) }.max() ?? 0) * 1.05
        }
        let span: Double = compact ? 24 : 60
        let pressure = metric == .memory ? samples.last?.pressure : nil
        return TimelinePlot(
            samples: samples, metric: metric, compact: compact, memoryLimit: budget,
            scale: scale, end: end, span: span, reduced: reduceMotion
        )
        .background {
            if !compact {
                Canvas { context, size in
                    for i in 0...3 {
                        let y = CGFloat(i) * size.height / 3
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(grid, with: .color(.primary.opacity(0.11)), lineWidth: 0.8)
                    }
                }
            }
        }
        .clipped()
        .padding(.trailing, metric == .memory ? 5 : 0)
        .overlay {
            if let pressure, pressure != .normal, let fraction = samples.last?.memoryFraction(of: budget) {
                GeometryReader { proxy in
                    let y = 1.5 + (proxy.size.height - 3) * (1 - min(1, fraction))
                    ZStack {
                        if !compact && pressure == .critical && !reduceMotion { PressureHalo() }
                        Circle().fill(Color(pressure.tint)).frame(width: 5, height: 5)
                    }
                    .position(x: proxy.size.width - 5, y: y)
                    .animation(reduceMotion ? nil : Layout.ease, value: y)
                }
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            compact ? L10n.text("\(metric.title)，最近 24 秒") : L10n.text("\(metric.title)，最近 60 秒")
        )
        .accessibilityValue(summary(samples.filter { end - $0.time <= span }))
    }

    private func summary(_ samples: [SystemSample]) -> String {
        switch metric {
        case .cpu:
            if let peak = samples.compactMap(\.cpu).max() {
                return L10n.text("峰值 \(Format.percent(peak / 100))")
            }
        case .memory:
            if let peak = samples.compactMap(\.memory).max() {
                return L10n.joinClauses([
                    L10n.text("最高已用 \(Format.gigabytes(peak)) GB"),
                    samples.last?.pressure.map { Format.pressure($0) } ?? "",
                ])
            }
        case .network:
            if let down = samples.compactMap(\.download).max(), let up = samples.compactMap(\.upload).max() {
                return L10n.text("下载峰值 \(Format.speed(down))，上传峰值 \(Format.speed(up))")
            }
        }
        return L10n.text("等待采样")
    }
}

private struct PressureHalo: View {
    @State private var bright = false

    var body: some View {
        Circle().fill(Color(.inkCritical))
            .frame(width: 11, height: 11)
            .opacity(bright ? 0.32 : 0.06)
            .onAppear {
                withAnimation(Layout.pulse.repeatForever(autoreverses: true)) { bright = true }
            }
    }
}

// Draw the measured path once. Core Animation translates its backing layer
// one interval without recomputing the samples or the grid on each frame.
private struct TimelinePlot: NSViewRepresentable {
    let samples: [SystemSample]
    let metric: SystemMetric
    let compact: Bool
    let memoryLimit: UInt64
    let scale: Double
    let end: Double
    let span: Double
    let reduced: Bool

    func makeNSView(context: Context) -> PlotView {
        let view = PlotView()
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .onSetNeedsDisplay
        return view
    }

    func updateNSView(_ view: PlotView, context: Context) {
        let elapsed = end - (view.plot?.end ?? end)
        if metric == .memory, !reduced, let previous = view.plot,
            previous.samples.last?.pressure != samples.last?.pressure
        {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = Layout.fadeDuration
            view.layer?.add(transition, forKey: "pressure")
        }
        view.plot = self
        view.needsDisplay = true
        if reduced || elapsed <= 0 || elapsed > 2.5 {
            view.layer?.removeAnimation(forKey: "advance")
            return
        }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.fromValue = view.bounds.width * elapsed / span
        animation.toValue = 0
        animation.duration = Layout.advanceDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        view.layer?.add(animation, forKey: "advance")
    }

    final class PlotView: NSView {
        var plot: TimelinePlot?
        override var isFlipped: Bool { true }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let plot, let context = NSGraphicsContext.current?.cgContext else { return }
            let size = bounds.size
            func drawSeries(_ color: NSColor, value: (SystemSample) -> Double?) {
                let line = CGMutablePath()
                let area = CGMutablePath()
                var start: CGPoint?
                var last: CGPoint?
                var stamp = -Double.infinity
                func finish() {
                    guard let first = start, let stop = last else { return }
                    if first == stop {
                        context.setFillColor(color.cgColor)
                        context.fillEllipse(in: CGRect(x: stop.x - 2, y: stop.y - 2, width: 4, height: 4))
                    }
                    area.addLine(to: CGPoint(x: stop.x, y: size.height))
                    area.addLine(to: CGPoint(x: first.x, y: size.height))
                    area.closeSubpath()
                    start = nil
                    last = nil
                }
                for sample in plot.samples where plot.end - sample.time <= plot.span + 2.5 {
                    if sample.time - stamp > 2.5 { finish() }
                    guard let number = value(sample) else { finish(); continue }
                    let x = size.width * (1 - (plot.end - sample.time) / plot.span)
                    let y = (size.height - 3) * (1 - min(1, max(0, number / plot.scale))) + 1.5
                    let point = CGPoint(x: x, y: y)
                    if start == nil {
                        start = point
                        line.move(to: point)
                        area.move(to: point)
                    } else {
                        line.addLine(to: point)
                        area.addLine(to: point)
                    }
                    last = point
                    stamp = sample.time
                }
                finish()
                let colors = [color.withAlphaComponent(0.20).cgColor, color.withAlphaComponent(0.01).cgColor]
                if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil) {
                    context.saveGState()
                    context.addPath(area)
                    context.clip()
                    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
                    context.restoreGState()
                }
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(plot.compact ? 1.3 : 1.8)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.addPath(line)
                context.strokePath()
            }
            switch plot.metric {
            case .cpu: drawSeries(NSColor(Color.accentColor)) { $0.cpu }
            case .memory:
                let tint = plot.samples.last?.pressure?.tint ?? .inkSlate
                drawSeries(NSColor(resource: tint)) { $0.memoryFraction(of: plot.memoryLimit) }
            case .network:
                drawSeries(NSColor(Color.accentColor)) { $0.download }
                drawSeries(NSColor(resource: .inkTeal)) { $0.upload }
            }
        }
    }
}
