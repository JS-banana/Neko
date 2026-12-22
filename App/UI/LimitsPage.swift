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
            let count = width >= 778 ? 2 : 1
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: Layout.regular) {
                        ForEach(Array(stride(from: 0, to: rows.count, by: count)), id: \.self) { index in
                            HStack(alignment: .top, spacing: Layout.regular) {
                                ForEach(rows[index..<min(index + count, rows.count)]) { row in
                                    card(row).frame(maxWidth: .infinity)
                                }
                                if count == 2 && index + 1 == rows.count {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                                }
                            }
                        }
                    }
                    .transaction(value: count) { $0.animation = nil }
                    .reveal(on: count, reduced: reduceMotion)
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

    private func card(_ row: Connection) -> some View {
        let selected = row.id == app.selectedAccount
        let accounts = app.accounts
        let summary = AccountSummary(
            row: row, now: app.now,
            error: selected || row.paused ? nil : accounts.errors[row.id], busy: accounts.loading.contains(row.id))
        return Button {
            if selected { close() } else { app.selectedAccount = row.id }
        } label: {
            Surface(inset: Layout.regular) { summary }
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: Layout.corner).strokeBorder(.tint.opacity(0.55))
                    }
                }
        }
        .buttonStyle(PressFeedback(corner: Layout.corner))
        .id(row.id)
        .focused($focused, equals: row.id)
        .help(selected ? "收起账户详情" : "查看 \(row.title) 详情")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private enum AccountAction {
    case edit, rename, query, migrate, remove

    func title(for row: Connection?) -> String {
        switch self {
        case .edit: "编辑账户"
        case .rename: "重命名"
        case .query: "查询 \(row?.service ?? "") 额度？"
        case .migrate: "从 TokenScope 复制密钥？"
        case .remove: "移除 \(row?.title ?? "")？"
        }
    }

    func message(for row: Connection) -> String {
        switch self {
        case .edit: return ""
        case .rename: return "仅更改本机显示名称。留空恢复原名。"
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

    private var busy: Bool { app.accounts.loading.contains(row.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Layout.small) {
                if !wide {
                    Button("返回", systemImage: "chevron.backward", action: close)
                        .buttonStyle(.borderless).labelStyle(.iconOnly).keyboardShortcut(.cancelAction)
                        .help("返回账户列表  Esc")
                }
                QuotaTitle(row: row, chevron: false)
                Spacer(minLength: 0)
                if row.canRefresh {
                    Button("刷新额度", systemImage: "arrow.clockwise") { app.queryNow(row.id) }
                        .labelStyle(.iconOnly).buttonBorderShape(.circle)
                        .disabled(busy).help("刷新 " + row.title + " 额度")
                }
                if wide {
                    Button("收起详情", systemImage: "xmark", action: close)
                        .labelStyle(.iconOnly).buttonBorderShape(.circle).keyboardShortcut(.cancelAction)
                        .help("收起详情  Esc")
                }
            }
            .padding(.horizontal, Layout.large).padding(.vertical, Layout.section)
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.section) {
                    if !wide && !row.paused {
                        AccountSummary(
                            row: row, now: app.now, showHeader: false,
                            error: app.accounts.errors[row.id], busy: busy
                        )
                        .padding(.bottom, Layout.small)
                    }
                    if wide && !row.paused, let error = app.accounts.errors[row.id] {
                        Label(error, systemImage: "network.slash")
                            .foregroundStyle(Color(.muted)).font(Layout.detail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if row.api?.needsLegacyKey == true {
                        Button("迁移密钥…") { perform(.migrate) }
                    }
                    preferences
                    if !row.paused, row.needsVerification {
                        Text("请先刷新额度，核对当前账号后再修改名称和周期偏好。")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let quota = row.quota, !quota.balances.isEmpty {
                        balances(quota)
                    }
                }
                .frame(maxWidth: wide ? .infinity : 530, alignment: .leading)
                .padding(.horizontal, Layout.large).padding(.bottom, Layout.section)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(row.id)
            Divider()
            actions.padding(Layout.large).disabled(busy)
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

    private var actions: some View {
        VStack(alignment: .leading, spacing: Layout.regular) {
            if let api = row.api {
                Text(api.url?.host ?? api.provider.title)
                    .font(Layout.detail).foregroundStyle(Color(.muted)).textSelection(.enabled)
            }
            if row.options.queryApproved == true {
                Button("停止联网查询", systemImage: "network.slash") {
                    app.accounts.display[row.id].queryApproved = false
                    app.updateClock()
                }
            } else if row.canQuery && !row.paused {
                Button("连接并查询…", systemImage: "network") { perform(.query) }
            }
            HStack(spacing: Layout.regular) {
                if row.api != nil {
                    Button("编辑接入…", systemImage: "key.horizontal") { perform(.edit) }
                } else {
                    Button("接入方式…", systemImage: "info.circle") { instructions = true }
                }
                Button("重命名…", systemImage: "pencil") { perform(.rename) }
                    .disabled(row.needsVerification)
                Spacer(minLength: 0)
                Button("移除连接…", systemImage: "trash", role: .destructive) { perform(.remove) }
                    .labelStyle(.iconOnly).help("移除连接…")
            }
        }
        .buttonStyle(.borderless).frame(maxWidth: wide ? .infinity : 530, alignment: .leading)
    }

    private var preferences: some View {
        let id = row.id
        let windows = row.needsVerification ? [] : row.windows(at: app.now)
        let accounts = app.accounts
        return Surface(inset: Layout.medium) {
            VStack(spacing: Layout.medium) {
                SwitchRow(
                    "显示额度",
                    isOn: Binding(
                        get: { !accounts.display[id].disabled },
                        set: { enabled in
                            accounts.display.setEnabled(enabled, for: id)
                            app.updateClock()
                            if enabled && row.local != nil { app.refresh() }
                        }
                    )
                )
                .disabled(row.paused && busy)
                .help("关闭后停止采集和查询该服务的额度，仍统计本机用量")
                if row.paused {
                    Text(row.options.queryApproved == true ? "已停止查询。开启后按原授权恢复刷新。" : "已停止采集额度，仍统计本机用量。")
                        .font(Layout.detail).foregroundStyle(Color(.muted))
                } else if !windows.isEmpty {
                    Divider()
                    Text("弹层显示的周期").font(Layout.label).foregroundStyle(Color(.muted))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                        HStack(spacing: Layout.tiny) {
                            Toggle(
                                window.name,
                                isOn: Binding(
                                    get: { !accounts.display[id].hiddenPeriods.contains(window.id) },
                                    set: { show in
                                        accounts.display[id].showPeriod(window.id, visible: show, windows: windows)
                                        app.updateClock()
                                    }
                                )
                            )
                            .toggleStyle(.checkbox)
                            Spacer()
                            if windows.count > 1 {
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

    private func balances(_ quota: Quota) -> some View {
        VStack(alignment: .leading, spacing: Layout.small) {
            Text("余额明细").font(Layout.label).foregroundStyle(Color(.muted)).accessibilityAddTraits(.isHeader)
            Surface(inset: Layout.medium) {
                VStack(spacing: Layout.medium) {
                    ForEach(quota.balances.indices, id: \.self) { index in
                        let balance = quota.balances[index]
                        if index > 0 { Divider() }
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
                }
                .font(Layout.detail)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
