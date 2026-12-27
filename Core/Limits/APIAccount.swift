import Foundation

nonisolated enum Provider: String, CaseIterable, Codable, Identifiable, Sendable {
    case deepSeek, bigModel, glmPlan, compatible
    var id: Self { self }

    var title: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .bigModel: L10n.text("GLM · 账户余额")
        case .glmPlan: "GLM · Coding Plan"
        case .compatible: L10n.text("兼容用量接口")
        }
    }

    var defaultNames: Set<String> {
        switch self {
        case .deepSeek: ["DeepSeek"]
        case .bigModel: ["GLM", "GLM · 账户余额", "GLM · Balance"]
        case .glmPlan: ["GLM", "GLM · Coding Plan"]
        case .compatible: ["兼容用量接口", "兼容接口", "Compatible Endpoint", "Compatible API"]
        }
    }

    func isDefaultName(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == title || defaultNames.contains(trimmed)
    }

    var endpoint: String {
        switch self {
        case .deepSeek: "https://api.deepseek.com/user/balance"
        case .bigModel: "https://open.bigmodel.cn/api/biz/account/query-customer-account-report"
        case .glmPlan: "https://open.bigmodel.cn/api/monitor/usage/quota/limit"
        case .compatible: ""
        }
    }
}

nonisolated struct APIAccount: Identifiable, Codable, Equatable, Sendable {
    var id = UUID().uuidString
    let provider: Provider
    var name: String
    var customURL: String?
    var needsLegacyKey: Bool?

    static func saved(in defaults: UserDefaults) throws -> [APIAccount] {
        guard let value = defaults.object(forKey: "accounts.v1") else { return [] }
        guard let data = value as? Data else { throw CocoaError(.fileReadCorruptFile) }
        let accounts = try JSONDecoder().decode([APIAccount].self, from: data)
        guard Set(accounts.map(\.id)).count == accounts.count,
            accounts.allSatisfy({ UUID(uuidString: $0.id) != nil })
        else { throw CocoaError(.fileReadCorruptFile) }
        return accounts
    }

    var url: URL? {
        let raw = provider == .compatible ? customURL ?? "" : provider.endpoint
        guard let parts = URLComponents(string: raw),
            parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
            parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil
        else { return nil }
        return parts.url
    }

    var keychainAccount: String { id + ":" + fingerprint(url?.absoluteString ?? "") }

    func request(key: String) throws -> URLRequest {
        guard let url, !key.isEmpty,
            key.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw QuotaError.configuration }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    func parse(_ data: Data, observed: Date) throws -> Quota {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            json["success"] as? Bool != false
        else { throw QuotaError.schema }
        let source = url?.host ?? provider.title
        var quota = Quota(id: id, title: name, source: source, observed: observed)
        let payload = json["data"] as? [String: Any] ?? json
        func number(_ raw: Any?) -> Double? {
            if let text = raw as? String, let value = Double(text), value.isFinite { return value }
            return quotaNumber(raw)
        }

        func currency(_ raw: Any?) -> String? {
            guard let text = raw as? String, text.utf8.count == 3,
                text.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) })
            else { return nil }
            return text.uppercased()
        }

        if let items = payload["balance_infos"] as? [[String: Any]] {
            for item in items.prefix(8) {
                guard let currency = currency(item["currency"]),
                    let balance = number(item["total_balance"])
                else { continue }
                quota.balances.append(
                    .init(
                        currency: currency, total: balance, toppedUp: number(item["topped_up_balance"]),
                        granted: number(item["granted_balance"])
                    ))
            }
        } else if let available = number(payload["availableBalance"]) ?? number(payload["balance"]) {
            let denomination = payload["currency"] ?? json["currency"]
            guard let unit = currency(denomination) ?? (provider == .bigModel && denomination == nil ? "CNY" : nil)
            else { throw QuotaError.schema }
            quota.balances = [
                .init(
                    currency: unit, total: available, toppedUp: number(payload["rechargeAmount"]),
                    granted: number(payload["giveAmount"]), spend: number(payload["totalSpendAmount"]),
                    frozen: number(payload["frozenBalance"])
                )
            ]
        } else if let limits = payload["limits"] as? [[String: Any]] {
            quota.plan = (payload["planName"] as? String).map { String($0.prefix(45)) }
            for item in limits.prefix(12) {
                guard let kind = item["type"] as? String,
                    ["TOKENS_LIMIT", "TIME_LIMIT", "CREDIT_LIMIT"].contains(kind)
                else { continue }
                var used = number(item["percentage"])
                if let limit = number(item["usage"]), limit > 0 {
                    if let current = number(item["currentValue"]) {
                        used = current / limit * 100
                    } else if let left = number(item["remaining"]) {
                        used = (1 - left / limit) * 100
                    }
                }
                let count = (item["number"] as? Int).flatMap { (1...10000).contains($0) ? $0 : nil }
                let title =
                    switch item["unit"] as? Int {
                    case 1: "\(count ?? 1) 秒"
                    case 2: "\(count ?? 1) 分钟"
                    case 3: "\(count ?? 5) 小时"
                    case 4: "\(count ?? 1) 天"
                    case 5: "每月"
                    case 6: "每周"
                    default: "当前周期"
                    }
                if let window = Quota.Window(
                    name: (kind == "TIME_LIMIT" ? "MCP · " : "") + title,
                    used: used, reset: Timestamp.epoch(number(item["nextResetTime"])),
                    scope: kind + ":" + String(item["unit"] as? Int ?? 0) + ":" + String(count ?? 0)
                ), !quota.windows.contains(where: { $0.id == window.id }) {
                    quota.windows.append(window)
                }
            }
        } else if provider == .compatible,
            let snapshot = SnapshotReader.parse(payload, id: id, title: name, source: source, fallbackDate: observed)
        {
            return snapshot
        }
        guard quota.hasData else { throw QuotaError.schema }
        return quota
    }
}

nonisolated enum QuotaError: Error, LocalizedError {
    case configuration, keychain, unauthorized, network, schema, cliMissing, cliFailed, duplicate
    case throttled(until: Date)

    var errorDescription: String? {
        switch self {
        case .duplicate: L10n.text("此密钥已连接到相同服务，请查看已有账户。")
        case .configuration: L10n.text("请检查 HTTPS 地址和 API Key，地址不能带账号、查询参数或片段。")
        case .keychain: L10n.text("无法访问钥匙串。请解锁后重试，或重新添加密钥。")
        case .unauthorized: L10n.text("密钥无效或没有查询权限，请核对密钥和套餐。")
        case .throttled: L10n.text("查询太频繁，请稍后再试。")
        case .network: L10n.text("查询失败，请检查网络和服务状态后重试。")
        case .schema: L10n.text("未获得可识别的余额或额度，请检查服务类型和套餐。")
        case .cliMissing: L10n.text("未找到 agy。请安装 1.5.22 或更高版本并在终端登录。")
        case .cliFailed: L10n.text("agy 未返回额度，请确认 CLI 版本和登录状态。Gemini API Key 不支持此查询。")
        }
    }
}
