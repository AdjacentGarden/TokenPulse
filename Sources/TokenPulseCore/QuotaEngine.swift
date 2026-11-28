import Foundation

public enum QuotaEngine {
    public static func windowBounds(
        for window: QuotaWindow,
        relativeTo now: Date,
        calendar: Calendar = .current
    ) -> (start: Date?, resetsAt: Date?) {
        switch window {
        case .rolling5Hours:
            let start = now.addingTimeInterval(-5 * 3600)
            return (start, nil)
        case .daily:
            let start = calendar.startOfDay(for: now)
            let next = calendar.date(byAdding: .day, value: 1, to: start)
            return (start, next)
        case .weekly:
            var cal = calendar
            cal.firstWeekday = 2 // Monday
            let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
            let start = cal.date(from: comps) ?? cal.startOfDay(for: now)
            let next = cal.date(byAdding: .day, value: 7, to: start)
            return (start, next)
        case .monthly:
            let comps = calendar.dateComponents([.year, .month], from: now)
            let start = calendar.date(from: comps) ?? calendar.startOfDay(for: now)
            let next = calendar.date(byAdding: .month, value: 1, to: start)
            return (start, next)
        case .total:
            return (nil, nil)
        }
    }

    public static func buildSnapshot(
        events: [UsageEvent],
        liveSnapshots: [LiveRateLimitSnapshot],
        config: AppConfig,
        timeRange: TimeRangeFilter,
        diagnostics: [SourceDiagnostic],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DashboardSnapshot {
        let rangeStart = timeRange.startDate(relativeTo: now, calendar: calendar)
        let todayStart = calendar.startOfDay(for: now)
        let futureUpperBound = now.addingTimeInterval(300)

        let rangedEvents: [UsageEvent]
        if let start = rangeStart {
            rangedEvents = events.filter { ev in
                if timeRange == .fiveHours && ev.isDailyAggregate {
                    return false // Coarse 24h UTC buckets cannot be placed accurately inside a 5h rolling window
                }
                return ev.timestamp >= start && ev.timestamp <= futureUpperBound
            }
        } else {
            rangedEvents = events
        }

        let todayEvents = events.filter { $0.timestamp >= todayStart && $0.timestamp <= futureUpperBound }

        var totalTokens = TokenBreakdown.zero
        var totalCost = 0.0
        var totalReqs = 0
        var hasUnknownReqs = false
        for ev in rangedEvents {
            totalTokens += ev.tokens
            totalCost += ev.estimatedCostUSD
            if let r = ev.requestCount {
                totalReqs = saturatingAdd(totalReqs, r)
            } else {
                hasUnknownReqs = true
            }
        }

        var todayTokens = TokenBreakdown.zero
        var todayCost = 0.0
        var todayReqs = 0
        for ev in todayEvents {
            todayTokens += ev.tokens
            todayCost += ev.estimatedCostUSD
            todayReqs = saturatingAdd(todayReqs, ev.requestCount ?? 0)
        }

        // Compute Plan statuses
        var planStatuses: [PlanStatus] = []
        for plan in config.plans where plan.enabled {
            let status = computePlanStatus(
                plan: plan,
                allEvents: events,
                rangedEvents: rangedEvents,
                liveSnapshots: liveSnapshots,
                now: now,
                calendar: calendar
            )
            planStatuses.append(status)
        }

        // Append standalone live API balance snapshots
        let coveredAPISources = Set(config.plans.filter { $0.enabled && $0.sources.count == 1 && $0.modelKeywords.isEmpty }.flatMap(\.sources))
        for snap in liveSnapshots where !snap.source.isLocalLogSource {
            if !coveredAPISources.contains(snap.source) || snap.accountID != nil {
                let virtualPlanID = "live-api-\(snap.accountID ?? snap.source.rawValue)"
                if !planStatuses.contains(where: { $0.id == virtualPlanID }) {
                    let matchedEvents = rangedEvents.filter { $0.source == snap.source }
                    var used = TokenBreakdown.zero
                    var cost = 0.0
                    var reqs = 0
                    var unknownReqs = false
                    for ev in matchedEvents {
                        used += ev.tokens
                        cost += ev.estimatedCostUSD
                        if let r = ev.requestCount {
                            reqs = saturatingAdd(reqs, r)
                        } else {
                            unknownReqs = true
                        }
                    }
                    let usedPct: Double?
                    if let pct = snap.primaryUsedPercent {
                        usedPct = max(0, min(100, pct))
                    } else if let limit = snap.creditLimit, limit > 0, let usedAmt = snap.creditUsed {
                        usedPct = max(0, min(100, (usedAmt / limit) * 100.0))
                    } else {
                        usedPct = nil
                    }
                    let vPlan = PlanConfig(
                        id: virtualPlanID,
                        name: snap.planLabel,
                        tier: .apiPayAsYouGo,
                        sources: [snap.source],
                        window: .monthly,
                        tokenLimit: nil,
                        budgetUSD: snap.creditLimit,
                        accentHex: snap.source.defaultAccentHex
                    )
                    let matchedToday = todayEvents.filter { $0.source == snap.source }
                    var todayUsed = TokenBreakdown.zero
                    for ev in matchedToday { todayUsed += ev.tokens }
                    let vTopModels = summarizeModels(events: matchedEvents).prefix(3).map { $0 }
                    let vAllSourceEvents = events.filter { $0.source == snap.source }
                    let vActivity = computeActivityMetrics(allEvents: vAllSourceEvents, rangedEvents: matchedEvents, now: now)
                    planStatuses.append(
                        PlanStatus(
                            id: virtualPlanID,
                            plan: vPlan,
                            quotaMode: .liveSynced,
                            windowStart: rangeStart,
                            resetsAt: snap.primaryResetsAt,
                            isHardReset: true,
                            effectiveWindowLabel: snap.note ?? "API 实时同步",
                            shortCyclePrefix: "API",
                            usedTokens: used,
                            rangedTokens: used,
                            rangedRequestCount: reqs,
                            rangedHasUnknownRequestCount: unknownReqs,
                            rangedEstimatedCostUSD: snap.creditUsed ?? cost,
                            rangedTopModels: vTopModels,
                            todayTokens: todayUsed,
                            quotaConsumedTokens: used.nonCachedTokens,
                            remainingTokens: nil,
                            usedPercent: usedPct,
                            remainingPercent: usedPct.map { max(0, 100.0 - $0) },
                            requestCount: reqs,
                            hasUnknownRequestCount: unknownReqs,
                            estimatedCostUSD: snap.creditUsed ?? cost,
                            liveSnapshot: snap,
                            topModels: vTopModels,
                            activity: vActivity
                        )
                    )
                }
            }
        }

        // Detect potential overlap warnings (multiple Admin Keys for same org, or local Claude Code + Anthropic Admin)
        var overlapWarnings: [String] = []
        let enabledAccounts = config.apiAccounts.filter(\.enabled)
        let openAIAdminCount = enabledAccounts.filter { $0.provider == .openAIAdmin }.count
        let anthropicAdminCount = enabledAccounts.filter { $0.provider == .anthropicAdmin }.count
        if openAIAdminCount > 1 {
            overlapWarnings.append("检测到 \(openAIAdminCount) 个 OpenAI Admin 账号，若属于同一组织会导致组织报表重复累加。")
        }
        if anthropicAdminCount > 1 {
            overlapWarnings.append("检测到 \(anthropicAdminCount) 个 Anthropic Admin 账号，若属于同一组织会导致组织报表重复累加。")
        }
        if anthropicAdminCount > 0 && config.enabledLocalSources.contains(.claudeCode) {
            overlapWarnings.append("同时启用了本地 Claude Code 与 Anthropic Admin API：若 Claude Code 使用同一组织的 API Key，总计可能存在重叠。")
        }

        // Summaries
        let sourceSummaries = summarizeSources(events: rangedEvents, grandTotal: totalTokens.totalTokens)
        let modelSummaries = summarizeModels(events: rangedEvents)
        let categorySummaries = summarizeCategories(events: rangedEvents, grandTotal: totalTokens.totalTokens)

        // Time series
        let seriesByType = buildTimeSeriesByType(events: rangedEvents, timeRange: timeRange, now: now, calendar: calendar)
        let seriesByPlan = buildTimeSeriesByPlan(events: rangedEvents, plans: config.plans.filter(\.enabled), timeRange: timeRange, now: now, calendar: calendar)

        // Headline remaining %: ONLY consider plans that actually have a real/configured quota %
        let quotaPlans = planStatuses.filter { $0.remainingPercent != nil }
        let activeQuotaPlans = quotaPlans.filter { $0.isLiveSynced || $0.requestCount > 0 }
        let headlinePlan = (activeQuotaPlans.isEmpty ? quotaPlans : activeQuotaPlans)
            .min(by: { ($0.remainingPercent ?? 100) < ($1.remainingPercent ?? 100) })

        // Activity metrics: real-time TPS (5m rolling), active-period avg/peak TPS, and active/ranged sessions
        let activity = computeActivityMetrics(allEvents: events, rangedEvents: rangedEvents, now: now)

        return DashboardSnapshot(
            generatedAt: now,
            timeRange: timeRange,
            totalTokens: totalTokens,
            todayTokens: todayTokens,
            totalRequests: totalReqs,
            hasUnknownRequestCount: hasUnknownReqs,
            todayRequests: todayReqs,
            totalEstimatedCostUSD: totalCost,
            todayEstimatedCostUSD: todayCost,
            planStatuses: planStatuses,
            sourceSummaries: sourceSummaries,
            modelSummaries: modelSummaries,
            categorySummaries: categorySummaries,
            timeSeriesByType: seriesByType,
            timeSeriesByPlan: seriesByPlan,
            diagnostics: diagnostics,
            overlapWarnings: overlapWarnings,
            headlineRemainingPercent: headlinePlan?.remainingPercent,
            headlinePlanID: headlinePlan?.id,
            headlinePlanName: headlinePlan?.plan.name,
            activity: activity
        )
    }

    public static func computeActivityMetrics(
        allEvents: [UsageEvent],
        rangedEvents: [UsageEvent],
        now: Date = Date(),
        activeSessionWindowMinutes: Int = 15,
        recentTPSWindowSeconds: Int = 300
    ) -> ActivityMetrics {
        let futureUpper = now.addingTimeInterval(300)
        let activeSessionStart = now.addingTimeInterval(-Double(activeSessionWindowMinutes) * 60.0)
        let recentTPSStart = now.addingTimeInterval(-Double(recentTPSWindowSeconds))

        var activeSessionKeys: Set<String> = []
        var activeSessionsPerSource: [ProviderSource: Set<String>] = [:]
        var recentBreakdown = TokenBreakdown.zero

        for ev in allEvents {
            guard !ev.isDailyAggregate else { continue }
            guard ev.timestamp <= futureUpper else { continue }

            if ev.timestamp >= recentTPSStart {
                recentBreakdown += ev.tokens
            }
            if ev.timestamp >= activeSessionStart {
                if let rawSID = ev.sessionID?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSID.isEmpty {
                    let key = "\(ev.source.rawValue)::\(rawSID)"
                    activeSessionKeys.insert(key)
                    activeSessionsPerSource[ev.source, default: []].insert(rawSID)
                }
            }
        }

        var rangedSessionKeys: Set<String> = []
        var minuteBuckets: [Int64: (total: Int, net: Int, output: Int)] = [:]
        var rangedPerCallBreakdown = TokenBreakdown.zero

        for ev in rangedEvents {
            guard !ev.isDailyAggregate else { continue }
            rangedPerCallBreakdown += ev.tokens
            if let rawSID = ev.sessionID?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSID.isEmpty {
                rangedSessionKeys.insert("\(ev.source.rawValue)::\(rawSID)")
            }
            let minKey = Int64(floor(ev.timestamp.timeIntervalSince1970 / 60.0))
            var b = minuteBuckets[minKey] ?? (0, 0, 0)
            b.total = saturatingAdd(b.total, ev.tokens.totalTokens)
            b.net = saturatingAdd(b.net, ev.tokens.nonCachedTokens)
            b.output = saturatingAdd(b.output, ev.tokens.totalOutput)
            minuteBuckets[minKey] = b
        }

        let activeMinutes = minuteBuckets.count
        let activeSeconds = Double(activeMinutes) * 60.0
        var peakTotal = 0
        var peakNet = 0
        var peakOutput = 0
        for b in minuteBuckets.values {
            if b.total > peakTotal { peakTotal = b.total }
            if b.net > peakNet { peakNet = b.net }
            if b.output > peakOutput { peakOutput = b.output }
        }

        let recentWindow = Double(max(1, recentTPSWindowSeconds))
        let bySource = activeSessionsPerSource
            .map { ActiveSourceSessions(source: $0.key, count: $0.value.count) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.source.displayName < $1.source.displayName
            }

        return ActivityMetrics(
            activeSessionWindowMinutes: activeSessionWindowMinutes,
            recentTPSWindowSeconds: recentTPSWindowSeconds,
            activeSessionCount: activeSessionKeys.count,
            rangedSessionCount: rangedSessionKeys.count,
            activeSessionsBySource: bySource,
            activeMinutesInRange: activeMinutes,
            recentTotalTPS: Double(recentBreakdown.totalTokens) / recentWindow,
            recentNetTPS: Double(recentBreakdown.nonCachedTokens) / recentWindow,
            recentOutputTPS: Double(recentBreakdown.totalOutput) / recentWindow,
            activeRangeTotalTPS: activeSeconds > 0 ? Double(rangedPerCallBreakdown.totalTokens) / activeSeconds : 0,
            activeRangeNetTPS: activeSeconds > 0 ? Double(rangedPerCallBreakdown.nonCachedTokens) / activeSeconds : 0,
            activeRangeOutputTPS: activeSeconds > 0 ? Double(rangedPerCallBreakdown.totalOutput) / activeSeconds : 0,
            peakMinuteTotalTPS: Double(peakTotal) / 60.0,
            peakMinuteNetTPS: Double(peakNet) / 60.0,
            peakMinuteOutputTPS: Double(peakOutput) / 60.0
        )
    }

    public static func computePlanStatus(
        plan: PlanConfig,
        allEvents: [UsageEvent],
        rangedEvents: [UsageEvent]? = nil,
        liveSnapshots: [LiveRateLimitSnapshot],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> PlanStatus {
        // ONLY inherit a single-account live rate_limit snapshot if the plan targets exactly ONE source and has NO model keyword filter
        let canInheritLiveSnapshot = (plan.sources.count == 1 && plan.modelKeywords.isEmpty)
        let matchedSnapshot: LiveRateLimitSnapshot? = {
            guard canInheritLiveSnapshot, let singleSource = plan.sources.first else { return nil }
            let candidates = liveSnapshots.filter { $0.source == singleSource }
            guard !candidates.isEmpty else { return nil }
            // Prefer default profile (.codex) over auxiliary profiles (.codex-*) so multi-profile Codex accounts don't clobber primary rate_limits
            let defaultProfileCandidates = candidates.filter { $0.profileID == nil || $0.profileID == ".codex" || $0.profileID == ".trae" }
            let pool = defaultProfileCandidates.isEmpty ? candidates : defaultProfileCandidates
            return pool.sorted(by: { $0.capturedAt > $1.capturedAt }).first
        }()

        // Evaluate BOTH active primary and active secondary rate-limit windows; pick the tightest active window!
        var activeLivePct: Double? = nil
        var activeLiveWindowMin: Int? = nil
        var activeLiveResetsAt: Date? = nil
        var effectiveWindowLabel = plan.window.displayName

        if let snap = matchedSnapshot {
            let primaryActive = (snap.primaryResetsAt.map { $0 > now } ?? true)
            let secondaryActive = (snap.secondaryResetsAt.map { $0 > now } ?? true)

            if primaryActive, let pPct = snap.primaryUsedPercent {
                activeLivePct = pPct
                activeLiveWindowMin = snap.primaryWindowMinutes
                activeLiveResetsAt = snap.primaryResetsAt
            }
            if secondaryActive, let sPct = snap.secondaryUsedPercent {
                if activeLivePct == nil || sPct > activeLivePct! {
                    activeLivePct = sPct
                    activeLiveWindowMin = snap.secondaryWindowMinutes
                    activeLiveResetsAt = snap.secondaryResetsAt
                }
            }
            if let wm = activeLiveWindowMin, wm > 0 {
                if wm >= 10080 && wm % 10080 == 0 {
                    effectiveWindowLabel = "\(wm / 10080)周限流窗"
                } else if wm >= 1440 && wm % 1440 == 0 {
                    effectiveWindowLabel = "\(wm / 1440)天限流窗"
                } else if wm >= 60 {
                    effectiveWindowLabel = "\(wm / 60)小时限流窗"
                } else {
                    effectiveWindowLabel = "\(wm)分钟限流窗"
                }
            }
        }

        // Align window bounds to official live window [resetsAt - windowMinutes, resetsAt] when active!
        var bounds = windowBounds(for: plan.window, relativeTo: now, calendar: calendar)
        var isHardReset = (plan.window != .rolling5Hours && plan.window != .total)
        if let r = activeLiveResetsAt, let winMin = activeLiveWindowMin, winMin > 0 {
            bounds = (start: r.addingTimeInterval(-Double(winMin) * 60.0), resetsAt: r)
            isHardReset = true
        }

        let futureUpperBound = now.addingTimeInterval(300)
        let matched = allEvents.filter { ev in
            guard plan.matches(event: ev) else { return false }
            if plan.window == .rolling5Hours && !isHardReset && ev.isDailyAggregate {
                return false
            }
            if let start = bounds.start {
                return ev.timestamp >= start && ev.timestamp <= futureUpperBound
            }
            return true
        }

        var used = TokenBreakdown.zero
        var todayUsed = TokenBreakdown.zero
        let todayStart = calendar.startOfDay(for: now)
        for ev in allEvents where plan.matches(event: ev) && ev.timestamp >= todayStart && ev.timestamp <= futureUpperBound {
            todayUsed += ev.tokens
        }
        var cost = 0.0
        var reqs = 0
        var unknownReqs = false
        var earliestInWindow: Date?
        for ev in matched {
            used += ev.tokens
            cost += ev.estimatedCostUSD
            if let r = ev.requestCount {
                reqs = saturatingAdd(reqs, r)
            } else {
                unknownReqs = true
            }
            if let existing = earliestInWindow {
                if ev.timestamp < existing { earliestInWindow = ev.timestamp }
            } else {
                earliestInWindow = ev.timestamp
            }
        }

        let shortCyclePrefix: String = {
            if let wm = activeLiveWindowMin, wm > 0 {
                if wm >= 10080 { return "本周" }
                if wm >= 1440 { return "\(wm / 1440)天" }
                if wm >= 60 { return "\(wm / 60)h" }
                return "\(wm)m"
            }
            switch plan.window {
            case .rolling5Hours: return "5h"
            case .daily: return "今日"
            case .weekly: return "本周"
            case .monthly: return "本月"
            case .total: return "累计"
            }
        }()

        var resetsAt = bounds.resetsAt
        if plan.window == .rolling5Hours && !isHardReset, let earliest = earliestInWindow {
            resetsAt = earliest.addingTimeInterval(5 * 3600)
        }

        let weightedConsumed = used.weightedTotal(cacheReadWeight: plan.cacheReadWeight)
        var quotaMode: PlanQuotaMode = .usageOnly
        var usedPercent: Double? = nil
        var remainingPercent: Double? = nil
        var remainingTokens: Int? = nil

        if let pct = activeLivePct {
            quotaMode = .liveSynced
            usedPercent = max(0, min(100.0, pct))
            remainingPercent = max(0, 100.0 - usedPercent!)
            if let r = activeLiveResetsAt {
                resetsAt = r
                isHardReset = true
            }
        } else if let snap = matchedSnapshot, let limit = snap.creditLimit, limit > 0, let usedCredit = snap.creditUsed {
            quotaMode = .liveSynced
            usedPercent = max(0, min(100.0, (usedCredit / limit) * 100.0))
            remainingPercent = max(0, 100.0 - usedPercent!)
        } else if let limit = plan.tokenLimit, limit > 0 {
            quotaMode = .customBudget
            let pct = min(100.0, (Double(weightedConsumed) / Double(limit)) * 100.0)
            usedPercent = pct
            remainingPercent = max(0, 100.0 - pct)
            remainingTokens = max(0, limit - weightedConsumed)
        } else if let snap = matchedSnapshot, snap.creditBalance != nil {
            quotaMode = .liveSynced
        }

        let topModels = Array(summarizeModels(events: matched).prefix(3))

        // Metrics following the user-selected top-right TimeRangeFilter
        let matchedRanged = (rangedEvents ?? matched).filter { plan.matches(event: $0) }
        var rangedUsed = TokenBreakdown.zero
        var rangedCost = 0.0
        var rangedReqs = 0
        var rangedUnknownReqs = false
        for ev in matchedRanged {
            rangedUsed += ev.tokens
            rangedCost += ev.estimatedCostUSD
            if let r = ev.requestCount {
                rangedReqs = saturatingAdd(rangedReqs, r)
            } else {
                rangedUnknownReqs = true
            }
        }
        let rangedTopModels = Array(summarizeModels(events: matchedRanged).prefix(3))
        let planAllMatched = allEvents.filter { plan.matches(event: $0) }
        let planActivity = computeActivityMetrics(allEvents: planAllMatched, rangedEvents: matchedRanged, now: now)

        return PlanStatus(
            id: plan.id,
            plan: plan,
            quotaMode: quotaMode,
            windowStart: bounds.start,
            resetsAt: resetsAt,
            isHardReset: isHardReset,
            effectiveWindowLabel: effectiveWindowLabel,
            shortCyclePrefix: shortCyclePrefix,
            usedTokens: used,
            rangedTokens: rangedUsed,
            rangedRequestCount: rangedReqs,
            rangedHasUnknownRequestCount: rangedUnknownReqs,
            rangedEstimatedCostUSD: rangedCost,
            rangedTopModels: rangedTopModels,
            todayTokens: todayUsed,
            quotaConsumedTokens: weightedConsumed,
            remainingTokens: remainingTokens,
            usedPercent: usedPercent,
            remainingPercent: remainingPercent,
            requestCount: reqs,
            hasUnknownRequestCount: unknownReqs,
            estimatedCostUSD: cost,
            liveSnapshot: matchedSnapshot,
            topModels: topModels,
            activity: planActivity
        )
    }

    public static func summarizeSources(events: [UsageEvent], grandTotal: Int) -> [SourceUsageSummary] {
        var map: [ProviderSource: (TokenBreakdown, Int, Bool, Double)] = [:]
        for ev in events {
            var entry = map[ev.source] ?? (.zero, 0, false, 0)
            entry.0 += ev.tokens
            if let r = ev.requestCount {
                entry.1 = saturatingAdd(entry.1, r)
            } else {
                entry.2 = true
            }
            entry.3 += ev.estimatedCostUSD
            map[ev.source] = entry
        }
        return map.map { source, val in
            SourceUsageSummary(
                source: source,
                tokens: val.0,
                requests: val.1,
                hasUnknownRequestCount: val.2,
                estimatedCostUSD: val.3,
                share: grandTotal > 0 ? Double(val.0.totalTokens) / Double(grandTotal) : 0
            )
        }
        .sorted { $0.tokens.totalTokens > $1.tokens.totalTokens }
    }

    public static func summarizeModels(events: [UsageEvent]) -> [ModelUsageSummary] {
        struct Key: Hashable {
            let source: ProviderSource
            let model: String
        }
        var map: [Key: (UsageCategory, TokenBreakdown, Int, Bool, Double)] = [:]
        for ev in events {
            let key = Key(source: ev.source, model: ev.model)
            var entry = map[key] ?? (ev.category, .zero, 0, false, 0)
            entry.1 += ev.tokens
            if let r = ev.requestCount {
                entry.2 = saturatingAdd(entry.2, r)
            } else {
                entry.3 = true
            }
            entry.4 += ev.estimatedCostUSD
            map[key] = entry
        }
        return map.map { key, val in
            ModelUsageSummary(
                source: key.source,
                model: key.model,
                category: val.0,
                tokens: val.1,
                requests: val.2,
                hasUnknownRequestCount: val.3,
                estimatedCostUSD: val.4
            )
        }
        .sorted { $0.tokens.totalTokens > $1.tokens.totalTokens }
    }

    public static func summarizeCategories(events: [UsageEvent], grandTotal: Int) -> [CategoryUsageSummary] {
        var map: [UsageCategory: (TokenBreakdown, Int, Double)] = [:]
        for ev in events {
            var entry = map[ev.category] ?? (.zero, 0, 0)
            entry.0 += ev.tokens
            entry.1 = saturatingAdd(entry.1, ev.requestCount ?? 0)
            entry.2 += ev.estimatedCostUSD
            map[ev.category] = entry
        }
        return map.map { cat, val in
            CategoryUsageSummary(
                category: cat,
                tokens: val.0,
                requests: val.1,
                estimatedCostUSD: val.2,
                share: grandTotal > 0 ? Double(val.0.totalTokens) / Double(grandTotal) : 0
            )
        }
        .sorted { $0.tokens.totalTokens > $1.tokens.totalTokens }
    }

    // MARK: - DST-Safe & Full-Coverage Time Series Buckets

    private static func makeBuckets(
        timeRange: TimeRangeFilter,
        events: [UsageEvent],
        now: Date,
        calendar: Calendar
    ) -> [(start: Date, end: Date, label: String)] {
        let hourFmt = DateFormatter()
        hourFmt.calendar = calendar
        hourFmt.timeZone = calendar.timeZone
        hourFmt.dateFormat = "HH:00"

        let dayFmt = DateFormatter()
        dayFmt.calendar = calendar
        dayFmt.timeZone = calendar.timeZone
        dayFmt.dateFormat = "MM/dd"

        var rawBuckets: [(Date, Date, String)] = []

        switch timeRange {
        case .fiveHours:
            let currentHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
            for offset in (0..<6).reversed() {
                let start = currentHour.addingTimeInterval(-Double(offset) * 3600)
                let end = start.addingTimeInterval(3600)
                rawBuckets.append((start, end, hourFmt.string(from: start)))
            }
        case .today:
            let dayStart = calendar.startOfDay(for: now)
            let hoursElapsed = max(1, Int(ceil(now.timeIntervalSince(dayStart) / 3600.0)))
            let stepHours = hoursElapsed > 12 ? 2 : 1
            var cursor = dayStart
            let ceiling = now.addingTimeInterval(300)
            while cursor < ceiling {
                let next = cursor.addingTimeInterval(Double(stepHours) * 3600)
                rawBuckets.append((cursor, next, hourFmt.string(from: cursor)))
                cursor = next
                if rawBuckets.count >= 24 { break }
            }
        case .sevenDays:
            let todayStart = calendar.startOfDay(for: now)
            for offset in (0..<7).reversed() {
                if let start = calendar.date(byAdding: .day, value: -offset, to: todayStart),
                   let end = calendar.date(byAdding: .day, value: 1, to: start) {
                    rawBuckets.append((start, end, dayFmt.string(from: start)))
                }
            }
        case .thirtyDays:
            let todayStart = calendar.startOfDay(for: now)
            guard let windowStart = calendar.date(byAdding: .day, value: -29, to: todayStart),
                  let windowEnd = calendar.date(byAdding: .day, value: 1, to: todayStart) else { break }
            // 10 contiguous 3-day buckets spanning exactly [todayStart-29d, todayStart+1d)
            var cursor = windowStart
            for _ in 0..<10 {
                let next = calendar.date(byAdding: .day, value: 3, to: cursor) ?? windowEnd
                let clampedEnd = min(next, windowEnd)
                rawBuckets.append((cursor, clampedEnd, dayFmt.string(from: cursor)))
                cursor = clampedEnd
                if cursor >= windowEnd { break }
            }
        case .all:
            let todayStart = calendar.startOfDay(for: now)
            guard let windowEnd = calendar.date(byAdding: .day, value: 1, to: todayStart) else { break }
            let earliest = events.map(\.timestamp).min().map { calendar.startOfDay(for: $0) }
                ?? (calendar.date(byAdding: .day, value: -13, to: todayStart) ?? todayStart)
            let totalDays = max(1, (calendar.dateComponents([.day], from: earliest, to: windowEnd).day ?? 14))
            let bucketCount = min(12, totalDays)
            let spanSeconds = windowEnd.timeIntervalSince(earliest) / Double(bucketCount)
            let yearFmt = DateFormatter()
            yearFmt.calendar = calendar
            yearFmt.timeZone = calendar.timeZone
            yearFmt.dateFormat = totalDays > 300 ? "yy/MM/dd" : "MM/dd"
            for i in 0..<bucketCount {
                let start = earliest.addingTimeInterval(Double(i) * spanSeconds)
                let end = (i == bucketCount - 1) ? windowEnd : earliest.addingTimeInterval(Double(i + 1) * spanSeconds)
                rawBuckets.append((start, end, yearFmt.string(from: start)))
            }
        }

        // Disambiguate duplicate labels (e.g. DST fall-back repeated 01:00)
        var seenLabels: [String: Int] = [:]
        return rawBuckets.map { b in
            let count = seenLabels[b.2, default: 0]
            seenLabels[b.2] = count + 1
            let uniqueLabel = count == 0 ? b.2 : "\(b.2)*"
            return (b.0, b.1, uniqueLabel)
        }
    }

    private static func buildTimeSeriesByType(
        events: [UsageEvent],
        timeRange: TimeRangeFilter,
        now: Date,
        calendar: Calendar
    ) -> [TimeBucketPoint] {
        let buckets = makeBuckets(timeRange: timeRange, events: events, now: now, calendar: calendar)
        var points: [TimeBucketPoint] = []
        for bucket in buckets {
            var agg = TokenBreakdown.zero
            for ev in events where ev.timestamp >= bucket.start && ev.timestamp < bucket.end {
                agg += ev.tokens
            }
            for kind in TokenTypeKind.allCases {
                points.append(
                    TimeBucketPoint(
                        bucketStart: bucket.start,
                        label: bucket.label,
                        seriesKey: kind.rawValue,
                        seriesLabel: kind.shortLabel,
                        accentHex: kind.accentHex,
                        tokens: agg.count(for: kind)
                    )
                )
            }
        }
        return points
    }

    private static func buildTimeSeriesByPlan(
        events: [UsageEvent],
        plans: [PlanConfig],
        timeRange: TimeRangeFilter,
        now: Date,
        calendar: Calendar
    ) -> [TimeBucketPoint] {
        let buckets = makeBuckets(timeRange: timeRange, events: events, now: now, calendar: calendar)
        // Disambiguate duplicate plan names in chart legends/series
        var nameCounts: [String: Int] = [:]
        var uniqueLabels: [String: String] = [:]
        for p in plans {
            let c = nameCounts[p.name, default: 0] + 1
            nameCounts[p.name] = c
            uniqueLabels[p.id] = c == 1 ? p.name : "\(p.name) #\(c)"
        }

        var points: [TimeBucketPoint] = []
        for bucket in buckets {
            let bucketEvents = events.filter { $0.timestamp >= bucket.start && $0.timestamp < bucket.end }
            for plan in plans {
                let sum = bucketEvents
                    .filter { plan.matches(event: $0) }
                    .reduce(0) { saturatingAdd($0, $1.tokens.totalTokens) }
                points.append(
                    TimeBucketPoint(
                        bucketStart: bucket.start,
                        label: bucket.label,
                        seriesKey: plan.id,
                        seriesLabel: uniqueLabels[plan.id] ?? plan.name,
                        accentHex: plan.accentHex,
                        tokens: sum
                    )
                )
            }
        }
        return points
    }
}
