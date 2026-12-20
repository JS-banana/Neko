import SwiftUI

struct ConnectService: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searching: Bool
    @State private var search = ""
    @State private var local: LocalService?
    @State private var provider: Provider?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: Layout.medium), count: 3)

    var body: some View {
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
                LocalSetup(service: local)
                HStack {
                    Spacer()
                    let connected = app.connections.contains { $0.id == local.id }
                    Button(connected ? "查看账户" : "连接") {
                        if !connected { app.accounts.display.connect(local.id) }
                        app.selectedAccount = local.id
                        app.refresh()
                        dismiss()
                    }.keyboardShortcut(.defaultAction)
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
                            Button("清除", systemImage: "xmark.circle.fill") { search = "" }
                                .buttonStyle(.plain).labelStyle(.iconOnly)
                        }
                    }.padding(.horizontal, Layout.medium)
                        .frame(width: 202, height: Layout.buttonSize)
                        .background(Color(.inset), in: RoundedRectangle(cornerRadius: Layout.tileCorner))
                    closeButton
                }
                let sources = LocalService.allCases.filter {
                    ($0 != .hud || app.accounts.display[$0.id].removed || app.connections.contains { $0.local == .hud })
                        && matches($0.title + " " + $0.id + " 本机 快照" + ($0 == .claude ? " Claude HUD" : ""))
                }
                let services = [Provider.deepSeek, .bigModel, .compatible].filter {
                    matches($0.title + " API 密钥" + ($0 == .bigModel ? " 智谱 Coding Plan" : ""))
                }
                if !sources.isEmpty {
                    VStack(alignment: .leading, spacing: Layout.medium) {
                        sectionLabel("本机与快照")
                        LazyVGrid(columns: columns) {
                            ForEach(sources) { source in
                                tile(
                                    source.title, agent: source.agent,
                                    connected: app.connections.contains { $0.id == source.id }
                                ) {
                                    local = source
                                }
                            }
                        }
                    }
                }
                if !services.isEmpty {
                    VStack(alignment: .leading, spacing: Layout.medium) {
                        sectionLabel("API 密钥")
                        LazyVGrid(columns: columns) {
                            ForEach(services) { item in
                                let title = item == .bigModel ? "GLM" : item == .compatible ? "兼容接口" : item.title
                                tile(
                                    title, agent: item == .deepSeek ? .dsh : nil,
                                    symbol: item == .compatible ? "link" : "key.horizontal"
                                ) {
                                    provider = item
                                }
                            }
                        }
                    }
                }
                if sources.isEmpty && services.isEmpty {
                    ContentUnavailableView("没有匹配的服务", systemImage: "magnifyingglass", description: Text("试试服务名称或接入方式。"))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Layout.section).frame(width: 588)
        .frame(minHeight: 336, alignment: .top)
        .background(Color(.canvas))
        .onAppear { searching = true }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(Layout.label).foregroundStyle(Color(.muted)).accessibilityAddTraits(.isHeader)
    }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search.trimmingCharacters(in: .whitespaces))
    }

    private func tile(
        _ name: String, agent: Agent?, symbol: String = "key.horizontal", connected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Surface(inset: Layout.medium) {
                HStack(spacing: Layout.small) {
                    MarkTile(agent: agent, size: 30, fallback: symbol)
                    Text(name).font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.9)
                    Spacer(minLength: 0)
                    if connected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color(.inkTeal)).accessibilityLabel("已连接")
                    }
                }.frame(minHeight: 42)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback(corner: Layout.corner))
        .help(connected ? "查看 \(name) 的接入方式" : "连接 \(name)")
    }

    private var backButton: some View {
        Button("返回", systemImage: "chevron.backward") { local = nil }
            .buttonStyle(.borderless).labelStyle(.iconOnly).help("返回服务列表")
    }

    private var closeButton: some View {
        Button("关闭", systemImage: "xmark") { dismiss() }
            .labelStyle(.iconOnly).buttonBorderShape(.circle)
            .keyboardShortcut(.cancelAction).help("关闭  Esc")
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
                Text("只有确认“刷新额度”后，才通过本机官方 Codex 查询当前 ChatGPT 账号。查询可能联网。Neko 不读取登录凭证，也不切换账号。")
            case .hud:
                Text("读取 Claude HUD 已配置的本地用量快照，不登录 Claude。请在 Claude HUD 中设置外部用量文件。")
            case .claude, .agy:
                if service == .claude {
                    Text("订阅账号请在 Claude Code 中登录。配置状态栏后，等 Claude Code 回复一次，再回到 Neko 重读本机额度。已有 Claude HUD 快照也可直接读取。")
                } else {
                    Text("被动接收 agy 状态栏快照。只有确认查询时才会运行官方 CLI，可能连接 Google 服务。")
                }
                Text("将命令填入客户端的 statusLine.command。已有状态栏时，把管道前缀放在原命令前，只搭配可信的本地命令使用。")
                HStack {
                    Button(copied == false ? "已复制命令" : "复制命令") { copy(pipe: false) }
                    Button(copied == true ? "已复制前缀" : "复制管道前缀") { copy(pipe: true) }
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
    @State private var saving = false
    @State private var error: String?
    @State private var id: String

    init(provider: Provider, previous: APIAccount? = nil, back: (() -> Void)? = nil) {
        self.previous = previous
        self.back = back
        _provider = State(initialValue: provider)
        _name = State(initialValue: previous?.name ?? "")
        _address = State(initialValue: previous?.customURL ?? "")
        _id = State(initialValue: previous?.id ?? UUID().uuidString)
    }

    private var account: APIAccount {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return APIAccount(
            id: id, provider: provider, name: title.isEmpty ? provider.title : String(title.prefix(64)),
            customURL: provider == .compatible ? address.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            needsLegacyKey: key.isEmpty ? previous?.needsLegacyKey : nil)
    }

    var body: some View {
        let entry = account
        let changed = previous?.provider != provider || previous?.url != entry.url
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: Layout.large) {
            HStack {
                if let back {
                    Button("返回", systemImage: "chevron.backward", action: back)
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("返回服务列表")
                }
                Text(previous == nil ? "连接 API 服务" : "编辑 API 账户").font(Layout.heading)
                Spacer()
            }
            Form {
                Picker("服务", selection: $provider) {
                    ForEach(Provider.allCases) { item in Text(item.title).tag(item) }
                }.onChange(of: provider) { oldValue, _ in
                    if name == oldValue.title { name = "" }
                    key = ""
                    error = nil
                }
                TextField("名称", text: $name, prompt: Text(provider.title))
                if provider == .compatible {
                    TextField("用量地址", text: $address, prompt: Text("https://example.com/usage"))
                        .onChange(of: address) {
                            key = ""; error = nil
                        }
                }
                SecureField(
                    "API Key", text: $key,
                    prompt: Text(changed ? "填写此服务的密钥" : "留空则保留原密钥"))
            }
            if let url = entry.url {
                Label("密钥保存到本机钥匙串。查询时仅发往 \(url.host ?? "")。", systemImage: "lock")
                Text(url.absoluteString).font(Layout.detail.monospaced()).foregroundStyle(Color(.muted))
                    .textSelection(.enabled).lineLimit(3).truncationMode(.middle)
            } else {
                Text("只支持 HTTPS GET 与 Bearer 密钥。请填写完整地址，不含账号、查询参数或片段。")
            }
            if previous != nil && changed {
                Text("更换服务或地址需要新密钥，保存后移除旧地址的本机密钥。")
                    .font(Layout.detail).foregroundStyle(Color(.muted))
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color(.inkLow))
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(previous == nil ? "保存并查询" : "保存") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await app.accounts.save(entry, key: secret, replacing: previous)
                            key = ""
                            app.selectedAccount = entry.id
                            dismiss()
                            if previous == nil, let row = app.connections.first(where: { $0.id == entry.id }) {
                                await app.accounts.query(row)
                                app.updateClock()
                            }
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }.keyboardShortcut(.defaultAction)
                    .disabled(entry.url == nil || (changed && secret.isEmpty) || (secret.isEmpty && !key.isEmpty))
            }
        }.disabled(saving).interactiveDismissDisabled(saving)
    }
}
