import Foundation

// MARK: - Provider Sources (25 Real Official Brand Icons + Custom)

public enum ProviderSource: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case antigravity
    case codex
    case openAIAPI
    case claudeCode
    case anthropicAPI
    case traeCLI
    case geminiCLI
    case deepSeek
    case openRouter
    case cursor
    case windsurf
    case copilot
    case qwen
    case kimi
    case volcengine
    case doubao
    case ollama
    case grok
    case perplexity
    case mistral
    case zhipu
    case minimax
    case vertexAI
    case bedrock
    case azureAI
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex CLI"
        case .openAIAPI: return "OpenAI API"
        case .claudeCode: return "Claude Code"
        case .anthropicAPI: return "Anthropic API"
        case .traeCLI: return "Trae CLI"
        case .geminiCLI: return "Gemini CLI"
        case .deepSeek: return "DeepSeek"
        case .openRouter: return "OpenRouter"
        case .cursor: return "Cursor"
        case .windsurf: return "Windsurf"
        case .copilot: return "GitHub Copilot"
        case .qwen: return "通义千问 Qwen"
        case .kimi: return "Kimi"
        case .volcengine: return "火山方舟 Ark"
        case .doubao: return "豆包 Doubao"
        case .ollama: return "Ollama"
        case .grok: return "xAI Grok"
        case .perplexity: return "Perplexity"
        case .mistral: return "Mistral AI"
        case .zhipu: return "智谱 GLM"
        case .minimax: return "MiniMax"
        case .vertexAI: return "Vertex AI"
        case .bedrock: return "AWS Bedrock"
        case .azureAI: return "Azure AI"
        case .custom: return "自定义"
        }
    }

    public var shortName: String {
        switch self {
        case .antigravity: return "AGY"
        case .codex: return "Codex"
        case .openAIAPI: return "OpenAI"
        case .claudeCode: return "Claude"
        case .anthropicAPI: return "Anthropic"
        case .traeCLI: return "Trae"
        case .geminiCLI: return "Gemini"
        case .deepSeek: return "DeepSeek"
        case .openRouter: return "OpenRouter"
        case .cursor: return "Cursor"
        case .windsurf: return "Windsurf"
        case .copilot: return "Copilot"
        case .qwen: return "Qwen"
        case .kimi: return "Kimi"
        case .volcengine: return "Ark"
        case .doubao: return "Doubao"
        case .ollama: return "Ollama"
        case .grok: return "Grok"
        case .perplexity: return "Perplexity"
        case .mistral: return "Mistral"
        case .zhipu: return "GLM"
        case .minimax: return "MiniMax"
        case .vertexAI: return "Vertex"
        case .bedrock: return "Bedrock"
        case .azureAI: return "Azure"
        case .custom: return "Custom"
        }
    }

    public var isLocalLogSource: Bool {
        switch self {
        case .antigravity, .codex, .claudeCode, .traeCLI, .geminiCLI:
            return true
        default:
            return false
        }
    }

    public static var supportedLocalSources: [ProviderSource] {
        [.antigravity, .codex, .claudeCode, .traeCLI, .geminiCLI]
    }

    public var symbolName: String {
        switch self {
        case .antigravity: return "sparkles"
        case .codex: return "terminal.fill"
        case .openAIAPI: return "globe"
        case .claudeCode: return "cpu.fill"
        case .anthropicAPI: return "brain.head.profile"
        case .traeCLI: return "bolt.horizontal.fill"
        case .geminiCLI: return "diamond.fill"
        case .deepSeek: return "waveform.path.ecg"
        case .openRouter: return "arrow.triangle.branch"
        case .cursor: return "cursorarrow.rays"
        case .windsurf: return "wind"
        case .copilot: return "airplane"
        case .qwen: return "star.circle.fill"
        case .kimi: return "moon.stars.fill"
        case .volcengine, .doubao: return "flame.fill"
        case .ollama: return "desktopcomputer"
        case .grok, .perplexity, .mistral, .zhipu, .minimax: return "bolt.fill"
        case .vertexAI, .bedrock, .azureAI: return "cloud.fill"
        case .custom: return "slider.horizontal.3"
        }
    }

    public var defaultAccentHex: String {
        switch self {
        case .antigravity: return "#4F8BFF"
        case .codex: return "#10B981"
        case .openAIAPI: return "#10A37F"
        case .claudeCode: return "#D97757"
        case .anthropicAPI: return "#C96442"
        case .traeCLI: return "#00D084"
        case .geminiCLI: return "#8B5CF6"
        case .deepSeek: return "#4D6BFE"
        case .openRouter: return "#EC4899"
        case .cursor: return "#38BDF8"
        case .windsurf: return "#06B6D4"
        case .copilot: return "#6E7681"
        case .qwen: return "#615CED"
        case .kimi: return "#2563EB"
        case .volcengine: return "#FF5A36"
        case .doubao: return "#3B82F6"
        case .ollama: return "#A3A3A3"
        case .grok: return "#71717A"
        case .perplexity: return "#20B2AA"
        case .mistral: return "#FA520F"
        case .zhipu: return "#3859FF"
        case .minimax: return "#F43F5E"
        case .vertexAI: return "#4285F4"
        case .bedrock: return "#FF9900"
        case .azureAI: return "#0078D4"
        case .custom: return "#64748B"
        }
    }

    /// Infer the most specific official visual brand for a model string (falling back to the event source).
    public static func inferredBrand(forModel model: String, fallback: ProviderSource) -> ProviderSource {
        let lower = model.lowercased()
        if lower.contains("deepseek") { return .deepSeek }
        if lower.contains("claude") || lower.contains("sonnet") || lower.contains("opus") || lower.contains("haiku") {
            return fallback == .claudeCode ? .claudeCode : .anthropicAPI
        }
        if lower.contains("gemini") {
            return fallback == .antigravity ? .antigravity : .geminiCLI
        }
        if lower.contains("qwen") || lower.contains("qwq") { return .qwen }
        if lower.contains("kimi") || lower.contains("moonshot") { return .kimi }
        if lower.contains("doubao") { return .doubao }
        if lower.contains("ark") || lower.contains("skylark") || lower.contains("seed-") { return .volcengine }
        if lower.contains("grok") { return .grok }
        if lower.contains("sonar") || lower.contains("perplexity") { return .perplexity }
        if lower.contains("mistral") || lower.contains("mixtral") || lower.contains("codestral") { return .mistral }
        if lower.contains("glm") || lower.contains("chatglm") || lower.contains("zhipu") { return .zhipu }
        if lower.contains("minimax") || lower.contains("abab") { return .minimax }
        if lower.contains("gpt") || lower.contains("codex") || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") {
            return fallback == .codex ? .codex : .openAIAPI
        }
        if lower.contains("llama") || lower.contains("ollama") {
            return .ollama
        }
        return fallback
    }
}

// MARK: - Safe Saturating Arithmetic Helpers

@inline(__always)
internal func saturatingAdd(_ a: Int, _ b: Int) -> Int {
    let (res, overflow) = a.addingReportingOverflow(b)
    if overflow {
        return b >= 0 ? Int.max : Int.min
    }
    return res
}

// MARK: - Token Breakdown & Types

public enum TokenTypeKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case freshInput
    case regularOutput
    case cacheRead
    case cacheWrite
    case thinking

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .freshInput: return "输入 Input"
        case .regularOutput: return "输出 Output"
        case .cacheRead: return "缓存读取 Cache Read"
        case .cacheWrite: return "缓存写入 Cache Write"
        case .thinking: return "思考 Thinking"
        }
    }

    public var shortLabel: String {
        switch self {
        case .freshInput: return "输入"
        case .regularOutput: return "输出"
        case .cacheRead: return "缓存读"
        case .cacheWrite: return "缓存写"
        case .thinking: return "思考"
        }
    }

    public var accentHex: String {
        switch self {
        case .freshInput: return "#3B82F6"
        case .regularOutput: return "#10B981"
        case .cacheRead: return "#8B5CF6"
        case .cacheWrite: return "#F59E0B"
        case .thinking: return "#EC4899"
        }
    }
}

public struct TokenBreakdown: Codable, Equatable, Sendable {
    public var freshInput: Int
    public var regularOutput: Int
    public var cacheRead: Int
    public var cacheWrite: Int
    public var thinking: Int

    public init(
        freshInput: Int = 0,
        regularOutput: Int = 0,
        cacheRead: Int = 0,
        cacheWrite: Int = 0,
        thinking: Int = 0
    ) {
        self.freshInput = max(0, freshInput)
        self.regularOutput = max(0, regularOutput)
        self.cacheRead = max(0, cacheRead)
        self.cacheWrite = max(0, cacheWrite)
        self.thinking = max(0, thinking)
    }

    public static let zero = TokenBreakdown()

    public var totalInput: Int {
        saturatingAdd(saturatingAdd(freshInput, cacheRead), cacheWrite)
    }

    public var totalOutput: Int {
        saturatingAdd(regularOutput, thinking)
    }

    public var totalTokens: Int {
        saturatingAdd(totalInput, totalOutput)
    }

    public var nonCachedTokens: Int {
        saturatingAdd(saturatingAdd(freshInput, cacheWrite), totalOutput)
    }

    public var cacheHitRate: Double {
        let denom = Double(freshInput) + Double(cacheRead) + Double(cacheWrite)
        guard denom > 0 else { return 0 }
        return Double(cacheRead) / denom
    }

    public func count(for kind: TokenTypeKind) -> Int {
        switch kind {
        case .freshInput: return freshInput
        case .regularOutput: return regularOutput
        case .cacheRead: return cacheRead
        case .cacheWrite: return cacheWrite
        case .thinking: return thinking
        }
    }

    public func weightedTotal(cacheReadWeight: Double) -> Int {
        let clampedW = max(0, min(1, cacheReadWeight.isFinite ? cacheReadWeight : 0))
        let weightedDouble = (Double(cacheRead) * clampedW).rounded()
        let weightedCache = weightedDouble >= Double(Int.max) ? Int.max : Int(max(0, weightedDouble))
        return saturatingAdd(nonCachedTokens, weightedCache)
    }

    public static func + (lhs: TokenBreakdown, rhs: TokenBreakdown) -> TokenBreakdown {
        TokenBreakdown(
            freshInput: saturatingAdd(lhs.freshInput, rhs.freshInput),
            regularOutput: saturatingAdd(lhs.regularOutput, rhs.regularOutput),
            cacheRead: saturatingAdd(lhs.cacheRead, rhs.cacheRead),
            cacheWrite: saturatingAdd(lhs.cacheWrite, rhs.cacheWrite),
            thinking: saturatingAdd(lhs.thinking, rhs.thinking)
        )
    }

    public static func += (lhs: inout TokenBreakdown, rhs: TokenBreakdown) {
        lhs = lhs + rhs
    }
}

// MARK: - Usage Categories & Events

public enum UsageCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case codingAgent
    case reasoning
    case fastChat
    case general

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codingAgent: return "Agent 编程"
        case .reasoning: return "深度思考/推理"
        case .fastChat: return "轻量/Flash"
        case .general: return "通用对话/API"
        }
    }

    public var accentHex: String {
        switch self {
        case .codingAgent: return "#4F8BFF"
        case .reasoning: return "#EC4899"
        case .fastChat: return "#10B981"
        case .general: return "#F59E0B"
        }
    }
}

public struct UsageEvent: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var timestamp: Date
    public var source: ProviderSource
    public var model: String
    public var category: UsageCategory
    public var tokens: TokenBreakdown
    public var sessionID: String?
    /// Exact request count represented by this event. `1` for per-call logs, `num_model_requests` for OpenAI buckets, `nil` when provider API omits request count (e.g. Anthropic usage_report).
    public var requestCount: Int?
    /// True when this event is a coarse 24-hour UTC aggregate bucket rather than an exact single-call timestamp.
    public var isDailyAggregate: Bool
    public var estimatedCostUSD: Double

    public init(
        id: String,
        timestamp: Date,
        source: ProviderSource,
        model: String,
        category: UsageCategory,
        tokens: TokenBreakdown,
        sessionID: String? = nil,
        requestCount: Int? = 1,
        isDailyAggregate: Bool = false,
        estimatedCostUSD: Double? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.model = model
        self.category = category
        self.tokens = tokens
        self.sessionID = sessionID
        self.requestCount = requestCount.map { max(0, $0) }
        self.isDailyAggregate = isDailyAggregate
        let cost = estimatedCostUSD ?? PricingCatalog.estimateCostUSD(model: model, tokens: tokens)
        self.estimatedCostUSD = cost.isFinite ? max(0, cost) : 0
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestamp, source, model, category, tokens, sessionID, requestCount, isDailyAggregate, estimatedCostUSD
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        source = (try? c.decode(ProviderSource.self, forKey: .source)) ?? .custom
        model = try c.decode(String.self, forKey: .model)
        category = (try? c.decode(UsageCategory.self, forKey: .category)) ?? .general
        tokens = try c.decode(TokenBreakdown.self, forKey: .tokens)
        sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID)
        requestCount = try c.decodeIfPresent(Int.self, forKey: .requestCount)
        isDailyAggregate = (try c.decodeIfPresent(Bool.self, forKey: .isDailyAggregate)) ?? false
        let rawCost = (try c.decodeIfPresent(Double.self, forKey: .estimatedCostUSD)) ?? 0
        estimatedCostUSD = rawCost.isFinite ? max(0, rawCost) : 0
    }
}

// MARK: - Plans & Quotas

public enum QuotaWindow: String, Codable, CaseIterable, Identifiable, Sendable {
    case rolling5Hours
    case daily
    case weekly
    case monthly
    case total

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rolling5Hours: return "5小时滚动"
        case .daily: return "每日重置"
        case .weekly: return "每周重置"
        case .monthly: return "每月重置"
        case .total: return "总计配额"
        }
    }
}

public enum PlanTier: String, Codable, CaseIterable, Identifiable, Sendable {
    case free
    case pro
    case max
    case ultra
    case team
    case apiPayAsYouGo
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .free: return "Free"
        case .pro: return "Pro"
        case .max: return "Max"
        case .ultra: return "Ultra"
        case .team: return "Team"
        case .apiPayAsYouGo: return "API"
        case .custom: return "Custom"
        }
    }
}

public struct PlanConfig: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var tier: PlanTier
    public var sources: [ProviderSource]
    public var modelKeywords: [String]
    public var window: QuotaWindow
    /// Optional local token budget for custom quota tracking. `nil` means "track usage only, do not fabricate a remaining %".
    public var tokenLimit: Int?
    public var cacheReadWeight: Double
    public var budgetUSD: Double?
    public var warningThreshold: Double
    public var enabled: Bool
    public var accentHex: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        tier: PlanTier,
        sources: [ProviderSource],
        modelKeywords: [String] = [],
        window: QuotaWindow,
        tokenLimit: Int? = nil,
        cacheReadWeight: Double = 0.0,
        budgetUSD: Double? = nil,
        warningThreshold: Double = 0.8,
        enabled: Bool = true,
        accentHex: String = "#4F8BFF"
    ) {
        self.id = id
        self.name = name
        self.tier = tier
        self.sources = sources
        self.modelKeywords = modelKeywords
        self.window = window
        self.tokenLimit = tokenLimit.map { max(1, $0) }
        self.cacheReadWeight = max(0, min(1, cacheReadWeight.isFinite ? cacheReadWeight : 0))
        self.budgetUSD = budgetUSD.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.warningThreshold = max(0.1, min(0.99, warningThreshold.isFinite ? warningThreshold : 0.8))
        self.enabled = enabled
        self.accentHex = accentHex
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, tier, sources, modelKeywords, window, tokenLimit, cacheReadWeight, budgetUSD, warningThreshold, enabled, accentHex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "未命名 Plan"
        tier = (try? c.decodeIfPresent(PlanTier.self, forKey: .tier)) ?? .custom
        let rawSources = (try c.decodeIfPresent([String].self, forKey: .sources)) ?? []
        sources = rawSources.compactMap { ProviderSource(rawValue: $0) }
        modelKeywords = (try c.decodeIfPresent([String].self, forKey: .modelKeywords)) ?? []
        window = (try? c.decodeIfPresent(QuotaWindow.self, forKey: .window)) ?? .daily
        tokenLimit = try c.decodeIfPresent(Int.self, forKey: .tokenLimit).map { max(1, $0) }
        let cw = (try c.decodeIfPresent(Double.self, forKey: .cacheReadWeight)) ?? 0.0
        cacheReadWeight = max(0, min(1, cw.isFinite ? cw : 0))
        let b = try c.decodeIfPresent(Double.self, forKey: .budgetUSD)
        budgetUSD = b.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let wt = (try c.decodeIfPresent(Double.self, forKey: .warningThreshold)) ?? 0.8
        warningThreshold = max(0.1, min(0.99, wt.isFinite ? wt : 0.8))
        enabled = (try c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        accentHex = (try c.decodeIfPresent(String.self, forKey: .accentHex)) ?? "#4F8BFF"
    }

    public func matches(event: UsageEvent) -> Bool {
        guard sources.isEmpty || sources.contains(event.source) else {
            return false
        }
        guard !modelKeywords.isEmpty else {
            return true
        }
        let lowerModel = event.model.lowercased()
        return modelKeywords.contains { kw in
            let cleaned = kw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !cleaned.isEmpty && lowerModel.contains(cleaned)
        }
    }
}

// MARK: - Live Rate Limit / Balance Snapshot

public struct LiveRateLimitSnapshot: Codable, Equatable, Sendable {
    public var source: ProviderSource
    public var accountID: String?
    /// Profile identifier for multi-profile tools (e.g. ".codex", ".codex-deepseek-desktop")
    public var profileID: String?
    /// Server-side limit bucket ID (e.g. "codex", "openrouter-key")
    public var limitID: String?
    public var planLabel: String
    public var capturedAt: Date
    public var primaryUsedPercent: Double?
    public var primaryWindowMinutes: Int?
    public var primaryResetsAt: Date?
    public var secondaryUsedPercent: Double?
    public var secondaryWindowMinutes: Int?
    public var secondaryResetsAt: Date?
    public var creditBalance: Double?
    public var creditLimit: Double?
    public var creditUsed: Double?
    public var currency: String
    public var isUnlimited: Bool
    /// True ONLY when the provider has separate overflow credits that take over when base plan quota reaches 100% (e.g. Codex Pro credits).
    /// Must stay `false` for ordinary key limit remaining (e.g. OpenRouter key limit_remaining).
    public var supportsOverflowCredits: Bool
    public var note: String?

    public init(
        source: ProviderSource,
        accountID: String? = nil,
        profileID: String? = nil,
        limitID: String? = nil,
        planLabel: String,
        capturedAt: Date,
        primaryUsedPercent: Double? = nil,
        primaryWindowMinutes: Int? = nil,
        primaryResetsAt: Date? = nil,
        secondaryUsedPercent: Double? = nil,
        secondaryWindowMinutes: Int? = nil,
        secondaryResetsAt: Date? = nil,
        creditBalance: Double? = nil,
        creditLimit: Double? = nil,
        creditUsed: Double? = nil,
        currency: String = "USD",
        isUnlimited: Bool = false,
        supportsOverflowCredits: Bool = false,
        note: String? = nil
    ) {
        self.source = source
        self.accountID = accountID
        self.profileID = profileID
        self.limitID = limitID
        self.planLabel = planLabel
        self.capturedAt = capturedAt
        self.primaryUsedPercent = primaryUsedPercent.flatMap { $0.isFinite ? max(0, min(100, $0)) : nil }
        self.primaryWindowMinutes = primaryWindowMinutes
        self.primaryResetsAt = primaryResetsAt
        self.secondaryUsedPercent = secondaryUsedPercent.flatMap { $0.isFinite ? max(0, min(100, $0)) : nil }
        self.secondaryWindowMinutes = secondaryWindowMinutes
        self.secondaryResetsAt = secondaryResetsAt
        self.creditBalance = creditBalance.flatMap { $0.isFinite ? $0 : nil }
        self.creditLimit = creditLimit.flatMap { $0.isFinite ? $0 : nil }
        self.creditUsed = creditUsed.flatMap { $0.isFinite ? $0 : nil }
        self.currency = currency
        self.isUnlimited = isUnlimited
        self.supportsOverflowCredits = supportsOverflowCredits
        self.note = note
    }
}

// MARK: - API Accounts & App Config

public enum APIProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case openRouter
    case deepSeek
    case openAIAdmin
    case anthropicAdmin

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .deepSeek: return "DeepSeek"
        case .openAIAdmin: return "OpenAI (Admin Key)"
        case .anthropicAdmin: return "Anthropic (Admin Key)"
        }
    }

    public var providerSource: ProviderSource {
        switch self {
        case .openRouter: return .openRouter
        case .deepSeek: return .deepSeek
        case .openAIAdmin: return .openAIAPI
        case .anthropicAdmin: return .anthropicAPI
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openRouter: return "https://openrouter.ai"
        case .deepSeek: return "https://api.deepseek.com"
        case .openAIAdmin: return "https://api.openai.com"
        case .anthropicAdmin: return "https://api.anthropic.com"
        }
    }

    public var keyHint: String {
        switch self {
        case .openRouter: return "sk-or-v1-..."
        case .deepSeek: return "sk-..."
        case .openAIAdmin: return "sk-admin-..."
        case .anthropicAdmin: return "sk-ant-admin..."
        }
    }
}

public struct APIAccountConfig: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var provider: APIProviderKind
    public var apiKey: String
    public var baseURL: String
    public var enabled: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        provider: APIProviderKind,
        apiKey: String,
        baseURL: String? = nil,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.apiKey = apiKey
        self.baseURL = baseURL ?? provider.defaultBaseURL
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, provider, apiKey, baseURL, enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? "API 账号"
        provider = (try? c.decode(APIProviderKind.self, forKey: .provider)) ?? .openRouter
        apiKey = (try c.decodeIfPresent(String.self, forKey: .apiKey)) ?? ""
        baseURL = (try c.decodeIfPresent(String.self, forKey: .baseURL)) ?? provider.defaultBaseURL
        enabled = (try c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }
}

public enum TimeRangeFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case fiveHours
    case today
    case sevenDays
    case thirtyDays
    case all

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fiveHours: return "5小时"
        case .today: return "今日"
        case .sevenDays: return "7天"
        case .thirtyDays: return "30天"
        case .all: return "全部"
        }
    }

    public func startDate(relativeTo now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .fiveHours:
            return now.addingTimeInterval(-5 * 3600)
        case .today:
            return calendar.startOfDay(for: now)
        case .sevenDays:
            return calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now))
        case .thirtyDays:
            return calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now))
        case .all:
            return nil
        }
    }
}

public enum MenuBarDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case remainingAndTokens
    case remainingOnly
    case tokensOnly
    case iconOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .remainingAndTokens: return "余量% + 今日Token"
        case .remainingOnly: return "仅余量%"
        case .tokensOnly: return "仅今日Token"
        case .iconOnly: return "仅图标"
        }
    }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var plans: [PlanConfig]
    public var apiAccounts: [APIAccountConfig]
    public var enabledLocalSources: [ProviderSource]
    public var customPaths: [String: String]
    public var refreshIntervalSeconds: Int
    public var menuBarDisplayMode: MenuBarDisplayMode
    public var preferNetTokensHeadline: Bool
    public var currencyRateCNY: Double
    public var showCNY: Bool

    public init(
        plans: [PlanConfig],
        apiAccounts: [APIAccountConfig] = [],
        enabledLocalSources: [ProviderSource] = ProviderSource.supportedLocalSources,
        customPaths: [String: String] = [:],
        refreshIntervalSeconds: Int = 60,
        menuBarDisplayMode: MenuBarDisplayMode = .remainingAndTokens,
        preferNetTokensHeadline: Bool = false,
        currencyRateCNY: Double = 7.25,
        showCNY: Bool = false
    ) {
        self.plans = plans
        self.apiAccounts = apiAccounts
        self.enabledLocalSources = enabledLocalSources
        self.customPaths = customPaths
        self.refreshIntervalSeconds = max(15, refreshIntervalSeconds)
        self.menuBarDisplayMode = menuBarDisplayMode
        self.preferNetTokensHeadline = preferNetTokensHeadline
        self.currencyRateCNY = currencyRateCNY.isFinite && currencyRateCNY > 0 ? currencyRateCNY : 7.25
        self.showCNY = showCNY
    }

    private enum CodingKeys: String, CodingKey {
        case plans, apiAccounts, enabledLocalSources, customPaths, refreshIntervalSeconds, menuBarDisplayMode, preferNetTokensHeadline, currencyRateCNY, showCNY
    }

    /// Forward- and backward-compatible decoding: missing keys or unknown future enum values never wipe user config.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        plans = (try c.decodeIfPresent([PlanConfig].self, forKey: .plans)) ?? ConfigStore.defaultConfig().plans
        apiAccounts = (try c.decodeIfPresent([APIAccountConfig].self, forKey: .apiAccounts)) ?? []
        if let rawSrcs = try c.decodeIfPresent([String].self, forKey: .enabledLocalSources) {
            enabledLocalSources = rawSrcs.compactMap { ProviderSource(rawValue: $0) }
        } else {
            enabledLocalSources = ProviderSource.supportedLocalSources
        }
        customPaths = (try c.decodeIfPresent([String: String].self, forKey: .customPaths)) ?? [:]
        refreshIntervalSeconds = max(15, (try c.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds)) ?? 60)
        menuBarDisplayMode = (try? c.decodeIfPresent(MenuBarDisplayMode.self, forKey: .menuBarDisplayMode)) ?? .remainingAndTokens
        preferNetTokensHeadline = (try c.decodeIfPresent(Bool.self, forKey: .preferNetTokensHeadline)) ?? false
        let rate = (try c.decodeIfPresent(Double.self, forKey: .currencyRateCNY)) ?? 7.25
        currencyRateCNY = rate.isFinite && rate > 0 ? rate : 7.25
        showCNY = (try c.decodeIfPresent(Bool.self, forKey: .showCNY)) ?? false
    }
}

// MARK: - Computed Dashboard Snapshots

public struct ModelUsageSummary: Identifiable, Equatable, Sendable {
    public var id: String { "\(source.rawValue)::\(model)" }
    public var source: ProviderSource
    public var model: String
    public var category: UsageCategory
    public var tokens: TokenBreakdown
    public var requests: Int
    public var hasUnknownRequestCount: Bool
    public var estimatedCostUSD: Double

    public init(
        source: ProviderSource,
        model: String,
        category: UsageCategory,
        tokens: TokenBreakdown,
        requests: Int,
        hasUnknownRequestCount: Bool = false,
        estimatedCostUSD: Double
    ) {
        self.source = source
        self.model = model
        self.category = category
        self.tokens = tokens
        self.requests = requests
        self.hasUnknownRequestCount = hasUnknownRequestCount
        self.estimatedCostUSD = estimatedCostUSD
    }
}

public struct SourceUsageSummary: Identifiable, Equatable, Sendable {
    public var id: ProviderSource { source }
    public var source: ProviderSource
    public var tokens: TokenBreakdown
    public var requests: Int
    public var hasUnknownRequestCount: Bool
    public var estimatedCostUSD: Double
    public var share: Double

    public init(
        source: ProviderSource,
        tokens: TokenBreakdown,
        requests: Int,
        hasUnknownRequestCount: Bool = false,
        estimatedCostUSD: Double,
        share: Double
    ) {
        self.source = source
        self.tokens = tokens
        self.requests = requests
        self.hasUnknownRequestCount = hasUnknownRequestCount
        self.estimatedCostUSD = estimatedCostUSD
        self.share = share
    }
}

public struct CategoryUsageSummary: Identifiable, Equatable, Sendable {
    public var id: UsageCategory { category }
    public var category: UsageCategory
    public var tokens: TokenBreakdown
    public var requests: Int
    public var estimatedCostUSD: Double
    public var share: Double

    public init(
        category: UsageCategory,
        tokens: TokenBreakdown,
        requests: Int,
        estimatedCostUSD: Double,
        share: Double
    ) {
        self.category = category
        self.tokens = tokens
        self.requests = requests
        self.estimatedCostUSD = estimatedCostUSD
        self.share = share
    }
}

public struct ActiveSourceSessions: Identifiable, Equatable, Sendable {
    public var id: ProviderSource { source }
    public var source: ProviderSource
    public var count: Int

    public init(source: ProviderSource, count: Int) {
        self.source = source
        self.count = count
    }
}

public struct ActivityMetrics: Equatable, Sendable {
    public var activeSessionWindowMinutes: Int
    public var recentTPSWindowSeconds: Int
    public var activeSessionCount: Int
    public var rangedSessionCount: Int
    public var activeSessionsBySource: [ActiveSourceSessions]
    public var activeMinutesInRange: Int
    public var recentTotalTPS: Double
    public var recentNetTPS: Double
    public var recentOutputTPS: Double
    public var activeRangeTotalTPS: Double
    public var activeRangeNetTPS: Double
    public var activeRangeOutputTPS: Double
    public var peakMinuteTotalTPS: Double
    public var peakMinuteNetTPS: Double
    public var peakMinuteOutputTPS: Double

    public init(
        activeSessionWindowMinutes: Int = 15,
        recentTPSWindowSeconds: Int = 300,
        activeSessionCount: Int = 0,
        rangedSessionCount: Int = 0,
        activeSessionsBySource: [ActiveSourceSessions] = [],
        activeMinutesInRange: Int = 0,
        recentTotalTPS: Double = 0,
        recentNetTPS: Double = 0,
        recentOutputTPS: Double = 0,
        activeRangeTotalTPS: Double = 0,
        activeRangeNetTPS: Double = 0,
        activeRangeOutputTPS: Double = 0,
        peakMinuteTotalTPS: Double = 0,
        peakMinuteNetTPS: Double = 0,
        peakMinuteOutputTPS: Double = 0
    ) {
        self.activeSessionWindowMinutes = activeSessionWindowMinutes
        self.recentTPSWindowSeconds = recentTPSWindowSeconds
        self.activeSessionCount = activeSessionCount
        self.rangedSessionCount = rangedSessionCount
        self.activeSessionsBySource = activeSessionsBySource
        self.activeMinutesInRange = activeMinutesInRange
        self.recentTotalTPS = recentTotalTPS
        self.recentNetTPS = recentNetTPS
        self.recentOutputTPS = recentOutputTPS
        self.activeRangeTotalTPS = activeRangeTotalTPS
        self.activeRangeNetTPS = activeRangeNetTPS
        self.activeRangeOutputTPS = activeRangeOutputTPS
        self.peakMinuteTotalTPS = peakMinuteTotalTPS
        self.peakMinuteNetTPS = peakMinuteNetTPS
        self.peakMinuteOutputTPS = peakMinuteOutputTPS
    }

    public static let zero = ActivityMetrics()
}

public enum PlanQuotaMode: String, Codable, Equatable, Sendable {
    case liveSynced
    case customBudget
    case usageOnly
}

public struct PlanStatus: Identifiable, Equatable, Sendable {
    public var id: String
    public var plan: PlanConfig
    public var quotaMode: PlanQuotaMode
    public var windowStart: Date?
    public var resetsAt: Date?
    /// True when `resetsAt` is a hard quota reset time; false when it is merely the oldest event aging out of a rolling window.
    public var isHardReset: Bool
    /// Human-readable active window label (reflects official live window if synced, e.g. "7天窗口" / "5小时限流窗").
    public var effectiveWindowLabel: String
    /// Short cycle prefix for quota window (e.g. "本周", "5h", "今日", "本月").
    public var shortCyclePrefix: String
    /// Tokens consumed inside the plan's quota window (used for quota % calculation).
    public var usedTokens: TokenBreakdown
    /// Usage metrics following the active top-right `TimeRangeFilter` (5小时 / 今日 / 7天 / 30天 / 全部).
    public var rangedTokens: TokenBreakdown
    public var rangedRequestCount: Int
    public var rangedHasUnknownRequestCount: Bool
    public var rangedEstimatedCostUSD: Double
    public var rangedTopModels: [ModelUsageSummary]
    public var todayTokens: TokenBreakdown
    public var quotaConsumedTokens: Int
    public var remainingTokens: Int?
    public var usedPercent: Double?
    public var remainingPercent: Double?
    public var requestCount: Int
    public var hasUnknownRequestCount: Bool
    public var estimatedCostUSD: Double
    public var isLiveSynced: Bool { quotaMode == .liveSynced }
    public var liveSnapshot: LiveRateLimitSnapshot?
    public var topModels: [ModelUsageSummary]
    public var activity: ActivityMetrics

    public var hasOverflowCredits: Bool {
        guard let snap = liveSnapshot,
              snap.supportsOverflowCredits,
              let bal = snap.creditBalance,
              bal > 0 else { return false }
        return (usedPercent ?? 0) >= 99.5
    }

    public var isWarning: Bool {
        guard let used = usedPercent, !hasOverflowCredits else { return false }
        return used >= plan.warningThreshold * 100.0 && used < 95.0
    }

    public var isCritical: Bool {
        guard let used = usedPercent, !hasOverflowCredits else { return false }
        return used >= 95.0
    }
}

public struct TimeBucketPoint: Identifiable, Equatable, Sendable {
    public var id: String { "\(bucketStart.timeIntervalSince1970)-\(seriesKey)" }
    public var bucketStart: Date
    public var label: String
    public var seriesKey: String
    public var seriesLabel: String
    public var accentHex: String
    public var tokens: Int

    public init(
        bucketStart: Date,
        label: String,
        seriesKey: String,
        seriesLabel: String,
        accentHex: String,
        tokens: Int
    ) {
        self.bucketStart = bucketStart
        self.label = label
        self.seriesKey = seriesKey
        self.seriesLabel = seriesLabel
        self.accentHex = accentHex
        self.tokens = tokens
    }
}

public struct SourceDiagnostic: Identifiable, Equatable, Sendable {
    public var id: String
    public var source: ProviderSource
    public var title: String
    public var pathOrEndpoint: String
    public var fileCount: Int
    public var eventCount: Int
    public var cacheHitFiles: Int
    public var statusMessage: String
    public var isError: Bool

    public init(
        id: String,
        source: ProviderSource,
        title: String,
        pathOrEndpoint: String,
        fileCount: Int = 0,
        eventCount: Int = 0,
        cacheHitFiles: Int = 0,
        statusMessage: String,
        isError: Bool = false
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.pathOrEndpoint = pathOrEndpoint
        self.fileCount = fileCount
        self.eventCount = eventCount
        self.cacheHitFiles = cacheHitFiles
        self.statusMessage = statusMessage
        self.isError = isError
    }
}

public struct DashboardSnapshot: Equatable, Sendable {
    public var generatedAt: Date
    public var timeRange: TimeRangeFilter
    public var totalTokens: TokenBreakdown
    public var todayTokens: TokenBreakdown
    public var totalRequests: Int
    public var hasUnknownRequestCount: Bool
    public var todayRequests: Int
    public var totalEstimatedCostUSD: Double
    public var todayEstimatedCostUSD: Double
    public var planStatuses: [PlanStatus]
    public var sourceSummaries: [SourceUsageSummary]
    public var modelSummaries: [ModelUsageSummary]
    public var categorySummaries: [CategoryUsageSummary]
    public var timeSeriesByType: [TimeBucketPoint]
    public var timeSeriesByPlan: [TimeBucketPoint]
    public var diagnostics: [SourceDiagnostic]
    public var overlapWarnings: [String]
    public var headlineRemainingPercent: Double?
    public var headlinePlanID: String?
    public var headlinePlanName: String?
    public var activity: ActivityMetrics

    public static let empty = DashboardSnapshot(
        generatedAt: Date(),
        timeRange: .today,
        totalTokens: .zero,
        todayTokens: .zero,
        totalRequests: 0,
        hasUnknownRequestCount: false,
        todayRequests: 0,
        totalEstimatedCostUSD: 0,
        todayEstimatedCostUSD: 0,
        planStatuses: [],
        sourceSummaries: [],
        modelSummaries: [],
        categorySummaries: [],
        timeSeriesByType: [],
        timeSeriesByPlan: [],
        diagnostics: [],
        overlapWarnings: [],
        headlineRemainingPercent: nil,
        headlinePlanID: nil,
        headlinePlanName: nil,
        activity: .zero
    )
}
