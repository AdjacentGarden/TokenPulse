import Foundation
import TokenPulseCore

@main
struct TokenPulseCLI {
    static func main() async {
        let args = CommandLine.arguments
        if args.contains("--help") || args.contains("-h") {
            printUsage()
            return
        }

        let rangeArg = valueAfter("--range", in: args) ?? "today"
        let timeRange: TimeRangeFilter = {
            switch rangeArg.lowercased() {
            case "5h", "5hours": return .fiveHours
            case "today", "1d": return .today
            case "7d", "week": return .sevenDays
            case "30d", "month": return .thirtyDays
            case "all": return .all
            default: return .today
            }
        }()

        let store = ConfigStore()
        let config = store.load()
        let collector = UsageCollector(cacheURL: store.cacheURL)

        let t0 = Date()
        let output = await collector.collectAll(config: config)
        let elapsedMs = Int(Date().timeIntervalSince(t0) * 1000)

        let snap = QuotaEngine.buildSnapshot(
            events: output.events,
            liveSnapshots: output.liveSnapshots,
            config: config,
            timeRange: timeRange,
            diagnostics: output.diagnostics
        )

        print("TokenPulse · \(timeRange.displayName)统计 (扫描耗时 \(elapsedMs)ms)")
        print("============================================================")
        let reqLabel = snap.hasUnknownRequestCount ? "\(snap.totalRequests)+ 次调用" : "\(snap.totalRequests) 次调用"
        print("总消耗(含缓存读): \(TokenFormatter.compact(snap.totalTokens.totalTokens)) tokens | 净消耗(不含缓存读): \(TokenFormatter.compact(snap.totalTokens.nonCachedTokens)) tokens | \(reqLabel) | API 等效约 \(TokenFormatter.currency(snap.totalEstimatedCostUSD, showCNY: config.showCNY, rateCNY: config.currencyRateCNY))")
        print("  输入: \(TokenFormatter.compact(snap.totalTokens.freshInput)) | 输出: \(TokenFormatter.compact(snap.totalTokens.regularOutput)) | 缓存读: \(TokenFormatter.compact(snap.totalTokens.cacheRead)) | 缓存写: \(TokenFormatter.compact(snap.totalTokens.cacheWrite)) | 思考: \(TokenFormatter.compact(snap.totalTokens.thinking)) | 缓存命中率: \(TokenFormatter.percent(snap.totalTokens.cacheHitRate * 100))")
        let act = snap.activity
        let srcSessionBreakdown = act.activeSessionsBySource.isEmpty
            ? ""
            : " [" + act.activeSessionsBySource.map { "\($0.source.shortName) \($0.count)" }.joined(separator: " · ") + "]"
        print("  活跃会话(近\(act.activeSessionWindowMinutes)m): \(act.activeSessionCount)\(srcSessionBreakdown) (\(timeRange.displayName)共 \(act.rangedSessionCount) 会话) | 实时 TPS(近5m): \(TokenFormatter.tps(act.recentTotalTPS)) (输出 \(TokenFormatter.tps(act.recentOutputTPS))) | 活跃均速: \(TokenFormatter.tps(act.activeRangeTotalTPS)) (峰值 \(TokenFormatter.tps(act.peakMinuteTotalTPS)))")

        if !snap.overlapWarnings.isEmpty {
            print("\n[口径提示]")
            for w in snap.overlapWarnings {
                print("  ! \(w)")
            }
        }

        print("\n[按 Plan 套餐与余量（跟随 \(timeRange.displayName)）]")
        for ps in snap.planStatuses {
            var line: String
            let rangeSummary = "\(timeRange.displayName) \(TokenFormatter.compact(ps.rangedTokens.totalTokens)) (净耗 \(TokenFormatter.compact(ps.rangedTokens.nonCachedTokens)))"
            switch ps.quotaMode {
            case .liveSynced:
                let remStr = ps.remainingPercent.map { String(format: "%.1f%%", $0) } ?? "N/A"
                let tag = ps.hasOverflowCredits ? "实时同步·积分接管中" : "实时同步"
                line = "  - \(ps.plan.name) [\(tag)] \(rangeSummary) | 配额余量 \(remStr)"
            case .customBudget:
                let remStr = ps.remainingPercent.map { String(format: "%.1f%%", $0) } ?? "N/A"
                let limStr = ps.plan.tokenLimit.map { TokenFormatter.compact($0) } ?? "-"
                line = "  - \(ps.plan.name) [自设预算] \(rangeSummary) | \(ps.shortCyclePrefix)预算 \(TokenFormatter.compact(ps.quotaConsumedTokens))/\(limStr) (余量 \(remStr))"
            case .usageOnly:
                line = "  - \(ps.plan.name) [纯统计] \(rangeSummary)"
            }
            if let bal = ps.liveSnapshot?.creditBalance, let cur = ps.liveSnapshot?.currency {
                line += " | 余额 \(TokenFormatter.currencyRaw(bal, currency: cur))"
            }
            if ps.quotaMode != .usageOnly, let resetsAt = ps.resetsAt {
                line += " | \(TokenFormatter.countdown(until: resetsAt, isHardReset: ps.isHardReset))"
            }
            if ps.activity.activeSessionCount > 0 || ps.activity.rangedSessionCount > 0 {
                line += " | 活跃会话 \(ps.activity.activeSessionCount)/\(ps.activity.rangedSessionCount) · 实时 \(TokenFormatter.tps(ps.activity.recentTotalTPS))"
            }
            print(line)
        }

        print("\n[按来源工具]")
        for src in snap.sourceSummaries {
            print("  - \(src.source.displayName): \(TokenFormatter.compact(src.tokens.totalTokens)) (\(TokenFormatter.percent(src.share * 100)), \(src.requests) 次)")
        }

        print("\n[Top 模型]")
        for m in snap.modelSummaries.prefix(6) {
            let brand = ProviderSource.inferredBrand(forModel: m.model, fallback: m.source)
            print("  - \(m.model) [\(brand.shortName) / \(m.source.shortName) / \(m.category.displayName)]: \(TokenFormatter.compact(m.tokens.totalTokens)) (\(m.requests) 次)")
        }

        print("\n[数据源诊断]")
        for d in snap.diagnostics {
            print("  - \(d.title): \(d.statusMessage)")
        }
    }

    private static func printUsage() {
        print("""
        TokenPulse CLI — 多平台 AI Token 与 Plan 配额统计
        用法:
          tokenpulse-cli [--range 5h|today|7d|30d|all]
          tokenpulse-cli --help
        """)
    }

    private static func valueAfter(_ flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }
}
