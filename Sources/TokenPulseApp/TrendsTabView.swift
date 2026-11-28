import Charts
import SwiftUI
import TokenPulseCore

struct TrendsTabView: View {
    let snapshot: DashboardSnapshot
    let preferNetHeadline: Bool
    let showCNY: Bool
    let rateCNY: Double

    enum ChartGrouping: String, CaseIterable, Identifiable {
        case byType = "按 Token 类型"
        case byPlan = "按 Plan"
        var id: String { rawValue }
    }

    @State private var grouping: ChartGrouping = .byType

    private var activeSeries: [TimeBucketPoint] {
        switch grouping {
        case .byType: return snapshot.timeSeriesByType
        case .byPlan: return snapshot.timeSeriesByPlan
        }
    }

    private var legendItems: [(label: String, hex: String)] {
        var seen: Set<String> = []
        var items: [(String, String)] = []
        for p in activeSeries {
            if !seen.contains(p.seriesLabel) {
                seen.insert(p.seriesLabel)
                items.append((p.seriesLabel, p.accentHex))
            }
        }
        return items
    }

    private var peakBucket: (label: String, tokens: Int)? {
        var totals: [String: Int] = [:]
        for p in activeSeries {
            totals[p.label, default: 0] += p.tokens
        }
        return totals.max(by: { $0.value < $1.value }).map { ($0.key, $0.value) }
    }

    var body: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("消耗趋势（\(snapshot.timeRange.displayName)）", systemImage: "chart.bar.xaxis")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Picker("", selection: $grouping) {
                        ForEach(ChartGrouping.allCases) { g in
                            Text(g.rawValue).tag(g)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                    .controlSize(.small)
                }

                let hasData = activeSeries.contains { $0.tokens > 0 }
                if !hasData {
                    Text("所选时间范围内暂无趋势数据")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                } else {
                    Chart(activeSeries) { point in
                        BarMark(
                            x: .value("时间", point.label),
                            y: .value("Tokens", point.tokens)
                        )
                        .foregroundStyle(by: .value("分组", point.seriesLabel))
                        .cornerRadius(2.5)
                    }
                    .chartForegroundStyleScale(
                        domain: legendItems.map(\.label),
                        range: legendItems.map { Color(hex: $0.hex) }
                    )
                    .chartYAxis {
                        AxisMarks(position: .leading) { val in
                            AxisGridLine()
                            AxisValueLabel {
                                if let intVal = val.as(Int.self) {
                                    Text(TokenFormatter.compact(intVal))
                                        .font(.system(size: 9))
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks { val in
                            AxisValueLabel {
                                if let s = val.as(String.self) {
                                    Text(s)
                                        .font(.system(size: 9))
                                }
                            }
                        }
                    }
                    .chartLegend(.hidden)
                    .frame(height: 175)

                    // Compact custom legend
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 85), alignment: .leading)], spacing: 5) {
                        ForEach(legendItems, id: \.label) { item in
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color(hex: item.hex))
                                    .frame(width: 8, height: 8)
                                Text(item.label)
                                    .font(.system(size: 10))
                                    .lineLimit(1)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .cardSurface()

            // Live TPS & Session activity tiles
            let act = snapshot.activity
            let liveTPS = preferNetHeadline ? act.recentNetTPS : act.recentTotalTPS
            let avgTPS = preferNetHeadline ? act.activeRangeNetTPS : act.activeRangeTotalTPS
            let peakTPS = preferNetHeadline ? act.peakMinuteNetTPS : act.peakMinuteTotalTPS
            let sessionSub = act.activeSessionsBySource.isEmpty
                ? "\(snapshot.timeRange.displayName)共 \(act.rangedSessionCount) 会话"
                : act.activeSessionsBySource.prefix(2).map { "\($0.source.shortName) \($0.count)" }.joined(separator: " · ") + " / 共\(act.rangedSessionCount)"

            HStack(spacing: 8) {
                insightTile(
                    title: "实时 TPS (近5m)",
                    value: TokenFormatter.tps(liveTPS),
                    subtitle: "输出 \(TokenFormatter.tps(act.recentOutputTPS))"
                )
                insightTile(
                    title: "活跃均速 / 峰值",
                    value: TokenFormatter.tps(avgTPS),
                    subtitle: "峰值 \(TokenFormatter.tps(peakTPS)) · \(act.activeMinutesInRange)m"
                )
                insightTile(
                    title: "活跃 Session",
                    value: "\(act.activeSessionCount) 个",
                    subtitle: sessionSub
                )
            }

            // Insight metric tiles
            HStack(spacing: 8) {
                insightTile(
                    title: "峰值时段",
                    value: peakBucket.map { $0.label } ?? "-",
                    subtitle: peakBucket.map { TokenFormatter.compact($0.tokens) } ?? "0"
                )
                insightTile(
                    title: "单次请求均值",
                    value: snapshot.totalRequests > 0
                        ? TokenFormatter.compact(snapshot.totalTokens.totalTokens / snapshot.totalRequests)
                        : "0",
                    subtitle: "共 \(snapshot.totalRequests) 次调用"
                )
                insightTile(
                    title: "估算费用",
                    value: TokenFormatter.currency(snapshot.totalEstimatedCostUSD, showCNY: showCNY, rateCNY: rateCNY),
                    subtitle: "缓存命中 \(TokenFormatter.percent(snapshot.totalTokens.cacheHitRate * 100, decimals: 0))"
                )
            }
        }
    }

    private func insightTile(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: 10)
    }
}
