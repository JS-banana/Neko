import SwiftUI
import UniformTypeIdentifiers

enum Page: String, Identifiable, CaseIterable {
    case overview = "用量总览"
    case limits = "额度"
    case system = "系统状态"
    case settings = "设置"
    static let main: [Page] = [.overview, .limits, .system]
    var id: Self { self }
    var title: String {
        switch self {
        case .overview: L10n.text("用量总览")
        case .limits: L10n.text("额度")
        case .system: L10n.text("系统状态")
        case .settings: L10n.text("设置")
        }
    }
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
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var exportFailed = false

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
            .allowsHitTesting(app.sharePrintRequest == nil)
            .accessibilityHidden(app.sharePrintRequest != nil)
            .overlay {
                if app.page == .overview, let session = app.sharePrintRequest {
                    SharePrintOverlay(
                        session: session,
                        onComplete: {
                            // Let the sheet take over dimming without flashing the dashboard.
                            let fade = session.phase == .tearing && !reduceMotion
                            withAnimation(fade ? Layout.expand : nil) { app.presentReceipt(session) }
                        },
                        onDismiss: { app.sharePrintRequest = nil }
                    )
                    .id(session.id)
                    .transition(.opacity)
                }
            }
            .safeAreaInset(edge: .top) {
                if let warning = app.migrationWarning {
                    Label(warning, systemImage: "info.circle").padding(Layout.medium)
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
                                .disabled(app.sharing)
                                .keyboardShortcut("[")
                                .help(backTitle + "  ⌘[")
                        }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        shareAndExportMenu
                        ScanButton(toolbar: true)
                            .disabled(app.sharePrintRequest != nil)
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
        .scrollIndicators(.never)
        .onAppear { app.openWindow = openWindow }
        .onChange(of: app.page) { _, next in
            if next != .overview { app.sharePrintRequest = nil }
        }
        .onChange(of: app.csvExportRequested, initial: true) { _, requested in
            guard requested else { return }
            app.csvExportRequested = false
            if app.page == .overview && app.canExportCSV { export() }
        }
        .sheet(isPresented: Bindable(app).showSystemSettings) { MonitorSettings().environment(app) }
        .sheet(isPresented: Bindable(app).showUsageSources) { UsageSources().environment(app) }
        .sheet(item: Bindable(app).shareStudioRequest) { session in
            ShareStudioView(session: session).environment(app)
        }
        .alert("导出失败", isPresented: $exportFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请检查文件夹的写入权限和可用磁盘空间。")
        }
    }

    @ViewBuilder private var usage: some View {
        if app.snapshot.days.isEmpty
            && (app.selection.client == nil || app.scanError != nil || app.snapshot.incomplete || app.isScanning)
        {
            empty
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: Layout.large) {
                        if app.snapshot.scannedAt == nil && app.isScanning {
                            ProgressView("正在整理本机历史，当前显示最近的记录。", value: app.scanProgress)
                        }
                        if app.scanError != nil || app.snapshot.incomplete {
                            scanIssueBanner
                        }
                        Overview(report: app.report)
                    }
                    .frame(maxWidth: Layout.maxDetail)
                    .padding(Layout.inset)
                    .frame(maxWidth: .infinity)
                    .id("summary")
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: app.selection.period) {
                    reader.scrollTo("summary", anchor: .top)
                }
                .onChange(of: app.selection.focus) {
                    reader.scrollTo("summary", anchor: .top)
                }
                .onChange(of: app.selection.activityReturns) {
                    reader.scrollTo("activity", anchor: .top)
                }
            }
        }
    }

    private var scanIssueBanner: some View {
        let affected = Agent.allCases.filter { app.snapshot.sources[$0]?.incomplete == true }.map(\.title)
        let message: String = {
            if let error = app.scanError { return error }
            if !affected.isEmpty {
                return L10n.text("\(L10n.list(affected)) 的部分记录未能完整读取，已保留上次统计。")
            }
            return L10n.text("部分记录未能完整读取，已保留上次统计。")
        }()
        return HStack(spacing: Layout.medium) {
            Image(systemName: "folder.badge.questionmark")
                .foregroundStyle(Color(.inkLow))
                .accessibilityHidden(true)
            Text(message)
                .font(Layout.label)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Layout.small)
            Button("查看来源") { app.showUsageSources = true }
                .buttonStyle(.borderless)
                .font(Layout.label)
                .foregroundStyle(Color(.inkLow))
                .frame(minHeight: 24)
            Button("重试") { app.refresh() }
                .buttonStyle(.borderless)
                .font(Layout.label)
                .foregroundStyle(Color.accentColor)
                .disabled(app.isScanning)
                .frame(minHeight: 24)
        }
        .padding(.horizontal, Layout.regular)
        .padding(.vertical, Layout.medium)
        .background(Color(.inkAmber).opacity(0.10), in: RoundedRectangle(cornerRadius: Layout.tileCorner))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.tileCorner)
                .strokeBorder(
                    Color(.inkAmber).opacity(contrast == .increased ? 0.65 : 0.30),
                    lineWidth: contrast == .increased ? 1.0 : 0.8)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var empty: some View {
        if let error = app.scanError {
            ContentUnavailableView {
                Label("扫描未完成", systemImage: "folder.badge.questionmark")
            } description: {
                Text(error)
            } actions: {
                Button("重试") { app.refresh() }
            }
        } else if app.isScanning {
            ProgressView("正在读取本机用量…", value: app.scanProgress).frame(maxWidth: 280)
        } else if app.snapshot.incomplete {
            ContentUnavailableView {
                Label("未能完整读取用量", systemImage: "folder.badge.questionmark")
            } description: {
                Text("查看受影响的客户端，检查文件权限或重新扫描。")
            } actions: {
                Button("查看数据来源") { app.showUsageSources = true }
            }
        } else {
            ContentUnavailableView {
                Label("尚无用量记录", systemImage: "chart.bar.xaxis")
            } description: {
                Text("查看支持的客户端和本机数据目录。")
            } actions: {
                Button("查看数据来源") { app.showUsageSources = true }
            }
        }
    }

    private var shareAndExportMenu: some View {
        Menu {
            Button("分享小票…") { app.openShare() }
                .disabled(!app.canShare)
            Button("导出 CSV…") { export() }
                .disabled(!app.canExportCSV)
        } label: {
            Label("分享与导出", systemImage: "square.and.arrow.up")
        }
        .disabled(app.sharing)
        .help("分享当前用量小票或导出 CSV")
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

struct ScanStatus: View {
    @Environment(AppModel.self) private var app
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.small) {
            if let fraction = app.scanProgress, app.isScanning, app.snapshot.scannedAt == nil {
                ProgressView(value: fraction).controlSize(.small)
                Text("正在整理记录 \(Format.percent(fraction))").monospacedDigit()
            } else if let error = app.scanError {
                Label(error, systemImage: "folder.badge.questionmark")
            } else if app.snapshot.incomplete {
                Label("部分来源未能完整读取", systemImage: "folder.badge.questionmark")
            } else if let date = app.snapshot.scannedAt {
                Label("扫描于 \(Format.clock(date))", systemImage: "checkmark.circle").monospacedDigit()
                if !compact, let latest = app.snapshot.sources.values.compactMap(\.latest).max() {
                    Text(L10n.text("最近用量 \(Format.observed(latest, now: app.now))")).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.9)
                }
            } else {
                Text("正在查找本机记录…")
            }
        }
        .font(Layout.detail).foregroundStyle(Color(.muted))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
