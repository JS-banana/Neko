import Foundation

// Discover providers without opening login stores, shell profiles or agent credentials.
// Multiple clients using one provider produce one suggestion, not one account per client.
nonisolated struct ServiceDiscovery: Sendable {
    var local: Set<LocalService> = []
    var agents: [Provider: Set<Agent>] = [:]

    mutating func include(_ days: [DailyUsage]) {
        for row in days {
            let name = row.model.lowercased().split(separator: "/").last ?? ""
            if row.agent == .dsh || name.hasPrefix("deepseek-") {
                agents[.deepSeek, default: []].insert(row.agent)
            }
            if row.agent == .zcode || name.hasPrefix("glm-") {
                agents[.bigModel, default: []].insert(row.agent)
            }
        }
    }

    @concurrent static func detect(days: [DailyUsage]) async -> Self {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var result = Self()
        if (try? CodexAccount.executable(home: home)) != nil { result.local.insert(.codex) }
        if Antigravity.executable(home: home) != nil { result.local.insert(.agy) }
        if fm.fileExists(atPath: home.appending(path: ".claude/projects").path) {
            result.local.insert(.claude)
        }
        if fm.fileExists(atPath: home.appending(path: ".dsh").path)
            || fm.fileExists(atPath: "/Applications/DeepSeek Harness.app")
        {
            result.agents[.deepSeek, default: []].insert(.dsh)
        }
        if fm.fileExists(atPath: home.appending(path: ".zcode").path)
            || fm.fileExists(atPath: "/Applications/ZCode.app")
        {
            result.agents[.bigModel, default: []].insert(.zcode)
        }
        result.include(days)
        return result
    }
}

extension Provider {
    // These names are only valid for our built-in provider URLs.
    var environmentNames: [String] {
        switch self {
        case .deepSeek: ["DEEPSEEK_API_KEY"]
        case .bigModel, .glmPlan: ["ZHIPUAI_API_KEY", "BIGMODEL_API_KEY", "GLM_API_KEY"]
        case .compatible: []
        }
    }
}
