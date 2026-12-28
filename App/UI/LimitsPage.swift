import SwiftUI

struct LimitsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @State private var action: AccountAction?
    @State private var editing: APIAccount?
    @State private var name = ""
    @State private var settledCount: Int?
    @FocusState private var focused: String?

    var body: some View {
        @Bindable var app = app
        let rows = app.connections
        let selected = rows.first { $0.id == app.selectedAccount }
        GeometryReader { geometry in
            let wide = geometry.size.width >= 798
            let available = geometry.size.width - (wide && selected != nil ? Layout.inspectorWidth : 0)
            let targetCount = available >= 778 ? 2 : 1
            let count = (settledCount == 1 && targetCount == 2 && !reduceMotion) ? 1 : targetCount
            HStack(spacing: 0) {
                if wide || selected == nil {
                    list(rows, count: count)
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
            .task(id: targetCount) {
                if targetCount == 1 || reduceMotion || settledCount == nil {
                    settledCount = targetCount
                } else {
                    try? await Task.sleep(for: .milliseconds(190))
                    if !Task.isCancelled { settledCount = targetCount }
                }
            }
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
                        if await app.accounts.remove(row) {
                            if app.preferences.activeMenuAccountID == row.id {
                                app.preferences.setMenuAccount(nil)
                            }
                            if app.selectedAccount == row.id { app.selectedAccount = nil }
                        }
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
                Text(
                    (action?.message(for: row) ?? "") + " "
                        + L10n.text("连接后立即查询，随后按全局设置刷新（\(app.quotaFrequency)）。"))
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

    @ViewBuilder private func list(_ rows: [Connection], count: Int) -> some View {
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
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: Layout.regular) {
                        ForEach(Array(stride(from: 0, to: rows.count, by: count)), id: \.self) { index in
                            HStack(alignment: .top, spacing: Layout.regular) {
                                ForEach(rows[index..<min(index + count, rows.count)]) { row in
                                    card(row).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                }
                                if count == 2 && index + 1 == rows.count {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .transaction(value: count) { $0.animation = nil }
                    .reveal(on: count, reduced: reduceMotion)
                    .frame(maxWidth: Layout.maxDetail)
                    .padding(.horizontal, Layout.inset).padding(.vertical, Layout.section)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.never)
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
            row: row, now: app.now, selected: selected,
            inMenuBar: !row.paused && app.preferences.activeMenuAccountID == row.id,
            error: selected || row.paused ? nil : accounts.errors[row.id], busy: accounts.loading.contains(row.id))
        return Button {
            if selected { close() } else { app.selectedAccount = row.id }
        } label: {
            Surface(inset: Layout.regular, selected: selected, fillHeight: true) { summary }
        }
        .buttonStyle(PressFeedback(corner: Layout.corner))
        .id(row.id)
        .focused($focused, equals: row.id)
        .help(selected ? L10n.text("收起账户详情") : L10n.text("查看 \(row.title) 详情"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private enum AccountAction {
    case edit, rename, query, migrate, remove

    func title(for row: Connection?) -> String {
        switch self {
        case .edit: L10n.text("编辑账户")
        case .rename: L10n.text("重命名")
        case .query: L10n.text("查询 \(row?.service ?? "") 额度？")
        case .migrate: L10n.text("从 TokenScope 复制密钥？")
        case .remove: L10n.text("移除 \(row?.title ?? "")？")
        }
    }

    func message(for row: Connection) -> String {
        switch self {
        case .edit: return ""
        case .rename: return L10n.text("仅更改本机显示名称。留空恢复原名。")
        case .remove:
            if row.api != nil {
                return L10n.text("删除本机配置和 Neko 的钥匙串密钥。不会撤销服务端密钥、删除旧版密钥或清除用量。")
            }
            return L10n.text("停止接入该来源，后续扫描不会重新连接。不会退出客户端或删除用量历史。")
        case .migrate:
            return L10n.text("为 \(row.api?.url?.host ?? row.service) 复制本机钥匙串密钥。保留旧密钥，不发起查询。")
        case .query:
            if row.local == .agy {
                return L10n.text("将运行 agy usage --json。官方 CLI 会使用当前登录会话，可能连接 Google 服务。Neko 不读取登录凭证。")
            }
            if row.local == .codex {
                return L10n.text("将通过本机官方 Codex 查询当前 ChatGPT 账号，可能联网。Neko 不读取登录凭证，不切换账号。")
            }
            return L10n.text("将使用本机钥匙串中的密钥查询 \(row.api?.url?.host ?? row.service)。")
        }
    }
}

private struct DetailAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var disabled = false
    let run: () -> Void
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
                    Button(action: close) {
                        Image(systemName: "chevron.backward")
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedback())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("返回")
                    .help("返回账户列表 · Esc")
                }
                VStack(alignment: .leading, spacing: 2) {
                    QuotaTitle(row: row, chevron: false)
                    if let host = row.api?.url?.host {
                        Text(host)
                            .font(Layout.detail)
                            .foregroundStyle(Color(.muted))
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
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
                    }
                    if wide && !row.paused, let error = app.accounts.errors[row.id] {
                        Label(error, systemImage: "network.slash")
                            .foregroundStyle(Color(.muted)).font(Layout.detail)
                            .fixedSize(horizontal: false, vertical: true)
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
                    actionsSection.disabled(busy)
                }
                .frame(maxWidth: wide ? .infinity : 530, alignment: .leading)
                .padding(.horizontal, Layout.large).padding(.bottom, Layout.section)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .id(row.id)
        }
        .background(Color(.inspector))
        .sheet(isPresented: $instructions) {
            if let service = row.local {
                VStack(alignment: .leading, spacing: Layout.large) {
                    Text(L10n.text("\(service.title) 接入方式")).font(Layout.heading)
                    LocalSetup(service: service)
                    HStack {
                        Spacer()
                        Button("完成") { instructions = false }.keyboardShortcut(.defaultAction)
                    }
                }.padding(Layout.section).frame(width: 460)
            }
        }
    }

    private var actionItems: [DetailAction] {
        var items: [DetailAction] = []
        if row.canRefresh {
            items.append(
                DetailAction(id: "refresh", title: L10n.text("立即刷新"), symbol: "arrow.clockwise") {
                    app.queryNow(row.id)
                })
        }
        if row.options.queryApproved == true {
            items.append(
                DetailAction(id: "stop-query", title: L10n.text("停止联网查询"), symbol: "network.slash") {
                    app.accounts.display[row.id].queryApproved = false
                    app.updateClock()
                })
        } else if row.canQuery && !row.paused {
            items.append(
                DetailAction(id: "query", title: L10n.text("连接并查询…"), symbol: "network") {
                    perform(.query)
                })
        }
        if row.api?.needsLegacyKey == true {
            items.append(
                DetailAction(id: "migrate", title: L10n.text("迁移密钥…"), symbol: "key.viewfinder") {
                    perform(.migrate)
                })
        }
        if row.api != nil {
            items.append(
                DetailAction(id: "edit", title: L10n.text("编辑接入…"), symbol: "key.horizontal") {
                    perform(.edit)
                })
        } else {
            items.append(
                DetailAction(id: "setup", title: L10n.text("接入方式…"), symbol: "info.circle") {
                    instructions = true
                })
        }
        items.append(
            DetailAction(
                id: "rename", title: L10n.text("重命名…"), symbol: "pencil", disabled: row.needsVerification
            ) {
                perform(.rename)
            })
        return items
    }

    private var actionsSection: some View {
        let items = actionItems
        return VStack(alignment: .leading, spacing: Layout.medium) {
            VStack(alignment: .leading, spacing: Layout.small) {
                Text("操作")
                    .font(Layout.label)
                    .foregroundStyle(Color(.muted))
                    .accessibilityAddTraits(.isHeader)
                Surface(inset: Layout.tiny) {
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            if item.id != items.first?.id {
                                Divider()
                                    .padding(.leading, 44)
                                    .padding(.trailing, Layout.medium)
                            }
                            Button(action: item.run) {
                                HStack(spacing: Layout.medium) {
                                    Image(systemName: item.symbol)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .frame(width: 26, height: 26)
                                        .background(Color(.inset), in: RoundedRectangle(cornerRadius: 7))
                                        .accessibilityHidden(true)
                                    Text(item.title)
                                        .font(Layout.row)
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, Layout.small)
                                .frame(minHeight: 40)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressFeedback(corner: 10))
                            .disabled(item.disabled)
                        }
                    }
                }
            }
            Button(role: .destructive) {
                perform(.remove)
            } label: {
                Surface(inset: 0) {
                    Text("移除连接…")
                        .font(Layout.row)
                        .foregroundStyle(Color(.inkCritical))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .contentShape(RoundedRectangle(cornerRadius: Layout.corner))
            }
            .buttonStyle(PressFeedback(corner: Layout.corner))
            .help("移除连接…")
        }
    }

    private var preferences: some View {
        let id = row.id
        let windows = row.needsVerification ? [] : row.windows(at: app.now)
        let accounts = app.accounts
        let isPinnedToMenu = !row.paused && app.preferences.activeMenuAccountID == id
        let selectedMenuIDs = accounts.display[id].selectedMenuPeriods(in: windows)
        return Surface(inset: Layout.medium) {
            VStack(alignment: .leading, spacing: Layout.medium) {
                SwitchRow(
                    L10n.text("显示额度"),
                    isOn: Binding(
                        get: { !accounts.display[id].disabled },
                        set: { enabled in
                            accounts.display.setEnabled(enabled, for: id)
                            if !enabled && app.preferences.activeMenuAccountID == id {
                                app.preferences.setMenuAccount(nil)
                            }
                            app.updateClock()
                            if enabled && row.local != nil { app.refresh() }
                        }
                    )
                )
                .disabled(row.paused && busy)
                .help("关闭后停止采集和查询该服务的额度，仍统计本机用量")
                if row.paused {
                    Text(
                        row.options.queryApproved == true
                            ? L10n.text("已停止查询。开启后按原授权恢复刷新。")
                            : L10n.text("已停止采集额度，仍统计本机用量。")
                    )
                    .font(Layout.detail).foregroundStyle(Color(.muted))
                } else {
                    Divider()
                    SwitchRow(
                        L10n.text("在菜单栏中显示"),
                        isOn: Binding(
                            get: { app.preferences.activeMenuAccountID == id },
                            set: { pinned in
                                app.preferences.setMenuAccount(pinned ? id : nil)
                                app.updateClock()
                            }
                        )
                    )
                    .help("顶部菜单栏同时只显示一个服务，开启后自动替换当前服务")
                    if isPinnedToMenu && app.preferences.iconOnly {
                        HStack(spacing: Layout.small) {
                            Text("设置中已开启「仅显示图标」")
                                .font(Layout.detail).foregroundStyle(Color(.muted))
                            Spacer(minLength: 0)
                            Button("停用") { app.preferences.iconOnly = false }
                                .buttonStyle(.link)
                                .font(Layout.detail)
                        }
                    }
                    if isPinnedToMenu && row.quota == nil && row.options.queryApproved != true && row.canQuery {
                        Text("当前仅读本机快照，开启联网查询后可自动刷新。")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !windows.isEmpty {
                        Divider()
                        if isPinnedToMenu && (windows.count >= 2 || selectedMenuIDs.isEmpty) {
                            VStack(alignment: .leading, spacing: Layout.small) {
                                HStack(spacing: Layout.small) {
                                    Text("周期显示").font(Layout.label).foregroundStyle(Color(.muted))
                                    Spacer(minLength: 0)
                                    Text("弹层").font(Layout.label).foregroundStyle(Color(.muted))
                                        .lineLimit(1)
                                        .frame(width: 52)
                                    Text("菜单栏").font(Layout.label).foregroundStyle(Color(.muted))
                                        .lineLimit(1)
                                        .frame(width: 58)
                                }
                                ForEach(windows) { window in
                                    let inMenu = selectedMenuIDs.contains(window.id)
                                    let menuDisabled =
                                        (inMenu && selectedMenuIDs.count <= 1)
                                        || (!inMenu && selectedMenuIDs.count >= 2)
                                    HStack(spacing: Layout.small) {
                                        Text(window.displayName)
                                            .font(.body)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                        Toggle(
                                            isOn: Binding(
                                                get: { !accounts.display[id].hiddenPeriods.contains(window.id) },
                                                set: { show in
                                                    accounts.display[id].showPeriod(
                                                        window.id, visible: show, windows: windows)
                                                    app.updateClock()
                                                }
                                            )
                                        ) {
                                            EmptyView()
                                        }
                                        .labelsHidden()
                                        .toggleStyle(.checkbox)
                                        .frame(width: 52)
                                        .accessibilityLabel(L10n.text("\(window.displayName) 在弹层显示"))
                                        Toggle(
                                            isOn: Binding(
                                                get: { inMenu },
                                                set: { selected in
                                                    accounts.display[id].setMenuPeriod(
                                                        window.id, selected: selected, windows: windows)
                                                    app.updateClock()
                                                }
                                            )
                                        ) {
                                            EmptyView()
                                        }
                                        .labelsHidden()
                                        .toggleStyle(.checkbox)
                                        .frame(width: 58)
                                        .disabled(menuDisabled)
                                        .help(
                                            inMenu && selectedMenuIDs.count <= 1
                                                ? L10n.text("菜单栏至少保留 1 项")
                                                : !inMenu && selectedMenuIDs.count >= 2
                                                    ? L10n.text("菜单栏最多显示 2 项")
                                                    : (inMenu ? L10n.text("从菜单栏移除") : L10n.text("在菜单栏显示"))
                                        )
                                        .accessibilityLabel(L10n.text("\(window.displayName) 在菜单栏显示"))
                                    }
                                    .frame(minHeight: 22)
                                }
                                if windows.count > 2 {
                                    Text("菜单栏最多显示 2 项（已选 \(selectedMenuIDs.count)/2）")
                                        .font(Layout.detail)
                                        .foregroundStyle(Color(.muted))
                                }
                            }
                        } else {
                            Text("弹层显示的周期").font(Layout.label).foregroundStyle(Color(.muted))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            ForEach(windows) { window in
                                Toggle(
                                    window.displayName,
                                    isOn: Binding(
                                        get: { !accounts.display[id].hiddenPeriods.contains(window.id) },
                                        set: { show in
                                            accounts.display[id].showPeriod(window.id, visible: show, windows: windows)
                                            app.updateClock()
                                        }
                                    )
                                )
                                .toggleStyle(.checkbox)
                                .frame(minHeight: 22, alignment: .leading)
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
                        InfoRow(L10n.text("可用余额"), value: Format.money(balance.total, balance.currency))
                        if let topUp = balance.toppedUp {
                            InfoRow(
                                balance.spend == nil ? L10n.text("充值余额") : L10n.text("累计充值"),
                                value: Format.money(topUp, balance.currency)
                            )
                        }
                        if let grant = balance.granted {
                            InfoRow(L10n.text("赠送"), value: Format.money(grant, balance.currency))
                        }
                        if let spend = balance.spend {
                            InfoRow(L10n.text("已用"), value: Format.money(spend, balance.currency))
                        }
                        if let frozen = balance.frozen {
                            InfoRow(L10n.text("冻结"), value: Format.money(frozen, balance.currency))
                        }
                    }
                }
                .font(Layout.detail)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
