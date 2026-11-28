import SwiftUI
import TokenPulseCore

struct SettingsTabView: View {
    @Bindable var vm: TokenPulseViewModel
    @State private var editingPlan: PlanConfig? = nil
    @State private var isAddingPlan: Bool = false
    @State private var isAddingAPI: Bool = false
    @State private var editingAPI: APIAccountConfig? = nil

    var body: some View {
        VStack(spacing: 10) {
            displaySettingsCard
            plansManagementCard
            apiAccountsCard
            localSourcesCard
            exportAndMaintenanceCard
        }
        .sheet(item: $editingPlan) { plan in
            PlanEditorSheet(
                initialPlan: plan,
                isNew: false,
                onSave: { vm.upsertPlan($0) },
                onDelete: { vm.deletePlan(id: plan.id) }
            )
        }
        .sheet(isPresented: $isAddingPlan) {
            PlanEditorSheet(
                initialPlan: PlanConfig(
                    name: "自定义 Plan",
                    tier: .custom,
                    sources: [.antigravity],
                    window: .daily,
                    tokenLimit: 20_000_000
                ),
                isNew: true,
                onSave: { vm.upsertPlan($0) },
                onDelete: nil
            )
        }
        .sheet(isPresented: $isAddingAPI) {
            APIAccountEditorSheet(
                initialAccount: APIAccountConfig(name: "OpenRouter 主账号", provider: .openRouter, apiKey: ""),
                isNew: true,
                onSave: { vm.upsertAPIAccount($0) },
                onDelete: nil
            )
        }
        .sheet(item: $editingAPI) { account in
            APIAccountEditorSheet(
                initialAccount: account,
                isNew: false,
                onSave: { vm.upsertAPIAccount($0) },
                onDelete: { vm.deleteAPIAccount(id: account.id) }
            )
        }
    }

    // MARK: - Display & Polling Preferences

    private var displaySettingsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("菜单栏显示与刷新", systemImage: "menubar.rectangle")
                .font(.system(size: 12, weight: .semibold))

            HStack {
                Text("状态栏文字")
                    .font(.system(size: 11))
                Spacer()
                Picker("", selection: Binding(
                    get: { vm.config.menuBarDisplayMode },
                    set: {
                        vm.config.menuBarDisplayMode = $0
                        vm.saveConfig()
                    }
                )) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
                .controlSize(.small)
            }

            HStack {
                Text("自动刷新周期")
                    .font(.system(size: 11))
                Spacer()
                Picker("", selection: Binding(
                    get: { vm.config.refreshIntervalSeconds },
                    set: {
                        vm.config.refreshIntervalSeconds = $0
                        vm.saveConfig(restartTimer: true)
                    }
                )) {
                    Text("每 30 秒").tag(30)
                    Text("每 1 分钟").tag(60)
                    Text("每 3 分钟").tag(180)
                    Text("每 5 分钟").tag(300)
                }
                .labelsHidden()
                .frame(width: 120)
                .controlSize(.small)
            }

            Toggle(isOn: Binding(
                get: { vm.config.preferNetTokensHeadline },
                set: {
                    vm.config.preferNetTokensHeadline = $0
                    vm.saveConfig()
                }
            )) {
                Text("主数值优先显示净消耗（不含 Prompt Cache Read）")
                    .font(.system(size: 11))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Toggle(isOn: Binding(
                get: { vm.config.showCNY },
                set: {
                    vm.config.showCNY = $0
                    vm.saveConfig()
                }
            )) {
                Text("以人民币 (¥) 估算显示 API 等效价（汇率 \(String(format: "%.2f", vm.config.currencyRateCNY))）")
                    .font(.system(size: 11))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
        .cardSurface()
    }

    // MARK: - Plan Configs

    private var plansManagementCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Plan 套餐与配额池", systemImage: "square.grid.2x2")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    isAddingPlan = true
                } label: {
                    Label("新建", systemImage: "plus")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            ForEach(vm.config.plans) { plan in
                HStack(spacing: 8) {
                    ProviderIconView(source: plan.sources.first ?? .custom, size: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(plan.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Text("\(plan.tier.displayName) · \(plan.window.displayName) · \(plan.tokenLimit.map { "预算 \(TokenFormatter.compact($0))" } ?? "纯统计/自动同步")")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { plan.enabled },
                        set: { newVal in
                            var copy = plan
                            copy.enabled = newVal
                            vm.upsertPlan(copy)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                    Button {
                        editingPlan = plan
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 10.5))
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .cardSurface()
    }

    // MARK: - API Accounts

    private var apiAccountsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("API 账号余额与用量接入", systemImage: "key.fill")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    isAddingAPI = true
                } label: {
                    Label("添加账号", systemImage: "plus")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            if vm.config.apiAccounts.isEmpty {
                Text("支持 OpenRouter、DeepSeek、OpenAI Admin、Anthropic Admin 官方余额/用量接口（自动分页 + 禁止跨源重定向携带密钥）。API Key 以原子 0600 权限保存在本机。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(vm.config.apiAccounts) { acc in
                    HStack(spacing: 8) {
                        ProviderIconView(source: acc.provider.providerSource, size: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(acc.name)
                                .font(.system(size: 11, weight: .semibold))
                            Text("\(acc.provider.displayName) · \(acc.baseURL)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            editingAPI = acc
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10.5))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .cardSurface()
    }

    // MARK: - Local Sources Diagnostics

    private var localSourcesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("本机日志数据源与扫描状态", systemImage: "internaldrive")
                .font(.system(size: 12, weight: .semibold))

            ForEach(ProviderSource.supportedLocalSources) { src in
                let diag = vm.snapshot.diagnostics.first { $0.source == src }
                HStack(alignment: .top, spacing: 8) {
                    Toggle("", isOn: Binding(
                        get: { vm.config.enabledLocalSources.contains(src) },
                        set: { _ in vm.toggleLocalSource(src) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .padding(.top, 2)

                    ProviderIconView(source: src, size: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(src.displayName)
                                .font(.system(size: 11, weight: .semibold))
                            Spacer()
                            if let diag, diag.eventCount > 0 {
                                Text("\(diag.eventCount) 条")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.green)
                                    .monospacedDigit()
                            }
                        }
                        Text(diag?.statusMessage ?? "未启用")
                            .font(.system(size: 9.5))
                            .foregroundStyle(diag?.isError == true ? .red : .secondary)
                    }
                }
            }

            let apiDiags = vm.snapshot.diagnostics.filter { !$0.source.isLocalLogSource }
            if !apiDiags.isEmpty {
                Divider()
                ForEach(apiDiags) { d in
                    HStack(spacing: 6) {
                        ProviderIconView(source: d.source, size: 15)
                        Text(d.title)
                            .font(.system(size: 10.5, weight: .medium))
                        Spacer()
                        Text(d.statusMessage)
                            .font(.system(size: 9.5))
                            .foregroundStyle(d.isError ? .red : .green)
                            .lineLimit(1)
                    }
                }
            }
        }
        .cardSurface()
    }

    // MARK: - Export & Maintenance

    private var exportAndMaintenanceCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    vm.exportCSVAndReveal()
                } label: {
                    Label("导出 CSV 报表", systemImage: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    vm.openConfigDirectory()
                } label: {
                    Label("打开配置目录", systemImage: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                Task { await vm.refreshNow(forceFullRescan: true) }
            } label: {
                Label("清空增量缓存并全量重新扫描", systemImage: "arrow.clockwise.circle")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .cardSurface()
    }
}

// MARK: - Plan Editor Sheet (Safe Validation & Zero Precision Loss)

struct PlanEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var plan: PlanConfig
    @State private var enableCustomLimit: Bool
    @State private var limitMillionsText: String
    @State private var didEditLimitText: Bool = false
    @State private var keywordsText: String
    @State private var validationError: String? = nil

    private let originalTokenLimit: Int?
    let isNew: Bool
    let onSave: (PlanConfig) -> Bool
    let onDelete: (() -> Void)?

    private let colorSwatches = ["#4F8BFF", "#10B981", "#D97757", "#00D084", "#8B5CF6", "#EC4899", "#4D6BFE", "#FF5A36"]

    init(
        initialPlan: PlanConfig,
        isNew: Bool,
        onSave: @escaping (PlanConfig) -> Bool,
        onDelete: (() -> Void)?
    ) {
        _plan = State(initialValue: initialPlan)
        _enableCustomLimit = State(initialValue: initialPlan.tokenLimit != nil)
        _limitMillionsText = State(initialValue: Self.formatExactMillions(initialPlan.tokenLimit ?? 20_000_000))
        _keywordsText = State(initialValue: initialPlan.modelKeywords.joined(separator: ", "))
        self.originalTokenLimit = initialPlan.tokenLimit
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private static func formatExactMillions(_ tokens: Int) -> String {
        let m = Double(tokens) / 1_000_000.0
        if tokens % 1_000_000 == 0 {
            return "\(tokens / 1_000_000)"
        }
        // Preserve up to 6 decimal places without trailing zeros so non-round budgets never lose precision
        var s = String(format: "%.6f", m)
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) {
            s.removeLast()
        }
        return s
    }

    /// Strict finite bounds check: 0.001M (1,000 tokens) ... 1,000,000M (1e12 tokens), preventing Double->Int overflow traps.
    private func parseValidatedTokenLimit() -> Int? {
        let trimmed = limitMillionsText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = Double(trimmed), m.isFinite, m >= 0.001, m <= 1_000_000.0 else {
            return nil
        }
        let scaled = (m * 1_000_000.0).rounded()
        guard scaled.isFinite, scaled >= 1_000, scaled <= 1_000_000_000_000 else {
            return nil
        }
        return Int(scaled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? "新建 Plan 配额池" : "编辑 Plan 配额池")
                .font(.system(size: 14, weight: .bold))

            Form {
                TextField("套餐名称", text: $plan.name)

                Picker("Plan 档位", selection: $plan.tier) {
                    ForEach(PlanTier.allCases) { t in
                        Text(t.displayName).tag(t)
                    }
                }

                Picker("配额重置窗口", selection: $plan.window) {
                    ForEach(QuotaWindow.allCases) { w in
                        Text(w.displayName).tag(w)
                    }
                }

                Toggle("启用自定义本地 Token 预算上限", isOn: $enableCustomLimit)

                if enableCustomLimit {
                    HStack {
                        Text("Token 预算上限 (百万 M)")
                        Spacer()
                        TextField("例如 20", text: $limitMillionsText)
                            .frame(width: 110)
                            .multilineTextAlignment(.trailing)
                            .onChange(of: limitMillionsText) { _, _ in
                                didEditLimitText = true
                                validationError = nil
                            }
                    }

                    HStack {
                        Text("缓存读取计入权重 (\(Int(plan.cacheReadWeight * 100))%)")
                        Slider(value: $plan.cacheReadWeight, in: 0...1, step: 0.05)
                            .frame(width: 140)
                    }
                }

                HStack {
                    Text("预警阈值 (\(Int(plan.warningThreshold * 100))%)")
                    Slider(value: $plan.warningThreshold, in: 0.5...0.95, step: 0.05)
                        .frame(width: 140)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("绑定数据来源（全不选表示汇总所有来源）")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), alignment: .leading)], spacing: 6) {
                        ForEach(ProviderSource.allCases.filter { $0 != .custom }) { src in
                            let selected = plan.sources.contains(src)
                            Button {
                                if selected {
                                    plan.sources.removeAll { $0 == src }
                                } else {
                                    plan.sources.append(src)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    ProviderIconView(source: src, size: 14)
                                    Text(src.shortName)
                                        .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(selected ? Color(hex: src.defaultAccentHex).opacity(0.18) : Color.primary.opacity(0.05))
                                )
                                .foregroundStyle(selected ? .primary : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextField("模型关键词过滤（可选，逗号分隔）", text: $keywordsText)

                HStack {
                    Text("主题色")
                    Spacer()
                    ForEach(colorSwatches, id: \.self) { hex in
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary, lineWidth: plan.accentHex == hex ? 2 : 0)
                            )
                            .onTapGesture { plan.accentHex = hex }
                    }
                }
            }
            .formStyle(.grouped)

            if let err = validationError {
                Text(err)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.red)
            }

            HStack {
                if let onDelete, !isNew {
                    Button("删除", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    let trimmedName = plan.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedName.isEmpty else {
                        validationError = "套餐名称不能为空。"
                        return
                    }
                    plan.name = trimmedName

                    if enableCustomLimit {
                        if !didEditLimitText, let orig = originalTokenLimit {
                            plan.tokenLimit = orig
                        } else if let parsed = parseValidatedTokenLimit() {
                            plan.tokenLimit = parsed
                        } else {
                            validationError = "预算上限需为有效数值（范围 0.001M ~ 1,000,000M）。"
                            return
                        }
                    } else {
                        plan.tokenLimit = nil
                    }

                    plan.modelKeywords = keywordsText
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }

                    if onSave(plan) {
                        dismiss()
                    } else {
                        validationError = "写入配置文件失败，请检查磁盘权限。"
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 410, height: 530)
    }
}

// MARK: - API Account Editor Sheet (Clears Old Key on Provider Change & Validates HTTPS URL)

struct APIAccountEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var account: APIAccountConfig
    @State private var validationError: String? = nil
    let isNew: Bool
    let onSave: (APIAccountConfig) -> Bool
    let onDelete: (() -> Void)?

    init(
        initialAccount: APIAccountConfig,
        isNew: Bool,
        onSave: @escaping (APIAccountConfig) -> Bool,
        onDelete: (() -> Void)?
    ) {
        _account = State(initialValue: initialAccount)
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ProviderIconView(source: account.provider.providerSource, size: 22)
                Text(isNew ? "添加 API 账号" : "编辑 API 账号")
                    .font(.system(size: 14, weight: .bold))
            }

            Form {
                TextField("备注名称", text: $account.name)

                Picker("平台类型", selection: $account.provider) {
                    ForEach(APIProviderKind.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .onChange(of: account.provider) { oldValue, newValue in
                    if oldValue != newValue {
                        // Security: never retain previous provider's API Key when switching endpoints!
                        account.apiKey = ""
                        account.baseURL = newValue.defaultBaseURL
                        validationError = nil
                    }
                }

                SecureField("API Key (\(account.provider.keyHint))", text: $account.apiKey)
                TextField("Base URL（仅限 HTTPS 或本机 localhost）", text: $account.baseURL)
                Toggle("启用此账号同步", isOn: $account.enabled)
            }
            .formStyle(.grouped)

            if let err = validationError {
                Text(err)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.red)
            }

            HStack {
                if let onDelete, !isNew {
                    Button("删除", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
                Spacer()
                Button("取消") { dismiss() }
                Button("保存并同步") {
                    let trimmedName = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedName.isEmpty else {
                        validationError = "备注名称不能为空。"
                        return
                    }
                    guard APIUsageFetcher.validateBaseURL(account.baseURL) != nil else {
                        validationError = "Base URL 无效：仅允许 https://，或本机 http://localhost / 127.0.0.1。"
                        return
                    }
                    account.name = trimmedName
                    if onSave(account) {
                        dismiss()
                    } else {
                        validationError = "写入配置文件失败，请检查权限。"
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 400, height: 350)
    }
}
