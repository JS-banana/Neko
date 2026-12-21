import SwiftUI

struct LimitsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @State private var action: AccountAction?
    @State private var editing: APIAccount?
    @State private var name = ""
    @FocusState private var focused: String?

    var body: some View {
        @Bindable var app = app
        let rows = app.connections
        let selected = rows.first { $0.id == app.selectedAccount }
        GeometryReader { geometry in
            let wide = geometry.size.width >= 798
            HStack(spacing: 0) {
                if wide || selected == nil {
                    list(rows, width: geometry.size.width - (wide && selected != nil ? Layout.inspectorWidth : 0))
                        .frame(maxWidth: .infinity)
                }
                if let selected {
                    if wide { Divider() }
                    AccountDetail(row: selected, wide: wide, close: close) { choice in
                        switch choice {
                        case .edit: editing = selected.api
                        case .rename:
                            name = selected.alias ?? ""
                            action = choice
                        default: action = choice
                        }
                    }
                    .frame(width: wide ? Layout.inspectorWidth : nil)
                    .frame(maxWidth: wide ? Layout.inspectorWidth : .infinity)
                    // Keep newly selected content attached to the sliding panel, even when interrupted.
                    .geometryGroup()
                    .transition(reduceMotion ? .identity : .move(edge: .trailing))
                    .zIndex(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : selected == nil ? Layout.ease : Layout.expand, value: selected != nil)
            .clipped()
        }
        .sheet(isPresented: $app.connecting) { ConnectService().environment(app) }
        .sheet(item: $editing) { api in
            APIEditor(provider: api.provider, previous: api).padding(Layout.section).frame(width: 500)
                .environment(app)
        }
        .alert(
            action?.title(for: selected) ?? "",
            isPresented: Binding(
                get: { action != nil && selected != nil }, set: { if !$0 { action = nil } }
            ), presenting: selected
        ) { row in
            if action == .rename { TextField(row.service, text: $name) }
            Button("取消", role: .cancel) {}
            switch action {
            case .remove:
                Button("移除", role: .destructive) {
                    Task {
                        if await app.accounts.remove(row), app.selectedAccount == row.id { app.selectedAccount = nil }
                        app.updateClock()
                    }
                }
            case .query:
                Button("连接并查询") { app.authorizeAndQuery(row.id) }
                Button("仅查一次") {
                    Task {
                        await app.accounts.query(row, mode: .once)
                        app.updateClock()
                    }
                }
            case .migrate:
                Button("复制到 Neko") {
                    if let api = row.api { Task { await app.accounts.migrateKey(api) } }
                }
            case .rename:
                Button("保存") {
                    guard app.connections.first(where: { $0.id == row.id })?.needsVerification == false else { return }
                    let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    app.accounts.display[row.id].alias = value.isEmpty ? nil : String(value.prefix(64))
                }
            case .pause:
                Button("暂停") {
                    app.accounts.display[row.id].connected = true
                    app.accounts.display[row.id].paused = true
                    app.updateClock()
                }
            case .edit, .none: EmptyView()
            }
        } message: { row in
            if action == .query {
                Text((action?.message(for: row) ?? "") + " 连接后立即查询，随后按全局设置刷新（" + app.quotaFrequency + "）。")
            } else {
                Text(action?.message(for: row) ?? "")
            }
        }
    }

    private func close() {
        let id = app.selectedAccount
        app.selectedAccount = nil
        Task { @MainActor in focused = id }
    }

    @ViewBuilder private func list(_ rows: [Connection], width: CGFloat) -> some View {
        if app.accounts.loadFailed {
            ContentUnavailableView(
                "无法读取账户配置", systemImage: "person.crop.circle.badge.questionmark",
                description: Text("已保留原配置，请检查本机备份后重新打开 Neko。"))
        } else if rows.isEmpty {
            if app.isScanning {
                ProgressView("正在读取本机额度…")
            } else {
                ContentUnavailableView(
                    "尚未连接服务", systemImage: "gauge.with.dots.needle.67percent",
                    description: Text("点右上角的加号连接服务，或按 ⌘N。"))
            }
        } else {
            let pinned = rows.first { $0.id == app.accounts.display.pinned && !$0.paused && $0.quota != nil }
            let others = rows.filter { $0.id != pinned?.id }
            let count = width >= 778 ? 2 : 1
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: Layout.regular) {
                        if let pinned {
                            card(pinned, pinned: true)
                                .padding(.bottom, Layout.large)
                        }
                        VStack(spacing: Layout.regular) {
                            ForEach(Array(stride(from: 0, to: others.count, by: count)), id: \.self) { index in
                                HStack(alignment: .top, spacing: Layout.regular) {
                                    ForEach(others[index..<min(index + count, others.count)]) { row in
                                        card(row, pinned: false).frame(maxWidth: .infinity)
                                    }
                                }
                            }
                        }
                        .transaction(value: count) { $0.animation = nil }
                        .reveal(on: count, reduced: reduceMotion)
                    }
                    .frame(maxWidth: Layout.maxDetail)
                    .padding(.horizontal, Layout.inset).padding(.vertical, Layout.section)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: app.selectedAccount, initial: true) {
                    if let id = app.selectedAccount { reader.scrollTo(id) }
                }
            }
        }
    }

    private func card(_ row: Connection, pinned: Bool) -> some View {
        let selected = row.id == app.selectedAccount
        let accounts = app.accounts
        let summary = AccountSummary(
            row: row, now: app.now, pinned: pinned,
            error: selected ? nil : accounts.errors[row.id], busy: accounts.loading.contains(row.id))
        return Button {
            if selected { close() } else { app.selectedAccount = row.id }
        } label: {
            if pinned {
                summary.padding(.vertical, Layout.tiny)
            } else {
                Surface(inset: Layout.regular) { summary }
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: Layout.corner).strokeBorder(.tint.opacity(0.55))
                        }
                    }
            }
        }
        .buttonStyle(PressFeedback(corner: Layout.corner))
        .id(row.id)
        .focused($focused, equals: row.id)
        .help(selected ? "收起账户详情" : "查看 \(row.title) 详情")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button(pinned ? "取消置顶" : "置顶") { accounts.display.pinned = pinned ? "" : row.id }
            Button("查看详情") { app.selectedAccount = row.id }
        }
    }
}

private enum AccountAction {
    case edit, rename, query, migrate, pause, remove

    func title(for row: Connection?) -> String {
        switch self {
        case .edit: "编辑账户"
        case .rename: "重命名"
        case .query: "查询 \(row?.service ?? "") 额度？"
        case .migrate: "从 TokenScope 复制密钥？"
        case .pause: "暂停 \(row?.title ?? "")？"
        case .remove: "移除 \(row?.title ?? "")？"
        }
    }

    func message(for row: Connection) -> String {
        switch self {
        case .edit: return ""
        case .rename: return "仅更改本机显示名称。留空恢复原名。"
        case .pause: return "停止采集和显示该连接的额度，保留账户、密钥和历史用量。"
        case .remove:
            if row.api != nil { return "删除本机配置和 Neko 的钥匙串密钥。不会撤销服务端密钥、删除旧版密钥或清除用量。" }
            return "停止接入该来源，后续扫描不会重新连接。不会退出客户端或删除用量历史。"
        case .migrate: return "为 \(row.api?.url?.host ?? row.service) 复制本机钥匙串密钥。保留旧密钥，不发起查询。"
        case .query:
            if row.local == .agy { return "将运行 agy usage --json。官方 CLI 会使用当前登录会话，可能连接 Google 服务。Neko 不读取登录凭证。" }
            if row.local == .codex { return "将通过本机官方 Codex 查询当前 ChatGPT 账号，可能联网。Neko 不读取登录凭证，不切换账号。" }
            return "将使用本机钥匙串中的密钥查询 \(row.api?.url?.host ?? row.service)。"
        }
    }
}

private struct AccountDetail: View {
    @Environment(AppModel.self) private var app
    let row: Connection
    let wide: Bool
    let close: () -> Void
    let perform: (AccountAction) -> Void
    @State private var instructions = false

    private var isPinned: Bool { app.accounts.display.pinned == row.id }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Layout.small) {
                if !wide {
                    Button("返回", systemImage: "chevron.backward", action: close)
                        .buttonStyle(.borderless).labelStyle(.iconOnly).keyboardShortcut(.cancelAction)
                        .help("返回账户列表  Esc")
                }
                VStack(alignment: .leading, spacing: Layout.tiny) {
                    QuotaTitle(row: row, chevron: false)
                    Text(subtitle).font(Layout.detail).foregroundStyle(Color(.muted))
                        .lineLimit(2).padding(.leading, 36)
                }
                Spacer(minLength: 0)
                more
                if wide {
                    Button("收起详情", systemImage: "xmark", action: close)
                        .labelStyle(.iconOnly).buttonBorderShape(.circle).keyboardShortcut(.cancelAction)
                        .help("收起详情  Esc")
                }
            }
            .padding(.horizontal, Layout.large).padding(.vertical, Layout.section)
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.section) {
                    if !wide && !row.paused, row.quota != nil {
                        AccountSummary(
                            row: row, now: app.now, showHeader: false, pinned: isPinned,
                            busy: app.accounts.loading.contains(row.id)
                        )
                        .padding(.bottom, Layout.small)
                    }
                    if let error = app.accounts.errors[row.id] {
                        Label(error, systemImage: "network.slash")
                            .foregroundStyle(Color(.muted)).font(Layout.detail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if row.api?.needsLegacyKey == true {
                        Button("迁移密钥…") { perform(.migrate) }
                    }
                    if row.paused {
                        Label("已暂停采集", systemImage: "pause.circle")
                        Button("恢复") { resume() }
                    } else {
                        if row.canQuery {
                            HStack {
                                Button {
                                    if row.canRefresh { app.queryNow(row.id) } else { perform(.query) }
                                } label: {
                                    Label(row.canRefresh ? "立即刷新" : "连接并查询…", systemImage: "arrow.clockwise")
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(app.accounts.loading.contains(row.id))
                                Spacer(minLength: 0)
                                if row.canRefresh {
                                    Text(app.quotaFrequency).font(Layout.detail).foregroundStyle(Color(.muted))
                                }
                            }
                        }
                        if row.needsVerification {
                            Text("请先刷新额度，核对当前账号后再修改名称和周期偏好。")
                                .font(Layout.detail).foregroundStyle(Color(.muted))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if row.local == .codex { menuPreferences }
                        popoverPreferences
                        if !row.windows(at: app.now).isEmpty { styles }
                    }
                    information
                }
                .frame(maxWidth: wide ? .infinity : 530, alignment: .leading)
                .padding(.horizontal, Layout.large).padding(.bottom, Layout.section)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(row.id)
        }
        .background(Color(.inspector))
        .sheet(isPresented: $instructions) {
            if let service = row.local {
                VStack(alignment: .leading, spacing: Layout.large) {
                    Text(service.title + " 接入方式").font(Layout.heading)
                    LocalSetup(service: service)
                    HStack {
                        Spacer()
                        Button("完成") { instructions = false }.keyboardShortcut(.defaultAction)
                    }
                }.padding(Layout.section).frame(width: 460)
            }
        }
    }

    private var subtitle: String {
        if let api = row.api { return api.url?.host ?? api.provider.title }
        if row.conflict { return "上次观测 · 待核对" }
        if row.quota?.codexOrigin == .appServer { return "本机当前账号" }
        return row.quota?.source ?? "本机与快照"
    }

    private var more: some View {
        Menu {
            if !row.paused && row.api?.needsLegacyKey != true {
                if row.canRefresh {
                    Button("停止联网查询", systemImage: "network.slash") {
                        app.accounts.display[row.id].queryApproved = false
                        app.updateClock()
                    }
                }
            }
            if row.api != nil {
                Button("编辑接入…", systemImage: "key.horizontal") { perform(.edit) }
            } else {
                Button("接入方式…", systemImage: "info.circle") { instructions = true }
            }
            Button("重命名…", systemImage: "pencil") { perform(.rename) }
                .disabled(row.needsVerification)
            Button(isPinned ? "取消置顶" : "置顶", systemImage: isPinned ? "pin.slash" : "pin") {
                app.accounts.display.pinned = isPinned ? "" : row.id
            }
            Divider()
            if row.paused {
                Button("恢复", systemImage: "play") { resume() }
            } else {
                Button("暂停…", systemImage: "pause") { perform(.pause) }
            }
            Button("移除连接…", systemImage: "trash", role: .destructive) { perform(.remove) }
        } label: {
            Label("管理账户", systemImage: "ellipsis.circle")
                .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly)
        .fixedSize().disabled(app.accounts.loading.contains(row.id)).help("管理账户")
    }

    private func resume() {
        app.accounts.display[row.id].paused = false
        app.updateClock()
        app.refresh()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Layout.small) {
            Text(title).font(Layout.label).foregroundStyle(Color(.muted)).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var menuPreferences: some View {
        section("菜单栏") {
            Surface(inset: Layout.medium) {
                VStack(spacing: Layout.medium) {
                    MenuPreview()
                    SwitchRow(
                        "固定周剩余",
                        isOn: Binding(
                            get: { !app.preferences.iconOnly && app.preferences.menuMode == .week },
                            set: {
                                app.preferences.iconOnly = false
                                app.preferences.menuMode = $0 ? .week : .off
                            }
                        )
                    )
                }
            }
        }
    }

    private var popoverPreferences: some View {
        let id = row.id
        let windows = row.needsVerification ? [] : row.windows(at: app.now)
        let accounts = app.accounts
        return section("弹层") {
            Surface(inset: Layout.medium) {
                VStack(spacing: Layout.medium) {
                    SwitchRow(
                        windows.count == 1 ? windows[0].name + "剩余" : "显示此账户",
                        isOn: Binding(
                            get: {
                                accounts.display[id].visible
                                    && (windows.count != 1
                                        || !accounts.display[id].hiddenPeriods.contains(windows[0].id))
                            },
                            set: { show in
                                accounts.display[id].visible = show
                                if show && windows.count == 1 {
                                    accounts.display[id].hiddenPeriods.remove(windows[0].id)
                                }
                            }
                        ))
                    if windows.count > 1 && row.options.visible {
                        ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                            Divider()
                            HStack(spacing: Layout.tiny) {
                                Toggle(
                                    window.name,
                                    isOn: Binding(
                                        get: { !accounts.display[id].hiddenPeriods.contains(window.id) },
                                        set: { show in
                                            if show {
                                                accounts.display[id].hiddenPeriods.remove(window.id)
                                            } else {
                                                accounts.display[id].hiddenPeriods.insert(window.id)
                                            }
                                        }
                                    )
                                )
                                .toggleStyle(.checkbox)
                                Spacer()
                                ForEach([-1, 1], id: \.self) { step in
                                    let up = step < 0
                                    Button(up ? "上移" : "下移", systemImage: up ? "chevron.up" : "chevron.down") {
                                        var order = windows.map(\.id)
                                        guard order.indices.contains(index + step) else { return }
                                        order.swapAt(index, index + step)
                                        accounts.display[id].order = order
                                    }
                                    .disabled(!windows.indices.contains(index + step))
                                    .buttonStyle(.borderless).labelStyle(.iconOnly).help(up ? "上移" : "下移")
                                    .accessibilityLabel((up ? "上移" : "下移") + window.name)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var styles: some View {
        let id = row.id
        return section("额度样式") {
            Segments(
                values: QuotaStyle.allCases,
                selection: Binding(
                    get: { app.accounts.display[id].style }, set: { app.accounts.display[id].style = $0 }
                ), height: 36
            ) { style in
                Group {
                    switch style {
                    case .bars: QuotaTrack(ratio: 0.68).frame(width: 44, height: 9)
                    case .ring:
                        Circle().trim(from: 0, to: 0.68)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: 14, height: 14)
                    case .number: Text("68%").font(Layout.value)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(style.title)
                .help(style.title)
            }
        }
    }

    private var information: some View {
        section("账户信息") {
            Surface(inset: Layout.medium) {
                VStack(spacing: Layout.medium) {
                    if let quota = row.quota {
                        if quota.sharedWeeklyPlan {
                            InfoRow("额度范围", value: "ChatGPT 与 Codex 共享")
                            Divider()
                        }
                        if let raw = quota.plan, !raw.isEmpty, quota.planName == nil {
                            InfoRow("套餐原值", value: raw)
                            Divider()
                        }
                        InfoRow("接入方式", value: quota.source)
                        Divider()
                        InfoRow("最近观测", value: Format.observed(quota.observed, now: app.now))
                        ForEach(quota.balances.indices, id: \.self) { index in
                            let balance = quota.balances[index]
                            Divider()
                            InfoRow("可用余额", value: Format.money(balance.total, balance.currency))
                            if let topUp = balance.toppedUp {
                                InfoRow(
                                    balance.spend == nil ? "充值余额" : "累计充值", value: Format.money(topUp, balance.currency)
                                )
                            }
                            if let grant = balance.granted {
                                InfoRow("赠送", value: Format.money(grant, balance.currency))
                            }
                            if let spend = balance.spend {
                                InfoRow("已用", value: Format.money(spend, balance.currency))
                            }
                            if let frozen = balance.frozen {
                                InfoRow("冻结", value: Format.money(frozen, balance.currency))
                            }
                        }
                    } else if let api = row.api {
                        InfoRow("接入方式", value: api.provider.title)
                        InfoRow("目标域名", value: api.url?.host ?? "地址无效")
                    } else if let service = row.local {
                        InfoRow(
                            "接入方式",
                            value: service == .agy ? "Antigravity CLI" : service == .codex ? "Codex CLI" : "本机快照")
                        if !row.paused {
                            Button("查看接入方式") { instructions = true }.buttonStyle(.link)
                        }
                    }
                }
                .font(Layout.detail)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
