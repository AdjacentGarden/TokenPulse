import {
  emptyBreakdown,
  addBreakdown,
  breakdownTotals,
  weightedBreakdownTotal,
  saturatingAdd
} from './dateAndMath.js';
import { PROVIDERS } from '../shared/brandIcons.js';

export const TOKEN_TYPES = [
  { id: 'freshInput', shortLabel: '输入', displayName: '输入 Input', accent: '#3B82F6' },
  { id: 'regularOutput', shortLabel: '输出', displayName: '输出 Output', accent: '#10B981' },
  { id: 'cacheRead', shortLabel: '缓存读', displayName: '缓存读取 Cache Read', accent: '#8B5CF6' },
  { id: 'cacheWrite', shortLabel: '缓存写', displayName: '缓存写入 Cache Write', accent: '#F59E0B' },
  { id: 'thinking', shortLabel: '思考', displayName: '思考 Thinking', accent: '#EC4899' }
];

export const QUOTA_WINDOWS = {
  rolling5Hours: '5小时滚动',
  daily: '每日重置',
  weekly: '每周重置',
  monthly: '每月重置',
  total: '总计配额'
};

export function startOfLocalDay(ms) {
  const d = new Date(ms);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

export function rangeStartMs(timeRange, nowMs = Date.now()) {
  const todayStart = startOfLocalDay(nowMs);
  switch (timeRange) {
    case 'fiveHours': return nowMs - 5 * 3600 * 1000;
    case 'today': return todayStart;
    case 'sevenDays': {
      const d = new Date(todayStart);
      d.setDate(d.getDate() - 6);
      return d.getTime();
    }
    case 'thirtyDays': {
      const d = new Date(todayStart);
      d.setDate(d.getDate() - 29);
      return d.getTime();
    }
    case 'all': return null;
    default: return todayStart;
  }
}

export function windowBounds(windowType, nowMs = Date.now()) {
  const d = new Date(nowMs);
  switch (windowType) {
    case 'rolling5Hours':
      return { startMs: nowMs - 5 * 3600 * 1000, resetsAtMs: null };
    case 'daily': {
      const start = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
      const next = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1).getTime();
      return { startMs: start, resetsAtMs: next };
    }
    case 'weekly': {
      const day = (d.getDay() + 6) % 7; // Monday = 0
      const start = new Date(d.getFullYear(), d.getMonth(), d.getDate() - day).getTime();
      const next = new Date(d.getFullYear(), d.getMonth(), d.getDate() - day + 7).getTime();
      return { startMs: start, resetsAtMs: next };
    }
    case 'monthly': {
      const start = new Date(d.getFullYear(), d.getMonth(), 1).getTime();
      const next = new Date(d.getFullYear(), d.getMonth() + 1, 1).getTime();
      return { startMs: start, resetsAtMs: next };
    }
    case 'total':
    default:
      return { startMs: null, resetsAtMs: null };
  }
}

export function planMatchesEvent(plan, ev) {
  if (Array.isArray(plan.sources) && plan.sources.length > 0 && !plan.sources.includes(ev.source)) {
    return false;
  }
  const kws = Array.isArray(plan.modelKeywords) ? plan.modelKeywords.filter((k) => k && k.trim()) : [];
  if (kws.length === 0) return true;
  const lowerModel = String(ev.model || '').toLowerCase();
  return kws.some((k) => lowerModel.includes(k.trim().toLowerCase()));
}

function summarizeModels(events) {
  const map = new Map();
  for (const ev of events) {
    const key = `${ev.source}::${ev.model}`;
    const entry = map.get(key) || {
      id: key,
      source: ev.source,
      model: ev.model,
      category: ev.category,
      tokens: emptyBreakdown(),
      requests: 0,
      hasUnknownRequestCount: false,
      estimatedCostUSD: 0
    };
    entry.tokens = addBreakdown(entry.tokens, ev.tokens);
    if (ev.requestCount !== null && ev.requestCount !== undefined) {
      entry.requests = saturatingAdd(entry.requests, ev.requestCount);
    } else {
      entry.hasUnknownRequestCount = true;
    }
    entry.estimatedCostUSD += ev.estimatedCostUSD || 0;
    map.set(key, entry);
  }
  return Array.from(map.values())
    .map((m) => ({ ...m, totals: breakdownTotals(m.tokens) }))
    .sort((a, b) => b.totals.totalTokens - a.totals.totalTokens);
}

function summarizeSources(events, grandTotal) {
  const map = new Map();
  for (const ev of events) {
    const entry = map.get(ev.source) || {
      source: ev.source,
      tokens: emptyBreakdown(),
      requests: 0,
      hasUnknownRequestCount: false,
      estimatedCostUSD: 0
    };
    entry.tokens = addBreakdown(entry.tokens, ev.tokens);
    if (ev.requestCount !== null && ev.requestCount !== undefined) {
      entry.requests = saturatingAdd(entry.requests, ev.requestCount);
    } else {
      entry.hasUnknownRequestCount = true;
    }
    entry.estimatedCostUSD += ev.estimatedCostUSD || 0;
    map.set(ev.source, entry);
  }
  return Array.from(map.values())
    .map((s) => {
      const totals = breakdownTotals(s.tokens);
      return { ...s, totals, share: grandTotal > 0 ? totals.totalTokens / grandTotal : 0 };
    })
    .sort((a, b) => b.totals.totalTokens - a.totals.totalTokens);
}

function summarizeCategories(events, grandTotal) {
  const map = new Map();
  for (const ev of events) {
    const entry = map.get(ev.category) || { category: ev.category, tokens: emptyBreakdown(), requests: 0, estimatedCostUSD: 0 };
    entry.tokens = addBreakdown(entry.tokens, ev.tokens);
    entry.requests = saturatingAdd(entry.requests, ev.requestCount ?? 0);
    entry.estimatedCostUSD += ev.estimatedCostUSD || 0;
    map.set(ev.category, entry);
  }
  return Array.from(map.values())
    .map((c) => {
      const totals = breakdownTotals(c.tokens);
      return { ...c, totals, share: grandTotal > 0 ? totals.totalTokens / grandTotal : 0 };
    })
    .sort((a, b) => b.totals.totalTokens - a.totals.totalTokens);
}

export function computeActivityMetrics(allEvents, rangedEvents, nowMs = Date.now(), activeSessionWindowMinutes = 15, recentTPSWindowSeconds = 300) {
  const futureCap = nowMs + 300_000;
  const activeStartMs = nowMs - activeSessionWindowMinutes * 60_000;
  const recentStartMs = nowMs - recentTPSWindowSeconds * 1000;

  const activeSessionKeys = new Set();
  const activePerSource = new Map();
  let recentBreakdown = emptyBreakdown();

  for (const ev of allEvents) {
    if (ev.isDailyAggregate) continue;
    if (ev.timestampMs > futureCap) continue;
    if (ev.timestampMs >= recentStartMs) {
      recentBreakdown = addBreakdown(recentBreakdown, ev.tokens);
    }
    if (ev.timestampMs >= activeStartMs) {
      const sid = typeof ev.sessionID === 'string' ? ev.sessionID.trim() : '';
      if (sid) {
        activeSessionKeys.add(`${ev.source}::${sid}`);
        if (!activePerSource.has(ev.source)) activePerSource.set(ev.source, new Set());
        activePerSource.get(ev.source).add(sid);
      }
    }
  }

  const rangedSessionKeys = new Set();
  const minuteBuckets = new Map();
  let rangedPerCall = emptyBreakdown();

  for (const ev of rangedEvents) {
    if (ev.isDailyAggregate) continue;
    rangedPerCall = addBreakdown(rangedPerCall, ev.tokens);
    const sid = typeof ev.sessionID === 'string' ? ev.sessionID.trim() : '';
    if (sid) rangedSessionKeys.add(`${ev.source}::${sid}`);
    const minKey = Math.floor(ev.timestampMs / 60_000);
    const tot = breakdownTotals(ev.tokens);
    const cur = minuteBuckets.get(minKey) || { total: 0, net: 0, output: 0 };
    cur.total = saturatingAdd(cur.total, tot.totalTokens);
    cur.net = saturatingAdd(cur.net, tot.nonCachedTokens);
    cur.output = saturatingAdd(cur.output, tot.totalOutput);
    minuteBuckets.set(minKey, cur);
  }

  const activeMinutesInRange = minuteBuckets.size;
  const activeSec = activeMinutesInRange * 60;
  let peakTotal = 0;
  let peakNet = 0;
  let peakOutput = 0;
  for (const b of minuteBuckets.values()) {
    if (b.total > peakTotal) peakTotal = b.total;
    if (b.net > peakNet) peakNet = b.net;
    if (b.output > peakOutput) peakOutput = b.output;
  }

  const recentTot = breakdownTotals(recentBreakdown);
  const rangedTot = breakdownTotals(rangedPerCall);
  const recentWin = Math.max(1, recentTPSWindowSeconds);
  const activeSessionsBySource = Array.from(activePerSource.entries())
    .map(([source, set]) => ({ source, count: set.size }))
    .sort((a, b) => (b.count !== a.count ? b.count - a.count : a.source.localeCompare(b.source)));

  return {
    activeSessionWindowMinutes,
    recentTPSWindowSeconds,
    activeSessionCount: activeSessionKeys.size,
    rangedSessionCount: rangedSessionKeys.size,
    activeSessionsBySource,
    activeMinutesInRange,
    recentTotalTPS: recentTot.totalTokens / recentWin,
    recentNetTPS: recentTot.nonCachedTokens / recentWin,
    recentOutputTPS: recentTot.totalOutput / recentWin,
    activeRangeTotalTPS: activeSec > 0 ? rangedTot.totalTokens / activeSec : 0,
    activeRangeNetTPS: activeSec > 0 ? rangedTot.nonCachedTokens / activeSec : 0,
    activeRangeOutputTPS: activeSec > 0 ? rangedTot.totalOutput / activeSec : 0,
    peakMinuteTotalTPS: peakTotal / 60,
    peakMinuteNetTPS: peakNet / 60,
    peakMinuteOutputTPS: peakOutput / 60
  };
}

export function computePlanStatus(plan, allEvents, liveSnapshots, nowMs = Date.now(), rangedEvents = null) {
  const hasKeywords = Array.isArray(plan.modelKeywords) && plan.modelKeywords.some((k) => k && k.trim());
  const canInheritLive = Array.isArray(plan.sources) && plan.sources.length === 1 && !hasKeywords;
  let matchedSnapshot = null;

  if (canInheritLive) {
    const src = plan.sources[0];
    const candidates = liveSnapshots.filter((s) => s.source === src);
    if (candidates.length > 0) {
      const defaultPool = candidates.filter((s) => !s.profileID || s.profileID === '.codex' || s.profileID === '.trae');
      const pool = defaultPool.length > 0 ? defaultPool : candidates;
      matchedSnapshot = [...pool].sort((a, b) => b.capturedAtMs - a.capturedAtMs)[0];
    }
  }

  let activeLivePct = null;
  let activeLiveWindowMin = null;
  let activeLiveResetsAtMs = null;
  let effectiveWindowLabel = QUOTA_WINDOWS[plan.window] || plan.window;

  if (matchedSnapshot) {
    const primaryActive = matchedSnapshot.primaryResetsAtMs === null || matchedSnapshot.primaryResetsAtMs > nowMs;
    const secondaryActive = matchedSnapshot.secondaryResetsAtMs === null || matchedSnapshot.secondaryResetsAtMs > nowMs;
    if (primaryActive && matchedSnapshot.primaryUsedPercent !== null) {
      activeLivePct = matchedSnapshot.primaryUsedPercent;
      activeLiveWindowMin = matchedSnapshot.primaryWindowMinutes;
      activeLiveResetsAtMs = matchedSnapshot.primaryResetsAtMs;
    }
    if (secondaryActive && matchedSnapshot.secondaryUsedPercent !== null) {
      if (activeLivePct === null || matchedSnapshot.secondaryUsedPercent > activeLivePct) {
        activeLivePct = matchedSnapshot.secondaryUsedPercent;
        activeLiveWindowMin = matchedSnapshot.secondaryWindowMinutes;
        activeLiveResetsAtMs = matchedSnapshot.secondaryResetsAtMs;
      }
    }
    if (activeLiveWindowMin && activeLiveWindowMin > 0) {
      if (activeLiveWindowMin >= 10080 && activeLiveWindowMin % 10080 === 0) effectiveWindowLabel = `${activeLiveWindowMin / 10080}周限流窗`;
      else if (activeLiveWindowMin >= 1440 && activeLiveWindowMin % 1440 === 0) effectiveWindowLabel = `${activeLiveWindowMin / 1440}天限流窗`;
      else if (activeLiveWindowMin >= 60) effectiveWindowLabel = `${Math.floor(activeLiveWindowMin / 60)}小时限流窗`;
      else effectiveWindowLabel = `${activeLiveWindowMin}分钟限流窗`;
    }
  }

  let bounds = windowBounds(plan.window, nowMs);
  let isHardReset = plan.window !== 'rolling5Hours' && plan.window !== 'total';
  if (activeLiveResetsAtMs && activeLiveWindowMin && activeLiveWindowMin > 0) {
    bounds = { startMs: activeLiveResetsAtMs - activeLiveWindowMin * 60 * 1000, resetsAtMs: activeLiveResetsAtMs };
    isHardReset = true;
  }

  const futureCap = nowMs + 300_000;
  const matched = allEvents.filter((ev) => {
    if (!planMatchesEvent(plan, ev)) return false;
    if (plan.window === 'rolling5Hours' && !isHardReset && ev.isDailyAggregate) return false;
    if (bounds.startMs !== null) {
      return ev.timestampMs >= bounds.startMs && ev.timestampMs <= futureCap;
    }
    return true;
  });

  let usedTokens = emptyBreakdown();
  let todayTokens = emptyBreakdown();
  const todayStart = startOfLocalDay(nowMs);
  for (const ev of allEvents) {
    if (planMatchesEvent(plan, ev) && ev.timestampMs >= todayStart && ev.timestampMs <= futureCap) {
      todayTokens = addBreakdown(todayTokens, ev.tokens);
    }
  }
  let cost = 0;
  let requests = 0;
  let hasUnknownRequestCount = false;
  let earliestMs = null;

  for (const ev of matched) {
    usedTokens = addBreakdown(usedTokens, ev.tokens);
    cost += ev.estimatedCostUSD || 0;
    if (ev.requestCount !== null && ev.requestCount !== undefined) {
      requests = saturatingAdd(requests, ev.requestCount);
    } else {
      hasUnknownRequestCount = true;
    }
    if (earliestMs === null || ev.timestampMs < earliestMs) earliestMs = ev.timestampMs;
  }

  let shortCyclePrefix = '本窗口';
  if (activeLiveWindowMin && activeLiveWindowMin > 0) {
    if (activeLiveWindowMin >= 10080) shortCyclePrefix = '本周';
    else if (activeLiveWindowMin >= 1440) shortCyclePrefix = `${Math.floor(activeLiveWindowMin / 1440)}天`;
    else if (activeLiveWindowMin >= 60) shortCyclePrefix = `${Math.floor(activeLiveWindowMin / 60)}h`;
    else shortCyclePrefix = `${activeLiveWindowMin}m`;
  } else {
    const pMap = { rolling5Hours: '5h', daily: '今日', weekly: '本周', monthly: '本月', total: '累计' };
    shortCyclePrefix = pMap[plan.window] || '本窗口';
  }

  let resetsAtMs = bounds.resetsAtMs;
  if (plan.window === 'rolling5Hours' && !isHardReset && earliestMs !== null) {
    resetsAtMs = earliestMs + 5 * 3600 * 1000;
  }

  const quotaConsumedTokens = weightedBreakdownTotal(usedTokens, plan.cacheReadWeight ?? 0);
  let quotaMode = 'usageOnly';
  let usedPercent = null;
  let remainingPercent = null;
  let remainingTokens = null;

  if (activeLivePct !== null) {
    quotaMode = 'liveSynced';
    usedPercent = Math.max(0, Math.min(100, activeLivePct));
    remainingPercent = Math.max(0, 100 - usedPercent);
    if (activeLiveResetsAtMs) {
      resetsAtMs = activeLiveResetsAtMs;
      isHardReset = true;
    }
  } else if (matchedSnapshot && matchedSnapshot.creditLimit > 0 && matchedSnapshot.creditUsed !== null) {
    quotaMode = 'liveSynced';
    usedPercent = Math.max(0, Math.min(100, (matchedSnapshot.creditUsed / matchedSnapshot.creditLimit) * 100));
    remainingPercent = Math.max(0, 100 - usedPercent);
  } else if (plan.tokenLimit && plan.tokenLimit > 0) {
    quotaMode = 'customBudget';
    usedPercent = Math.min(100, (quotaConsumedTokens / plan.tokenLimit) * 100);
    remainingPercent = Math.max(0, 100 - usedPercent);
    remainingTokens = Math.max(0, plan.tokenLimit - quotaConsumedTokens);
  } else if (matchedSnapshot && matchedSnapshot.creditBalance !== null) {
    quotaMode = 'liveSynced';
  }

  const hasOverflowCredits = Boolean(
    matchedSnapshot && matchedSnapshot.supportsOverflowCredits && (matchedSnapshot.creditBalance ?? 0) > 0 && (usedPercent ?? 0) >= 99.5
  );
  const warnThresh = (plan.warningThreshold ?? 0.8) * 100;
  const isCritical = usedPercent !== null && !hasOverflowCredits && usedPercent >= 95;
  const isWarning = usedPercent !== null && !hasOverflowCredits && usedPercent >= warnThresh && usedPercent < 95;

  // Usage metrics following the active top-right TimeRangeFilter
  const matchedRanged = (rangedEvents || matched).filter((ev) => planMatchesEvent(plan, ev));
  let rangedTokens = emptyBreakdown();
  let rangedCost = 0;
  let rangedRequests = 0;
  let rangedHasUnknownRequestCount = false;
  for (const ev of matchedRanged) {
    rangedTokens = addBreakdown(rangedTokens, ev.tokens);
    rangedCost += ev.estimatedCostUSD || 0;
    if (ev.requestCount !== null && ev.requestCount !== undefined) rangedRequests = saturatingAdd(rangedRequests, ev.requestCount);
    else rangedHasUnknownRequestCount = true;
  }

  const planAllMatched = allEvents.filter((ev) => planMatchesEvent(plan, ev));
  const activity = computeActivityMetrics(planAllMatched, matchedRanged, nowMs);

  return {
    id: plan.id,
    plan,
    quotaMode,
    isLiveSynced: quotaMode === 'liveSynced',
    windowStartMs: bounds.startMs,
    resetsAtMs,
    isHardReset,
    effectiveWindowLabel,
    shortCyclePrefix,
    usedTokens,
    usedTotals: breakdownTotals(usedTokens),
    rangedTokens,
    rangedTotals: breakdownTotals(rangedTokens),
    rangedRequestCount: rangedRequests,
    rangedHasUnknownRequestCount,
    rangedEstimatedCostUSD: rangedCost,
    rangedTopModels: summarizeModels(matchedRanged).slice(0, 3),
    todayTokens,
    todayTotals: breakdownTotals(todayTokens),
    quotaConsumedTokens,
    remainingTokens,
    usedPercent,
    remainingPercent,
    requestCount: requests,
    hasUnknownRequestCount,
    estimatedCostUSD: cost,
    liveSnapshot: matchedSnapshot,
    hasOverflowCredits,
    isWarning,
    isCritical,
    topModels: summarizeModels(matched).slice(0, 3),
    activity
  };
}

function makeBuckets(timeRange, events, nowMs) {
  const pad2 = (n) => String(n).padStart(2, '0');
  const fmtHour = (ms) => `${pad2(new Date(ms).getHours())}:00`;
  const fmtDay = (ms, withYear = false) => {
    const d = new Date(ms);
    const md = `${pad2(d.getMonth() + 1)}/${pad2(d.getDate())}`;
    return withYear ? `${String(d.getFullYear()).slice(-2)}/${md}` : md;
  };

  const raw = [];
  const todayStart = startOfLocalDay(nowMs);

  if (timeRange === 'fiveHours') {
    const d = new Date(nowMs);
    d.setMinutes(0, 0, 0);
    const curHour = d.getTime();
    for (let off = 5; off >= 0; off -= 1) {
      const start = curHour - off * 3600_000;
      raw.push({ start, end: start + 3600_000, label: fmtHour(start) });
    }
  } else if (timeRange === 'today') {
    const hoursElapsed = Math.max(1, Math.ceil((nowMs - todayStart) / 3600_000));
    const stepH = hoursElapsed > 12 ? 2 : 1;
    let cursor = todayStart;
    const cap = nowMs + 300_000;
    while (cursor < cap && raw.length < 24) {
      const next = cursor + stepH * 3600_000;
      raw.push({ start: cursor, end: next, label: fmtHour(cursor) });
      cursor = next;
    }
  } else if (timeRange === 'sevenDays') {
    for (let off = 6; off >= 0; off -= 1) {
      const s = new Date(todayStart); s.setDate(s.getDate() - off);
      const e = new Date(s.getTime()); e.setDate(e.getDate() + 1);
      raw.push({ start: s.getTime(), end: e.getTime(), label: fmtDay(s.getTime()) });
    }
  } else if (timeRange === 'thirtyDays') {
    const ws = new Date(todayStart); ws.setDate(ws.getDate() - 29);
    const we = new Date(todayStart); we.setDate(we.getDate() + 1);
    let cursor = ws.getTime();
    for (let i = 0; i < 10 && cursor < we.getTime(); i += 1) {
      const next = new Date(cursor); next.setDate(next.getDate() + 3);
      const clamped = Math.min(next.getTime(), we.getTime());
      raw.push({ start: cursor, end: clamped, label: fmtDay(cursor) });
      cursor = clamped;
    }
  } else {
    const we = new Date(todayStart); we.setDate(we.getDate() + 1);
    const minTs = events.length ? Math.min(...events.map((e) => e.timestampMs)) : todayStart - 13 * 86400_000;
    const earliest = startOfLocalDay(minTs);
    const totalDays = Math.max(1, Math.round((we.getTime() - earliest) / 86400_000));
    const bucketCount = Math.min(12, totalDays);
    const span = (we.getTime() - earliest) / bucketCount;
    const withYear = totalDays > 300;
    for (let i = 0; i < bucketCount; i += 1) {
      const start = earliest + i * span;
      const end = i === bucketCount - 1 ? we.getTime() : earliest + (i + 1) * span;
      raw.push({ start, end, label: fmtDay(start, withYear) });
    }
  }

  const seen = new Map();
  return raw.map((b) => {
    const c = seen.get(b.label) || 0;
    seen.set(b.label, c + 1);
    return { ...b, label: c === 0 ? b.label : `${b.label}*` };
  });
}

export function buildDashboardSnapshot({ events, liveSnapshots, config, timeRange = 'today', diagnostics = [], nowMs = Date.now() }) {
  const rStart = rangeStartMs(timeRange, nowMs);
  const todayStart = startOfLocalDay(nowMs);
  const futureCap = nowMs + 300_000;

  const rangedEvents = rStart !== null
    ? events.filter((ev) => !(timeRange === 'fiveHours' && ev.isDailyAggregate) && ev.timestampMs >= rStart && ev.timestampMs <= futureCap)
    : events;
  const todayEvents = events.filter((ev) => ev.timestampMs >= todayStart && ev.timestampMs <= futureCap);

  let totalTokens = emptyBreakdown();
  let totalCost = 0;
  let totalRequests = 0;
  let hasUnknownRequestCount = false;
  for (const ev of rangedEvents) {
    totalTokens = addBreakdown(totalTokens, ev.tokens);
    totalCost += ev.estimatedCostUSD || 0;
    if (ev.requestCount !== null && ev.requestCount !== undefined) totalRequests = saturatingAdd(totalRequests, ev.requestCount);
    else hasUnknownRequestCount = true;
  }

  let todayTokens = emptyBreakdown();
  let todayCost = 0;
  let todayRequests = 0;
  for (const ev of todayEvents) {
    todayTokens = addBreakdown(todayTokens, ev.tokens);
    todayCost += ev.estimatedCostUSD || 0;
    todayRequests = saturatingAdd(todayRequests, ev.requestCount ?? 0);
  }

  const enabledPlans = (config.plans || []).filter((p) => p.enabled !== false);
  const planStatuses = enabledPlans.map((p) => computePlanStatus(p, events, liveSnapshots, nowMs, rangedEvents));

  // Append standalone API balance snapshots
  const coveredSources = new Set(
    enabledPlans.filter((p) => p.sources.length === 1 && (!p.modelKeywords || p.modelKeywords.length === 0)).map((p) => p.sources[0])
  );
  for (const snap of liveSnapshots) {
    const meta = PROVIDERS[snap.source];
    if (meta?.isLocal) continue;
    if (!coveredSources.has(snap.source) || snap.accountID) {
      const vID = `live-api-${snap.accountID || snap.source}`;
      if (!planStatuses.some((ps) => ps.id === vID)) {
        const matched = rangedEvents.filter((e) => e.source === snap.source);
        let used = emptyBreakdown();
        let cost = 0;
        let reqs = 0;
        let unk = false;
        for (const ev of matched) {
          used = addBreakdown(used, ev.tokens);
          cost += ev.estimatedCostUSD || 0;
          if (ev.requestCount !== null && ev.requestCount !== undefined) reqs = saturatingAdd(reqs, ev.requestCount);
          else unk = true;
        }
        let usedPct = snap.primaryUsedPercent;
        if (usedPct === null && snap.creditLimit > 0 && snap.creditUsed !== null) {
          usedPct = Math.max(0, Math.min(100, (snap.creditUsed / snap.creditLimit) * 100));
        }
        const remPct = usedPct !== null ? Math.max(0, 100 - usedPct) : null;
        const isCrit = usedPct !== null && !snap.supportsOverflowCredits && usedPct >= 95;
        const isWarn = usedPct !== null && !snap.supportsOverflowCredits && usedPct >= 80 && usedPct < 95;
        planStatuses.push({
          id: vID,
          plan: {
            id: vID,
            name: snap.planLabel,
            tier: 'apiPayAsYouGo',
            sources: [snap.source],
            modelKeywords: [],
            window: 'monthly',
            tokenLimit: null,
            cacheReadWeight: 0,
            warningThreshold: 0.8,
            enabled: true,
            accentHex: meta?.accent || '#EC4899'
          },
          quotaMode: 'liveSynced',
          isLiveSynced: true,
          windowStartMs: rStart,
          resetsAtMs: snap.primaryResetsAtMs,
          isHardReset: true,
          effectiveWindowLabel: snap.note || 'API 实时同步',
          shortCyclePrefix: 'API',
          usedTokens: used,
          usedTotals: breakdownTotals(used),
          rangedTokens: used,
          rangedTotals: breakdownTotals(used),
          rangedRequestCount: reqs,
          rangedHasUnknownRequestCount: unk,
          rangedEstimatedCostUSD: snap.creditUsed ?? cost,
          rangedTopModels: summarizeModels(matched).slice(0, 3),
          todayTokens: emptyBreakdown(),
          todayTotals: breakdownTotals(emptyBreakdown()),
          quotaConsumedTokens: breakdownTotals(used).nonCachedTokens,
          remainingTokens: null,
          usedPercent: usedPct,
          remainingPercent: remPct,
          requestCount: reqs,
          hasUnknownRequestCount: unk,
          estimatedCostUSD: snap.creditUsed ?? cost,
          liveSnapshot: snap,
          hasOverflowCredits: false,
          isWarning: isWarn,
          isCritical: isCrit,
          topModels: summarizeModels(matched).slice(0, 3),
          activity: computeActivityMetrics(events.filter((e) => e.source === snap.source), matched, nowMs)
        });
      }
    }
  }

  // Overlap warnings
  const overlapWarnings = [];
  const enabledAccs = (config.apiAccounts || []).filter((a) => a.enabled !== false);
  const oaiCount = enabledAccs.filter((a) => a.provider === 'openAIAdmin').length;
  const antCount = enabledAccs.filter((a) => a.provider === 'anthropicAdmin').length;
  if (oaiCount > 1) overlapWarnings.push(`检测到 ${oaiCount} 个 OpenAI Admin 账号，若属于同一组织会导致组织报表重复累加。`);
  if (antCount > 1) overlapWarnings.push(`检测到 ${antCount} 个 Anthropic Admin 账号，若属于同一组织会导致组织报表重复累加。`);
  if (antCount > 0 && (config.enabledLocalSources || []).includes('claudeCode')) {
    overlapWarnings.push('同时启用了本地 Claude Code 与 Anthropic Admin API：若使用同一组织 API Key，总计可能存在重叠。');
  }

  const totalTotals = breakdownTotals(totalTokens);
  const todayTotals = breakdownTotals(todayTokens);

  const buckets = makeBuckets(timeRange, rangedEvents, nowMs);
  const timeSeriesByType = buckets.map((b) => {
    let agg = emptyBreakdown();
    for (const ev of rangedEvents) {
      if (ev.timestampMs >= b.start && ev.timestampMs < b.end) agg = addBreakdown(agg, ev.tokens);
    }
    return {
      label: b.label,
      startMs: b.start,
      segments: TOKEN_TYPES.map((t) => ({ key: t.id, label: t.shortLabel, accent: t.accent, tokens: agg[t.id] || 0 }))
    };
  });

  const nameCounts = new Map();
  const planLabels = new Map();
  for (const p of enabledPlans) {
    const c = (nameCounts.get(p.name) || 0) + 1;
    nameCounts.set(p.name, c);
    planLabels.set(p.id, c === 1 ? p.name : `${p.name} #${c}`);
  }
  const timeSeriesByPlan = buckets.map((b) => {
    const bEvs = rangedEvents.filter((ev) => ev.timestampMs >= b.start && ev.timestampMs < b.end);
    return {
      label: b.label,
      startMs: b.start,
      segments: enabledPlans.map((p) => {
        const sum = bEvs.filter((e) => planMatchesEvent(p, e)).reduce((acc, e) => saturatingAdd(acc, breakdownTotals(e.tokens).totalTokens), 0);
        return { key: p.id, label: planLabels.get(p.id), accent: p.accentHex || '#4F8BFF', tokens: sum };
      })
    };
  });

  const quotaPlans = planStatuses.filter((ps) => ps.remainingPercent !== null);
  const activeQuotaPlans = quotaPlans.filter((ps) => ps.isLiveSynced || ps.requestCount > 0);
  const pool = activeQuotaPlans.length ? activeQuotaPlans : quotaPlans;
  const headlinePlan = pool.length
    ? pool.reduce((best, cur) => (cur.remainingPercent < best.remainingPercent ? cur : best), pool[0])
    : null;

  return {
    generatedAtMs: nowMs,
    timeRange,
    totalTokens,
    totalTotals,
    todayTokens,
    todayTotals,
    totalRequests,
    hasUnknownRequestCount,
    todayRequests,
    totalEstimatedCostUSD: totalCost,
    todayEstimatedCostUSD: todayCost,
    planStatuses,
    sourceSummaries: summarizeSources(rangedEvents, totalTotals.totalTokens),
    modelSummaries: summarizeModels(rangedEvents),
    categorySummaries: summarizeCategories(rangedEvents, totalTotals.totalTokens),
    timeSeriesByType,
    timeSeriesByPlan,
    diagnostics,
    overlapWarnings,
    headlineRemainingPercent: headlinePlan ? headlinePlan.remainingPercent : null,
    headlinePlanID: headlinePlan ? headlinePlan.id : null,
    headlinePlanName: headlinePlan ? headlinePlan.plan.name : null,
    activity: computeActivityMetrics(events, rangedEvents, nowMs)
  };
}
