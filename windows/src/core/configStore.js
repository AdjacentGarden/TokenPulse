import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { PROVIDERS, SUPPORTED_LOCAL_SOURCES } from '../shared/brandIcons.js';
import { escapeCSV } from './dateAndMath.js';

export function getDefaultConfigDir() {
  if (process.platform === 'win32') {
    const appData = process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming');
    return path.join(appData, 'TokenPulse');
  }
  if (process.platform === 'darwin') {
    return path.join(os.homedir(), 'Library', 'Application Support', 'TokenPulse');
  }
  return path.join(process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config'), 'TokenPulse');
}

export function createDefaultConfig() {
  return {
    plans: [
      {
        id: 'plan-codex-pro',
        name: 'Codex · Pro',
        tier: 'pro',
        sources: ['codex'],
        modelKeywords: [],
        window: 'weekly',
        tokenLimit: null,
        cacheReadWeight: 0,
        warningThreshold: 0.8,
        enabled: true,
        accentHex: '#10B981'
      },
      {
        id: 'plan-antigravity',
        name: 'Antigravity',
        tier: 'pro',
        sources: ['antigravity'],
        modelKeywords: [],
        window: 'rolling5Hours',
        tokenLimit: null,
        cacheReadWeight: 0,
        warningThreshold: 0.8,
        enabled: true,
        accentHex: '#4F8BFF'
      },
      {
        id: 'plan-claude-code',
        name: 'Claude Code',
        tier: 'custom',
        sources: ['claudeCode'],
        modelKeywords: [],
        window: 'rolling5Hours',
        tokenLimit: null,
        cacheReadWeight: 0,
        warningThreshold: 0.8,
        enabled: true,
        accentHex: '#D97757'
      },
      {
        id: 'plan-trae-cli',
        name: 'Trae CLI',
        tier: 'custom',
        sources: ['traeCLI'],
        modelKeywords: [],
        window: 'daily',
        tokenLimit: null,
        cacheReadWeight: 0,
        warningThreshold: 0.8,
        enabled: true,
        accentHex: '#00D084'
      }
    ],
    apiAccounts: [],
    enabledLocalSources: [...SUPPORTED_LOCAL_SOURCES],
    customPaths: {},
    refreshIntervalSeconds: 60,
    menuBarDisplayMode: 'remainingAndTokens',
    preferNetTokensHeadline: false,
    currencyRateCNY: 7.25,
    showCNY: false
  };
}

export const PLAN_PRESETS = [
  {
    id: 'preset-ag-pro',
    title: 'Antigravity Google AI Pro',
    subtitle: '5小时滚动 · 20M 自定义预算',
    config: { name: 'Antigravity · Pro', tier: 'pro', sources: ['antigravity'], modelKeywords: [], window: 'rolling5Hours', tokenLimit: 20_000_000, cacheReadWeight: 0.1, warningThreshold: 0.8, enabled: true, accentHex: '#4F8BFF' }
  },
  {
    id: 'preset-ag-ultra',
    title: 'Antigravity Google AI Ultra',
    subtitle: '5小时滚动 · 75M 自定义预算',
    config: { name: 'Antigravity · Ultra', tier: 'ultra', sources: ['antigravity'], modelKeywords: [], window: 'rolling5Hours', tokenLimit: 75_000_000, cacheReadWeight: 0.1, warningThreshold: 0.8, enabled: true, accentHex: '#6366F1' }
  },
  {
    id: 'preset-codex-pro',
    title: 'Codex Pro',
    subtitle: '每周重置 + 日志实时同步',
    config: { name: 'Codex · Pro', tier: 'pro', sources: ['codex'], modelKeywords: [], window: 'weekly', tokenLimit: null, cacheReadWeight: 0, warningThreshold: 0.8, enabled: true, accentHex: '#10B981' }
  },
  {
    id: 'preset-claude-max20',
    title: 'Claude Code Max 20x',
    subtitle: '5小时滚动 · 100M 自定义预算',
    config: { name: 'Claude Code · Max 20x', tier: 'max', sources: ['claudeCode'], modelKeywords: [], window: 'rolling5Hours', tokenLimit: 100_000_000, cacheReadWeight: 0.1, warningThreshold: 0.8, enabled: true, accentHex: '#D97757' }
  },
  {
    id: 'preset-trae',
    title: 'Trae CLI 每日统计',
    subtitle: '每日重置 · 纯统计',
    config: { name: 'Trae CLI', tier: 'custom', sources: ['traeCLI'], modelKeywords: [], window: 'daily', tokenLimit: null, cacheReadWeight: 0, warningThreshold: 0.8, enabled: true, accentHex: '#00D084' }
  },
  {
    id: 'preset-all-monthly',
    title: '全平台月度总池',
    subtitle: '每月重置 · 汇总所有来源',
    config: { name: '全平台 · 月度总预算', tier: 'team', sources: [], modelKeywords: [], window: 'monthly', tokenLimit: 500_000_000, cacheReadWeight: 0.1, warningThreshold: 0.8, enabled: true, accentHex: '#8B5CF6' }
  }
];

function sanitizeConfig(raw) {
  const def = createDefaultConfig();
  if (!raw || typeof raw !== 'object') return def;

  const plans = Array.isArray(raw.plans)
    ? raw.plans.filter((p) => p && typeof p === 'object').map((p) => ({
      id: typeof p.id === 'string' && p.id ? p.id : crypto.randomUUID(),
      name: typeof p.name === 'string' && p.name.trim() ? p.name.trim() : '未命名 Plan',
      tier: typeof p.tier === 'string' ? p.tier : 'custom',
      sources: Array.isArray(p.sources) ? p.sources.filter((s) => Boolean(PROVIDERS[s])) : [],
      modelKeywords: Array.isArray(p.modelKeywords) ? p.modelKeywords.filter((k) => typeof k === 'string') : [],
      window: ['rolling5Hours', 'daily', 'weekly', 'monthly', 'total'].includes(p.window) ? p.window : 'daily',
      tokenLimit: typeof p.tokenLimit === 'number' && Number.isFinite(p.tokenLimit) && p.tokenLimit > 0 ? Math.trunc(p.tokenLimit) : null,
      cacheReadWeight: typeof p.cacheReadWeight === 'number' && Number.isFinite(p.cacheReadWeight) ? Math.max(0, Math.min(1, p.cacheReadWeight)) : 0,
      warningThreshold: typeof p.warningThreshold === 'number' && Number.isFinite(p.warningThreshold) ? Math.max(0.1, Math.min(0.99, p.warningThreshold)) : 0.8,
      enabled: p.enabled !== false,
      accentHex: typeof p.accentHex === 'string' && /^#[0-9a-fA-F]{6}$/.test(p.accentHex) ? p.accentHex : '#4F8BFF'
    }))
    : def.plans;

  const apiAccounts = Array.isArray(raw.apiAccounts)
    ? raw.apiAccounts.filter((a) => a && typeof a === 'object').map((a) => ({
      id: typeof a.id === 'string' && a.id ? a.id : crypto.randomUUID(),
      name: typeof a.name === 'string' && a.name.trim() ? a.name.trim() : 'API 账号',
      provider: ['openRouter', 'deepSeek', 'openAIAdmin', 'anthropicAdmin'].includes(a.provider) ? a.provider : 'openRouter',
      apiKey: typeof a.apiKey === 'string' ? a.apiKey : '',
      baseURL: typeof a.baseURL === 'string' ? a.baseURL : '',
      enabled: a.enabled !== false
    }))
    : [];

  const enabledLocalSources = Array.isArray(raw.enabledLocalSources)
    ? raw.enabledLocalSources.filter((s) => SUPPORTED_LOCAL_SOURCES.includes(s))
    : def.enabledLocalSources;

  return {
    plans,
    apiAccounts,
    enabledLocalSources,
    customPaths: (raw.customPaths && typeof raw.customPaths === 'object') ? raw.customPaths : {},
    refreshIntervalSeconds: typeof raw.refreshIntervalSeconds === 'number' && Number.isFinite(raw.refreshIntervalSeconds)
      ? Math.max(15, Math.trunc(raw.refreshIntervalSeconds))
      : 60,
    menuBarDisplayMode: ['remainingAndTokens', 'remainingOnly', 'tokensOnly', 'iconOnly'].includes(raw.menuBarDisplayMode)
      ? raw.menuBarDisplayMode
      : 'remainingAndTokens',
    preferNetTokensHeadline: raw.preferNetTokensHeadline === true,
    currencyRateCNY: typeof raw.currencyRateCNY === 'number' && Number.isFinite(raw.currencyRateCNY) && raw.currencyRateCNY > 0
      ? raw.currencyRateCNY
      : 7.25,
    showCNY: raw.showCNY === true
  };
}

export class ConfigStore {
  constructor(baseDir = getDefaultConfigDir()) {
    this.baseDir = baseDir;
    this.configPath = path.join(baseDir, 'config.json');
    this.cachePath = path.join(baseDir, 'parse_cache_win_v1.json');
  }

  load() {
    if (!fs.existsSync(this.configPath)) {
      const initial = createDefaultConfig();
      try { this.save(initial); } catch { /* ignore */ }
      return initial;
    }
    try {
      const raw = JSON.parse(fs.readFileSync(this.configPath, 'utf8'));
      return sanitizeConfig(raw);
    } catch {
      // Preserve corrupt config file as backup so user secrets/plans are never silently destroyed
      try {
        const backup = path.join(this.baseDir, `config.json.corrupt.${Math.floor(Date.now() / 1000)}`);
        fs.copyFileSync(this.configPath, backup);
        if (process.platform !== 'win32') fs.chmodSync(backup, 0o600);
      } catch {
        // ignore backup error
      }
      return createDefaultConfig();
    }
  }

  save(config) {
    fs.mkdirSync(this.baseDir, { recursive: true });
    const payload = JSON.stringify(sanitizeConfig(config), null, 2);
    const tmp = path.join(this.baseDir, `.config.json.tmp.${crypto.randomUUID()}`);
    // Create temp file with 0600 from birth (zero 0644 window on POSIX; atomic rename on Windows/POSIX)
    const fd = fs.openSync(tmp, 'wx', 0o600);
    try {
      fs.writeFileSync(fd, payload, 'utf8');
      fs.fsyncSync(fd);
    } finally {
      fs.closeSync(fd);
    }
    fs.renameSync(tmp, this.configPath);
  }

  exportReportCSV(snapshot) {
    fs.mkdirSync(this.baseDir, { recursive: true });
    const d = new Date(snapshot.generatedAtMs || Date.now());
    const stamp = `${d.getFullYear()}${String(d.getMonth() + 1).padStart(2, '0')}${String(d.getDate()).padStart(2, '0')}-${String(d.getHours()).padStart(2, '0')}${String(d.getMinutes()).padStart(2, '0')}${String(d.getSeconds()).padStart(2, '0')}`;
    const outPath = path.join(this.baseDir, `TokenPulse-Report-${stamp}.csv`);
    const lines = [
      'Section,Name,Source/Tier,Requests,FreshInput,RegularOutput,CacheRead,CacheWrite,Thinking,TotalTokens,UsedPercent,RemainingPercent,EstimatedCostUSD'
    ];
    for (const ps of snapshot.planStatuses) {
      lines.push([
        'Plan',
        escapeCSV(ps.plan.name),
        escapeCSV(ps.plan.tier),
        ps.hasUnknownRequestCount && ps.requestCount === 0 ? 'N/A' : String(ps.requestCount),
        String(ps.usedTokens.freshInput),
        String(ps.usedTokens.regularOutput),
        String(ps.usedTokens.cacheRead),
        String(ps.usedTokens.cacheWrite),
        String(ps.usedTokens.thinking),
        String(ps.usedTotals.totalTokens),
        ps.usedPercent !== null ? ps.usedPercent.toFixed(2) : 'N/A',
        ps.remainingPercent !== null ? ps.remainingPercent.toFixed(2) : 'N/A',
        (ps.estimatedCostUSD || 0).toFixed(4)
      ].join(','));
    }
    for (const ms of snapshot.modelSummaries) {
      lines.push([
        'Model',
        escapeCSV(ms.model),
        escapeCSV(`${ms.source} / ${ms.category}`),
        ms.hasUnknownRequestCount && ms.requests === 0 ? 'N/A' : String(ms.requests),
        String(ms.tokens.freshInput),
        String(ms.tokens.regularOutput),
        String(ms.tokens.cacheRead),
        String(ms.tokens.cacheWrite),
        String(ms.tokens.thinking),
        String(ms.totals.totalTokens),
        'N/A',
        'N/A',
        (ms.estimatedCostUSD || 0).toFixed(4)
      ].join(','));
    }
    fs.writeFileSync(outPath, lines.join('\n'), 'utf8');
    return outPath;
  }
}
