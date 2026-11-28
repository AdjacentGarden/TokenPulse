import SwiftUI
import TokenPulseCore

struct PlansTabView: View {
    @Bindable var vm: TokenPulseViewModel
    @State private var expandedPlanIDs: Set<String> = []
    @State private var editingPlan: PlanConfig? = nil
    @State private var isAddingNewPlan: Bool = false

    var body: some View {
        VStack(spacing: 10) {
            if vm.snapshot.planStatuses.isEmpty {
                emptyState
            } else {
                ForEach(vm.snapshot.planStatuses) { status in
                    PlanQuotaCard(
                        status: status,
                        timeRange: vm.timeRange,
                        preferNetHeadline: vm.config.preferNetTokensHeadline,
                        showCNY: vm.config.showCNY,
                        rateCNY: vm.config.currencyRateCNY,
                        isExpanded: expandedPlanIDs.contains(status.id),
                        onToggleExpand: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if expandedPlanIDs.contains(status.id) {
                                    expandedPlanIDs.remove(status.id)
                                } else {
                                    expandedPlanIDs.insert(status.id)
                                }
                            }
                        },
                        onEdit: {
                            if vm.config.plans.contains(where: { $0.id == status.plan.id }) {
                                editingPlan = status.plan
                            }
                        },
                        isEditable: vm.config.plans.contains(where: { $0.id == status.plan.id })
                    )
                }
            }

            // Quick add actions
            HStack(spacing: 8) {
                Button {
                    isAddingNewPlan = true
                } label: {
                    Label("新建自定义 Plan", systemImage: "plus.circle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Menu {
                    ForEach(ConfigStore.presets) { preset in
                        Button {
                            vm.addPresetPlan(preset)
                        } label: {
                            Text("\(preset.title)  (\(preset.subtitle))")
                        }
                    }
                } label: {
                    Label("预设模板", systemImage: "sparkles.rectangle.stack")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.vertical, 7)
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
            }
            .padding(.top, 2)
        }
        .sheet(item: $editingPlan) { plan in
            PlanEditorSheet(
                initialPlan: plan,
                isNew: false,
                onSave: { updated in vm.upsertPlan(updated) },
                onDelete: { vm.deletePlan(id: plan.id) }
            )
        }
        .sheet(isPresented: $isAddingNewPlan) {
            PlanEditorSheet(
                initialPlan: PlanConfig(
                    name: "新建套餐池",
                    tier: .pro,
                    sources: [.antigravity],
                    window: .rolling5Hours,
                    tokenLimit: 20_000_000,
                    cacheReadWeight: 0.1
                ),
                isNew: true,
                onSave: { created in vm.upsertPlan(created) },
                onDelete: nil
            )
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "gauge.with.dots.needle.0percent")
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
            Text("尚未启用任何 Plan 配额池")
                .font(.system(size: 13, weight: .semibold))
            Text("点击下方按钮添加一个套餐或从预设模板快速创建。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .cardSurface()
    }
}

private struct PlanQuotaCard: View {
    let status: PlanStatus
    let timeRange: TimeRangeFilter
    let preferNetHeadline: Bool
    let showCNY: Bool
    let rateCNY: Double
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onEdit: () -> Void
    let isEditable: Bool

    private var accentColor: Color {
        Color(hex: status.plan.accentHex)
    }

    private var displayMainTokens: Int {
        preferNetHeadline ? status.rangedTokens.nonCachedTokens : status.rangedTokens.totalTokens
    }

    private var barColor: Color {
        if status.hasOverflowCredits { return .blue }
        if status.isCritical { return .red }
        if status.isWarning { return .orange }
        return accentColor
    }

    private var quotaStatusColor: Color {
        if status.hasOverflowCredits { return .blue }
        if status.isCritical { return .red }
        if status.isWarning { return .orange }
        return .green
    }

    private var rangedRequestsLabel: String {
        if status.rangedHasUnknownRequestCount && status.rangedRequestCount == 0 {
            return "含日桶汇总"
        }
        return "\(status.rangedRequestCount) 次调用"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top header row
            HStack(spacing: 10) {
                if let rem = status.remainingPercent, let used = status.usedPercent {
                    // Unified usage center (follows top-right time range) + outer live/budget quota ring
                    QuotaRingView(
                        remainingPercent: rem,
                        usedPercent: status.hasOverflowCredits ? 50 : used,
                        warningThreshold: status.plan.warningThreshold,
                        hasOverflowCredits: status.hasOverflowCredits,
                        primaryText: TokenFormatter.compact(displayMainTokens),
                        secondaryText: timeRange.displayName,
                        size: 48
                    )
                    .help("\(timeRange.displayName)用量 \(TokenFormatter.compact(displayMainTokens)) · 配额余量 \(TokenFormatter.percent(rem))")
                } else {
                    // Follows the top-right time range (5小时 / 今日 / 7天 / 30天 / 全部)
                    ZStack {
                        Circle()
                            .fill(accentColor.opacity(0.14))
                        VStack(spacing: -1) {
                            Text(TokenFormatter.compact(displayMainTokens))
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Text(timeRange.displayName)
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)
                    }
                    .frame(width: 48, height: 48)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        ProviderIconView(source: status.plan.sources.first ?? .custom, size: 18)
                        Text(status.plan.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        StatusPill(text: status.plan.tier.displayName, color: accentColor)
                        if status.hasOverflowCredits {
                            StatusPill(text: "积分接管中", color: .blue, icon: "creditcard.fill")
                        } else {
                            switch status.quotaMode {
                            case .liveSynced:
                                if let rem = status.remainingPercent {
                                    StatusPill(
                                        text: "余量 \(Int(rem.rounded()))%",
                                        color: quotaStatusColor,
                                        icon: "dot.radiowaves.left.and.right"
                                    )
                                } else {
                                    StatusPill(text: "实时同步", color: .green, icon: "dot.radiowaves.left.and.right")
                                }
                            case .customBudget:
                                if let rem = status.remainingPercent {
                                    StatusPill(
                                        text: "余量 \(Int(rem.rounded()))%",
                                        color: quotaStatusColor,
                                        icon: "slider.horizontal.3"
                                    )
                                } else {
                                    StatusPill(text: "自设预算", color: .orange, icon: "slider.horizontal.3")
                                }
                            case .usageOnly:
                                StatusPill(text: "纯统计", color: .secondary, icon: "chart.bar")
                            }
                        }
                    }

                    // Progress bar (quota bar for liveSynced / customBudget; stacked token bar for usageOnly following top-right range)
                    if let usedPct = status.usedPercent {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(barColor)
                                    .frame(width: max(4, geo.size.width * CGFloat(min(1.0, usedPct / 100.0))))
                                    .animation(.easeOut(duration: 0.35), value: usedPct)
                            }
                        }
                        .frame(height: 6)
                    } else {
                        StackedTokenBar(breakdown: status.rangedTokens, height: 6)
                    }

                    // Primary usage row: UNIFIED across ALL cards — always shows selected range total & net usage!
                    HStack(spacing: 6) {
                        Text(preferNetHeadline
                             ? "\(timeRange.displayName)净耗 \(TokenFormatter.compact(status.rangedTokens.nonCachedTokens)) · 全量 \(TokenFormatter.compact(status.rangedTokens.totalTokens))"
                             : "\(timeRange.displayName)总计 \(TokenFormatter.compact(status.rangedTokens.totalTokens)) · 净耗 \(TokenFormatter.compact(status.rangedTokens.nonCachedTokens))")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.85))
                            .monospacedDigit()
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if status.quotaMode == .liveSynced {
                            Text(status.effectiveWindowLabel)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if status.quotaMode == .customBudget, let limit = status.plan.tokenLimit {
                            Text("预算 \(TokenFormatter.compact(status.quotaConsumedTokens))/\(TokenFormatter.compact(limit))")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        } else {
                            Text("命中 \(TokenFormatter.percent(status.rangedTokens.cacheHitRate * 100, decimals: 0))")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }

                    // Secondary row: quota reset/balance or request count + companion metric
                    HStack(spacing: 6) {
                        if status.quotaMode != .usageOnly {
                            let balancePart: String? = {
                                guard let snap = status.liveSnapshot, let balance = snap.creditBalance else { return nil }
                                return "余额 \(TokenFormatter.currencyRaw(balance, currency: snap.currency))"
                            }()
                            if let resetsAt = status.resetsAt {
                                let cd = TokenFormatter.countdown(until: resetsAt, isHardReset: status.isHardReset)
                                Label(
                                    balancePart.map { "\(cd) · \($0)" } ?? cd,
                                    systemImage: status.isHardReset ? "clock.arrow.circlepath" : "timer"
                                )
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            } else if let balancePart {
                                Label(
                                    "\(balancePart) · 命中 \(TokenFormatter.percent(status.rangedTokens.cacheHitRate * 100, decimals: 0))",
                                    systemImage: "creditcard"
                                )
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            } else {
                                Label("命中 \(TokenFormatter.percent(status.rangedTokens.cacheHitRate * 100, decimals: 0))", systemImage: "chart.bar.doc.horizontal")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        } else {
                            Label(rangedRequestsLabel, systemImage: "chart.bar.doc.horizontal")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if status.activity.activeSessionCount > 0 {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 5, height: 5)
                                Text("\(status.activity.activeSessionCount)活跃")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.green)
                                    .monospacedDigit()
                            }
                            .help("近 15 分钟活跃会话：\(status.activity.activeSessionCount) 个 · 实时 TPS \(TokenFormatter.tps(preferNetHeadline ? status.activity.recentNetTPS : status.activity.recentTotalTPS))")
                        }

                        if status.quotaMode != .usageOnly {
                            Text(rangedRequestsLabel)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        } else {
                            Text("约 \(TokenFormatter.currency(status.rangedEstimatedCostUSD, showCNY: showCNY, rateCNY: rateCNY))")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }

                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onToggleExpand)

            if isExpanded {
                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    // Token type distribution for the selected top-right time range
                    HStack {
                        Text("\(timeRange.displayName) Token 类型分布")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("缓存命中率 \(TokenFormatter.percent(status.rangedTokens.cacheHitRate * 100))")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color(hex: TokenTypeKind.cacheRead.accentHex))
                            .monospacedDigit()
                    }

                    StackedTokenBar(breakdown: status.rangedTokens, height: 6)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(TokenTypeKind.allCases) { kind in
                            let val = status.rangedTokens.count(for: kind)
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color(hex: kind.accentHex))
                                    .frame(width: 6, height: 6)
                                Text(kind.shortLabel)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 2)
                                Text(TokenFormatter.compact(val))
                                    .font(.system(size: 10, weight: .semibold))
                                    .monospacedDigit()
                            }
                        }
                    }

                    // Live activity & TPS strip for this plan
                    HStack(spacing: 8) {
                        let pLive = preferNetHeadline ? status.activity.recentNetTPS : status.activity.recentTotalTPS
                        let pAvg = preferNetHeadline ? status.activity.activeRangeNetTPS : status.activity.activeRangeTotalTPS
                        Label(
                            "活跃 \(status.activity.activeSessionCount) 会话（\(timeRange.displayName) \(status.activity.rangedSessionCount)）",
                            systemImage: "bubble.left.and.bubble.right.fill"
                        )
                        .font(.system(size: 10))
                        .foregroundStyle(status.activity.activeSessionCount > 0 ? Color.green : Color.secondary)
                        .monospacedDigit()
                        Spacer(minLength: 4)
                        Text("实时 \(TokenFormatter.tps(pLive)) · 均速 \(TokenFormatter.tps(pAvg))")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .lineLimit(1)

                    // Show quota window cumulative reference when it differs from the selected range
                    if status.quotaMode != .usageOnly {
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            let noteText = status.liveSnapshot?.note ?? status.effectiveWindowLabel
                            Text("\(noteText) · \(status.shortCyclePrefix)周期累计 \(TokenFormatter.compact(status.usedTokens.totalTokens))")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Top models in this plan for the selected time range
                    if !status.rangedTopModels.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(timeRange.displayName)主要消耗模型")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            ForEach(status.rangedTopModels) { m in
                                HStack(spacing: 5) {
                                    ProviderIconView(source: ProviderSource.inferredBrand(forModel: m.model, fallback: m.source), size: 15)
                                    Text(m.model)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(m.hasUnknownRequestCount && m.requests == 0 ? "—" : "\(m.requests) 次")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                    Text(TokenFormatter.compact(m.tokens.totalTokens))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .monospacedDigit()
                                }
                            }
                        }
                    }

                    // Footer metadata & Edit button
                    HStack {
                        Text("\(status.rangedRequestCount) 次请求 · API 等效约 \(TokenFormatter.currency(status.rangedEstimatedCostUSD, showCNY: showCNY, rateCNY: rateCNY))")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Spacer()
                        if isEditable {
                            Button("调整配额/Plan", action: onEdit)
                                .font(.system(size: 10.5, weight: .medium))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                }
            }
        }
        .cardSurface(padding: 11)
    }
}
