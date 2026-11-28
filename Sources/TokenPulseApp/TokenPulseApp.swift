import AppKit
import SwiftUI
import TokenPulseCore

@main
struct TokenPulseApp: App {
    @State private var vm = TokenPulseViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverRootView(vm: vm)
                .frame(width: 430, height: 610)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: vm.menuBarIconName)
                if !vm.menuBarTitle.isEmpty {
                    Text(vm.menuBarTitle)
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

struct PopoverRootView: View {
    @Bindable var vm: TokenPulseViewModel

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Divider()

            ScrollView {
                VStack(spacing: 10) {
                    if let notice = vm.statusNotice {
                        HStack(spacing: 6) {
                            Image(systemName: vm.statusNoticeIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(vm.statusNoticeIsError ? .red : .green)
                            Text(notice)
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill((vm.statusNoticeIsError ? Color.red : Color.green).opacity(0.12))
                        )
                    }

                    if !vm.snapshot.overlapWarnings.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(vm.snapshot.overlapWarnings, id: \.self) { warn in
                                HStack(alignment: .top, spacing: 5) {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.orange)
                                        .padding(.top, 1)
                                    Text(warn)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.orange.opacity(0.10))
                        )
                    }

                    if vm.selectedTab != .settings {
                        heroSummaryCard
                    }

                    switch vm.selectedTab {
                    case .plans:
                        PlansTabView(vm: vm)
                    case .types:
                        TypesTabView(
                            snapshot: vm.snapshot,
                            showCNY: vm.config.showCNY,
                            rateCNY: vm.config.currencyRateCNY
                        )
                    case .trends:
                        TrendsTabView(
                            snapshot: vm.snapshot,
                            preferNetHeadline: vm.config.preferNetTokensHeadline,
                            showCNY: vm.config.showCNY,
                            rateCNY: vm.config.currencyRateCNY
                        )
                    case .settings:
                        SettingsTabView(vm: vm)
                    }
                }
                .padding(12)
            }

            Divider()
            bottomFooterBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Top Header

    private var topHeaderBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg.rectangle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color(hex: "#4F8BFF"))
                    Text("TokenPulse")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                }

                Spacer()

                // Time range pills
                HStack(spacing: 2) {
                    ForEach(TimeRangeFilter.allCases) { range in
                        Button {
                            vm.timeRange = range
                        } label: {
                            Text(range.displayName)
                                .font(.system(size: 10, weight: vm.timeRange == range ? .semibold : .regular))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(vm.timeRange == range ? Color.accentColor.opacity(0.18) : Color.clear)
                                )
                                .foregroundStyle(vm.timeRange == range ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )

                Button {
                    Task { await vm.refreshNow() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .rotationEffect(.degrees(vm.isRefreshing ? 360 : 0))
                        .animation(
                            vm.isRefreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                            value: vm.isRefreshing
                        )
                }
                .buttonStyle(.borderless)
                .help("立即刷新统计")
            }

            // 4-tab switcher
            Picker("", selection: $vm.selectedTab) {
                ForEach(PopoverTab.allCases) { tab in
                    Label(tab.rawValue, systemImage: tab.symbolName)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Hero Overview Card

    private var heroSummaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(vm.config.preferNetTokensHeadline
                             ? "\(vm.timeRange.displayName)净消耗（不含缓存读）"
                             : "\(vm.timeRange.displayName)全量上下文（含缓存读）")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)

                        Button {
                            vm.config.preferNetTokensHeadline.toggle()
                            vm.saveConfig()
                        } label: {
                            Text(vm.config.preferNetTokensHeadline ? "切全量" : "切净耗")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                        .help("切换主数值口径：净消耗（输入+输出+缓存写+思考）vs 含缓存读全量")
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(TokenFormatter.compact(vm.rangeHeadlineTokens))
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("tokens")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    Text(vm.config.preferNetTokensHeadline
                         ? "含缓存读全量 \(TokenFormatter.compact(vm.snapshot.totalTokens.totalTokens)) · 命中率 \(TokenFormatter.percent(vm.snapshot.totalTokens.cacheHitRate * 100))"
                         : "其中净消耗 \(TokenFormatter.compact(vm.snapshot.totalTokens.nonCachedTokens)) · 命中率 \(TokenFormatter.percent(vm.snapshot.totalTokens.cacheHitRate * 100))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    if let headlinePS = vm.headlinePlanStatus {
                        if headlinePS.hasOverflowCredits, let bal = headlinePS.liveSnapshot?.creditBalance, let cur = headlinePS.liveSnapshot?.currency {
                            HStack(spacing: 4) {
                                Circle().fill(Color.blue).frame(width: 7, height: 7)
                                Text("积分 \(TokenFormatter.currencyRaw(bal, currency: cur))")
                                    .font(.system(size: 11, weight: .bold))
                                    .monospacedDigit()
                            }
                            Text("\(headlinePS.plan.name) · 基础已满")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if let rem = headlinePS.remainingPercent {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(headlinePS.isCritical ? Color.red : (headlinePS.isWarning ? Color.orange : Color.green))
                                    .frame(width: 7, height: 7)
                                Text("余量 \(TokenFormatter.percent(rem))")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .monospacedDigit()
                            }
                            Text(headlinePS.plan.name)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Text(vm.snapshot.hasUnknownRequestCount && vm.snapshot.totalRequests == 0
                         ? "含日桶汇总"
                         : (vm.snapshot.hasUnknownRequestCount ? "\(vm.snapshot.totalRequests)+ 次调用" : "\(vm.snapshot.totalRequests) 次调用"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    Text("API 等效约 \(TokenFormatter.currency(vm.snapshot.totalEstimatedCostUSD, showCNY: vm.config.showCNY, rateCNY: vm.config.currencyRateCNY))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            StackedTokenBar(breakdown: vm.snapshot.totalTokens, height: 7)

            HStack(spacing: 10) {
                miniLegend(kind: .freshInput, count: vm.snapshot.totalTokens.freshInput)
                miniLegend(kind: .regularOutput, count: vm.snapshot.totalTokens.regularOutput)
                miniLegend(kind: .cacheRead, count: vm.snapshot.totalTokens.cacheRead)
                miniLegend(kind: .thinking, count: vm.snapshot.totalTokens.thinking)
                Spacer()
            }

            Divider()
                .opacity(0.6)

            activityTelemetryStrip
        }
        .cardSurface(padding: 12)
    }

    private var activityTelemetryStrip: some View {
        let act = vm.snapshot.activity
        let preferNet = vm.config.preferNetTokensHeadline
        let liveTPS = preferNet ? act.recentNetTPS : act.recentTotalTPS
        let avgTPS = preferNet ? act.activeRangeNetTPS : act.activeRangeTotalTPS
        let peakTPS = preferNet ? act.peakMinuteNetTPS : act.peakMinuteTotalTPS
        let srcDetail = act.activeSessionsBySource.isEmpty
            ? "近 \(act.activeSessionWindowMinutes) 分钟无活跃会话"
            : "近 \(act.activeSessionWindowMinutes) 分钟活跃：" + act.activeSessionsBySource.map { "\($0.source.shortName) \($0.count)" }.joined(separator: " · ")

        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Circle()
                    .fill(act.activeSessionCount > 0 ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
                Text("活跃")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text("\(act.activeSessionCount)")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(act.activeSessionCount > 0 ? Color.primary : Color.secondary)
                    .monospacedDigit()
                Text("(\(vm.timeRange.displayName)\(act.rangedSessionCount))")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .help("\(srcDetail) · \(vm.timeRange.displayName)累计 \(act.rangedSessionCount) 个会话")

            Spacer(minLength: 4)

            HStack(spacing: 3) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8.5))
                    .foregroundStyle(liveTPS > 0 ? Color.orange : Color.secondary)
                Text("实时")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(TokenFormatter.tps(liveTPS))
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(liveTPS > 0 ? Color.primary : Color.secondary)
                    .monospacedDigit()
            }
            .help("近 5 分钟滚动速率：全量 \(TokenFormatter.tps(act.recentTotalTPS)) · 净耗 \(TokenFormatter.tps(act.recentNetTPS)) · 输出 \(TokenFormatter.tps(act.recentOutputTPS))")

            Spacer(minLength: 4)

            HStack(spacing: 3) {
                Image(systemName: "speedometer")
                    .font(.system(size: 8.5))
                    .foregroundStyle(Color(hex: "#4F8BFF"))
                Text("均速")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(TokenFormatter.tps(avgTPS))
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .help("\(vm.timeRange.displayName)活跃 \(act.activeMinutesInRange) 分钟均值 · 峰值分钟 \(TokenFormatter.tps(peakTPS)) · 输出均速 \(TokenFormatter.tps(act.activeRangeOutputTPS))")
        }
        .lineLimit(1)
    }

    private func miniLegend(kind: TokenTypeKind, count: Int) -> some View {
        HStack(spacing: 3.5) {
            Circle()
                .fill(Color(hex: kind.accentHex))
                .frame(width: 6, height: 6)
            Text("\(kind.shortLabel) \(TokenFormatter.compact(count))")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    // MARK: - Bottom Footer

    private var bottomFooterBar: some View {
        HStack {
            HStack(spacing: 5) {
                Circle()
                    .fill(vm.isRefreshing ? Color.orange : Color.green)
                    .frame(width: 6, height: 6)
                Text(vm.isRefreshing
                     ? "正在扫描日志与同步..."
                     : "更新于 \(vm.snapshot.generatedAt.formatted(date: .omitted, time: .standard))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}
