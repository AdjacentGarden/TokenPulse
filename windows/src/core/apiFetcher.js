// Official REST API fetchers with HTTPS/localhost validation, manual cross-origin redirect guard, and full pagination.

import {
  parseISO8601Ms,
  safeInt,
  safeOptionalInt,
  safeDouble,
  saturatingAdd,
  breakdownTotals,
  formatCurrencyRaw
} from './dateAndMath.js';
import { classifyCategory, estimateCostUSD } from './pricing.js';

export const API_PROVIDERS = {
  openRouter: {
    id: 'openRouter',
    displayName: 'OpenRouter',
    source: 'openRouter',
    defaultBaseURL: 'https://openrouter.ai',
    keyHint: 'sk-or-v1-...'
  },
  deepSeek: {
    id: 'deepSeek',
    displayName: 'DeepSeek',
    source: 'deepSeek',
    defaultBaseURL: 'https://api.deepseek.com',
    keyHint: 'sk-...'
  },
  openAIAdmin: {
    id: 'openAIAdmin',
    displayName: 'OpenAI (Admin Key)',
    source: 'openAIAPI',
    defaultBaseURL: 'https://api.openai.com',
    keyHint: 'sk-admin-...'
  },
  anthropicAdmin: {
    id: 'anthropicAdmin',
    displayName: 'Anthropic (Admin Key)',
    source: 'anthropicAPI',
    defaultBaseURL: 'https://api.anthropic.com',
    keyHint: 'sk-ant-admin...'
  }
};

export function validateBaseURL(raw) {
  try {
    const u = new URL(String(raw || '').trim());
    const scheme = u.protocol.toLowerCase();
    const host = u.hostname.toLowerCase();
    const isLocal = host === 'localhost' || host === '127.0.0.1' || host === '::1' || host === '[::1]';
    if (scheme !== 'https:' && !(scheme === 'http:' && isLocal)) {
      return null;
    }
    u.search = '';
    u.hash = '';
    return u;
  } catch {
    return null;
  }
}

export function buildEndpointURL(baseURL, relPath, queryPairs = []) {
  const u = new URL(baseURL.toString());
  const cleanBase = u.pathname.endsWith('/') ? u.pathname.slice(0, -1) : u.pathname;
  const cleanRel = relPath.startsWith('/') ? relPath : `/${relPath}`;
  u.pathname = cleanBase + cleanRel;
  u.search = '';
  for (const [k, v] of queryPairs) {
    u.searchParams.append(k, String(v));
  }
  return u;
}

const MAX_PAGES = 30;
const MAX_SAME_ORIGIN_REDIRECTS = 3;

export async function safeGetJSON(url, headers, fetchImpl = globalThis.fetch) {
  let currentURL = new URL(url.toString());
  for (let hop = 0; hop <= MAX_SAME_ORIGIN_REDIRECTS; hop += 1) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 12_000);
    let resp;
    try {
      resp = await fetchImpl(currentURL.toString(), {
        method: 'GET',
        headers: { Accept: 'application/json', ...headers },
        redirect: 'manual',
        signal: controller.signal
      });
    } finally {
      clearTimeout(timer);
    }

    if (resp.status >= 300 && resp.status < 400) {
      const loc = resp.headers.get('location');
      if (!loc) throw new Error(`HTTP ${resp.status} 缺少 Location 头`);
      const nextURL = new URL(loc, currentURL);
      if (nextURL.origin !== currentURL.origin) {
        throw new Error(`已阻止跨源重定向（${currentURL.origin} -> ${nextURL.origin}），避免 API Key 泄露`);
      }
      currentURL = nextURL;
      continue;
    }

    const text = await resp.text();
    if (resp.status < 200 || resp.status >= 300) {
      throw new Error(`HTTP ${resp.status}: ${text.slice(0, 200)}`);
    }
    let obj;
    try {
      obj = JSON.parse(text);
    } catch {
      throw new Error('返回数据不是有效的 JSON');
    }
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
      throw new Error('返回数据不是有效的 JSON 对象');
    }
    if (obj.error !== undefined && obj.error !== null) {
      const msg = typeof obj.error === 'object' ? (obj.error.message || JSON.stringify(obj.error)) : String(obj.error);
      if (msg) throw new Error(`API 错误: ${msg}`);
    }
    return obj;
  }
  throw new Error('重定向次数过多');
}

export async function fetchAPIAccount(account, nowMs = Date.now(), fetchImpl = globalThis.fetch) {
  const providerMeta = API_PROVIDERS[account.provider];
  const source = providerMeta ? providerMeta.source : 'custom';
  const apiKey = String(account.apiKey || '').trim();

  if (!apiKey) {
    return {
      events: [],
      snapshot: null,
      diagnostic: {
        id: `api-${account.id}`,
        source,
        title: account.name,
        pathOrEndpoint: account.baseURL || '',
        fileCount: 0,
        eventCount: 0,
        cacheHitFiles: 0,
        statusMessage: '未填写 API Key',
        isError: true
      }
    };
  }

  const baseURL = validateBaseURL(account.baseURL || providerMeta?.defaultBaseURL);
  if (!baseURL) {
    return {
      events: [],
      snapshot: null,
      diagnostic: {
        id: `api-${account.id}`,
        source,
        title: account.name,
        pathOrEndpoint: account.baseURL || '',
        fileCount: 0,
        eventCount: 0,
        cacheHitFiles: 0,
        statusMessage: '无效的 Base URL（仅允许 HTTPS，或本机 localhost HTTP）',
        isError: true
      }
    };
  }

  switch (account.provider) {
    case 'openRouter': return fetchOpenRouter(account, baseURL, apiKey, nowMs, fetchImpl);
    case 'deepSeek': return fetchDeepSeek(account, baseURL, apiKey, nowMs, fetchImpl);
    case 'openAIAdmin': return fetchOpenAIAdmin(account, baseURL, apiKey, nowMs, fetchImpl);
    case 'anthropicAdmin': return fetchAnthropicAdmin(account, baseURL, apiKey, nowMs, fetchImpl);
    default:
      return {
        events: [],
        snapshot: null,
        diagnostic: {
          id: `api-${account.id}`,
          source,
          title: account.name,
          pathOrEndpoint: baseURL.toString(),
          fileCount: 0,
          eventCount: 0,
          cacheHitFiles: 0,
          statusMessage: '不支持的 API 平台类型',
          isError: true
        }
      };
  }
}

async function fetchOpenRouter(account, baseURL, apiKey, nowMs, fetchImpl) {
  const keyURL = buildEndpointURL(baseURL, '/api/v1/key');
  try {
    const keyObj = await safeGetJSON(keyURL, { Authorization: `Bearer ${apiKey}` }, fetchImpl);
    const dataObj = (keyObj.data && typeof keyObj.data === 'object') ? keyObj.data : keyObj;

    const keyLimit = safeDouble(dataObj.limit);
    const keyRemaining = safeDouble(dataObj.limit_remaining);
    const cumulativeUsage = safeDouble(dataObj.usage) ?? 0;
    const limitReset = typeof dataObj.limit_reset === 'string' ? dataObj.limit_reset.toLowerCase() : null;
    const isFree = dataObj.is_free_tier === true;

    let acctTotal = null;
    let acctRem = null;
    try {
      const credURL = buildEndpointURL(baseURL, '/api/v1/credits');
      const credObj = await safeGetJSON(credURL, { Authorization: `Bearer ${apiKey}` }, fetchImpl);
      const credData = credObj.data || credObj;
      const tot = safeDouble(credData.total_credits);
      const used = safeDouble(credData.total_usage);
      if (tot !== null && used !== null) {
        acctTotal = tot;
        acctRem = Math.max(0, tot - used);
      }
    } catch {
      // /credits optional if key lacks permission
    }

    let usedPercent = null;
    let displayBalance = acctRem;
    let displayLimit = keyLimit ?? acctTotal;
    let displayUsed = cumulativeUsage;
    const noteParts = [];

    if (keyLimit !== null && keyLimit > 0) {
      if (keyRemaining !== null) {
        const usedInWin = Math.max(0, keyLimit - keyRemaining);
        usedPercent = Math.min(100, (usedInWin / keyLimit) * 100);
        displayUsed = usedInWin;
        displayBalance = keyRemaining;
      } else {
        const winUsage = limitReset === 'daily' ? (safeDouble(dataObj.usage_daily) ?? cumulativeUsage)
          : limitReset === 'weekly' ? (safeDouble(dataObj.usage_weekly) ?? cumulativeUsage)
          : limitReset === 'monthly' ? (safeDouble(dataObj.usage_monthly) ?? cumulativeUsage)
          : cumulativeUsage;
        usedPercent = Math.min(100, (winUsage / keyLimit) * 100);
        displayUsed = winUsage;
        displayBalance = Math.max(0, keyLimit - winUsage);
      }
      if (limitReset) noteParts.push(`Key 周期: ${limitReset}`);
      if (acctRem !== null) noteParts.push(`账户总余 $${acctRem.toFixed(2)}`);
    } else if (acctTotal !== null && acctTotal > 0 && acctRem !== null) {
      const acctUsed = Math.max(0, acctTotal - acctRem);
      usedPercent = Math.min(100, (acctUsed / acctTotal) * 100);
      displayLimit = acctTotal;
      displayUsed = acctUsed;
      displayBalance = acctRem;
      noteParts.push('账户总积分同步');
    }

    const snapshot = {
      source: 'openRouter',
      accountID: account.id,
      profileID: null,
      limitID: `openrouter-${account.id}`,
      planLabel: `${account.name} (${isFree ? 'Free' : 'Paid'})`,
      capturedAtMs: nowMs,
      primaryUsedPercent: usedPercent,
      primaryWindowMinutes: null,
      primaryResetsAtMs: null,
      secondaryUsedPercent: null,
      secondaryWindowMinutes: null,
      secondaryResetsAtMs: null,
      creditBalance: displayBalance,
      creditLimit: displayLimit,
      creditUsed: displayUsed,
      currency: 'USD',
      isUnlimited: displayLimit === null,
      supportsOverflowCredits: false, // Never suppress critical alerts for ordinary OpenRouter key limits
      note: noteParts.length ? noteParts.join(' · ') : 'OpenRouter 实时余额同步'
    };

    return {
      events: [],
      snapshot,
      diagnostic: {
        id: `api-${account.id}`,
        source: 'openRouter',
        title: account.name,
        pathOrEndpoint: keyURL.toString(),
        fileCount: 0,
        eventCount: 0,
        cacheHitFiles: 0,
        statusMessage: displayBalance !== null ? `已同步 · 余额 $${displayBalance.toFixed(2)}` : '已同步',
        isError: false
      }
    };
  } catch (err) {
    return apiErrorResult(account, 'openRouter', keyURL.toString(), err);
  }
}

async function fetchDeepSeek(account, baseURL, apiKey, nowMs, fetchImpl) {
  const url = buildEndpointURL(baseURL, '/user/balance');
  try {
    const obj = await safeGetJSON(url, { Authorization: `Bearer ${apiKey}` }, fetchImpl);
    const infos = Array.isArray(obj.balance_infos) ? obj.balance_infos : [];
    if (infos.length === 0) throw new Error('响应缺少 balance_infos');
    const isAvailable = obj.is_available !== false;
    const chosen = infos.find((x) => (safeDouble(x.total_balance) ?? 0) > 0) || infos[0];
    const currency = String(chosen.currency || 'CNY').toUpperCase();
    const totalBalance = safeDouble(chosen.total_balance) ?? 0;
    const granted = safeDouble(chosen.granted_balance) ?? 0;
    const toppedUp = safeDouble(chosen.topped_up_balance) ?? 0;

    let note = `赠送 ${granted.toFixed(2)} · 充值 ${toppedUp.toFixed(2)} ${currency}`;
    if (infos.length > 1) {
      const extras = infos
        .filter((x) => String(x.currency || '').toUpperCase() !== currency)
        .map((x) => formatCurrencyRaw(safeDouble(x.total_balance) ?? 0, x.currency || 'USD'));
      if (extras.length) note += ` · 其他币种: ${extras.join(', ')}`;
    }
    if (!isAvailable) note = `账户余额不可用 · ${note}`;

    const snapshot = {
      source: 'deepSeek',
      accountID: account.id,
      profileID: null,
      limitID: `deepseek-${account.id}`,
      planLabel: `${account.name} · DeepSeek`,
      capturedAtMs: nowMs,
      primaryUsedPercent: isAvailable ? null : 100,
      primaryWindowMinutes: null,
      primaryResetsAtMs: null,
      secondaryUsedPercent: null,
      secondaryWindowMinutes: null,
      secondaryResetsAtMs: null,
      creditBalance: totalBalance,
      creditLimit: null,
      creditUsed: null,
      currency,
      isUnlimited: false,
      supportsOverflowCredits: false,
      note
    };

    return {
      events: [],
      snapshot,
      diagnostic: {
        id: `api-${account.id}`,
        source: 'deepSeek',
        title: account.name,
        pathOrEndpoint: url.toString(),
        fileCount: 0,
        eventCount: 0,
        cacheHitFiles: 0,
        statusMessage: `已同步 · 余额 ${formatCurrencyRaw(totalBalance, currency)}`,
        isError: !isAvailable
      }
    };
  } catch (err) {
    return apiErrorResult(account, 'deepSeek', url.toString(), err);
  }
}

async function fetchOpenAIAdmin(account, baseURL, apiKey, nowMs, fetchImpl) {
  const startSec = Math.floor((nowMs - 30 * 86400 * 1000) / 1000);
  const events = [];
  let nextPage = null;
  let pages = 0;
  let lastURL = baseURL.toString();

  try {
    do {
      pages += 1;
      const query = [
        ['start_time', startSec],
        ['bucket_width', '1d'],
        ['group_by[]', 'model']
      ];
      if (nextPage) query.push(['page', nextPage]);
      const url = buildEndpointURL(baseURL, '/v1/organization/usage/completions', query);
      lastURL = url.toString();
      const obj = await safeGetJSON(url, { Authorization: `Bearer ${apiKey}` }, fetchImpl);
      const buckets = Array.isArray(obj.data) ? obj.data : [];

      for (const bucket of buckets) {
        const bSec = safeDouble(bucket.start_time);
        if (bSec === null) continue;
        const tsMs = bSec * 1000;
        const results = Array.isArray(bucket.results) ? bucket.results : [];
        for (let i = 0; i < results.length; i += 1) {
          const item = results[i];
          const model = (typeof item.model === 'string' && item.model) ? item.model : 'openai-api';
          const totalIn = safeInt(item.input_tokens);
          const cacheRead = safeInt(item.input_cached_tokens);
          const cacheWrite = safeInt(item.input_cache_creation_tokens);
          const freshInput = Math.max(0, totalIn - saturatingAdd(cacheRead, cacheWrite));
          const regularOutput = safeInt(item.output_tokens);
          const reqs = safeOptionalInt(item.num_model_requests);
          const tokens = { freshInput, regularOutput, cacheRead, cacheWrite, thinking: 0 };
          if (breakdownTotals(tokens).totalTokens <= 0) continue;
          const category = classifyCategory('openAIAPI', model, tokens);
          events.push({
            id: `openai-api::${account.id}::${Math.trunc(bSec)}::${model}::${pages}-${i}`,
            timestampMs: tsMs,
            source: 'openAIAPI',
            model,
            category,
            tokens,
            sessionID: null,
            requestCount: reqs,
            isDailyAggregate: true,
            estimatedCostUSD: estimateCostUSD(model, tokens)
          });
        }
      }

      nextPage = (obj.has_more === true && typeof obj.next_page === 'string' && obj.next_page) ? obj.next_page : null;
    } while (nextPage && pages < MAX_PAGES);

    const truncNote = nextPage ? `（达到 ${MAX_PAGES} 页上限，结果可能不完整）` : '';
    return {
      events,
      snapshot: null,
      diagnostic: {
        id: `api-${account.id}`,
        source: 'openAIAPI',
        title: account.name,
        pathOrEndpoint: lastURL,
        fileCount: 0,
        eventCount: events.length,
        cacheHitFiles: 0,
        statusMessage: `已同步 30 天用量（${pages} 页 / ${events.length} 个日桶）${truncNote}`,
        isError: Boolean(nextPage)
      }
    };
  } catch (err) {
    return {
      events,
      snapshot: null,
      diagnostic: {
        id: `api-${account.id}`,
        source: 'openAIAPI',
        title: account.name,
        pathOrEndpoint: lastURL,
        fileCount: 0,
        eventCount: events.length,
        cacheHitFiles: 0,
        statusMessage: `第 ${pages} 页拉取失败: ${err.message}`,
        isError: true
      }
    };
  }
}

async function fetchAnthropicAdmin(account, baseURL, apiKey, nowMs, fetchImpl) {
  const startingAt = new Date(nowMs - 30 * 86400 * 1000).toISOString();
  const events = [];
  let nextPage = null;
  let pages = 0;
  let lastURL = baseURL.toString();

  try {
    do {
      pages += 1;
      const query = [
        ['starting_at', startingAt],
        ['bucket_width', '1d'],
        ['group_by[]', 'model']
      ];
      if (nextPage) query.push(['page', nextPage]);
      const url = buildEndpointURL(baseURL, '/v1/organizations/usage_report/messages', query);
      lastURL = url.toString();
      const obj = await safeGetJSON(url, {
        'x-api-key': apiKey,
        'anthropic-version': '2023-06-01'
      }, fetchImpl);
      const buckets = Array.isArray(obj.data) ? obj.data : [];

      for (const bucket of buckets) {
        const tsMs = parseISO8601Ms(bucket.starting_at);
        if (tsMs === null) continue;
        const results = Array.isArray(bucket.results) ? bucket.results : [];
        for (let i = 0; i < results.length; i += 1) {
          const item = results[i];
          const model = (typeof item.model === 'string' && item.model) ? item.model : 'anthropic-api';
          const freshInput = safeInt(item.uncached_input_tokens);
          const cacheRead = safeInt(item.cache_read_input_tokens);
          const cw5m = item.cache_creation ? safeInt(item.cache_creation.ephemeral_5m_input_tokens) : 0;
          const cw1h = item.cache_creation ? safeInt(item.cache_creation.ephemeral_1h_input_tokens) : 0;
          const cacheWrite = saturatingAdd(cw5m, cw1h);
          const regularOutput = safeInt(item.output_tokens);
          const tokens = { freshInput, regularOutput, cacheRead, cacheWrite, thinking: 0 };
          if (breakdownTotals(tokens).totalTokens <= 0) continue;
          const category = classifyCategory('anthropicAPI', model, tokens);
          events.push({
            id: `anthropic-api::${account.id}::${Math.trunc(tsMs / 1000)}::${model}::${pages}-${i}`,
            timestampMs: tsMs,
            source: 'anthropicAPI',
            model,
            category,
            tokens,
            sessionID: null,
            requestCount: null, // Anthropic omits request counts
            isDailyAggregate: true,
            estimatedCostUSD: estimateCostUSD(model, tokens, cw1h)
          });
        }
      }

      nextPage = (obj.has_more === true && typeof obj.next_page === 'string' && obj.next_page) ? obj.next_page : null;
    } while (nextPage && pages < MAX_PAGES);

    const truncNote = nextPage ? `（达到 ${MAX_PAGES} 页上限，结果可能不完整）` : '';
    return {
      events,
      snapshot: null,
      diagnostic: {
        id: `api-${account.id}`,
        source: 'anthropicAPI',
        title: account.name,
        pathOrEndpoint: lastURL,
        fileCount: 0,
        eventCount: events.length,
        cacheHitFiles: 0,
        statusMessage: `已同步 30 天用量（${pages} 页 / ${events.length} 个日桶）${truncNote}`,
        isError: Boolean(nextPage)
      }
    };
  } catch (err) {
    return {
      events,
      snapshot: null,
      diagnostic: {
        id: `api-${account.id}`,
        source: 'anthropicAPI',
        title: account.name,
        pathOrEndpoint: lastURL,
        fileCount: 0,
        eventCount: events.length,
        cacheHitFiles: 0,
        statusMessage: `第 ${pages} 页拉取失败: ${err.message}`,
        isError: true
      }
    };
  }
}

function apiErrorResult(account, source, endpoint, err) {
  return {
    events: [],
    snapshot: null,
    diagnostic: {
      id: `api-${account.id}`,
      source,
      title: account.name,
      pathOrEndpoint: endpoint,
      fileCount: 0,
      eventCount: 0,
      cacheHitFiles: 0,
      statusMessage: `拉取失败: ${err?.message || String(err)}`,
      isError: true
    }
  };
}
