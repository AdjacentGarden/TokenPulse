#!/usr/bin/env node
import { ConfigStore } from './core/configStore.js';
import { UsageCollector } from './core/collector.js';
import { buildDashboardSnapshot } from './core/quotaEngine.js';
import { formatCompact, formatTPS, formatPercent, formatCurrency, formatCurrencyRaw, formatCountdown } from './core/dateAndMath.js';
import { getProviderMeta, inferBrandForModel } from './shared/brandIcons.js';

const args = process.argv.slice(2);
if (args.includes('--help') || args.includes('-h')) {
  console.log(`TokenPulse CLI (Windows / Cross-Platform)
用法:
  node src/cli.js [--range 5h|today|7d|30d|all]
  node src/cli.js --help`);
  process.exit(0);
}

const rangeIdx = args.indexOf('--range');
const rawRange = (rangeIdx >= 0 && args[rangeIdx + 1]) ? args[rangeIdx + 1].toLowerCase() : 'today';
const rangeMap = { '5h': 'fiveHours', '5hours': 'fiveHours', today: 'today', '1d': 'today', '7d': 'sevenDays', week: 'sevenDays', '30d': 'thirtyDays', month: 'thirtyDays', all: 'all' };
const timeRange = rangeMap[rawRange] || 'today';
const rangeLabels = { fiveHours: '5小时', today: '今日', sevenDays: '7天', thirtyDays: '30天', all: '全部' };

const store = new ConfigStore();
const config = store.load();
const collector = new UsageCollector(store.cachePath);

const t0 = Date.now();
const output = await collector.collectAll(config, Date.now());
const elapsedMs = Date.now() - t0;

const snap = buildDashboardSnapshot({
  events: output.events,
  liveSnapshots: output.liveSnapshots,
  config,
  timeRange,
  diagnostics: output.diagnostics
});

console.log(`TokenPulse (Cross-Platform) · ${rangeLabels[timeRange]}统计 (扫描耗时 ${elapsedMs}ms)`);
console.log('============================================================');
const reqStr = snap.hasUnknownRequestCount ? `${snap.totalRequests}+ 次调用` : `${snap.totalRequests} 次调用`;
console.log(`总消耗(含缓存读): ${formatCompact(snap.totalTotals.totalTokens)} tokens | 净消耗(不含缓存读): ${formatCompact(snap.totalTotals.nonCachedTokens)} tokens | ${reqStr} | API 等效约 ${formatCurrency(snap.totalEstimatedCostUSD, config.showCNY, config.currencyRateCNY)}`);
console.log(`  输入: ${formatCompact(snap.totalTokens.freshInput)} | 输出: ${formatCompact(snap.totalTokens.regularOutput)} | 缓存读: ${formatCompact(snap.totalTokens.cacheRead)} | 缓存写: ${formatCompact(snap.totalTokens.cacheWrite)} | 思考: ${formatCompact(snap.totalTokens.thinking)} | 缓存命中率: ${formatPercent(snap.totalTotals.cacheHitRate * 100)}`);
const act = snap.activity;
const srcSess = act.activeSessionsBySource.length
  ? ` [${act.activeSessionsBySource.map((s) => `${getProviderMeta(s.source).shortName} ${s.count}`).join(' · ')}]`
  : '';
console.log(`  活跃会话(近${act.activeSessionWindowMinutes}m): ${act.activeSessionCount}${srcSess} (${rangeLabels[timeRange]}共 ${act.rangedSessionCount} 会话) | 实时 TPS(近5m): ${formatTPS(act.recentTotalTPS)} (输出 ${formatTPS(act.recentOutputTPS)}) | 活跃均速: ${formatTPS(act.activeRangeTotalTPS)} (峰值 ${formatTPS(act.peakMinuteTotalTPS)})`);

if (snap.overlapWarnings.length > 0) {
  console.log('\n[口径提示]');
  for (const w of snap.overlapWarnings) console.log(`  ! ${w}`);
}

console.log(`\n[按 Plan 套餐与余量（跟随 ${rangeLabels[timeRange]}）]`);
for (const ps of snap.planStatuses) {
  const rTot = ps.rangedTotals || ps.usedTotals;
  const pfx = ps.shortCyclePrefix || '本周期';
  const rSummary = `${rangeLabels[timeRange]} ${formatCompact(rTot.totalTokens)} (净耗 ${formatCompact(rTot.nonCachedTokens)})`;
  let line;
  if (ps.quotaMode === 'liveSynced') {
    const remStr = ps.remainingPercent !== null ? `${ps.remainingPercent.toFixed(1)}%` : 'N/A';
    const tag = ps.hasOverflowCredits ? '实时同步·积分接管中' : '实时同步';
    line = `  - ${ps.plan.name} [${tag}] ${rSummary} | 配额余量 ${remStr}`;
  } else if (ps.quotaMode === 'customBudget') {
    const remStr = ps.remainingPercent !== null ? `${ps.remainingPercent.toFixed(1)}%` : 'N/A';
    line = `  - ${ps.plan.name} [自设预算] ${rSummary} | ${pfx}预算 ${formatCompact(ps.quotaConsumedTokens)}/${formatCompact(ps.plan.tokenLimit)} (余量 ${remStr})`;
  } else {
    line = `  - ${ps.plan.name} [纯统计] ${rSummary}`;
  }
  if (ps.liveSnapshot?.creditBalance !== null && ps.liveSnapshot?.creditBalance !== undefined) {
    line += ` | 余额 ${formatCurrencyRaw(ps.liveSnapshot.creditBalance, ps.liveSnapshot.currency)}`;
  }
  if (ps.quotaMode !== 'usageOnly' && ps.resetsAtMs) line += ` | ${formatCountdown(ps.resetsAtMs, Date.now(), ps.isHardReset)}`;
  if (ps.activity && (ps.activity.activeSessionCount > 0 || ps.activity.rangedSessionCount > 0)) {
    line += ` | 活跃会话 ${ps.activity.activeSessionCount}/${ps.activity.rangedSessionCount} · 实时 ${formatTPS(ps.activity.recentTotalTPS)}`;
  }
  console.log(line);
}

console.log('\n[按来源工具]');
for (const s of snap.sourceSummaries) {
  console.log(`  - ${getProviderMeta(s.source).displayName}: ${formatCompact(s.totals.totalTokens)} (${formatPercent(s.share * 100)}, ${s.requests} 次)`);
}

console.log('\n[Top 模型]');
for (const m of snap.modelSummaries.slice(0, 6)) {
  const brand = getProviderMeta(inferBrandForModel(m.model, m.source));
  console.log(`  - ${m.model} [${brand.shortName} / ${getProviderMeta(m.source).shortName}]: ${formatCompact(m.totals.totalTokens)} (${m.requests} 次)`);
}

console.log('\n[数据源诊断]');
for (const d of snap.diagnostics) {
  console.log(`  - ${d.title}: ${d.statusMessage}`);
}
