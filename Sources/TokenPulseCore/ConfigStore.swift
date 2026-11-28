import Darwin
import Foundation

public struct PlanPreset: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let config: PlanConfig

    public init(id: String, title: String, subtitle: String, config: PlanConfig) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.config = config
    }
}

public final class ConfigStore: Sendable {
    public let baseDirectory: URL
    public let configURL: URL
    public let cacheURL: URL

    public init(baseDirectory: URL? = nil) {
        let dir = baseDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TokenPulse", isDirectory: true)
        self.baseDirectory = dir
        self.configURL = dir.appendingPathComponent("config.json")
        self.cacheURL = dir.appendingPathComponent("parse_cache_v6.json")
    }

    public static func defaultConfig() -> AppConfig {
        AppConfig(
            plans: [
                PlanConfig(
                    id: "plan-codex-pro",
                    name: "Codex · Pro",
                    tier: .pro,
                    sources: [.codex],
                    window: .weekly,
                    tokenLimit: nil,
                    cacheReadWeight: 0.0,
                    warningThreshold: 0.80,
                    enabled: true,
                    accentHex: "#10B981"
                ),
                PlanConfig(
                    id: "plan-antigravity",
                    name: "Antigravity",
                    tier: .pro,
                    sources: [.antigravity],
                    window: .rolling5Hours,
                    tokenLimit: nil,
                    cacheReadWeight: 0.0,
                    warningThreshold: 0.80,
                    enabled: true,
                    accentHex: "#4F8BFF"
                ),
                PlanConfig(
                    id: "plan-claude-code",
                    name: "Claude Code",
                    tier: .custom,
                    sources: [.claudeCode],
                    window: .rolling5Hours,
                    tokenLimit: nil,
                    cacheReadWeight: 0.0,
                    warningThreshold: 0.80,
                    enabled: true,
                    accentHex: "#D97757"
                ),
                PlanConfig(
                    id: "plan-trae-cli",
                    name: "Trae CLI",
                    tier: .custom,
                    sources: [.traeCLI],
                    window: .daily,
                    tokenLimit: nil,
                    cacheReadWeight: 0.0,
                    warningThreshold: 0.80,
                    enabled: true,
                    accentHex: "#00D084"
                )
            ],
            apiAccounts: [],
            enabledLocalSources: ProviderSource.supportedLocalSources,
            customPaths: [:],
            refreshIntervalSeconds: 60,
            menuBarDisplayMode: .remainingAndTokens,
            preferNetTokensHeadline: false,
            currencyRateCNY: 7.25,
            showCNY: false
        )
    }

    public static let presets: [PlanPreset] = [
        PlanPreset(
            id: "preset-ag-free",
            title: "Antigravity Free",
            subtitle: "每周重置 · 5M 自定义预算",
            config: PlanConfig(
                name: "Antigravity · Free",
                tier: .free,
                sources: [.antigravity],
                window: .weekly,
                tokenLimit: 5_000_000,
                cacheReadWeight: 0.1,
                accentHex: "#4F8BFF"
            )
        ),
        PlanPreset(
            id: "preset-ag-pro",
            title: "Antigravity Google AI Pro",
            subtitle: "5小时滚动 · 20M 自定义预算",
            config: PlanConfig(
                name: "Antigravity · Google AI Pro",
                tier: .pro,
                sources: [.antigravity],
                window: .rolling5Hours,
                tokenLimit: 20_000_000,
                cacheReadWeight: 0.1,
                accentHex: "#4F8BFF"
            )
        ),
        PlanPreset(
            id: "preset-ag-ultra",
            title: "Antigravity Google AI Ultra",
            subtitle: "5小时滚动 · 75M 自定义预算",
            config: PlanConfig(
                name: "Antigravity · Google AI Ultra",
                tier: .ultra,
                sources: [.antigravity],
                window: .rolling5Hours,
                tokenLimit: 75_000_000,
                cacheReadWeight: 0.1,
                accentHex: "#6366F1"
            )
        ),
        PlanPreset(
            id: "preset-codex-pro",
            title: "Codex Pro",
            subtitle: "每周重置 + 日志实时同步余量",
            config: PlanConfig(
                name: "Codex · Pro",
                tier: .pro,
                sources: [.codex],
                window: .weekly,
                tokenLimit: nil,
                cacheReadWeight: 0.0,
                accentHex: "#10B981"
            )
        ),
        PlanPreset(
            id: "preset-claude-max20",
            title: "Claude Code Max 20x",
            subtitle: "5小时滚动 · 100M 自定义预算",
            config: PlanConfig(
                name: "Claude Code · Max 20x",
                tier: .max,
                sources: [.claudeCode],
                window: .rolling5Hours,
                tokenLimit: 100_000_000,
                cacheReadWeight: 0.1,
                accentHex: "#D97757"
            )
        ),
        PlanPreset(
            id: "preset-trae",
            title: "Trae CLI 每日统计",
            subtitle: "每日重置 · 纯统计",
            config: PlanConfig(
                name: "Trae CLI",
                tier: .custom,
                sources: [.traeCLI],
                window: .daily,
                tokenLimit: nil,
                cacheReadWeight: 0.0,
                accentHex: "#00D084"
            )
        ),
        PlanPreset(
            id: "preset-all-monthly",
            title: "全平台月度总池",
            subtitle: "每月重置 · 汇总所有来源",
            config: PlanConfig(
                name: "全平台 · 月度总预算",
                tier: .team,
                sources: [],
                window: .monthly,
                tokenLimit: 500_000_000,
                cacheReadWeight: 0.1,
                accentHex: "#8B5CF6"
            )
        )
    ]

    public func load() -> AppConfig {
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            let initial = Self.defaultConfig()
            try? save(initial)
            return initial
        }
        do {
            let data = try Data(contentsOf: configURL)
            let decoder = JSONDecoder()
            return try decoder.decode(AppConfig.self, from: data)
        } catch {
            // Preserve corrupt config file as backup so user secrets/plans are never silently lost!
            let stamp = Int(Date().timeIntervalSince1970)
            let backupURL = baseDirectory.appendingPathComponent("config.json.corrupt.\(stamp)")
            try? FileManager.default.copyItem(at: configURL, to: backupURL)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            return Self.defaultConfig()
        }
    }

    /// Atomically writes config.json with 0600 permissions from creation (zero 0644 umask exposure window).
    public func save(_ config: AppConfig) throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)

        let tmpURL = baseDirectory.appendingPathComponent(".config.json.tmp.\(UUID().uuidString)")
        let fd = Darwin.open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "无法以 0600 权限创建临时配置文件"])
        }

        var writeError: Error? = nil
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    writeError = NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "写入配置文件失败"])
                    break
                }
                written += n
            }
        }
        _ = Darwin.fsync(fd)
        _ = Darwin.close(fd)

        if let err = writeError {
            try? FileManager.default.removeItem(at: tmpURL)
            throw err
        }

        if Darwin.rename(tmpURL.path, configURL.path) != 0 {
            let errCode = Int(errno)
            try? FileManager.default.removeItem(at: tmpURL)
            throw NSError(domain: NSPOSIXErrorDomain, code: errCode, userInfo: [NSLocalizedDescriptionKey: "原子替换配置文件失败"])
        }
    }

    public func exportReportCSV(snapshot: DashboardSnapshot) throws -> URL {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let outURL = baseDirectory.appendingPathComponent("TokenPulse-Report-\(df.string(from: snapshot.generatedAt)).csv")

        var lines: [String] = []
        lines.append("Section,Name,Source/Tier,Requests,FreshInput,RegularOutput,CacheRead,CacheWrite,Thinking,TotalTokens,UsedPercent,RemainingPercent,EstimatedCostUSD")

        for ps in snapshot.planStatuses {
            lines.append([
                "Plan",
                escapeCSV(ps.plan.name),
                escapeCSV(ps.plan.tier.displayName),
                ps.hasUnknownRequestCount && ps.requestCount == 0 ? "N/A" : "\(ps.requestCount)",
                "\(ps.usedTokens.freshInput)",
                "\(ps.usedTokens.regularOutput)",
                "\(ps.usedTokens.cacheRead)",
                "\(ps.usedTokens.cacheWrite)",
                "\(ps.usedTokens.thinking)",
                "\(ps.usedTokens.totalTokens)",
                ps.usedPercent.map { String(format: "%.2f", $0) } ?? "N/A",
                ps.remainingPercent.map { String(format: "%.2f", $0) } ?? "N/A",
                String(format: "%.4f", ps.estimatedCostUSD)
            ].joined(separator: ","))
        }

        for ms in snapshot.modelSummaries {
            lines.append([
                "Model",
                escapeCSV(ms.model),
                escapeCSV("\(ms.source.displayName) / \(ms.category.displayName)"),
                ms.hasUnknownRequestCount && ms.requests == 0 ? "N/A" : "\(ms.requests)",
                "\(ms.tokens.freshInput)",
                "\(ms.tokens.regularOutput)",
                "\(ms.tokens.cacheRead)",
                "\(ms.tokens.cacheWrite)",
                "\(ms.tokens.thinking)",
                "\(ms.tokens.totalTokens)",
                "N/A",
                "N/A",
                String(format: "%.4f", ms.estimatedCostUSD)
            ].joined(separator: ","))
        }

        try lines.joined(separator: "\n").write(to: outURL, atomically: true, encoding: .utf8)
        return outURL
    }

    private func escapeCSV(_ value: String) -> String {
        var safe = value.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        // Prevent CSV formula injection in Excel/Numbers when opening exported reports
        if let first = safe.first, first == "=" || first == "+" || first == "-" || first == "@" {
            safe = "'" + safe
        }
        if safe.contains(",") || safe.contains("\"") {
            return "\"\(safe.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return safe
    }
}
