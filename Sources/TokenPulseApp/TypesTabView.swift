import Charts
import SwiftUI
import TokenPulseCore

struct TypesTabView: View {
    let snapshot: DashboardSnapshot
    let showCNY: Bool
    let rateCNY: Double

    @State private var selectedCategory: UsageCategory? = nil

    private var filteredModels: [ModelUsageSummary] {
        guard let cat = selectedCategory else {
            return snapshot.modelSummaries
        }
        return snapshot.modelSummaries.filter { $0.category == cat }
    }

    var body: some View {
        VStack(spacing: 10) {
            tokenTypesCard
            sourcesCard
            modelsAndCategoriesCard
        }
    }

    // MARK: - 1. Token Types Breakdown (Donut + 5 Rows)

    private var tokenTypesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("按 Token 类型细分", systemImage: "chart.pie.fill")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("缓存命中 \(TokenFormatter.percent(snapshot.totalTokens.cacheHitRate * 100))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(hex: TokenTypeKind.cacheRead.accentHex))
                    .monospacedDigit()
            }

            if snapshot.totalTokens.totalTokens == 0 {
                Text("当前时间范围内暂无 Token 记录")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        Chart(TokenTypeKind.allCases) { kind in
                            let count = snapshot.totalTokens.count(for: kind)
                            if count > 0 {
                                SectorMark(
                                    angle: .value("Tokens", count),
                                    innerRadius: .ratio(0.60),
                                    angularInset: 1.5
                                )
                                .foregroundStyle(Color(hex: kind.accentHex))
                                .cornerRadius(3)
                            }
                        }
                        .frame(width: 108, height: 108)

                        VStack(spacing: 1) {
                            Text(TokenFormatter.compact(snapshot.totalTokens.totalTokens))
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("总计")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(spacing: 6) {
                        let total = max(1, snapshot.totalTokens.totalTokens)
                        ForEach(TokenTypeKind.allCases) { kind in
                            let count = snapshot.totalTokens.count(for: kind)
                            let pct = Double(count) / Double(total) * 100.0
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: kind.accentHex))
                                    .frame(width: 7, height: 7)
                                Text(kind.shortLabel)
                                    .font(.system(size: 11))
                                    .frame(width: 42, alignment: .leading)
                                Spacer()
                                Text(TokenFormatter.compact(count))
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                                Text(TokenFormatter.percent(pct, decimals: 0))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32, alignment: .trailing)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
        .cardSurface()
    }

    // MARK: - 2. Sources Breakdown

    private var sourcesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("按来源工具 / 平台", systemImage: "square.stack.3d.up.fill")
                .font(.system(size: 12, weight: .semibold))

            if snapshot.sourceSummaries.isEmpty {
                Text("暂无来源数据")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(snapshot.sourceSummaries) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ProviderIconView(source: item.source, size: 18)
                            Text(item.source.displayName)
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(item.hasUnknownRequestCount && item.requests == 0 ? "—" : "\(item.requests) 次")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(TokenFormatter.compact(item.tokens.totalTokens))
                                .font(.system(size: 11.5, weight: .bold))
                                .monospacedDigit()
                            Text("(\(TokenFormatter.percent(item.share * 100, decimals: 0)))")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(Color(hex: item.source.defaultAccentHex))
                                    .frame(width: max(4, geo.size.width * CGFloat(item.share)))
                            }
                        }
                        .frame(height: 5)

                        HStack {
                            Text("输入 \(TokenFormatter.compact(item.tokens.freshInput)) · 输出 \(TokenFormatter.compact(item.tokens.totalOutput)) · 缓存 \(TokenFormatter.compact(item.tokens.cacheRead))")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Text(TokenFormatter.currency(item.estimatedCostUSD, showCNY: showCNY, rateCNY: rateCNY))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .cardSurface()
    }

    // MARK: - 3. Categories & Models Breakdown

    private var modelsAndCategoriesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("按用途分类与模型明细", systemImage: "cpu")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(filteredModels.count) 个模型")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            // Category filter pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryFilterChip(title: "全部", isSelected: selectedCategory == nil, color: .accentColor) {
                        selectedCategory = nil
                    }
                    ForEach(snapshot.categorySummaries) { cat in
                        categoryFilterChip(
                            title: "\(cat.category.displayName) \(TokenFormatter.percent(cat.share * 100, decimals: 0))",
                            isSelected: selectedCategory == cat.category,
                            color: Color(hex: cat.category.accentHex)
                        ) {
                            selectedCategory = (selectedCategory == cat.category) ? nil : cat.category
                        }
                    }
                }
            }

            if filteredModels.isEmpty {
                Text("暂无模型调用记录")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                let topTotal = max(1, filteredModels.first?.tokens.totalTokens ?? 1)
                ForEach(filteredModels.prefix(12)) { m in
                    let brand = ProviderSource.inferredBrand(forModel: m.model, fallback: m.source)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            ProviderIconView(source: brand, size: 16)
                            Text(m.model)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                            StatusPill(text: m.source.shortName, color: Color(hex: m.source.defaultAccentHex))
                            Spacer()
                            Text(TokenFormatter.compact(m.tokens.totalTokens))
                                .font(.system(size: 11, weight: .bold))
                                .monospacedDigit()
                        }
                        HStack(spacing: 6) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill(Color(hex: m.category.accentHex).opacity(0.85))
                                        .frame(width: max(3, geo.size.width * CGFloat(Double(m.tokens.totalTokens) / Double(topTotal))))
                                }
                            }
                            .frame(height: 4)

                            let reqText = m.hasUnknownRequestCount && m.requests == 0 ? "日桶汇总" : "\(m.requests)次"
                            Text("\(reqText) · \(TokenFormatter.currency(m.estimatedCostUSD, showCNY: showCNY, rateCNY: rateCNY))")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .cardSurface()
    }

    private func categoryFilterChip(title: String, isSelected: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .white : color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? color : color.opacity(0.13))
                )
        }
        .buttonStyle(.plain)
    }
}
