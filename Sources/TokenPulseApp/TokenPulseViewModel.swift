import AppKit
import Foundation
import Observation
import TokenPulseCore

enum PopoverTab: String, CaseIterable, Identifiable {
    case plans = "按 Plan"
    case types = "按类型"
    case trends = "趋势"
    case settings = "配置"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .plans: return "gauge.with.dots.needle.67percent"
        case .types: return "chart.pie.fill"
        case .trends: return "chart.bar.xaxis"
        case .settings: return "slider.horizontal.3"
        }
    }
}

@MainActor
@Observable
final class TokenPulseViewModel {
    var config: AppConfig
    var timeRange: TimeRangeFilter = .today {
        didSet { rebuildSnapshot() }
    }
    var selectedTab: PopoverTab = .plans
    var snapshot: DashboardSnapshot = .empty
    var isRefreshing: Bool = false
    var statusNotice: String? = nil
    var statusNoticeIsError: Bool = false

    private let configStore: ConfigStore
    private let collector: UsageCollector
    private var lastCollection: CollectionOutput?
    private var refreshLoopTask: Task<Void, Never>?

    // Coalesced refresh coordination so concurrent user edits/rescans are never dropped or overwritten by stale runs
    private var activeRefreshID: UUID? = nil
    private var pendingRefreshNeeded: Bool = false
    private var pendingForceRescan: Bool = false

    init(configStore: ConfigStore = ConfigStore()) {
        self.configStore = configStore
        self.config = configStore.load()
        self.collector = UsageCollector(cacheURL: configStore.cacheURL)
        startAutoRefreshLoop()
        Task { await refreshNow() }
    }

    // MARK: - Menu Bar Display

    var todayHeadlineTokens: Int {
        config.preferNetTokensHeadline
            ? snapshot.todayTokens.nonCachedTokens
            : snapshot.todayTokens.totalTokens
    }

    var rangeHeadlineTokens: Int {
        config.preferNetTokensHeadline
            ? snapshot.totalTokens.nonCachedTokens
            : snapshot.totalTokens.totalTokens
    }

    var headlinePlanStatus: PlanStatus? {
        guard let id = snapshot.headlinePlanID else { return nil }
        return snapshot.planStatuses.first { $0.id == id }
    }

    var menuBarTitle: String {
        let tok = TokenFormatter.compact(todayHeadlineTokens)
        let remPart: String? = {
            if let ps = headlinePlanStatus, ps.hasOverflowCredits {
                return "积分"
            }
            if let rem = snapshot.headlineRemainingPercent {
                return "\(Int(rem.rounded()))%"
            }
            return nil
        }()

        switch config.menuBarDisplayMode {
        case .iconOnly:
            return ""
        case .tokensOnly:
            return tok
        case .remainingOnly:
            return remPart ?? tok
        case .remainingAndTokens:
            if let remPart {
                return "\(remPart) · \(tok)"
            }
            return tok
        }
    }

    var menuBarIconName: String {
        if let ps = headlinePlanStatus {
            if ps.isCritical { return "exclamationmark.triangle.fill" }
            if ps.isWarning { return "gauge.with.dots.needle.100percent" }
        }
        return "gauge.with.dots.needle.67percent"
    }

    // MARK: - Coalesced Refresh & Aggregation

    func refreshNow(forceFullRescan: Bool = false) async {
        if isRefreshing {
            // Queue a follow-up refresh rather than silently dropping the request
            pendingRefreshNeeded = true
            if forceFullRescan { pendingForceRescan = true }
            return
        }

        var nextForce = forceFullRescan
        while true {
            isRefreshing = true
            let runID = UUID()
            activeRefreshID = runID

            if nextForce {
                await collector.clearCache()
            }

            let configSnapshot = config
            let output = await collector.collectAll(config: configSnapshot, now: Date())

            // Only commit if this refresh was not superseded
            if activeRefreshID == runID {
                lastCollection = output
                rebuildSnapshot()
            }

            if pendingRefreshNeeded {
                nextForce = pendingForceRescan
                pendingRefreshNeeded = false
                pendingForceRescan = false
                continue
            } else {
                isRefreshing = false
                break
            }
        }
    }

    func rebuildSnapshot() {
        let output = lastCollection ?? CollectionOutput(events: [], liveSnapshots: [], diagnostics: [])
        snapshot = QuotaEngine.buildSnapshot(
            events: output.events,
            liveSnapshots: output.liveSnapshots,
            config: config,
            timeRange: timeRange,
            diagnostics: output.diagnostics,
            now: Date()
        )
    }

    private func startAutoRefreshLoop() {
        refreshLoopTask?.cancel()
        refreshLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = max(15, self?.config.refreshIntervalSeconds ?? 60)
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                await self?.refreshNow()
            }
        }
    }

    // MARK: - Config Persistence & Mutations

    @discardableResult
    func saveConfig(triggerRefresh: Bool = false, restartTimer: Bool = false) -> Bool {
        do {
            try configStore.save(config)
        } catch {
            showNotice("保存配置失败: \(error.localizedDescription)", isError: true)
            return false
        }
        rebuildSnapshot()
        if restartTimer {
            startAutoRefreshLoop()
        }
        if triggerRefresh {
            Task { await refreshNow() }
        }
        return true
    }

    @discardableResult
    func upsertPlan(_ plan: PlanConfig) -> Bool {
        let previous = config.plans
        if let idx = config.plans.firstIndex(where: { $0.id == plan.id }) {
            config.plans[idx] = plan
        } else {
            config.plans.append(plan)
        }
        guard saveConfig() else {
            config.plans = previous
            rebuildSnapshot()
            return false
        }
        showNotice("已保存 Plan：\(plan.name)")
        return true
    }

    func deletePlan(id: String) {
        let previous = config.plans
        config.plans.removeAll { $0.id == id }
        if !saveConfig() {
            config.plans = previous
            rebuildSnapshot()
        }
    }

    func addPresetPlan(_ preset: PlanPreset) {
        var newPlan = preset.config
        newPlan.id = UUID().uuidString
        let previous = config.plans
        config.plans.append(newPlan)
        if saveConfig() {
            showNotice("已添加预设 Plan：\(newPlan.name)")
        } else {
            config.plans = previous
            rebuildSnapshot()
        }
    }

    @discardableResult
    func upsertAPIAccount(_ account: APIAccountConfig) -> Bool {
        let previous = config.apiAccounts
        if let idx = config.apiAccounts.firstIndex(where: { $0.id == account.id }) {
            config.apiAccounts[idx] = account
        } else {
            config.apiAccounts.append(account)
        }
        guard saveConfig(triggerRefresh: true) else {
            config.apiAccounts = previous
            rebuildSnapshot()
            return false
        }
        showNotice("已保存账号：\(account.name)，正在同步...")
        return true
    }

    func deleteAPIAccount(id: String) {
        let previous = config.apiAccounts
        config.apiAccounts.removeAll { $0.id == id }
        if !saveConfig(triggerRefresh: true) {
            config.apiAccounts = previous
            rebuildSnapshot()
        }
    }

    func toggleLocalSource(_ source: ProviderSource) {
        let previous = config.enabledLocalSources
        if config.enabledLocalSources.contains(source) {
            config.enabledLocalSources.removeAll { $0 == source }
        } else {
            config.enabledLocalSources.append(source)
        }
        if !saveConfig(triggerRefresh: true) {
            config.enabledLocalSources = previous
            rebuildSnapshot()
        }
    }

    func exportCSVAndReveal() {
        do {
            let url = try configStore.exportReportCSV(snapshot: snapshot)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            showNotice("已导出报表：\(url.lastPathComponent)")
        } catch {
            showNotice("导出失败: \(error.localizedDescription)", isError: true)
        }
    }

    func openConfigDirectory() {
        try? FileManager.default.createDirectory(at: configStore.baseDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(configStore.baseDirectory)
    }

    func showNotice(_ text: String, isError: Bool = false) {
        statusNotice = text
        statusNoticeIsError = isError
        Task {
            try? await Task.sleep(for: .seconds(isError ? 5 : 3))
            if statusNotice == text {
                statusNotice = nil
                statusNoticeIsError = false
            }
        }
    }
}
