import Foundation
import Testing
@testable import TokenPulseCore

@Suite("TokenPulseCore Regression & Unit Tests")
struct TokenPulseCoreTests {

    @Test("Antigravity parser handles uncached input, cache read, output, null step_index, and dedup")
    func testAntigravityParser() {
        let jsonl = """
        {"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","created_at":"2026-11-27T08:07:40Z","content":"hi"}
        {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:07:46Z","model":"gemini-2.5-pro-xhigh","input_tokens":17583,"cache_read_tokens":0,"output_tokens":983}
        {"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:08:00Z","model":"gemini-2.5-pro-xhigh","input_tokens":13088,"cache_read_tokens":17584,"output_tokens":273}
        {"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:08:00Z","model":"gemini-2.5-pro-xhigh","input_tokens":13088,"cache_read_tokens":17584,"output_tokens":273}
        {"step_index":null,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:08:05Z","model":"gemini-2.5-pro-xhigh","output_tokens":400}
        {"step_index":null,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:08:09Z","model":"gemini-2.5-pro-xhigh","cache_read_tokens":1000}
        """

        let events = AntigravityLogParser.parseContent(jsonl, sessionID: "conv-123")
        #expect(events.count == 4)

        let total = events.reduce(TokenBreakdown.zero) { $0 + $1.tokens }
        #expect(total.freshInput == 17583 + 13088)
        #expect(total.cacheRead == 17584 + 1000)
        #expect(total.regularOutput == 983 + 273 + 400)
    }

    @Test("Codex parser avoids double counting, preserves profile/limit_id, and sets supportsOverflowCredits")
    func testCodexParserModernAndRateLimits() {
        let jsonl = """
        {"timestamp":"2026-11-27T05:16:20.000Z","type":"turn_context","payload":{"model":"gpt-5.1-codex","turn_id":"t1"}}
        {"timestamp":"2026-11-27T05:16:25.986Z","type":"token_usage_record","payload":{"response_id":"resp_048dd4da2dff4999016b09274cf40081","usage":{"input_tokens":28017,"cached_input_tokens":14336,"cache_write_input_tokens":0,"output_tokens":110,"reasoning_output_tokens":30,"total_tokens":28127}}}
        {"timestamp":"2026-11-27T05:16:26.054Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":28017,"cached_input_tokens":14336,"output_tokens":110,"reasoning_output_tokens":30,"total_tokens":28127},"last_token_usage":{"input_tokens":28017,"cached_input_tokens":14336,"output_tokens":110,"reasoning_output_tokens":30,"total_tokens":28127}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":41.0,"window_minutes":10080,"resets_at":1894811554},"credits":{"has_credits":true,"unlimited":false,"balance":"54867.25"},"plan_type":"pro"}}}
        """

        let result = CodexLogParser.parseContent(jsonl, sessionID: "sess-1", profileID: ".codex")
        #expect(result.events.count == 1)

        let ev = try! #require(result.events.first)
        #expect(ev.model == "gpt-5.1-codex")
        #expect(ev.tokens.freshInput == 28017 - 14336)
        #expect(ev.tokens.cacheRead == 14336)
        #expect(ev.tokens.thinking == 30)
        #expect(ev.tokens.regularOutput == 80)

        let snap = try! #require(result.snapshots.first)
        #expect(snap.source == .codex)
        #expect(snap.profileID == ".codex")
        #expect(snap.limitID == "codex")
        #expect(snap.primaryUsedPercent == 41.0)
        #expect(snap.creditBalance == 54867.25)
        #expect(snap.supportsOverflowCredits == true)
    }

    @Test("Codex parser handles fields beyond 400 bytes, missing response_id in same turn, and cumulative resets")
    func testCodexFieldOrderResetAndMissingRespID() {
        let padding = String(repeating: "x", count: 450)
        let jsonl = """
        {"extra_meta":"\(padding)","timestamp":"2026-11-27T05:00:00.000Z","type":"turn_context","payload":{"model":"gpt-5.1-codex"}}
        {"extra_meta":"\(padding)","timestamp":"2026-11-27T05:01:00.000Z","ordinal":1,"type":"token_usage_record","payload":{"turn_id":"turn-A","usage":{"input_tokens":1000,"cached_input_tokens":200,"output_tokens":100,"total_tokens":1100}}}
        {"extra_meta":"\(padding)","timestamp":"2026-11-27T05:01:05.000Z","ordinal":2,"type":"token_usage_record","payload":{"turn_id":"turn-A","usage":{"input_tokens":1200,"cached_input_tokens":400,"output_tokens":150,"total_tokens":1350}}}
        """
        let res1 = CodexLogParser.parseContent(jsonl, sessionID: "s-long")
        #expect(res1.events.count == 2)
        #expect(res1.events.reduce(0) { $0 + $1.tokens.totalTokens } == 2450)

        // Legacy fallback with cumulative downward reset (context limit reset: 1500 -> 400 -> 900)
        let legacyReset = """
        {"timestamp":"2026-11-27T05:00:00.000Z","type":"turn_context","payload":{"model":"gpt-5-codex"}}
        {"timestamp":"2026-11-27T05:01:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1500},"last_token_usage":{"input_tokens":1200,"cached_input_tokens":200,"output_tokens":300,"total_tokens":1500}}}}
        {"timestamp":"2026-11-27T05:02:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":400},"last_token_usage":{"input_tokens":300,"cached_input_tokens":0,"output_tokens":100,"total_tokens":400}}}}
        {"timestamp":"2026-11-27T05:03:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":900},"last_token_usage":{"input_tokens":400,"cached_input_tokens":100,"output_tokens":100,"total_tokens":500}}}}
        """
        let res2 = CodexLogParser.parseContent(legacyReset, sessionID: "legacy-reset")
        #expect(res2.events.count == 3)
        #expect(res2.events.reduce(0) { $0 + $1.tokens.totalTokens } == 2400)
    }

    @Test("Trae parser scopes short sequential response_ids per thread and parses cache_creation_input_tokens")
    func testTraeShortResponseIDAndCacheCreation() {
        let s1 = """
        {"timestamp":"2026-11-27T06:04:32.872Z","type":"token_usage_record","payload":{"thread_id":"t-1","response_id":"resp_2","model_identity":{"model":"GPT-6.2-Sol"},"usage":{"input_tokens":20491,"cache_creation_input_tokens":20488,"cached_input_tokens":0,"output_tokens":54,"reasoning_output_tokens":25,"total_tokens":20545}}}
        """
        let s2 = """
        {"timestamp":"2026-11-27T07:04:32.872Z","type":"token_usage_record","payload":{"thread_id":"t-2","response_id":"resp_2","model_identity":{"model":"GPT-6.2-Sol"},"usage":{"input_tokens":10000,"cache_creation_input_tokens":0,"cached_input_tokens":5000,"output_tokens":200,"reasoning_output_tokens":0,"total_tokens":10200}}}
        """
        let r1 = CodexLogParser.parseContent(s1, sessionID: "f1", source: .traeCLI, profileID: ".trae")
        let r2 = CodexLogParser.parseContent(s2, sessionID: "f2", source: .traeCLI, profileID: ".trae")
        #expect(r1.events.count == 1 && r2.events.count == 1)
        #expect(r1.events[0].id != r2.events[0].id)
        #expect(r1.events[0].model == "GPT-6.2-Sol")
        #expect(r1.events[0].tokens.cacheWrite == 20488)
        #expect(r1.events[0].tokens.freshInput == 3)
        #expect(r1.events[0].tokens.thinking == 25)
        #expect(r1.events[0].tokens.regularOutput == 29)
    }

    @Test("Claude Code parser deduplicates streaming chunks lexicographically and splits thinking tokens")
    func testClaudeCodeParserDedup() {
        let jsonl = """
        {"timestamp":"2026-11-27T06:46:43.513Z","uuid":"u1","sessionId":"s1","message":{"id":"msg_1","model":"claude-sonnet-4","usage":{"input_tokens":6948,"cache_creation_input_tokens":6490,"cache_read_input_tokens":14714,"output_tokens":500,"output_tokens_details":{"thinking_tokens":300}}}}
        {"timestamp":"2026-11-27T06:46:43.517Z","uuid":"u2","sessionId":"s1","message":{"id":"msg_1","model":"claude-sonnet-4","usage":{"input_tokens":6948,"cache_creation_input_tokens":6490,"cache_read_input_tokens":14714,"output_tokens":1167,"output_tokens_details":{"thinking_tokens":631}}}}
        {"timestamp":"2026-11-27T06:46:45.000Z","uuid":"u3","sessionId":"s1","message":{"id":"msg_syn","model":"<synthetic>","usage":{"input_tokens":100,"output_tokens":50}}}
        """

        let events = ClaudeCodeLogParser.parseContent(jsonl, sessionID: "s1")
        #expect(events.count == 1)
        let ev = try! #require(events.first)
        #expect(ev.tokens.freshInput == 6948)
        #expect(ev.tokens.cacheWrite == 6490)
        #expect(ev.tokens.cacheRead == 14714)
        #expect(ev.tokens.thinking == 631)
        #expect(ev.tokens.regularOutput == 1167 - 631)
    }

    @Test("Gemini CLI parser supports JSONL and tokens.tool")
    func testGeminiCLIJSONLAndToolTokens() {
        let jsonl = """
        {"id":"m1","timestamp":"2026-11-27T09:00:00Z","model":"gemini-2.5-pro","tokens":{"input":1000,"cached":400,"tool":250,"output":150,"thoughts":50}}
        """
        let events = GeminiCLILogParser.parseContentJSONL(jsonl, sessionID: "gem-1")
        #expect(events.count == 1)
        let ev = try! #require(events.first)
        #expect(ev.tokens.freshInput == 600 + 250)
        #expect(ev.tokens.cacheRead == 400)
        #expect(ev.tokens.regularOutput == 150)
        #expect(ev.tokens.thinking == 50)
    }

    @Test("ISO8601Parser accepts valid timestamps/leap day/offsets and rejects invalid calendar dates and trailing garbage")
    func testISO8601StrictValidation() {
        #expect(ISO8601Parser.parse("2024-02-29T12:00:00Z") != nil)
        #expect(ISO8601Parser.parse("2026-11-27T16:00:00+08:00") == ISO8601Parser.parse("2026-11-27T08:00:00Z"))
        #expect(ISO8601Parser.parse("2026-11-27T03:00:00-05:00") == ISO8601Parser.parse("2026-11-27T08:00:00Z"))
        #expect(ISO8601Parser.parse("2026-11-27T16:00:00+0800") == ISO8601Parser.parse("2026-11-27T08:00:00Z"))

        // Invalid calendar dates & trailing garbage must be rejected
        #expect(ISO8601Parser.parse("2026-02-29T12:00:00Z") == nil) // 2026 is not leap year
        #expect(ISO8601Parser.parse("2026-02-30T12:00:00Z") == nil)
        #expect(ISO8601Parser.parse("2026-13-01T12:00:00Z") == nil)
        #expect(ISO8601Parser.parse("2026-11-27T25:00:00Z") == nil)
        #expect(ISO8601Parser.parse("2026-11-27T08:00:00Zgarbage") == nil)
    }

    @Test("TokenBreakdown addition saturates instead of trapping on overflow")
    func testTokenBreakdownSaturatingOverflow() {
        let a = TokenBreakdown(freshInput: Int.max - 10, regularOutput: 100)
        let b = TokenBreakdown(freshInput: 500, regularOutput: 200)
        let sum = a + b
        #expect(sum.freshInput == Int.max)
        #expect(sum.totalTokens == Int.max)
    }

    @Test("QuotaEngine enforces single-source live inheritance, tightest secondary window, and OpenRouter critical alerts")
    func testQuotaEngineIsolationAndSecondaryWindow() {
        let now = ISO8601Parser.parse("2026-11-27T12:00:00Z")!
        let ev = UsageEvent(
            id: "e1",
            timestamp: now.addingTimeInterval(-600),
            source: .codex,
            model: "gpt-5.1-codex",
            category: .codingAgent,
            tokens: TokenBreakdown(freshInput: 100_000, regularOutput: 20_000)
        )
        let dailyAgg = UsageEvent(
            id: "e-daily",
            timestamp: now.addingTimeInterval(-3600),
            source: .anthropicAPI,
            model: "claude-sonnet-4",
            category: .general,
            tokens: TokenBreakdown(freshInput: 50_000, regularOutput: 10_000),
            requestCount: nil,
            isDailyAggregate: true
        )

        // Codex snapshot where primary (weekly) is 40% but secondary (5h) is 96% -> tightest active window must win!
        let codexSnap = LiveRateLimitSnapshot(
            source: .codex,
            profileID: ".codex",
            limitID: "codex",
            planLabel: "Codex · Pro",
            capturedAt: now.addingTimeInterval(-30),
            primaryUsedPercent: 40.0,
            primaryWindowMinutes: 10080,
            primaryResetsAt: now.addingTimeInterval(86400),
            secondaryUsedPercent: 96.0,
            secondaryWindowMinutes: 300,
            secondaryResetsAt: now.addingTimeInterval(3600),
            creditBalance: nil,
            currency: "Credits",
            supportsOverflowCredits: false
        )

        // OpenRouter at 99.8% of key limit ($0.02 remaining) MUST remain isCritical (NOT overflow credits!)
        let orSnap = LiveRateLimitSnapshot(
            source: .openRouter,
            accountID: "or-1",
            planLabel: "OpenRouter Key",
            capturedAt: now,
            primaryUsedPercent: 99.8,
            creditBalance: 0.02,
            creditLimit: 10.0,
            creditUsed: 9.98,
            currency: "USD",
            supportsOverflowCredits: false
        )

        let config = AppConfig(plans: [
            PlanConfig(id: "p-codex", name: "Codex Pro", tier: .pro, sources: [.codex], window: .weekly, tokenLimit: nil),
            // Model-filtered plan must NOT inherit Codex account-wide 96% rate_limit!
            PlanConfig(id: "p-filtered", name: "Codex Sol Only", tier: .custom, sources: [.codex], modelKeywords: ["sol"], window: .daily, tokenLimit: nil),
            // Multi-source plan must NOT inherit Codex account-wide 96% rate_limit!
            PlanConfig(id: "p-multi", name: "Multi", tier: .team, sources: [.codex, .antigravity], window: .daily, tokenLimit: nil)
        ])

        let snap5h = QuotaEngine.buildSnapshot(
            events: [ev, dailyAgg],
            liveSnapshots: [codexSnap, orSnap],
            config: config,
            timeRange: .fiveHours,
            diagnostics: [],
            now: now
        )

        // Daily aggregate bucket excluded from 5h rolling view
        #expect(snap5h.totalTokens.totalTokens == 120_000)

        let pCodex = try! #require(snap5h.planStatuses.first { $0.id == "p-codex" })
        #expect(pCodex.quotaMode == .liveSynced)
        #expect(abs((pCodex.usedPercent ?? 0) - 96.0) < 0.01)
        #expect(pCodex.isCritical == true)

        let pFiltered = try! #require(snap5h.planStatuses.first { $0.id == "p-filtered" })
        #expect(pFiltered.quotaMode == .usageOnly)
        #expect(pFiltered.usedPercent == nil)

        let pMulti = try! #require(snap5h.planStatuses.first { $0.id == "p-multi" })
        #expect(pMulti.quotaMode == .usageOnly)
        #expect(pMulti.usedPercent == nil)

        let pOR = try! #require(snap5h.planStatuses.first { $0.id == "live-api-or-1" })
        #expect(pOR.hasOverflowCredits == false)
        #expect(pOR.isCritical == true)
    }

    @Test("ConfigStore preserves legacy configs with missing fields/unknown enums and writes atomically with 0600")
    func testConfigForwardCompatibilityAndAtomic0600() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenPulseCfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let store = ConfigStore(baseDirectory: tmpDir)

        // Simulate older config.json missing preferNetTokensHeadline and containing an unknown future source
        let legacyJSON = """
        {
          "plans": [
            {"id":"custom-1","name":"My Custom Plan","tier":"pro","sources":["antigravity","future_provider"],"window":"daily","tokenLimit":12345678,"enabled":true}
          ],
          "apiAccounts": [
            {"id":"acc-1","name":"Keep My Key","provider":"openRouter","apiKey":"sk-test-secret","baseURL":"https://openrouter.ai","enabled":true}
          ],
          "enabledLocalSources": ["antigravity", "future_source_xyz"]
        }
        """
        try legacyJSON.write(to: store.configURL, atomically: true, encoding: .utf8)

        let loaded = store.load()
        #expect(loaded.plans.count == 1)
        #expect(loaded.plans[0].name == "My Custom Plan")
        #expect(loaded.plans[0].tokenLimit == 12_345_678)
        #expect(loaded.plans[0].sources == [.antigravity])
        #expect(loaded.apiAccounts.count == 1)
        #expect(loaded.apiAccounts[0].apiKey == "sk-test-secret")
        #expect(loaded.enabledLocalSources == [.antigravity])

        // Re-save and verify POSIX mode is strictly 0600
        try store.save(loaded)
        let attrs = try FileManager.default.attributesOfItem(atPath: store.configURL.path)
        let perm = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect((perm & 0o777) == 0o600)
    }

    @Test("UsageCollector never caches failed reads and prunes deleted files")
    func testCollectorFailedReadNotCachedAndPruning() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenPulseCache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let convLogDir = tmpDir.appendingPathComponent("brain/conv-1/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: convLogDir, withIntermediateDirectories: true)
        let logFile = convLogDir.appendingPathComponent("transcript.jsonl")
        let sampleLine = #"{"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:00:00Z","model":"gemini-2.5-pro-xhigh","input_tokens":5000,"cache_read_tokens":1000,"output_tokens":300}"# + "\n"
        try sampleLine.write(to: logFile, atomically: true, encoding: .utf8)

        let cacheURL = tmpDir.appendingPathComponent("cache.json")
        let collector = UsageCollector(cacheURL: cacheURL)
        let config = AppConfig(
            plans: [],
            enabledLocalSources: [.antigravity],
            customPaths: [ProviderSource.antigravity.rawValue: tmpDir.appendingPathComponent("brain").path]
        )

        // Make unreadable temporarily (chmod 000) -> scan must NOT cache empty result
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: logFile.path)
        let failedScan = await collector.collectAll(config: config)
        #expect(failedScan.events.isEmpty)

        // Restore readable permission (mtime/size unchanged) -> next scan MUST parse the file!
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: logFile.path)
        let recoveredScan = await collector.collectAll(config: config)
        #expect(recoveredScan.events.count == 1)

        // Subsequent scan hits cache
        let cachedScan = await collector.collectAll(config: config)
        #expect(cachedScan.diagnostics.first?.cacheHitFiles == 1)

        // Delete file -> pruned from cache & events empty
        try FileManager.default.removeItem(at: logFile)
        let prunedScan = await collector.collectAll(config: config)
        #expect(prunedScan.events.isEmpty)
    }

    @Test("APIUsageFetcher URL validation and brand inference for 17 providers")
    func testURLValidationAndBrandInference() {
        #expect(APIUsageFetcher.validateBaseURL("https://openrouter.ai") != nil)
        #expect(APIUsageFetcher.validateBaseURL("http://localhost:8080/proxy") != nil)
        #expect(APIUsageFetcher.validateBaseURL("http://127.0.0.1:3000") != nil)
        #expect(APIUsageFetcher.validateBaseURL("http://evil.example.com") == nil)
        #expect(APIUsageFetcher.validateBaseURL("ftp://openrouter.ai") == nil)

        #expect(ProviderSource.inferredBrand(forModel: "deepseek-v3-chat", fallback: .claudeCode) == .deepSeek)
        #expect(ProviderSource.inferredBrand(forModel: "gemini-2.5-pro-xhigh", fallback: .antigravity) == .antigravity)
        #expect(ProviderSource.inferredBrand(forModel: "gemini-2.5-pro", fallback: .geminiCLI) == .geminiCLI)
        #expect(ProviderSource.inferredBrand(forModel: "gpt-5.1-codex", fallback: .codex) == .codex)
        #expect(ProviderSource.inferredBrand(forModel: "gpt-4o", fallback: .openRouter) == .openAIAPI)
        #expect(ProviderSource.inferredBrand(forModel: "claude-sonnet-4", fallback: .claudeCode) == .claudeCode)
        #expect(ProviderSource.inferredBrand(forModel: "qwen3-coder", fallback: .openRouter) == .qwen)
        #expect(ProviderSource.inferredBrand(forModel: "kimi-k2", fallback: .openRouter) == .kimi)
        #expect(ProviderSource.inferredBrand(forModel: "doubao-pro-32k", fallback: .custom) == .doubao)
        #expect(ProviderSource.inferredBrand(forModel: "grok-3", fallback: .openRouter) == .grok)
        #expect(ProviderSource.inferredBrand(forModel: "glm-4.5", fallback: .openRouter) == .zhipu)
        #expect(ProviderSource.inferredBrand(forModel: "mistral-large", fallback: .openRouter) == .mistral)
        #expect(ProviderSource.inferredBrand(forModel: "llama-3.3-70b", fallback: .custom) == .ollama)
    }

    @Test("PricingCatalog does not misclassify Gemini models as mini/fastChat or Opus")
    func testGeminiPricingAndCategory() {
        let catNeon = PricingCatalog.classifyCategory(source: .antigravity, model: "gemini-2.5-pro-xhigh", tokens: .zero)
        #expect(catNeon == .reasoning)
        let catPro = PricingCatalog.classifyCategory(source: .antigravity, model: "gemini-2.5-pro", tokens: .zero)
        #expect(catPro == .codingAgent)
        let catMini = PricingCatalog.classifyCategory(source: .openAIAPI, model: "gpt-4o-mini", tokens: .zero)
        #expect(catMini == .fastChat)

        let neonPricing = PricingCatalog.pricing(for: "gemini-2.5-pro-xhigh")
        #expect(neonPricing.inputPerMillionUSD == 1.25)
        #expect(neonPricing.cacheReadPerMillionUSD == 0.125)
    }

    @Test("QuotaEngine computes real-time TPS, active-period average/peak TPS, and active session counts")
    func testTPSAndActiveSessions() {
        let now = ISO8601Parser.parse("2026-11-28T10:00:00Z")!
        let makeEv: (String, Double, ProviderSource, String?, Int, Int, Bool) -> UsageEvent = { id, offsetSec, src, sid, totalIn, outTok, daily in
            UsageEvent(
                id: id,
                timestamp: now.addingTimeInterval(offsetSec),
                source: src,
                model: "gpt-5",
                category: .codingAgent,
                tokens: TokenBreakdown(freshInput: totalIn, regularOutput: outTok, cacheRead: totalIn * 2),
                sessionID: sid,
                isDailyAggregate: daily
            )
        }

        let events = [
            // Within 5m (recent TPS) AND 15m (active session): 2 events in same AGY session, 1 in Codex session
            makeEv("e1", -30, .antigravity, "sess-ag-1", 1_000, 500, false),   // total 3500, net 1500, out 500
            makeEv("e2", -90, .antigravity, "sess-ag-1", 2_000, 1_000, false), // total 7000, net 3000, out 1000
            makeEv("e3", -120, .codex, "sess-cx-1", 3_000, 1_500, false),      // total 10500, net 4500, out 1500
            // Within 15m (active session), OUTSIDE 5m (not in recent TPS)
            makeEv("e4", -600, .antigravity, "sess-ag-2", 6_000, 0, false),    // total 18000, net 6000, out 0
            // Outside 15m (historical today, in rangedSessionCount, NOT active)
            makeEv("e5", -3600, .claudeCode, "sess-cc-old", 1_000, 200, false),
            // Daily aggregate bucket -> MUST be excluded from TPS & session counts
            makeEv("e6", -10, .openAIAPI, "daily-bucket", 99_999, 99_999, true)
        ]

        let cfg = ConfigStore.defaultConfig()
        let snap = QuotaEngine.buildSnapshot(
            events: events,
            liveSnapshots: [],
            config: cfg,
            timeRange: .today,
            diagnostics: [],
            now: now,
            calendar: Calendar(identifier: .gregorian)
        )

        let act = snap.activity
        #expect(act.activeSessionCount == 3) // sess-ag-1, sess-ag-2, sess-cx-1
        #expect(act.rangedSessionCount == 4) // + sess-cc-old (excludes daily-bucket)
        #expect(act.activeSessionsBySource.first?.source == .antigravity)
        #expect(act.activeSessionsBySource.first?.count == 2)

        // Recent 5m (300s): e1 + e2 + e3 => total 21,000 => 70.0/s; net 9,000 => 30.0/s; out 3,000 => 10.0/s
        #expect(abs(act.recentTotalTPS - 70.0) < 0.01)
        #expect(abs(act.recentNetTPS - 30.0) < 0.01)
        #expect(abs(act.recentOutputTPS - 10.0) < 0.01)

        // Peak minute is e4's minute (18,000 / 60 = 300/s); e2 (-90s) and e3 (-120s) share minute 09:58 (17,500) -> 4 distinct active minutes
        #expect(abs(act.peakMinuteTotalTPS - 300.0) < 0.01)
        #expect(act.activeMinutesInRange == 4)
        #expect(abs(act.activeRangeTotalTPS - (42_200.0 / 240.0)) < 0.01)

        // Formatter checks
        #expect(TokenFormatter.tps(0) == "0/s")
        #expect(TokenFormatter.tps(4.26) == "4.3/s")
        #expect(TokenFormatter.tps(428.4) == "428/s")
        #expect(TokenFormatter.tps(14_250) == "14.2K/s")
        #expect(TokenFormatter.tps(1_250_000) == "1.25M/s")
    }
}
