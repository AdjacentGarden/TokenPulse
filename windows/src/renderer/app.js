import { PROVIDERS, SUPPORTED_LOCAL_SOURCES, getProviderMeta, inferBrandForModel, renderBrandIconSVG } from '../shared/brandIcons.js';

const RANGES = [
  { id: 'fiveHours', label: '5小时' },
  { id: 'today', label: '今日' },
  { id: 'sevenDays', label: '7天' },
  { id: 'thirtyDays', label: '30天' },
  { id: 'all', label: '全部' }
];

const TOKEN_TYPES = [
  { id: 'freshInput', short: '输入', accent: '#3B82F6' },
  { id: 'regularOutput', short: '输出', accent: '#10B981' },
  { id: 'cacheRead', short: '缓存读', accent: '#8B5CF6' },
  { id: 'cacheWrite', short: '缓存写', accent: '#F59E0B' },
  { id: 'thinking', short: '思考', accent: '#EC4899' }
];

const CATEGORY_META = {
  codingAgent: { name: 'Agent 编程', accent: '#4F8BFF' },
  reasoning: { name: '深度思考/推理', accent: '#EC4899' },
  fastChat: { name: '轻量/Flash', accent: '#10B981' },
  general: { name: '通用对话/API', accent: '#F59E0B' }
};

const API_PROVIDERS = [
  { id: 'openRouter', name: 'OpenRouter', source: 'openRouter', baseURL: 'https://openrouter.ai', hint: 'sk-or-v1-...' },
  { id: 'deepSeek', name: 'DeepSeek', source: 'deepSeek', baseURL: 'https://api.deepseek.com', hint: 'sk-...' },
  { id: 'openAIAdmin', name: 'OpenAI (Admin Key)', source: 'openAIAPI', baseURL: 'https://api.openai.com', hint: 'sk-admin-...' },
  { id: 'anthropicAdmin', name: 'Anthropic (Admin Key)', source: 'anthropicAPI', baseURL: 'https://api.anthropic.com', hint: 'sk-ant-admin...' }
];

const state = {
  config: null,
  snapshot: null,
  presets: [],
  isRefreshing: false,
  platform: 'win32',
  activeTab: 'plans',
  selectedCategory: null,
  trendMode: 'byType',
  expandedPlans: new Set(),
  notice: null
};

// Unified IPC (Electron) or Fetch (Local Web mode) bridge
const bridge = window.tokenPulseAPI || {
  getState: async () => (await fetch('/api/state')).json(),
  setRange: async (range) => (await fetch('/api/range', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ range }) })).json(),
  refresh: async (forceFull = false) => (await fetch('/api/refresh', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ forceFull }) })).json(),
  saveConfig: async (config, opts = {}) => (await fetch('/api/config', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ config, opts }) })).json(),
  exportCSV: async () => (await fetch('/api/export-csv', { method: 'POST' })).json(),
  openConfigDir: async () => ({ ok: false }),
  quit: () => window.close(),
  onState: null
};

function esc(s) {
  return String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

function fmtCompact(v) {
  const abs = Math.abs(v || 0);
  const sign = v < 0 ? '-' : '';
  if (abs >= 1e9) return `${sign}${(abs / 1e9).toFixed(2)}B`;
  if (abs >= 1e6) return `${sign}${(abs / 1e6).toFixed(2)}M`;
  if (abs >= 1e4) return `${sign}${(abs / 1e3).toFixed(1)}K`;
  if (abs >= 1e3) return `${sign}${(abs / 1e3).toFixed(2)}K`;
  return `${Math.trunc(v || 0)}`;
}

function fmtTPS(v) {
  if (!Number.isFinite(v) || v <= 0) return '0/s';
  if (v >= 1e6) return `${(v / 1e6).toFixed(2)}M/s`;
  if (v >= 1e3) return `${(v / 1e3).toFixed(1)}K/s`;
  if (v >= 10) return `${Math.round(v)}/s`;
  return `${v.toFixed(1)}/s`;
}

function fmtPct(v, d = 1) {
  return `${(Number.isFinite(v) ? v : 0).toFixed(d)}%`;
}

function fmtMoney(usd) {
  const safe = Number.isFinite(usd) ? usd : 0;
  if (state.config?.showCNY) return `¥${(safe * (state.config.currencyRateCNY || 7.25)).toFixed(2)}`;
  return `$${safe.toFixed(2)}`;
}

function fmtRawCurrency(amount, currency = 'USD') {
  const safe = Number.isFinite(amount) ? amount : 0;
  const cur = String(currency).toUpperCase();
  if (cur === 'CNY' || cur === 'RMB') return `¥${safe.toFixed(2)}`;
  if (cur === 'USD') return `$${safe.toFixed(2)}`;
  if (cur === 'CREDITS') return safe >= 1000 ? `${(safe / 1000).toFixed(1)}K 积分` : `${safe.toFixed(1)} 积分`;
  return `${safe.toFixed(2)} ${cur}`;
}

function fmtCountdown(targetMs, isHardReset = true) {
  const deltaSec = Math.floor((targetMs - Date.now()) / 1000);
  const verb = isHardReset ? '后重置' : '后滑出最早记录';
  if (deltaSec <= 0) return isHardReset ? '即将重置' : '即将滑出';
  const days = Math.floor(deltaSec / 86400);
  const hours = Math.floor((deltaSec % 86400) / 3600);
  const mins = Math.floor((deltaSec % 3600) / 60);
  const span = days > 0 ? `${days}天 ${hours}小时` : (hours > 0 ? `${hours}小时 ${mins}分` : `${Math.max(1, mins)}分钟`);
  if (isHardReset) {
    const dt = new Date(targetMs);
    const hh = String(dt.getHours()).padStart(2, '0');
    const mm = String(dt.getMinutes()).padStart(2, '0');
    const stamp = days > 0 ? `${String(dt.getMonth() + 1).padStart(2, '0')}/${String(dt.getDate()).padStart(2, '0')} ${hh}:${mm}` : `${hh}:${mm}`;
    return `${span}${verb} (${stamp})`;
  }
  return `约 ${span}${verb}`;
}

function showNotice(text, isError = false) {
  state.notice = { text, isError };
  render();
  setTimeout(() => {
    if (state.notice?.text === text) {
      state.notice = null;
      render();
    }
  }, isError ? 5000 : 3000);
}

function applyPayload(payload) {
  if (!payload) return;
  if (payload.config) state.config = payload.config;
  if (payload.snapshot) state.snapshot = payload.snapshot;
  if (payload.presets) state.presets = payload.presets;
  if (typeof payload.isRefreshing === 'boolean') state.isRefreshing = payload.isRefreshing;
  if (payload.platform) state.platform = payload.platform;
  render();
}

function renderStackedBar(tokens) {
  const total = Math.max(1, TOKEN_TYPES.reduce((a, t) => a + (tokens[t.id] || 0), 0));
  const segs = TOKEN_TYPES.map((t) => {
    const val = tokens[t.id] || 0;
    if (val <= 0) return '';
    const pct = Math.max(1.5, (val / total) * 100);
    return `<div style="width:${pct}%;background:${t.accent};height:100%;" title="${t.short}: ${fmtCompact(val)}"></div>`;
  }).join('');
  return `<div class="stacked-bar">${segs}</div>`;
}

function renderQuotaRing(ps, rangeLabel, preferNet) {
  const accent = ps.plan.accentHex || '#4F8BFF';
  const rt = ps.rangedTotals || ps.usedTotals;
  const val = preferNet ? rt.nonCachedTokens : rt.totalTokens;
  if (ps.remainingPercent !== null && ps.usedPercent !== null) {
    const ringColor = ps.hasOverflowCredits ? '#3B82F6' : (ps.isCritical ? '#EF4444' : (ps.isWarning ? '#F59E0B' : '#10B981'));
    const r = 20;
    const circ = 2 * Math.PI * r;
    const frac = Math.max(0.02, Math.min(1, ps.remainingPercent / 100));
    const dashOffset = circ * (1 - frac);
    const tip = `${rangeLabel}用量 ${fmtCompact(val)} · 配额余量 ${fmtPct(ps.remainingPercent)}`;
    return `<div class="ring-wrap" title="${esc(tip)}">
      <svg width="48" height="48" viewBox="0 0 48 48">
        <circle cx="24" cy="24" r="${r}" fill="${ringColor}14" stroke="rgba(148,163,184,0.22)" stroke-width="3.5"/>
        <circle cx="24" cy="24" r="${r}" fill="none" stroke="${ringColor}" stroke-width="3.5" stroke-linecap="round"
          stroke-dasharray="${circ}" stroke-dashoffset="${dashOffset}" transform="rotate(-90 24 24)"/>
      </svg>
      <div class="ring-center"><div class="ring-val">${fmtCompact(val)}</div><div class="ring-sub">${esc(rangeLabel)}</div></div>
    </div>`;
  }
  return `<div class="ring-wrap">
    <svg width="48" height="48" viewBox="0 0 48 48">
      <circle cx="24" cy="24" r="22" fill="${accent}24"/>
    </svg>
    <div class="ring-center"><div class="ring-val">${fmtCompact(val)}</div><div class="ring-sub">${esc(rangeLabel)}</div></div>
  </div>`;
}

function renderHeroCard() {
  const s = state.snapshot;
  const c = state.config;
  const preferNet = c.preferNetTokensHeadline === true;
  const mainVal = preferNet ? s.totalTotals.nonCachedTokens : s.totalTotals.totalTokens;
  const rangeLabel = RANGES.find((r) => r.id === s.timeRange)?.label || '今日';
  const headlinePS = s.planStatuses.find((p) => p.id === s.headlinePlanID);

  let rightHeadline = '';
  if (headlinePS) {
    if (headlinePS.hasOverflowCredits && headlinePS.liveSnapshot?.creditBalance != null) {
      rightHeadline = `<div><span class="dot" style="background:#3B82F6"></span> <strong>积分 ${esc(fmtRawCurrency(headlinePS.liveSnapshot.creditBalance, headlinePS.liveSnapshot.currency))}</strong></div>
        <div class="hero-sub">${esc(headlinePS.plan.name)} · 基础已满</div>`;
    } else if (headlinePS.remainingPercent !== null) {
      const col = headlinePS.isCritical ? '#EF4444' : (headlinePS.isWarning ? '#F59E0B' : '#10B981');
      rightHeadline = `<div><span class="dot" style="background:${col}"></span> <strong>余量 ${fmtPct(headlinePS.remainingPercent)}</strong></div>
        <div class="hero-sub">${esc(headlinePS.plan.name)}</div>`;
    }
  }

  const reqLabel = s.hasUnknownRequestCount && s.totalRequests === 0
    ? '含日桶汇总'
    : (s.hasUnknownRequestCount ? `${s.totalRequests}+ 次调用` : `${s.totalRequests} 次调用`);

  const act = s.activity || {
    activeSessionWindowMinutes: 15,
    activeSessionCount: 0,
    rangedSessionCount: 0,
    activeSessionsBySource: [],
    activeMinutesInRange: 0,
    recentTotalTPS: 0,
    recentNetTPS: 0,
    recentOutputTPS: 0,
    activeRangeTotalTPS: 0,
    activeRangeNetTPS: 0,
    activeRangeOutputTPS: 0,
    peakMinuteTotalTPS: 0,
    peakMinuteNetTPS: 0
  };
  const liveTPS = preferNet ? act.recentNetTPS : act.recentTotalTPS;
  const avgTPS = preferNet ? act.activeRangeNetTPS : act.activeRangeTotalTPS;
  const peakTPS = preferNet ? act.peakMinuteNetTPS : act.peakMinuteTotalTPS;
  const srcSessDetail = act.activeSessionsBySource?.length
    ? `近 ${act.activeSessionWindowMinutes} 分钟活跃：${act.activeSessionsBySource.map((x) => `${getProviderMeta(x.source).shortName} ${x.count}`).join(' · ')}`
    : `近 ${act.activeSessionWindowMinutes} 分钟无活跃会话`;

  return `<section class="card">
    <div class="hero-top">
      <div>
        <div class="hero-label-row">
          <span>${rangeLabel}${preferNet ? '净消耗（不含缓存读）' : '全量上下文（含缓存读）'}</span>
          <button id="toggleHeadlineModeBtn" class="mini-toggle-btn">${preferNet ? '切全量' : '切净耗'}</button>
        </div>
        <div class="hero-value">${fmtCompact(mainVal)} <span style="font-size:11px;font-weight:500;color:var(--text-sec)">tokens</span></div>
        <div class="hero-sub">${preferNet
          ? `含缓存读全量 ${fmtCompact(s.totalTotals.totalTokens)} · 命中率 ${fmtPct(s.totalTotals.cacheHitRate * 100)}`
          : `其中净消耗 ${fmtCompact(s.totalTotals.nonCachedTokens)} · 命中率 ${fmtPct(s.totalTotals.cacheHitRate * 100)}`}</div>
      </div>
      <div class="hero-right">
        ${rightHeadline}
        <div class="hero-sub">${reqLabel}</div>
        <div class="hero-sub">API 等效约 ${fmtMoney(s.totalEstimatedCostUSD)}</div>
      </div>
    </div>
    ${renderStackedBar(s.totalTokens)}
    <div class="legend-row">
      ${TOKEN_TYPES.filter((t) => t.id !== 'cacheWrite').map((t) => `<span class="legend-item"><span class="dot" style="background:${t.accent}"></span>${t.short} ${fmtCompact(s.totalTokens[t.id])}</span>`).join('')}
    </div>
    <div class="telemetry-strip">
      <span class="telemetry-item" title="${esc(`${srcSessDetail} · ${rangeLabel}累计 ${act.rangedSessionCount} 个会话`)}">
        <span class="dot" style="background:${act.activeSessionCount > 0 ? '#10B981' : 'rgba(148,163,184,0.5)'}"></span>
        <span>活跃</span>
        <strong style="color:${act.activeSessionCount > 0 ? 'var(--text)' : 'var(--text-sec)'}">${act.activeSessionCount}</strong>
        <span style="font-size:9px">(${esc(rangeLabel)}${act.rangedSessionCount})</span>
      </span>
      <span class="telemetry-item" title="${esc(`近 5 分钟滚动速率：全量 ${fmtTPS(act.recentTotalTPS)} · 净耗 ${fmtTPS(act.recentNetTPS)} · 输出 ${fmtTPS(act.recentOutputTPS)}`)}">
        <span style="color:${liveTPS > 0 ? '#F59E0B' : 'var(--text-sec)'}">⚡</span>
        <span>实时</span>
        <strong style="color:${liveTPS > 0 ? 'var(--text)' : 'var(--text-sec)'}">${fmtTPS(liveTPS)}</strong>
      </span>
      <span class="telemetry-item" title="${esc(`${rangeLabel}活跃 ${act.activeMinutesInRange} 分钟均值 · 峰值分钟 ${fmtTPS(peakTPS)} · 输出均速 ${fmtTPS(act.activeRangeOutputTPS)}`)}">
        <span style="color:#4F8BFF">◎</span>
        <span>均速</span>
        <strong style="color:var(--text)">${fmtTPS(avgTPS)}</strong>
      </span>
    </div>
  </section>`;
}

function renderPlansTab() {
  const s = state.snapshot;
  const preferNet = state.config.preferNetTokensHeadline === true;
  const rangeLabel = RANGES.find((r) => r.id === s.timeRange)?.label || '今日';
  const editableIDs = new Set((state.config.plans || []).map((p) => p.id));

  const cards = s.planStatuses.map((ps) => {
    const expanded = state.expandedPlans.has(ps.id);
    const primarySource = ps.plan.sources?.[0] || 'custom';
    const accent = ps.plan.accentHex || '#4F8BFF';
    const rTok = ps.rangedTokens || ps.usedTokens;
    const rTot = ps.rangedTotals || ps.usedTotals;
    const rReqs = ps.rangedRequestCount ?? ps.requestCount;
    const rUnk = ps.rangedHasUnknownRequestCount ?? ps.hasUnknownRequestCount;
    const rCost = ps.rangedEstimatedCostUSD ?? ps.estimatedCostUSD;
    const rModels = ps.rangedTopModels || ps.topModels;

    const quotaColor = ps.hasOverflowCredits ? '#3B82F6' : (ps.isCritical ? '#EF4444' : (ps.isWarning ? '#F59E0B' : '#10B981'));
    const modePill = ps.hasOverflowCredits
      ? `<span class="pill" style="background:rgba(59,130,246,0.16);color:#3B82F6">积分接管中</span>`
      : ps.quotaMode === 'liveSynced'
        ? (ps.remainingPercent !== null
          ? `<span class="pill" style="background:${quotaColor}24;color:${quotaColor}">余量 ${Math.round(ps.remainingPercent)}%</span>`
          : `<span class="pill" style="background:rgba(16,185,129,0.16);color:#10B981">实时同步</span>`)
        : ps.quotaMode === 'customBudget'
          ? (ps.remainingPercent !== null
            ? `<span class="pill" style="background:${quotaColor}24;color:${quotaColor}">余量 ${Math.round(ps.remainingPercent)}%</span>`
            : `<span class="pill" style="background:rgba(245,158,11,0.16);color:#F59E0B">自设预算</span>`)
          : `<span class="pill" style="background:var(--pill-bg);color:var(--text-sec)">纯统计</span>`;

    const barColor = ps.hasOverflowCredits ? '#3B82F6' : (ps.isCritical ? '#EF4444' : (ps.isWarning ? '#F59E0B' : accent));
    const barHTML = ps.usedPercent !== null
      ? `<div class="progress-track"><div class="progress-fill" style="width:${Math.max(2, Math.min(100, ps.usedPercent))}%;background:${barColor}"></div></div>`
      : renderStackedBar(rTok);

    const cyclePrefix = esc(ps.shortCyclePrefix || '本周期');
    const reqLabel = rUnk && rReqs === 0 ? '含日桶汇总' : `${rReqs} 次调用`;
    const statsLine = preferNet
      ? `<span style="color:var(--text);font-weight:500">${esc(rangeLabel)}净耗 ${fmtCompact(rTot.nonCachedTokens)} · 全量 ${fmtCompact(rTot.totalTokens)}</span>`
      : `<span style="color:var(--text);font-weight:500">${esc(rangeLabel)}总计 ${fmtCompact(rTot.totalTokens)} · 净耗 ${fmtCompact(rTot.nonCachedTokens)}</span>`;

    const rightPrimaryMeta = ps.quotaMode === 'liveSynced'
      ? esc(ps.effectiveWindowLabel)
      : (ps.quotaMode === 'customBudget' && ps.plan.tokenLimit
        ? `预算 ${fmtCompact(ps.quotaConsumedTokens)}/${fmtCompact(ps.plan.tokenLimit)}`
        : `命中 ${fmtPct(rTot.cacheHitRate * 100, 0)}`);

    const balStr = ps.liveSnapshot?.creditBalance != null
      ? `余额 ${fmtRawCurrency(ps.liveSnapshot.creditBalance, ps.liveSnapshot.currency)}`
      : null;
    let leftSubLine = reqLabel;
    if (ps.quotaMode !== 'usageOnly') {
      if (ps.resetsAtMs) {
        const cd = fmtCountdown(ps.resetsAtMs, ps.isHardReset);
        leftSubLine = balStr ? `${cd} · ${balStr}` : cd;
      } else if (balStr) {
        leftSubLine = `${balStr} · 命中 ${fmtPct(rTot.cacheHitRate * 100, 0)}`;
      } else {
        leftSubLine = `命中 ${fmtPct(rTot.cacheHitRate * 100, 0)}`;
      }
    }
    const rightSubMetric = ps.quotaMode !== 'usageOnly'
      ? reqLabel
      : `约 ${fmtMoney(rCost)}`;

    const pAct = ps.activity || { activeSessionCount: 0, rangedSessionCount: 0, recentTotalTPS: 0, recentNetTPS: 0, activeRangeTotalTPS: 0, activeRangeNetTPS: 0 };
    const pLiveTPS = preferNet ? pAct.recentNetTPS : pAct.recentTotalTPS;
    const pAvgTPS = preferNet ? pAct.activeRangeNetTPS : pAct.activeRangeTotalTPS;
    const activeBadge = pAct.activeSessionCount > 0
      ? `<span style="color:#10B981;font-weight:600;margin-right:6px" title="${esc(`近 15 分钟活跃会话：${pAct.activeSessionCount} 个 · 实时 TPS ${fmtTPS(pLiveTPS)}`)}">● ${pAct.activeSessionCount}活跃</span>`
      : '';

    let detailsHTML = '';
    if (expanded) {
      const topModelsHTML = rModels.map((m) => {
        const brand = inferBrandForModel(m.model, m.source);
        return `<div class="row-between">
          <span style="display:inline-flex;align-items:center;gap:5px;min-width:0"><span style="flex-shrink:0">${renderBrandIconSVG(brand, 15)}</span><span class="mono" style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(m.model)}</span></span>
          <span style="flex-shrink:0;color:var(--text-sec);font-size:10px">${m.hasUnknownRequestCount && m.requests === 0 ? '—' : `${m.requests} 次`} · <strong style="color:var(--text)">${fmtCompact(m.totals.totalTokens)}</strong></span>
        </div>`;
      }).join('');

      detailsHTML = `<div class="plan-details">
        <div class="row-between"><span style="font-size:10.5px;color:var(--text-sec);font-weight:600">${esc(rangeLabel)} Token 类型分布</span><span style="font-size:10px;color:#8B5CF6;font-weight:600">缓存命中率 ${fmtPct(rTot.cacheHitRate * 100)}</span></div>
        ${renderStackedBar(rTok)}
        <div class="grid-3">
          ${TOKEN_TYPES.map((t) => `<div class="row-between" style="font-size:10px"><span class="legend-item"><span class="dot" style="background:${t.accent}"></span>${t.short}</span><strong>${fmtCompact(rTok[t.id])}</strong></div>`).join('')}
        </div>
        <div class="row-between" style="font-size:10px;color:var(--text-sec)">
          <span style="color:${pAct.activeSessionCount > 0 ? '#10B981' : 'var(--text-sec)'}">● 活跃 ${pAct.activeSessionCount} 会话（${esc(rangeLabel)} ${pAct.rangedSessionCount}）</span>
          <span>实时 ${fmtTPS(pLiveTPS)} · 均速 ${fmtTPS(pAvgTPS)}</span>
        </div>
        ${ps.quotaMode !== 'usageOnly' ? `<div style="font-size:10px;color:var(--text-sec)">ℹ ${esc(ps.liveSnapshot?.note || ps.effectiveWindowLabel)} · ${cyclePrefix}周期累计 ${fmtCompact(ps.usedTotals.totalTokens)}</div>` : ''}
        ${topModelsHTML ? `<div style="display:flex;flex-direction:column;gap:4px"><div style="font-size:10px;color:var(--text-sec);font-weight:600">${esc(rangeLabel)}主要消耗模型</div>${topModelsHTML}</div>` : ''}
        <div class="row-between">
          <span style="font-size:10px;color:var(--text-sec)">${rReqs} 次请求 · API 等效约 ${fmtMoney(rCost)}</span>
          ${editableIDs.has(ps.plan.id) ? `<button class="btn small" data-edit-plan="${esc(ps.plan.id)}">调整配额 / Plan</button>` : ''}
        </div>
      </div>`;
    }

    return `<section class="card">
      <div class="plan-header" data-toggle-plan="${esc(ps.id)}">
        ${renderQuotaRing(ps, rangeLabel, preferNet)}
        <div class="plan-body">
          <div class="plan-title-row">
            ${renderBrandIconSVG(primarySource, 18)}
            <span class="plan-name">${esc(ps.plan.name)}</span>
            <span class="spacer"></span>
            <span class="pill" style="background:${accent}24;color:${accent}">${esc(ps.plan.tier.toUpperCase())}</span>
            ${modePill}
          </div>
          ${barHTML}
          <div class="plan-meta-row"><span>${statsLine}</span><span>${rightPrimaryMeta}</span></div>
          <div class="plan-meta-row"><span>${esc(leftSubLine)}</span><span>${activeBadge}${esc(rightSubMetric)} ${expanded ? '▴' : '▾'}</span></div>
        </div>
      </div>
      ${detailsHTML}
    </section>`;
  }).join('');

  const presetOptions = state.presets.map((p) => `<option value="${esc(p.id)}">${esc(p.title)} (${esc(p.subtitle)})</option>`).join('');

  return `${cards || '<section class="card" style="text-align:center;color:var(--text-sec);padding:24px">尚未启用任何 Plan</section>'}
    <div class="action-strip">
      <button id="addPlanBtn" class="btn primary" style="flex:1">+ 新建自定义 Plan</button>
      <select id="presetSelect" class="btn" style="max-width:165px">
        <option value="">+ 从预设添加...</option>
        ${presetOptions}
      </select>
    </div>`;
}

function renderTypesTab() {
  const s = state.snapshot;
  const total = Math.max(1, s.totalTotals.totalTokens);

  // Build SVG Donut arcs
  const r = 42;
  const circ = 2 * Math.PI * r;
  let offsetAcc = 0;
  const arcs = TOKEN_TYPES.map((t) => {
    const val = s.totalTokens[t.id] || 0;
    if (val <= 0) return '';
    const frac = val / total;
    const len = frac * circ;
    const el = `<circle cx="54" cy="54" r="${r}" fill="none" stroke="${t.accent}" stroke-width="14"
      stroke-dasharray="${Math.max(1, len - 1.2)} ${circ}" stroke-dashoffset="${-offsetAcc}" transform="rotate(-90 54 54)"/>`;
    offsetAcc += len;
    return el;
  }).join('');

  const donutCard = `<section class="card">
    <div class="section-title"><span>按 Token 类型细分</span><span style="font-size:10.5px;color:#8B5CF6">缓存命中 ${fmtPct(s.totalTotals.cacheHitRate * 100)}</span></div>
    <div class="donut-layout">
      <div style="position:relative;width:108px;height:108px;flex-shrink:0;display:grid;place-items:center">
        <svg width="108" height="108" viewBox="0 0 108 108">
          <circle cx="54" cy="54" r="${r}" fill="none" stroke="rgba(148,163,184,0.16)" stroke-width="14"/>
          ${arcs}
        </svg>
        <div class="ring-center"><div style="font-size:13px;font-weight:700">${fmtCompact(s.totalTotals.totalTokens)}</div><div class="ring-sub">总计</div></div>
      </div>
      <div class="type-list">
        ${TOKEN_TYPES.map((t) => {
          const v = s.totalTokens[t.id] || 0;
          const pct = (v / total) * 100;
          return `<div class="row-between" style="font-size:11px">
            <span class="legend-item"><span class="dot" style="background:${t.accent}"></span>${t.short}</span>
            <span><strong>${fmtCompact(v)}</strong> <span style="color:var(--text-sec);font-size:10px">${fmtPct(pct, 0)}</span></span>
          </div>`;
        }).join('')}
      </div>
    </div>
  </section>`;

  const sourcesCard = `<section class="card">
    <div class="section-title"><span>按来源工具 / 平台</span></div>
    ${s.sourceSummaries.length === 0 ? '<div style="color:var(--text-sec)">暂无来源数据</div>' : s.sourceSummaries.map((item) => {
      const meta = getProviderMeta(item.source);
      return `<div style="margin-bottom:8px">
        <div class="row-between" style="margin-bottom:3px">
          <span style="display:inline-flex;align-items:center;gap:6px;font-weight:600">${renderBrandIconSVG(item.source, 18)} ${esc(meta.displayName)} <span style="color:var(--text-sec);font-weight:400;font-size:10px">${item.hasUnknownRequestCount && item.requests === 0 ? '—' : `${item.requests} 次`}</span></span>
          <span><strong>${fmtCompact(item.totals.totalTokens)}</strong> <span style="color:var(--text-sec);font-size:10px">(${fmtPct(item.share * 100, 0)})</span></span>
        </div>
        <div class="progress-track"><div class="progress-fill" style="width:${Math.max(2, item.share * 100)}%;background:${meta.accent}"></div></div>
        <div class="plan-meta-row" style="margin-top:2px"><span>输入 ${fmtCompact(item.tokens.freshInput)} · 输出 ${fmtCompact(item.totals.totalOutput)} · 缓存 ${fmtCompact(item.tokens.cacheRead)}</span><span>${fmtMoney(item.estimatedCostUSD)}</span></div>
      </div>`;
    }).join('')}
  </section>`;

  const filteredModels = state.selectedCategory
    ? s.modelSummaries.filter((m) => m.category === state.selectedCategory)
    : s.modelSummaries;
  const topModelTok = Math.max(1, filteredModels[0]?.totals.totalTokens || 1);

  const modelsCard = `<section class="card">
    <div class="section-title"><span>按用途分类与模型明细</span><span style="font-size:10px;color:var(--text-sec)">${filteredModels.length} 个模型</span></div>
    <div class="chip-row">
      <button class="chip ${state.selectedCategory === null ? 'active' : ''}" data-cat="">全部</button>
      ${s.categorySummaries.map((c) => {
        const cm = CATEGORY_META[c.category] || { name: c.category, accent: '#64748B' };
        return `<button class="chip ${state.selectedCategory === c.category ? 'active' : ''}" data-cat="${c.category}">${cm.name} ${fmtPct(c.share * 100, 0)}</button>`;
      }).join('')}
    </div>
    ${filteredModels.slice(0, 12).map((m) => {
      const brand = inferBrandForModel(m.model, m.source);
      const srcMeta = getProviderMeta(m.source);
      const cm = CATEGORY_META[m.category] || { accent: '#64748B' };
      return `<div style="margin-bottom:7px">
        <div class="row-between" style="margin-bottom:2px">
          <span style="display:inline-flex;align-items:center;gap:5px;min-width:0">${renderBrandIconSVG(brand, 16)} <span class="mono" style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(m.model)}</span> <span class="pill" style="background:${srcMeta.accent}24;color:${srcMeta.accent}">${esc(srcMeta.shortName)}</span></span>
          <strong style="flex-shrink:0">${fmtCompact(m.totals.totalTokens)}</strong>
        </div>
        <div class="row-between">
          <div class="progress-track" style="flex:1;height:4px"><div class="progress-fill" style="width:${Math.max(2, (m.totals.totalTokens / topModelTok) * 100)}%;background:${cm.accent}"></div></div>
          <span style="font-size:9.5px;color:var(--text-sec);flex-shrink:0">${m.hasUnknownRequestCount && m.requests === 0 ? '日桶' : `${m.requests}次`} · ${fmtMoney(m.estimatedCostUSD)}</span>
        </div>
      </div>`;
    }).join('') || '<div style="color:var(--text-sec)">暂无模型调用记录</div>'}
  </section>`;

  return `${donutCard}${sourcesCard}${modelsCard}`;
}

function renderTrendsTab() {
  const s = state.snapshot;
  const buckets = state.trendMode === 'byType' ? s.timeSeriesByType : s.timeSeriesByPlan;
  const totals = buckets.map((b) => b.segments.reduce((acc, seg) => acc + seg.tokens, 0));
  const maxVal = Math.max(1, ...totals);
  const peakIdx = totals.indexOf(Math.max(...totals));
  const legendMap = new Map();
  for (const b of buckets) for (const seg of b.segments) legendMap.set(seg.label, seg.accent);

  const barsHTML = buckets.map((b, i) => {
    const colSum = totals[i];
    const heightPct = colSum > 0 ? Math.max(3, (colSum / maxVal) * 100) : 0;
    const segsHTML = colSum > 0
      ? b.segments.filter((seg) => seg.tokens > 0).map((seg) => {
        const segPct = (seg.tokens / colSum) * 100;
        return `<div style="height:${segPct}%;background:${seg.accent};width:100%" title="${esc(b.label)} · ${esc(seg.label)}: ${fmtCompact(seg.tokens)}"></div>`;
      }).join('')
      : '';
    return `<div class="bar-col">
      <div class="bar-stack" style="height:${heightPct}%">${segsHTML}</div>
      <div class="bar-label">${esc(b.label)}</div>
    </div>`;
  }).join('');

  const preferNet = state.config.preferNetTokensHeadline === true;
  const rangeLabel = RANGES.find((r) => r.id === s.timeRange)?.label || '今日';
  const act = s.activity || { activeSessionCount: 0, rangedSessionCount: 0, activeSessionsBySource: [], activeMinutesInRange: 0, recentTotalTPS: 0, recentNetTPS: 0, recentOutputTPS: 0, activeRangeTotalTPS: 0, activeRangeNetTPS: 0, peakMinuteTotalTPS: 0, peakMinuteNetTPS: 0 };
  const liveTPS = preferNet ? act.recentNetTPS : act.recentTotalTPS;
  const avgTPS = preferNet ? act.activeRangeNetTPS : act.activeRangeTotalTPS;
  const peakTPS = preferNet ? act.peakMinuteNetTPS : act.peakMinuteTotalTPS;
  const sessSub = act.activeSessionsBySource?.length
    ? `${act.activeSessionsBySource.slice(0, 2).map((x) => `${getProviderMeta(x.source).shortName} ${x.count}`).join(' · ')} / 共${act.rangedSessionCount}`
    : `${rangeLabel}共 ${act.rangedSessionCount} 会话`;

  return `<section class="card">
    <div class="section-title">
      <span>消耗趋势</span>
      <div class="range-pills">
        <button class="range-btn ${state.trendMode === 'byType' ? 'active' : ''}" data-trend="byType">按 Token 类型</button>
        <button class="range-btn ${state.trendMode === 'byPlan' ? 'active' : ''}" data-trend="byPlan">按 Plan</button>
      </div>
    </div>
    ${maxVal <= 1 && totals.every((v) => v === 0)
      ? '<div style="text-align:center;color:var(--text-sec);padding:32px">所选时间范围内暂无趋势数据</div>'
      : `<div class="chart-bars">${barsHTML}</div>
         <div class="legend-row" style="margin-top:8px">${Array.from(legendMap.entries()).map(([l, a]) => `<span class="legend-item"><span class="dot" style="background:${a}"></span>${esc(l)}</span>`).join('')}</div>`}
  </section>
  <div class="grid-3">
    <div class="card"><div class="hero-sub">实时 TPS (近5m)</div><div style="font-size:14px;font-weight:700;margin:2px 0;font-variant-numeric:tabular-nums">${fmtTPS(liveTPS)}</div><div class="hero-sub">输出 ${fmtTPS(act.recentOutputTPS)}</div></div>
    <div class="card"><div class="hero-sub">活跃均速 / 峰值</div><div style="font-size:14px;font-weight:700;margin:2px 0;font-variant-numeric:tabular-nums">${fmtTPS(avgTPS)}</div><div class="hero-sub">峰值 ${fmtTPS(peakTPS)} · ${act.activeMinutesInRange}m</div></div>
    <div class="card"><div class="hero-sub">活跃 Session</div><div style="font-size:14px;font-weight:700;margin:2px 0;font-variant-numeric:tabular-nums">${act.activeSessionCount} 个</div><div class="hero-sub">${esc(sessSub)}</div></div>
  </div>
  <div class="grid-3">
    <div class="card"><div class="hero-sub">峰值时段</div><div style="font-size:14px;font-weight:700;margin:2px 0">${peakIdx >= 0 ? esc(buckets[peakIdx].label) : '-'}</div><div class="hero-sub">${peakIdx >= 0 ? fmtCompact(totals[peakIdx]) : '0'}</div></div>
    <div class="card"><div class="hero-sub">单次请求均值</div><div style="font-size:14px;font-weight:700;margin:2px 0">${s.totalRequests > 0 ? fmtCompact(Math.round(s.totalTotals.totalTokens / s.totalRequests)) : '0'}</div><div class="hero-sub">共 ${s.totalRequests} 次调用</div></div>
    <div class="card"><div class="hero-sub">API 等效参考</div><div style="font-size:14px;font-weight:700;margin:2px 0">${fmtMoney(s.totalEstimatedCostUSD)}</div><div class="hero-sub">缓存命中 ${fmtPct(s.totalTotals.cacheHitRate * 100, 0)}</div></div>
  </div>`;
}

function renderSettingsTab() {
  const c = state.config;
  const s = state.snapshot;

  const prefCard = `<section class="card">
    <div class="section-title"><span>显示与自动刷新</span></div>
    <div class="setting-row">
      <span>自动刷新周期</span>
      <select id="refreshIntervalSelect" class="btn small">
        ${[30, 60, 180, 300].map((sec) => `<option value="${sec}" ${c.refreshIntervalSeconds === sec ? 'selected' : ''}>每 ${sec < 60 ? `${sec} 秒` : `${sec / 60} 分钟`}</option>`).join('')}
      </select>
    </div>
    <div class="setting-row">
      <span>主数值优先显示净消耗（不含缓存读）</span>
      <input type="checkbox" id="preferNetToggle" ${c.preferNetTokensHeadline ? 'checked' : ''} />
    </div>
    <div class="setting-row">
      <span>以人民币 (¥) 估算显示 API 等效价</span>
      <input type="checkbox" id="showCNYToggle" ${c.showCNY ? 'checked' : ''} />
    </div>
  </section>`;

  const plansCard = `<section class="card">
    <div class="section-title"><span>Plan 套餐与配额池</span><button id="settingsAddPlanBtn" class="btn small">+ 新建</button></div>
    ${c.plans.map((p) => `<div class="setting-row">
      <div style="display:flex;align-items:center;gap:7px;min-width:0">
        ${renderBrandIconSVG(p.sources?.[0] || 'custom', 18)}
        <div style="min-width:0">
          <div style="font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(p.name)}</div>
          <div style="font-size:9.5px;color:var(--text-sec)">${esc(p.tier)} · ${p.tokenLimit ? `预算 ${fmtCompact(p.tokenLimit)}` : '纯统计/自动同步'}</div>
        </div>
      </div>
      <div style="display:flex;align-items:center;gap:6px">
        <input type="checkbox" data-toggle-plan-enabled="${esc(p.id)}" ${p.enabled ? 'checked' : ''} />
        <button class="btn small" data-edit-plan="${esc(p.id)}">编辑</button>
      </div>
    </div>`).join('')}
  </section>`;

  const apiCard = `<section class="card">
    <div class="section-title"><span>API 账号余额与用量接入</span><button id="addApiBtn" class="btn small">+ 添加账号</button></div>
    ${c.apiAccounts.length === 0
      ? '<div style="font-size:10px;color:var(--text-sec)">支持 OpenRouter、DeepSeek、OpenAI Admin、Anthropic Admin 官方余额/用量接口（自动分页、防跨源重定向泄露密钥）。</div>'
      : c.apiAccounts.map((acc) => {
        const pm = API_PROVIDERS.find((x) => x.id === acc.provider) || API_PROVIDERS[0];
        return `<div class="setting-row">
          <div style="display:flex;align-items:center;gap:7px;min-width:0">
            ${renderBrandIconSVG(pm.source, 18)}
            <div style="min-width:0">
              <div style="font-weight:600">${esc(acc.name)}</div>
              <div style="font-size:9.5px;color:var(--text-sec)">${esc(pm.name)} · ${esc(acc.baseURL)}</div>
            </div>
          </div>
          <button class="btn small" data-edit-api="${esc(acc.id)}">编辑</button>
        </div>`;
      }).join('')}
  </section>`;

  const localCard = `<section class="card">
    <div class="section-title"><span>本机日志数据源与扫描状态</span></div>
    ${SUPPORTED_LOCAL_SOURCES.map((src) => {
      const meta = getProviderMeta(src);
      const diag = s.diagnostics.find((d) => d.source === src);
      const enabled = (c.enabledLocalSources || []).includes(src);
      return `<div class="setting-row" style="align-items:flex-start">
        <div style="display:flex;align-items:flex-start;gap:7px;flex:1">
          <input type="checkbox" data-toggle-local="${src}" ${enabled ? 'checked' : ''} style="margin-top:3px" />
          ${renderBrandIconSVG(src, 18)}
          <div style="flex:1">
            <div class="row-between"><strong>${esc(meta.displayName)}</strong>${diag?.eventCount ? `<span style="color:var(--green);font-size:10px;font-weight:600">${diag.eventCount} 条</span>` : ''}</div>
            <div style="font-size:9.5px;color:${diag?.isError ? 'var(--red)' : 'var(--text-sec)'}">${esc(diag?.statusMessage || '未启用')}</div>
          </div>
        </div>
      </div>`;
    }).join('')}
    ${s.diagnostics.filter((d) => !PROVIDERS[d.source]?.isLocal).map((d) => `<div class="row-between" style="margin-top:6px;padding-top:6px;border-top:1px solid var(--card-border);font-size:10px">
      <span style="display:inline-flex;align-items:center;gap:5px">${renderBrandIconSVG(d.source, 15)} ${esc(d.title)}</span>
      <span style="color:${d.isError ? 'var(--red)' : 'var(--green)'}">${esc(d.statusMessage)}</span>
    </div>`).join('')}
  </section>`;

  const toolsCard = `<section class="card" style="display:flex;flex-direction:column;gap:7px">
    <div class="action-strip">
      <button id="exportCsvBtn" class="btn" style="flex:1">导出 CSV 报表</button>
      <button id="openCfgDirBtn" class="btn" style="flex:1">打开配置目录</button>
    </div>
    <button id="forceRescanBtn" class="btn">清空增量缓存并全量重新扫描</button>
  </section>`;

  return `${prefCard}${plansCard}${apiCard}${localCard}${toolsCard}`;
}

// MARK: - Modals (Validated Plan Editor & Safe API Account Editor)

function openPlanModal(existingPlan = null) {
  const isNew = !existingPlan;
  const draft = existingPlan
    ? structuredClone(existingPlan)
    : { id: crypto.randomUUID(), name: '自定义 Plan', tier: 'pro', sources: ['antigravity'], modelKeywords: [], window: 'daily', tokenLimit: 20_000_000, cacheReadWeight: 0.1, warningThreshold: 0.8, enabled: true, accentHex: '#4F8BFF' };
  const origLimit = existingPlan ? existingPlan.tokenLimit : null;
  let didEditLimit = false;

  function formatExactMillions(tok) {
    if (!tok) return '20';
    if (tok % 1_000_000 === 0) return String(tok / 1_000_000);
    return String(Number((tok / 1_000_000).toFixed(6)));
  }

  const backdrop = document.getElementById('modalBackdrop');
  const card = document.getElementById('modalCard');
  backdrop.classList.remove('hidden');

  const selectableSources = Object.keys(PROVIDERS).filter((k) => k !== 'custom');

  function renderModal(errMsg = '') {
    card.innerHTML = `<div class="section-title"><span>${isNew ? '新建 Plan 配额池' : '编辑 Plan 配额池'}</span></div>
      <div class="form-field"><label>套餐名称</label><input id="pName" value="${esc(draft.name)}" /></div>
      <div class="grid-3" style="grid-template-columns:1fr 1fr">
        <div class="form-field"><label>档位</label><select id="pTier">${['free', 'pro', 'max', 'ultra', 'team', 'apiPayAsYouGo', 'custom'].map((t) => `<option value="${t}" ${draft.tier === t ? 'selected' : ''}>${t}</option>`).join('')}</select></div>
        <div class="form-field"><label>重置窗口</label><select id="pWin">${[['rolling5Hours', '5小时滚动'], ['daily', '每日重置'], ['weekly', '每周重置'], ['monthly', '每月重置'], ['total', '总计配额']].map(([v, l]) => `<option value="${v}" ${draft.window === v ? 'selected' : ''}>${l}</option>`).join('')}</select></div>
      </div>
      <div class="setting-row" style="margin-bottom:8px">
        <label style="font-weight:600">启用自定义本地 Token 预算上限</label>
        <input type="checkbox" id="pEnableLimit" ${draft.tokenLimit !== null ? 'checked' : ''} />
      </div>
      <div id="limitFields" style="${draft.tokenLimit !== null ? '' : 'display:none'}">
        <div class="form-field"><label>Token 预算上限（百万 M，范围 0.001 ~ 1,000,000）</label><input id="pLimitM" value="${esc(formatExactMillions(draft.tokenLimit || 20_000_000))}" /></div>
        <div class="form-field"><label>缓存读取计入权重（${Math.round((draft.cacheReadWeight || 0) * 100)}%）</label><input id="pCacheW" type="range" min="0" max="1" step="0.05" value="${draft.cacheReadWeight || 0}" /></div>
      </div>
      <div class="form-field"><label>绑定数据来源（全不选=汇总全部）</label>
        <div class="source-grid">
          ${selectableSources.map((src) => {
            const m = getProviderMeta(src);
            const sel = draft.sources.includes(src);
            return `<button type="button" class="source-pick ${sel ? 'selected' : ''}" data-pick-src="${src}">${renderBrandIconSVG(src, 14)}<span>${esc(m.shortName)}</span></button>`;
          }).join('')}
        </div>
      </div>
      <div class="form-field"><label>模型关键词过滤（可选，逗号分隔）</label><input id="pKeywords" value="${esc((draft.modelKeywords || []).join(', '))}" /></div>
      ${errMsg ? `<div class="err-text">${esc(errMsg)}</div>` : ''}
      <div class="row-between" style="margin-top:10px">
        ${!isNew ? '<button id="pDelBtn" class="btn danger">删除</button>' : '<span></span>'}
        <div style="display:flex;gap:6px">
          <button id="pCancelBtn" class="btn">取消</button>
          <button id="pSaveBtn" class="btn primary">保存</button>
        </div>
      </div>`;

    card.querySelector('#pEnableLimit').addEventListener('change', (e) => {
      draft.tokenLimit = e.target.checked ? (origLimit || 20_000_000) : null;
      card.querySelector('#limitFields').style.display = e.target.checked ? '' : 'none';
    });
    card.querySelector('#pLimitM')?.addEventListener('input', () => { didEditLimit = true; });
    card.querySelectorAll('[data-pick-src]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const s = btn.dataset.pickSrc;
        if (draft.sources.includes(s)) draft.sources = draft.sources.filter((x) => x !== s);
        else draft.sources.push(s);
        btn.classList.toggle('selected');
      });
    });
    card.querySelector('#pCancelBtn').addEventListener('click', closeModal);
    card.querySelector('#pDelBtn')?.addEventListener('click', async () => {
      const next = structuredClone(state.config);
      next.plans = next.plans.filter((p) => p.id !== draft.id);
      const res = await bridge.saveConfig(next, {});
      if (res?.ok !== false) { if (res.state) applyPayload(res.state); closeModal(); }
    });
    card.querySelector('#pSaveBtn').addEventListener('click', async () => {
      const name = card.querySelector('#pName').value.trim();
      if (!name) return renderModal('套餐名称不能为空。');
      draft.name = name;
      draft.tier = card.querySelector('#pTier').value;
      draft.window = card.querySelector('#pWin').value;
      const enableLim = card.querySelector('#pEnableLimit').checked;
      if (enableLim) {
        if (!didEditLimit && origLimit !== null) {
          draft.tokenLimit = origLimit;
        } else {
          const m = Number(card.querySelector('#pLimitM').value.trim());
          if (!Number.isFinite(m) || m < 0.001 || m > 1_000_000) {
            return renderModal('预算上限需为有效数值（范围 0.001M ~ 1,000,000M）。');
          }
          draft.tokenLimit = Math.round(m * 1_000_000);
        }
        draft.cacheReadWeight = Number(card.querySelector('#pCacheW').value);
      } else {
        draft.tokenLimit = null;
      }
      draft.modelKeywords = card.querySelector('#pKeywords').value.split(',').map((k) => k.trim()).filter(Boolean);
      const next = structuredClone(state.config);
      const idx = next.plans.findIndex((p) => p.id === draft.id);
      if (idx >= 0) next.plans[idx] = draft; else next.plans.push(draft);
      const res = await bridge.saveConfig(next, {});
      if (res?.ok === false) return renderModal(`保存失败: ${res.error}`);
      if (res?.state) applyPayload(res.state);
      closeModal();
      showNotice(`已保存 Plan：${draft.name}`);
    });
  }

  renderModal();
}

function openAPIModal(existingAcc = null) {
  const isNew = !existingAcc;
  const draft = existingAcc
    ? structuredClone(existingAcc)
    : { id: crypto.randomUUID(), name: 'OpenRouter 主账号', provider: 'openRouter', apiKey: '', baseURL: 'https://openrouter.ai', enabled: true };

  const backdrop = document.getElementById('modalBackdrop');
  const card = document.getElementById('modalCard');
  backdrop.classList.remove('hidden');

  function isValidURL(raw) {
    try {
      const u = new URL(raw.trim());
      const host = u.hostname.toLowerCase();
      const local = host === 'localhost' || host === '127.0.0.1' || host === '::1' || host === '[::1]';
      return u.protocol === 'https:' || (u.protocol === 'http:' && local);
    } catch { return false; }
  }

  function renderModal(errMsg = '') {
    const pm = API_PROVIDERS.find((x) => x.id === draft.provider) || API_PROVIDERS[0];
    card.innerHTML = `<div class="section-title"><span style="display:inline-flex;align-items:center;gap:7px">${renderBrandIconSVG(pm.source, 20)} ${isNew ? '添加 API 账号' : '编辑 API 账号'}</span></div>
      <div class="form-field"><label>备注名称</label><input id="aName" value="${esc(draft.name)}" /></div>
      <div class="form-field"><label>平台类型</label><select id="aProvider">${API_PROVIDERS.map((p) => `<option value="${p.id}" ${draft.provider === p.id ? 'selected' : ''}>${esc(p.name)}</option>`).join('')}</select></div>
      <div class="form-field"><label>API Key (${esc(pm.hint)})</label><input id="aKey" type="password" value="${esc(draft.apiKey)}" /></div>
      <div class="form-field"><label>Base URL（仅限 HTTPS 或本机 localhost）</label><input id="aURL" value="${esc(draft.baseURL)}" /></div>
      <div class="setting-row"><label>启用同步</label><input type="checkbox" id="aEnabled" ${draft.enabled ? 'checked' : ''} /></div>
      ${errMsg ? `<div class="err-text">${esc(errMsg)}</div>` : ''}
      <div class="row-between" style="margin-top:10px">
        ${!isNew ? '<button id="aDelBtn" class="btn danger">删除</button>' : '<span></span>'}
        <div style="display:flex;gap:6px">
          <button id="aCancelBtn" class="btn">取消</button>
          <button id="aSaveBtn" class="btn primary">保存并同步</button>
        </div>
      </div>`;

    card.querySelector('#aProvider').addEventListener('change', (e) => {
      const nextProv = e.target.value;
      if (nextProv !== draft.provider) {
        draft.provider = nextProv;
        // Security: clear old provider key immediately!
        draft.apiKey = '';
        draft.baseURL = (API_PROVIDERS.find((x) => x.id === nextProv) || API_PROVIDERS[0]).baseURL;
        draft.name = card.querySelector('#aName').value;
        renderModal();
      }
    });
    card.querySelector('#aCancelBtn').addEventListener('click', closeModal);
    card.querySelector('#aDelBtn')?.addEventListener('click', async () => {
      const next = structuredClone(state.config);
      next.apiAccounts = next.apiAccounts.filter((a) => a.id !== draft.id);
      const res = await bridge.saveConfig(next, { triggerRefresh: true });
      if (res?.state) applyPayload(res.state);
      closeModal();
    });
    card.querySelector('#aSaveBtn').addEventListener('click', async () => {
      const name = card.querySelector('#aName').value.trim();
      const baseURL = card.querySelector('#aURL').value.trim();
      if (!name) return renderModal('备注名称不能为空。');
      if (!isValidURL(baseURL)) return renderModal('Base URL 无效：仅允许 https://，或本机 http://localhost / 127.0.0.1。');
      draft.name = name;
      draft.apiKey = card.querySelector('#aKey').value;
      draft.baseURL = baseURL;
      draft.enabled = card.querySelector('#aEnabled').checked;
      const next = structuredClone(state.config);
      const idx = next.apiAccounts.findIndex((a) => a.id === draft.id);
      if (idx >= 0) next.apiAccounts[idx] = draft; else next.apiAccounts.push(draft);
      const res = await bridge.saveConfig(next, { triggerRefresh: true });
      if (res?.ok === false) return renderModal(`保存失败: ${res.error}`);
      if (res?.state) applyPayload(res.state);
      closeModal();
      showNotice(`已保存账号：${draft.name}，正在同步...`);
    });
  }

  renderModal();
}

function closeModal() {
  document.getElementById('modalBackdrop').classList.add('hidden');
}

function render() {
  if (!state.config || !state.snapshot) return;

  // Header controls
  document.getElementById('platformBadge').textContent = state.platform.includes('win') ? 'Windows' : state.platform;
  const refreshBtn = document.getElementById('refreshBtn');
  refreshBtn.classList.toggle('spinning', state.isRefreshing);

  const rangeEl = document.getElementById('rangePills');
  rangeEl.innerHTML = RANGES.map((r) => `<button class="range-btn ${state.snapshot.timeRange === r.id ? 'active' : ''}" data-range="${r.id}">${r.label}</button>`).join('');
  rangeEl.querySelectorAll('[data-range]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const res = await bridge.setRange(btn.dataset.range);
      if (res?.snapshot) applyPayload(res); else if (res?.planStatuses) { state.snapshot = res; render(); }
    });
  });

  document.querySelectorAll('.tab-btn').forEach((b) => {
    b.classList.toggle('active', b.dataset.tab === state.activeTab);
  });

  // Main body
  const main = document.getElementById('mainContent');
  let html = '';
  if (state.notice) {
    html += `<div class="notice-banner ${state.notice.isError ? 'err' : 'ok'}">${esc(state.notice.text)}</div>`;
  }
  if (state.snapshot.overlapWarnings?.length) {
    html += `<div class="notice-banner warn">${state.snapshot.overlapWarnings.map((w) => `⚠ ${esc(w)}`).join('<br/>')}</div>`;
  }
  if (state.activeTab !== 'settings') {
    html += renderHeroCard();
  }
  if (state.activeTab === 'plans') html += renderPlansTab();
  else if (state.activeTab === 'types') html += renderTypesTab();
  else if (state.activeTab === 'trends') html += renderTrendsTab();
  else html += renderSettingsTab();
  main.innerHTML = html;

  // Footer
  const dot = document.getElementById('statusDot');
  dot.className = `status-dot ${state.isRefreshing ? 'busy' : 'ok'}`;
  const dt = new Date(state.snapshot.generatedAtMs || Date.now());
  document.getElementById('footerTime').textContent = state.isRefreshing
    ? '正在扫描日志与同步...'
    : `更新于 ${dt.toLocaleTimeString('zh-CN', { hour12: false })}`;

  bindDynamicHandlers();
}

function bindDynamicHandlers() {
  document.getElementById('toggleHeadlineModeBtn')?.addEventListener('click', async () => {
    const next = structuredClone(state.config);
    next.preferNetTokensHeadline = !next.preferNetTokensHeadline;
    const res = await bridge.saveConfig(next, {});
    if (res?.state) applyPayload(res.state);
  });

  document.querySelectorAll('[data-toggle-plan]').forEach((el) => {
    el.addEventListener('click', () => {
      const id = el.dataset.togglePlan;
      if (state.expandedPlans.has(id)) state.expandedPlans.delete(id); else state.expandedPlans.add(id);
      render();
    });
  });

  document.querySelectorAll('[data-edit-plan]').forEach((btn) => {
    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      const plan = state.config.plans.find((p) => p.id === btn.dataset.editPlan);
      if (plan) openPlanModal(plan);
    });
  });

  document.getElementById('addPlanBtn')?.addEventListener('click', () => openPlanModal(null));
  document.getElementById('settingsAddPlanBtn')?.addEventListener('click', () => openPlanModal(null));

  document.getElementById('presetSelect')?.addEventListener('change', async (e) => {
    const preset = state.presets.find((p) => p.id === e.target.value);
    if (!preset) return;
    const next = structuredClone(state.config);
    next.plans.push({ ...structuredClone(preset.config), id: crypto.randomUUID() });
    const res = await bridge.saveConfig(next, {});
    if (res?.state) applyPayload(res.state);
    showNotice(`已添加预设 Plan：${preset.title}`);
  });

  document.querySelectorAll('[data-cat]').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.selectedCategory = btn.dataset.cat || null;
      render();
    });
  });

  document.querySelectorAll('[data-trend]').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.trendMode = btn.dataset.trend;
      render();
    });
  });

  document.getElementById('refreshIntervalSelect')?.addEventListener('change', async (e) => {
    const next = structuredClone(state.config);
    next.refreshIntervalSeconds = Number(e.target.value);
    const res = await bridge.saveConfig(next, { restartTimer: true });
    if (res?.state) applyPayload(res.state);
  });

  document.getElementById('preferNetToggle')?.addEventListener('change', async (e) => {
    const next = structuredClone(state.config);
    next.preferNetTokensHeadline = e.target.checked;
    const res = await bridge.saveConfig(next, {});
    if (res?.state) applyPayload(res.state);
  });

  document.getElementById('showCNYToggle')?.addEventListener('change', async (e) => {
    const next = structuredClone(state.config);
    next.showCNY = e.target.checked;
    const res = await bridge.saveConfig(next, {});
    if (res?.state) applyPayload(res.state);
  });

  document.querySelectorAll('[data-toggle-plan-enabled]').forEach((chk) => {
    chk.addEventListener('change', async () => {
      const next = structuredClone(state.config);
      const target = next.plans.find((p) => p.id === chk.dataset.togglePlanEnabled);
      if (target) target.enabled = chk.checked;
      const res = await bridge.saveConfig(next, {});
      if (res?.state) applyPayload(res.state);
    });
  });

  document.getElementById('addApiBtn')?.addEventListener('click', () => openAPIModal(null));
  document.querySelectorAll('[data-edit-api]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const acc = state.config.apiAccounts.find((a) => a.id === btn.dataset.editApi);
      if (acc) openAPIModal(acc);
    });
  });

  document.querySelectorAll('[data-toggle-local]').forEach((chk) => {
    chk.addEventListener('change', async () => {
      const src = chk.dataset.toggleLocal;
      const next = structuredClone(state.config);
      if (chk.checked && !next.enabledLocalSources.includes(src)) next.enabledLocalSources.push(src);
      else if (!chk.checked) next.enabledLocalSources = next.enabledLocalSources.filter((s) => s !== src);
      const res = await bridge.saveConfig(next, { triggerRefresh: true });
      if (res?.state) applyPayload(res.state);
    });
  });

  document.getElementById('exportCsvBtn')?.addEventListener('click', async () => {
    const res = await bridge.exportCSV();
    if (res?.ok) showNotice(`已导出 CSV：${res.path.split(/[\\/]/).pop()}`);
    else showNotice(`导出失败: ${res?.error || '未知错误'}`, true);
  });

  document.getElementById('openCfgDirBtn')?.addEventListener('click', () => bridge.openConfigDir());
  document.getElementById('forceRescanBtn')?.addEventListener('click', async () => {
    const res = await bridge.refresh(true);
    if (res?.snapshot) applyPayload(res);
    showNotice('已完成全量重扫');
  });
}

// Initial bindings
document.querySelectorAll('.tab-btn').forEach((b) => {
  b.addEventListener('click', () => {
    state.activeTab = b.dataset.tab;
    render();
  });
});

document.getElementById('refreshBtn').addEventListener('click', async () => {
  state.isRefreshing = true;
  render();
  const res = await bridge.refresh(false);
  state.isRefreshing = false;
  if (res?.snapshot) applyPayload(res);
  else render();
});

document.getElementById('quitBtn').addEventListener('click', () => bridge.quit());
document.getElementById('modalBackdrop').addEventListener('click', (e) => {
  if (e.target.id === 'modalBackdrop') closeModal();
});

if (bridge.onState) {
  bridge.onState((payload) => applyPayload(payload));
}

(async () => {
  const initial = await bridge.getState();
  applyPayload(initial);
})();
