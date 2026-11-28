import Foundation

public struct ModelPricing: Sendable {
    public let inputPerMillionUSD: Double
    public let outputPerMillionUSD: Double
    public let cacheReadPerMillionUSD: Double
    public let cacheWritePerMillionUSD: Double
    public let cacheWrite1hPerMillionUSD: Double
    public let thinkingPerMillionUSD: Double

    public init(
        inputPerMillionUSD: Double,
        outputPerMillionUSD: Double,
        cacheReadPerMillionUSD: Double,
        cacheWritePerMillionUSD: Double,
        cacheWrite1hPerMillionUSD: Double? = nil,
        thinkingPerMillionUSD: Double? = nil
    ) {
        self.inputPerMillionUSD = inputPerMillionUSD
        self.outputPerMillionUSD = outputPerMillionUSD
        self.cacheReadPerMillionUSD = cacheReadPerMillionUSD
        self.cacheWritePerMillionUSD = cacheWritePerMillionUSD
        self.cacheWrite1hPerMillionUSD = cacheWrite1hPerMillionUSD ?? (inputPerMillionUSD * 2.0)
        self.thinkingPerMillionUSD = thinkingPerMillionUSD ?? outputPerMillionUSD
    }
}

public enum PricingCatalog {
    private static func isFastLightModel(_ lower: String) -> Bool {
        if lower.contains("flash") || lower.contains("haiku") || lower.contains("lite") {
            return true
        }
        // Match standalone "mini" token without falsely matching "gemini"
        return lower.contains("-mini") || lower.contains("_mini") || lower.contains(".mini") || lower.contains(" mini") || lower.hasPrefix("mini")
    }

    public static func pricing(for model: String) -> ModelPricing {
        let lower = model.lowercased()

        // Flash / Mini / Haiku / Lite tiers
        if isFastLightModel(lower) {
            return ModelPricing(
                inputPerMillionUSD: 0.30,
                outputPerMillionUSD: 1.20,
                cacheReadPerMillionUSD: 0.03,
                cacheWritePerMillionUSD: 0.375,
                cacheWrite1hPerMillionUSD: 0.60
            )
        }

        // DeepSeek models
        if lower.contains("deepseek") {
            return ModelPricing(
                inputPerMillionUSD: 0.55,
                outputPerMillionUSD: 2.19,
                cacheReadPerMillionUSD: 0.07,
                cacheWritePerMillionUSD: 0.55
            )
        }

        // Gemini models (checked before generic opus/ultra tiers)
        if lower.contains("gemini") {
            return ModelPricing(
                inputPerMillionUSD: 1.25,
                outputPerMillionUSD: 10.00,
                cacheReadPerMillionUSD: 0.125,
                cacheWritePerMillionUSD: 1.56
            )
        }

        // Claude Opus
        if lower.contains("opus") {
            return ModelPricing(
                inputPerMillionUSD: 5.00,
                outputPerMillionUSD: 25.00,
                cacheReadPerMillionUSD: 0.50,
                cacheWritePerMillionUSD: 6.25,
                cacheWrite1hPerMillionUSD: 10.00
            )
        }

        // Claude Sonnet
        if lower.contains("claude") || lower.contains("sonnet") {
            return ModelPricing(
                inputPerMillionUSD: 3.00,
                outputPerMillionUSD: 15.00,
                cacheReadPerMillionUSD: 0.30,
                cacheWritePerMillionUSD: 3.75,
                cacheWrite1hPerMillionUSD: 6.00
            )
        }

        // GPT / Codex / o-series
        if lower.contains("gpt") || lower.contains("codex") || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") {
            return ModelPricing(
                inputPerMillionUSD: 2.50,
                outputPerMillionUSD: 10.00,
                cacheReadPerMillionUSD: 0.25,
                cacheWritePerMillionUSD: 2.50
            )
        }

        // Qwen / Kimi / Doubao
        if lower.contains("qwen") || lower.contains("kimi") || lower.contains("doubao") {
            return ModelPricing(
                inputPerMillionUSD: 0.80,
                outputPerMillionUSD: 2.40,
                cacheReadPerMillionUSD: 0.10,
                cacheWritePerMillionUSD: 0.80
            )
        }

        // Sensible general fallback
        return ModelPricing(
            inputPerMillionUSD: 2.00,
            outputPerMillionUSD: 8.00,
            cacheReadPerMillionUSD: 0.20,
            cacheWritePerMillionUSD: 2.50
        )
    }

    public static func estimateCostUSD(model: String, tokens: TokenBreakdown, cacheWrite1hTokens: Int = 0) -> Double {
        let p = pricing(for: model)
        let million = 1_000_000.0
        let cw1h = max(0, min(cacheWrite1hTokens, tokens.cacheWrite))
        let cw5m = max(0, tokens.cacheWrite - cw1h)
        let total = (Double(tokens.freshInput) / million) * p.inputPerMillionUSD
            + (Double(tokens.regularOutput) / million) * p.outputPerMillionUSD
            + (Double(tokens.cacheRead) / million) * p.cacheReadPerMillionUSD
            + (Double(cw5m) / million) * p.cacheWritePerMillionUSD
            + (Double(cw1h) / million) * p.cacheWrite1hPerMillionUSD
            + (Double(tokens.thinking) / million) * p.thinkingPerMillionUSD
        return total.isFinite ? max(0, total) : 0
    }

    public static func classifyCategory(source: ProviderSource, model: String, tokens: TokenBreakdown) -> UsageCategory {
        let lower = model.lowercased()
        if isFastLightModel(lower) {
            return .fastChat
        }
        if tokens.thinking > 0 || lower.contains("reason") || lower.contains("xhigh") || lower.contains("-high") || lower.contains("r1") || lower.contains("o3") || lower.contains("o4") {
            return .reasoning
        }
        if source.isLocalLogSource || source == .cursor || source == .windsurf || source == .copilot {
            return .codingAgent
        }
        return .general
    }
}

public enum TokenFormatter {
    public static func compact(_ value: Int) -> String {
        let absVal = Double(abs(value == Int.min ? Int.max : value))
        let sign = value < 0 ? "-" : ""
        if absVal >= 1_000_000_000 {
            return String(format: "%@%.2fB", sign, absVal / 1_000_000_000)
        } else if absVal >= 1_000_000 {
            return String(format: "%@%.2fM", sign, absVal / 1_000_000)
        } else if absVal >= 10_000 {
            return String(format: "%@%.1fK", sign, absVal / 1_000)
        } else if absVal >= 1_000 {
            return String(format: "%@%.2fK", sign, absVal / 1_000)
        } else {
            return "\(value)"
        }
    }

    public static func precise(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    public static func percent(_ value: Double, decimals: Int = 1) -> String {
        let safe = value.isFinite ? value : 0
        return String(format: "%.\(decimals)f%%", safe)
    }

    public static func currency(_ usd: Double, showCNY: Bool = false, rateCNY: Double = 7.25) -> String {
        let safeUSD = usd.isFinite ? usd : 0
        let safeRate = rateCNY.isFinite && rateCNY > 0 ? rateCNY : 7.25
        if showCNY {
            return String(format: "¥%.2f", safeUSD * safeRate)
        } else {
            return String(format: "$%.2f", safeUSD)
        }
    }

    public static func currencyRaw(_ amount: Double, currency: String) -> String {
        let safe = amount.isFinite ? amount : 0
        switch currency.uppercased() {
        case "CNY", "RMB":
            return String(format: "¥%.2f", safe)
        case "USD":
            return String(format: "$%.2f", safe)
        case "CREDITS":
            if safe >= 1000 {
                return String(format: "%.1fK 积分", safe / 1000.0)
            }
            return String(format: "%.1f 积分", safe)
        default:
            return String(format: "%.2f %@", safe, currency)
        }
    }

    public static func tps(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0/s" }
        if value >= 1_000_000 {
            return String(format: "%.2fM/s", value / 1_000_000.0)
        } else if value >= 1_000 {
            return String(format: "%.1fK/s", value / 1_000.0)
        } else if value >= 10 {
            return "\(Int(value.rounded()))/s"
        } else {
            return String(format: "%.1f/s", value)
        }
    }

    public static func countdown(until date: Date, from now: Date = Date(), isHardReset: Bool = true) -> String {
        let delta = Int(date.timeIntervalSince(now))
        let verb = isHardReset ? "后重置" : "后滑出最早记录"
        if delta <= 0 {
            return isHardReset ? "即将重置" : "即将滑出"
        }
        let days = delta / 86400
        let hours = (delta % 86400) / 3600
        let minutes = (delta % 3600) / 60
        let timeStr: String
        if days > 0 {
            timeStr = "\(days)天 \(hours)小时"
        } else if hours > 0 {
            timeStr = "\(hours)小时 \(minutes)分"
        } else {
            timeStr = "\(max(1, minutes))分钟"
        }
        if isHardReset {
            let timeLabel = days > 0
                ? date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                : date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            return "\(timeStr)\(verb) (\(timeLabel))"
        }
        return "约 \(timeStr)\(verb)"
    }
}
