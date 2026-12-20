import SwiftUI
import UniformTypeIdentifiers

enum Page: String, Identifiable, CaseIterable {
    case overview = "用量总览"
    case limits = "额度"
    case system = "系统状态"
    case settings = "设置"
    static let main: [Page] = [.overview, .limits, .system]
    var id: Self { self }
    var title: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "chart.bar.fill"
        case .limits: "gauge.with.dots.needle.67percent"
        case .system: "waveform.path.ecg.rectangle"
        case .settings: "gearshape"
        }
    }
    var key: KeyEquivalent {
        switch self {
        case .overview: "1"
        case .limits: "2"
        case .system: "3"
        case .settings: ","
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @FocusState private var focused: Page?
    @Namespace private var highlight

    var body: some View {
        VStack(spacing: Layout.tiny) {
            ForEach(Page.main) { page in destination(page) }
            Spacer()
            destination(.settings)
        }
        .padding(.horizontal, Layout.medium)
        .padding(.top, Layout.regular)
        .padding(.bottom, Layout.regular)
        .animation(reduceMotion ? nil : Layout.ease, value: app.page)
        .onMoveCommand { direction in
            let pages = Page.allCases
            guard let index = pages.firstIndex(of: focused ?? app.page),
                direction == .up || direction == .down
            else { return }
            let next = index + (direction == .up ? -1 : 1)
            guard pages.indices.contains(next) else { return }
            app.page = pages[next]
            focused = app.page
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("边栏")
    }

    private func destination(_ page: Page) -> some View {
        let selected = app.page == page
        return Button {
            app.page = page
        } label: {
            HStack(spacing: Layout.medium) {
                Image(systemName: page.symbol)
                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    .frame(width: Layout.compactSymbol)
                    .accessibilityHidden(true)
                Text(page.title).font(.system(size: 14, weight: selected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Layout.medium)
            .frame(height: Layout.buttonSize)
            .contentShape(Rectangle())
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: Layout.tileCorner)
                        .fill(Color(.selection))
                        .shadow(color: .black.opacity(0.075), radius: 2, y: 1)
                        .matchedGeometryEffect(id: "page", in: highlight)
                }
            }
        }
        .buttonStyle(PressFeedback())
        .focused($focused, equals: page)
        .help(page.title + "  ⌘" + String(page.key.character))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Dashboard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @State private var exportFailed = false
    @State private var chooseDates = false

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 162, ideal: Layout.sidebar, max: 236)
        } detail: {
            ZStack {
                switch app.page {
                case .overview: usage
                case .limits: LimitsPage()
                case .system: SystemPage()
                case .settings: SettingsPage()
                }
            }
            .reveal(on: app.page, reduced: reduceMotion)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.canvas))
            .safeAreaInset(edge: .top) {
                if let warning = app.migrationWarning {
                    Label(warning, systemImage: "exclamationmark.triangle").padding(Layout.medium)
                }
            }
            .navigationTitle(app.page.title)
            .toolbar {
                if app.updates.updateAvailable {
                    ToolbarItem {
                        Button("查看新版本", systemImage: "arrow.down.circle.fill") { app.updates.check() }
                            .disabled(!app.updates.canCheck).help("查看 Neko 新版本")
                    }
                }
                if app.page == .overview {
                    if let backTitle = app.selection.backTitle {
                        ToolbarItem(placement: .navigation) {
                            Button(backTitle, systemImage: "chevron.backward") { app.selection.back() }
                                .labelStyle(.titleAndIcon)
                                .keyboardShortcut("[")
                                .help(backTitle + "  ⌘[")
                        }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("自定日期", systemImage: "calendar") { chooseDates = true }
                            .help("选择起止日期")
                            .popover(isPresented: $chooseDates) {
                                DateRangePicker(selection: app.report.selection, today: app.report.today) { dates in
                                    app.selection.period = .custom(dates)
                                    chooseDates = false
                                }
                            }
                        Button("导出 CSV", systemImage: "square.and.arrow.up") { export() }
                            .disabled(
                                app.isScanning || app.scanError != nil || app.snapshot.scannedAt == nil
                                    || app.report.rows.isEmpty
                            )
                            .keyboardShortcut("e", modifiers: [.command, .shift])
                            .help("导出当前范围的 CSV  ⇧⌘E")
                        ScanButton(toolbar: true)
                    }
                } else if app.page == .system {
                    ToolbarItem(placement: .primaryAction) {
                        Button("系统采样与显示", systemImage: "slider.horizontal.3") { app.showSystemSettings = true }
                            .help("系统采样与显示")
                    }
                } else if app.page == .limits {
                    ToolbarItemGroup(placement: .primaryAction) {
                        ScanButton(toolbar: true)
                        Button("连接服务", systemImage: "plus") { app.connecting = true }
                            .disabled(app.accounts.loadFailed).help("连接服务  ⌘N")
                    }
                }
            }
        }
        .onAppear { app.openWindow = openWindow }
        .sheet(isPresented: Bindable(app).showSystemSettings) { MonitorSettings().environment(app) }
        .alert("导出失败", isPresented: $exportFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请检查文件夹的写入权限和可用磁盘空间。")
        }
    }

    @ViewBuilder private var usage: some View {
        if app.snapshot.days.isEmpty && app.selection.client == nil {
            empty
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: Layout.large) {
                        if app.snapshot.scannedAt == nil && app.isScanning {
                            ProgressView("正在整理本机历史，当前显示最近的记录。", value: app.scanProgress)
                        }
                        if app.scanError != nil || app.snapshot.incomplete {
                            Button {
                                app.page = .settings
                            } label: {
                                Label("部分记录未能更新，查看数据来源", systemImage: "exclamationmark.triangle")
                            }.buttonStyle(.link)
                        }
                        Overview(report: app.report)
                    }
                    .frame(maxWidth: Layout.maxDetail)
                    .padding(Layout.inset)
                    .frame(maxWidth: .infinity)
                    .id("summary")
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: app.selection.period) {
                    reader.scrollTo("summary", anchor: .top)
                }
                .onChange(of: app.selection.focus) {
                    reader.scrollTo("summary", anchor: .top)
                }
                .onChange(of: app.selection.fromActivity) {
                    if !app.selection.fromActivity { reader.scrollTo("activity", anchor: .top) }
                }
            }
        }
    }

    @ViewBuilder
    private var empty: some View {
        if let error = app.scanError {
            ContentUnavailableView {
                Label("扫描未完成", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("重试") { app.refresh() }
            }
        } else if app.isScanning {
            ProgressView("正在读取本机用量…", value: app.scanProgress).frame(maxWidth: 280)
        } else if app.snapshot.incomplete {
            ContentUnavailableView {
                Label("未能完整读取用量", systemImage: "exclamationmark.triangle")
            } description: {
                Text("请在设置中查看读取失败的来源和文件权限。")
            } actions: {
                Button("查看数据来源") { app.page = .settings }
            }
        } else {
            ContentUnavailableView {
                Label("尚无用量记录", systemImage: "chart.bar.xaxis")
            } description: {
                Text("在设置里查看支持的客户端和本机数据目录。")
            } actions: {
                Button("查看数据来源") { app.page = .settings }
            }
        }
    }

    private func export() {
        let report = app.report
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = report.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let start = formatter.string(from: report.selection.lowerBound)
        let end = formatter.string(from: report.selection.upperBound)
        let scope = app.selection.client.map { "-" + $0.rawValue } ?? ""
        panel.nameFieldStringValue = "Neko\(scope)-\(start)" + (start == end ? "" : "_\(end)") + ".csv"
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try report.csv.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                exportFailed = true
            }
        }
    }
}

private struct DateRangePicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    let today: Date
    let apply: (ClosedRange<Date>) -> Void

    init(selection: ClosedRange<Date>, today: Date, apply: @escaping (ClosedRange<Date>) -> Void) {
        _start = State(initialValue: selection.lowerBound)
        _end = State(initialValue: selection.upperBound)
        self.today = today
        self.apply = apply
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.regular) {
            Text("自定日期").font(.headline)
            DatePicker("从", selection: $start, in: ...today, displayedComponents: .date)
                .onChange(of: start) { if end < start { end = start } }
            DatePicker("至", selection: $end, in: ...today, displayedComponents: .date)
                .onChange(of: end) { if start > end { start = end } }
            HStack {
                Button("本月") {
                    start = Calendar.current.dateInterval(of: .month, for: today)!.start
                    end = today
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用") { apply(min(start, end)...max(start, end)) }.keyboardShortcut(.defaultAction)
            }
        }.datePickerStyle(.compact).padding(Layout.large).frame(width: 280)
    }
}

struct ScanStatus: View {
    @Environment(AppModel.self) private var app
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.small) {
            if let fraction = app.scanProgress, app.isScanning, app.snapshot.scannedAt == nil {
                ProgressView(value: fraction).controlSize(.small)
                Text("正在整理记录  \(Format.percent(fraction))")
            } else if app.scanError != nil {
                Label("更新失败", systemImage: "exclamationmark.circle")
            } else if let date = app.snapshot.scannedAt {
                Label("扫描于 \(Format.clock(date))", systemImage: "checkmark.circle")
                if !compact, let latest = app.snapshot.sources.values.compactMap(\.latest).max() {
                    Text("最近用量 " + Format.observed(latest, now: app.now)).lineLimit(1).minimumScaleFactor(0.9)
                }
            } else {
                Text("正在查找本地记录…")
            }
        }
        .font(Layout.detail).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
