import SwiftUI

private extension Provider {
    var availableVariables: [String] {
        guard !Launcher.preview else { return [] }
        return environmentNames.filter { getenv($0) != nil }
    }
}

struct ConnectService: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searching: Bool
    @State private var search = ""
    @State private var discovery = ServiceDiscovery()
    @State private var local: LocalService?
    @State private var provider: Provider?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: Layout.medium), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.section) {
                if let provider {
                    APIEditor(provider: provider, back: { self.provider = nil })
                } else if let local {
                    HStack {
                        backButton
                        MarkTile(agent: local.agent)
                        Text(local.title).font(Layout.heading)
                        Spacer()
                        closeButton
                    }
                    let current = app.connections.first { $0.id == local.id }
                    if current?.canRefresh == true {
                        Label("已连接", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color(.inkTeal))
                    } else if local.canQuery {
                        let found = discovery.local.contains(local)
                        Label(
                            found ? L10n.text("已找到本机客户端") : L10n.text("连接时检查本机客户端"),
                            systemImage: found ? "checkmark.circle.fill" : "desktopcomputer"
                        )
                        .foregroundStyle(found ? Color(.inkTeal) : Color(.muted))
                        Text(
                            local == .agy
                                ? L10n.text("使用 Antigravity CLI 当前登录的账号向 Google 查询额度。无需配置状态栏。")
                                : L10n.text("使用 Codex 官方客户端向 OpenAI 查询当前 ChatGPT 账号的额度。"))
                        Text("连接后立即查询，随后按全局设置刷新（\(app.quotaFrequency)）。")
                            .font(Layout.label).foregroundStyle(Color(.muted))
                    } else {
                        LocalSetup(service: local)
                    }
                    HStack {
                        if local.canQuery && current?.canRefresh != true {
                            Button("仅使用本机快照") { connect(local, online: false) }
                        }
                        Spacer()
                        if current?.canRefresh == true
                            || (!local.canQuery && current != nil && current?.paused == false)
                        {
                            Button("查看账户") {
                                app.selectedAccount = local.id; dismiss()
                            }
                            .keyboardShortcut(.defaultAction)
                        } else {
                            Button(local.canQuery ? L10n.text("连接并查询") : L10n.text("连接")) {
                                connect(local, online: local.canQuery)
                            }
                            .keyboardShortcut(.defaultAction)
                        }
                    }
                } else {
                    HStack(spacing: Layout.regular) {
                        Text("连接服务").font(Layout.heading)
                        Spacer()
                        HStack(spacing: Layout.small) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Color(.muted))
                            TextField("搜索", text: $search)
                                .textFieldStyle(.plain).focused($searching).accessibilityLabel("搜索服务")
                            if !search.isEmpty {
                                Button {
                                    search = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(Color(.muted))
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("清除")
                                .help("清除搜索")
                            }
                        }.padding(.leading, Layout.medium)
                            .padding(.trailing, search.isEmpty ? Layout.medium : Layout.tiny)
                            .frame(width: 202, height: Layout.buttonSize)
                            .background(Color(.inset), in: RoundedRectangle(cornerRadius: Layout.tileCorner))
                        closeButton
                    }
                    let sources = LocalService.allCases.filter { service in
                        (service != .hud || app.accounts.display[service.id].removed
                            || app.connections.contains { $0.local == .hud })
                            && matches(
                                service.title + " " + service.id + " local snapshot 本机 快照"
                                    + (service == .claude ? " Claude HUD" : ""))
                    }
                    let services = [Provider.deepSeek, .bigModel, .compatible].filter { item in
                        matches(
                            serviceCardName(item) + " " + item.title + " API Key API 密钥 "
                                + (item == .bigModel ? " Zhipu 智谱 Coding Plan" : "")
                                + (item == .compatible ? " Compatible API Compatible Endpoint 兼容接口 兼容用量接口" : "")
                                + agentNames(item))
                    }
                    group(L10n.text("本机已发现"), sources: sources.filter(isLocal), services: services.filter(isDetected))
                    group(
                        L10n.text("其他服务"), sources: sources.filter { !isLocal($0) },
                        services: services.filter { !isDetected($0) })
                    if sources.isEmpty && services.isEmpty {
                        ContentUnavailableView(
                            "没有匹配的服务", systemImage: "magnifyingglass", description: Text("试试服务名称或接入方式。"))
                    }
                }
            }
            .padding(Layout.section)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 588)
        .frame(minHeight: 336, maxHeight: 560, alignment: .top)
        .background(Color(.canvas))
        .onAppear { searching = true }
        .task {
            if Launcher.preview {
                discovery = ServiceDiscovery(
                    local: [.codex, .agy, .claude], agents: [.deepSeek: [.dsh, .pi], .bigModel: [.zcode]])
            } else {
                discovery = await ServiceDiscovery.detect(days: app.snapshot.days)
            }
        }
    }

    private func connect(_ service: LocalService, online: Bool) {
        app.accounts.display.connect(service.id)
        app.accounts.display[service.id].queryApproved = online
        app.selectedAccount = service.id
        dismiss()
        if online { app.queryNow(service.id) }
        app.refresh()
    }

    private func isLocal(_ service: LocalService) -> Bool {
        discovery.local.contains(service) || app.connections.contains { $0.local == service && $0.quota != nil }
    }

    private func isDetected(_ item: Provider) -> Bool {
        discovery.agents[item] != nil || !item.availableVariables.isEmpty
    }

    private func agentNames(_ item: Provider) -> String {
        L10n.list(Agent.allCases.filter { discovery.agents[item]?.contains($0) == true }.map(\.title))
    }

    private func serviceCardName(_ item: Provider) -> String {
        item == .bigModel ? "GLM" : item == .compatible ? L10n.text("兼容接口") : item.title
    }

    @ViewBuilder private func group(_ title: String, sources: [LocalService], services: [Provider]) -> some View {
        if !sources.isEmpty || !services.isEmpty {
            VStack(alignment: .leading, spacing: Layout.medium) {
                Text(title).font(Layout.label).foregroundStyle(Color(.muted)).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: columns) {
                    ForEach(sources) { source in
                        let row = app.connections.first { $0.local == source }
                        let detail =
                            row?.paused == true
                            ? L10n.text("已暂停")
                            : row?.canRefresh == true
                                ? L10n.text("已连接")
                                : row?.quota != nil
                                    ? L10n.text("本机快照")
                                    : source.canQuery ? L10n.text("连接并查询") : L10n.text("本机数据")
                        tile(source.title, detail: detail, agent: source.agent) { local = source }
                    }
                    ForEach(services) { item in
                        let name = serviceCardName(item)
                        let agents = agentNames(item)
                        let count = discovery.agents[item]?.count ?? 0
                        let detail =
                            !item.availableVariables.isEmpty
                            ? L10n.text("可用环境变量")
                            : count > 1 ? L10n.text("\(count) 个客户端") : agents.isEmpty ? L10n.text("API 密钥") : agents
                        tile(
                            name, detail: detail, agent: item == .deepSeek ? .dsh : nil,
                            resource: item == .bigModel ? .zhipu : nil,
                            symbol: item == .compatible ? "link" : "key.horizontal"
                        ) { provider = item }
                    }
                }
            }
        }
    }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search.trimmingCharacters(in: .whitespaces))
    }

    private func tile(
        _ name: String, detail: String, agent: Agent?, resource: ImageResource? = nil,
        symbol: String = "key.horizontal",
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Surface(inset: Layout.medium) {
                HStack(spacing: Layout.small) {
                    if let resource {
                        ZStack {
                            RoundedRectangle(cornerRadius: Layout.tileCorner).fill(Color(.inset))
                            Image(resource).resizable().renderingMode(.template).scaledToFit()
                                .frame(width: 30 * 0.65, height: 30 * 0.65)
                                .foregroundStyle(Color(.muted))
                        }
                        .frame(width: 30, height: 30)
                        .accessibilityHidden(true)
                    } else {
                        MarkTile(agent: agent, size: 30, fallback: symbol)
                    }
                    VStack(alignment: .leading, spacing: Layout.tiny) {
                        Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.88)
                        Text(detail).font(Layout.detail).foregroundStyle(Color(.muted)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 42)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback(corner: Layout.corner))
        .help(name + " · " + detail)
    }

    private var backButton: some View {
        Button {
            local = nil
        } label: {
            Image(systemName: "chevron.backward")
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback())
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("返回")
        .help("返回服务列表 · Esc")
    }

    @ViewBuilder private var closeButton: some View {
        let button = Button("关闭", systemImage: "xmark") { dismiss() }
            .labelStyle(.iconOnly).buttonBorderShape(.circle)
            .help(local == nil && provider == nil ? L10n.text("关闭 · Esc") : L10n.text("关闭"))
        if local == nil && provider == nil {
            button.keyboardShortcut(.cancelAction)
        } else {
            button
        }
    }
}

struct LocalSetup: View {
    let service: LocalService
    @State private var copied: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.medium) {
            switch service {
            case .codex:
                Text("从本机 Codex 会话读取最近的额度快照。快照不能证明当前登录身份。")
                Text("确认连接后通过官方 Codex 查询当前 ChatGPT 账号。Neko 不读取登录凭证，也不切换账号。")
            case .hud:
                Text("读取 Claude HUD 已配置的本机用量快照，不登录 Claude。请在 Claude HUD 中设置外部用量文件。")
            case .claude, .agy:
                if service == .claude {
                    Text("订阅账号请在 Claude Code 中登录。配置状态栏后，等 Claude Code 回复一次，再回到 Neko 重读本机额度。已有 Claude HUD 快照也可直接读取。")
                } else {
                    Text("默认通过 agy usage --json 查询。也可以选择只接收状态栏快照。")
                }
                Text("将命令填入客户端的 statusLine.command。已有状态栏时，把管道前缀放在原命令前，只搭配可信的本机命令使用。")
                HStack {
                    Button(copied == false ? L10n.text("已复制命令") : L10n.text("复制命令")) { copy(pipe: false) }
                    Button(copied == true ? L10n.text("已复制前缀") : L10n.text("复制管道前缀")) { copy(pipe: true) }
                }
                Text("仅保存额度和观测时间。Neko 不修改客户端配置。从 TokenScope 升级或移动应用后需要重新复制。")
                    .font(Layout.detail).foregroundStyle(Color(.muted))
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func copy(pipe: Bool) {
        guard let executable = Bundle.main.executableURL else { return }
        let path = executable.path.replacingOccurrences(of: "'", with: "'\\''")
        let command = "'\(path)' --capture-usage \(service.id)" + (pipe ? " --pass-through | " : "")
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(command, forType: .string) { copied = pipe }
    }
}

struct APIEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let previous: APIAccount?
    let back: (() -> Void)?
    @State private var provider: Provider
    @State private var name: String
    @State private var address: String
    @State private var key = ""
    @State private var variable: String?
    @State private var saving = false
    @State private var error: String?
    @State private var id: String

    init(provider: Provider, previous: APIAccount? = nil, back: (() -> Void)? = nil) {
        self.previous = previous
        self.back = back
        _provider = State(initialValue: provider)
        let savedName = previous?.name ?? ""
        _name = State(initialValue: provider.isDefaultName(savedName) ? "" : savedName)
        _address = State(initialValue: previous?.customURL ?? "")
        _id = State(initialValue: previous?.id ?? UUID().uuidString)
    }

    private var account: APIAccount {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName: String
        if !title.isEmpty {
            resolvedName = String(title.prefix(64))
        } else if let previous, previous.provider == provider, provider.isDefaultName(previous.name) {
            resolvedName = previous.name
        } else {
            resolvedName = provider.title
        }
        return APIAccount(
            id: id, provider: provider, name: resolvedName,
            customURL: provider == .compatible ? address.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            needsLegacyKey: key.isEmpty && variable == nil ? previous?.needsLegacyKey : nil)
    }

    var body: some View {
        let entry = account
        let changed = previous?.provider != provider || previous?.url != entry.url
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: Layout.large) {
            HStack {
                if let back {
                    Button(action: back) {
                        Image(systemName: "chevron.backward")
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedback())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("返回")
                    .help("返回服务列表 · Esc")
                }
                Text(previous == nil ? L10n.text("连接 API 服务") : L10n.text("编辑 API 账户")).font(Layout.heading)
                Spacer()
            }
            Form {
                Picker("服务", selection: $provider) {
                    ForEach(Provider.allCases) { item in Text(item.title).tag(item) }
                }.onChange(of: provider) { oldValue, _ in
                    if oldValue.isDefaultName(name) { name = "" }
                    key = ""
                    variable = nil
                    error = nil
                }
                TextField("名称", text: $name, prompt: Text(provider.title))
                if provider == .compatible {
                    TextField("用量地址", text: $address, prompt: Text("https://example.com/usage"))
                        .onChange(of: address) {
                            key = ""; error = nil
                        }
                }
                if !provider.availableVariables.isEmpty {
                    Picker("密钥来源", selection: $variable) {
                        Text("手动填写").tag(String?.none)
                        ForEach(provider.availableVariables, id: \.self) { Text($0).tag(Optional($0)) }
                    }.onChange(of: variable) {
                        key = ""; error = nil
                    }
                }
                if variable == nil {
                    SecureField(
                        "API 密钥", text: $key,
                        prompt: Text(changed ? L10n.text("填写此服务的密钥") : L10n.text("留空则保留原密钥")))
                }
            }
            if let url = entry.url {
                Label("密钥保存到本机钥匙串。查询时仅发往 \(url.host ?? "")。", systemImage: "lock")
                Text(url.absoluteString).font(Layout.detail.monospaced()).foregroundStyle(Color(.muted))
                    .textSelection(.enabled).lineLimit(3).truncationMode(.middle)
            } else {
                Text("仅支持 HTTPS GET 请求与 Bearer 令牌。请填写完整地址，不含账号或查询参数。")
            }
            if previous == nil {
                Text("保存后立即查询，随后按全局设置刷新（\(app.quotaFrequency)）。")
                    .font(Layout.detail).foregroundStyle(Color(.muted))
            }
            if previous != nil && !changed && (!key.isEmpty || variable != nil) {
                Text("更换密钥后请重新确认联网查询。").font(Layout.detail).foregroundStyle(Color(.muted))
            }
            if previous != nil && changed {
                Text("更换服务或地址需要新密钥，保存后移除旧地址的本机密钥。")
                    .font(Layout.detail).foregroundStyle(Color(.muted))
            }
            if let error {
                Label(error, systemImage: "key.horizontal").foregroundStyle(Color(.muted))
            }
            HStack {
                Spacer()
                if back == nil {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                } else {
                    Button("取消") { dismiss() }
                }
                Button(previous == nil ? L10n.text("保存并查询") : L10n.text("保存")) {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            var value = secret
                            if let variable {
                                guard provider.availableVariables.contains(variable),
                                    entry.url?.absoluteString == provider.endpoint,
                                    let raw = getenv(variable), let token = String(validatingCString: raw),
                                    !token.isEmpty
                                else { throw QuotaError.configuration }
                                value = token
                            }
                            try await app.accounts.save(entry, key: value, replacing: previous)
                            key = ""
                            app.selectedAccount = entry.id
                            dismiss()
                            if previous == nil { app.authorizeAndQuery(entry.id) }
                            app.updateClock()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }.keyboardShortcut(.defaultAction)
                    .disabled(entry.url == nil || (variable == nil && secret.isEmpty && (changed || !key.isEmpty)))
            }
        }.disabled(saving).interactiveDismissDisabled(saving)
    }
}
