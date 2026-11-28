// Strict ISO-8601 calendar validation, overflow/boolean-safe numeric parsing, and formatters.

const MAX_SAFE = Number.MAX_SAFE_INTEGER;

export function saturatingAdd(a, b) {
  const sum = a + b;
  if (!Number.isFinite(sum) || sum > MAX_SAFE) return MAX_SAFE;
  if (sum < 0) return 0;
  return Math.trunc(sum);
}

export function safeInt(val) {
  if (typeof val === 'boolean' || val === null || val === undefined) return 0;
  if (typeof val === 'number') {
    if (!Number.isFinite(val) || val <= 0) return 0;
    return val >= MAX_SAFE ? MAX_SAFE : Math.trunc(val);
  }
  if (typeof val === 'string') {
    const trimmed = val.trim();
    if (!/^\d+$/.test(trimmed)) return 0;
    const n = Number(trimmed);
    return Number.isFinite(n) ? Math.min(MAX_SAFE, Math.trunc(n)) : 0;
  }
  return 0;
}

export function safeOptionalInt(val) {
  if (typeof val === 'boolean' || val === null || val === undefined) return null;
  if (typeof val === 'number') {
    if (!Number.isFinite(val)) return null;
    return Math.trunc(val);
  }
  if (typeof val === 'string') {
    const trimmed = val.trim();
    if (!/^-?\d+$/.test(trimmed)) return null;
    const n = Number(trimmed);
    return Number.isFinite(n) ? Math.trunc(n) : null;
  }
  return null;
}

export function safeDouble(val) {
  if (typeof val === 'boolean' || val === null || val === undefined) return null;
  if (typeof val === 'number') return Number.isFinite(val) ? val : null;
  if (typeof val === 'string') {
    const trimmed = val.trim();
    if (!trimmed) return null;
    const n = Number(trimmed);
    return Number.isFinite(n) ? n : null;
  }
  return null;
}

function daysInMonth(year, month) {
  if ([1, 3, 5, 7, 8, 10, 12].includes(month)) return 31;
  if ([4, 6, 9, 11].includes(month)) return 30;
  if (month === 2) {
    const leap = (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0;
    return leap ? 29 : 28;
  }
  return 0;
}

const ISO_RE = /^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(Z|z|([+-])(\d{2}):?(\d{2}))?$/;

/**
 * Strict ISO-8601 parser that rejects invalid calendar dates (e.g. 2026-02-30) and trailing garbage.
 * Returns epoch milliseconds (number) or null.
 */
export function parseISO8601Ms(raw) {
  if (typeof raw !== 'string' || raw.length < 19) return null;
  const m = ISO_RE.exec(raw);
  if (!m) return null;
  const year = Number(m[1]);
  const month = Number(m[2]);
  const day = Number(m[3]);
  const hour = Number(m[4]);
  const minute = Number(m[5]);
  const second = Number(m[6]);
  if (year < 1970 || year > 9999) return null;
  if (month < 1 || month > 12) return null;
  if (day < 1 || day > daysInMonth(year, month)) return null;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59 || second < 0 || second > 60) return null;

  let fracMs = 0;
  if (m[7]) {
    const padded = (m[7] + '000').slice(0, 3);
    fracMs = Number(padded);
  }

  let tzOffsetMs = 0;
  if (m[8] && m[8] !== 'Z' && m[8] !== 'z') {
    const sign = m[9] === '+' ? 1 : -1;
    const tzH = Number(m[10]);
    const tzM = Number(m[11]);
    if (tzH > 23 || tzM > 59) return null;
    tzOffsetMs = sign * (tzH * 3600 + tzM * 60) * 1000;
  }

  const utcMs = Date.UTC(year, month - 1, day, hour, minute, Math.min(second, 59), fracMs)
    + (second === 60 ? 1000 : 0);
  return utcMs - tzOffsetMs;
}

export function emptyBreakdown() {
  return { freshInput: 0, regularOutput: 0, cacheRead: 0, cacheWrite: 0, thinking: 0 };
}

export function addBreakdown(a, b) {
  return {
    freshInput: saturatingAdd(a.freshInput, b.freshInput),
    regularOutput: saturatingAdd(a.regularOutput, b.regularOutput),
    cacheRead: saturatingAdd(a.cacheRead, b.cacheRead),
    cacheWrite: saturatingAdd(a.cacheWrite, b.cacheWrite),
    thinking: saturatingAdd(a.thinking, b.thinking)
  };
}

export function breakdownTotals(t) {
  const totalInput = saturatingAdd(saturatingAdd(t.freshInput, t.cacheRead), t.cacheWrite);
  const totalOutput = saturatingAdd(t.regularOutput, t.thinking);
  const totalTokens = saturatingAdd(totalInput, totalOutput);
  const nonCachedTokens = saturatingAdd(saturatingAdd(t.freshInput, t.cacheWrite), totalOutput);
  const cacheHitRate = totalInput > 0 ? t.cacheRead / totalInput : 0;
  return { totalInput, totalOutput, totalTokens, nonCachedTokens, cacheHitRate };
}

export function weightedBreakdownTotal(t, cacheReadWeight) {
  const { nonCachedTokens } = breakdownTotals(t);
  const w = Number.isFinite(cacheReadWeight) ? Math.max(0, Math.min(1, cacheReadWeight)) : 0;
  return saturatingAdd(nonCachedTokens, Math.round(t.cacheRead * w));
}

export function formatCompact(value) {
  const abs = Math.abs(value || 0);
  const sign = value < 0 ? '-' : '';
  if (abs >= 1e9) return `${sign}${(abs / 1e9).toFixed(2)}B`;
  if (abs >= 1e6) return `${sign}${(abs / 1e6).toFixed(2)}M`;
  if (abs >= 1e4) return `${sign}${(abs / 1e3).toFixed(1)}K`;
  if (abs >= 1e3) return `${sign}${(abs / 1e3).toFixed(2)}K`;
  return `${Math.trunc(value || 0)}`;
}

export function formatTPS(val) {
  if (!Number.isFinite(val) || val <= 0) return '0/s';
  if (val >= 1e6) return `${(val / 1e6).toFixed(2)}M/s`;
  if (val >= 1e3) return `${(val / 1e3).toFixed(1)}K/s`;
  if (val >= 10) return `${Math.round(val)}/s`;
  return `${val.toFixed(1)}/s`;
}

export function formatPercent(val, decimals = 1) {
  const safe = Number.isFinite(val) ? val : 0;
  return `${safe.toFixed(decimals)}%`;
}

export function formatCurrency(usd, showCNY = false, rateCNY = 7.25) {
  const safeUSD = Number.isFinite(usd) ? usd : 0;
  const safeRate = Number.isFinite(rateCNY) && rateCNY > 0 ? rateCNY : 7.25;
  return showCNY ? `¥${(safeUSD * safeRate).toFixed(2)}` : `$${safeUSD.toFixed(2)}`;
}

export function formatCurrencyRaw(amount, currency = 'USD') {
  const safe = Number.isFinite(amount) ? amount : 0;
  const cur = String(currency || 'USD').toUpperCase();
  if (cur === 'CNY' || cur === 'RMB') return `¥${safe.toFixed(2)}`;
  if (cur === 'USD') return `$${safe.toFixed(2)}`;
  if (cur === 'CREDITS') return safe >= 1000 ? `${(safe / 1000).toFixed(1)}K 积分` : `${safe.toFixed(1)} 积分`;
  return `${safe.toFixed(2)} ${cur}`;
}

export function formatCountdown(targetMs, nowMs = Date.now(), isHardReset = true) {
  const deltaSec = Math.floor((targetMs - nowMs) / 1000);
  const verb = isHardReset ? '后重置' : '后滑出最早记录';
  if (deltaSec <= 0) return isHardReset ? '即将重置' : '即将滑出';
  const days = Math.floor(deltaSec / 86400);
  const hours = Math.floor((deltaSec % 86400) / 3600);
  const mins = Math.floor((deltaSec % 3600) / 60);
  let span = '';
  if (days > 0) span = `${days}天 ${hours}小时`;
  else if (hours > 0) span = `${hours}小时 ${mins}分`;
  else span = `${Math.max(1, mins)}分钟`;

  if (isHardReset) {
    const d = new Date(targetMs);
    const hh = String(d.getHours()).padStart(2, '0');
    const mm = String(d.getMinutes()).padStart(2, '0');
    const mo = String(d.getMonth() + 1).padStart(2, '0');
    const dd = String(d.getDate()).padStart(2, '0');
    const stamp = days > 0 ? `${mo}/${dd} ${hh}:${mm}` : `${hh}:${mm}`;
    return `${span}${verb} (${stamp})`;
  }
  return `约 ${span}${verb}`;
}

export function escapeCSV(value) {
  let safe = String(value ?? '').replace(/\r\n/g, ' ').replace(/[\r\n]/g, ' ');
  if (/^[=+\-@]/.test(safe)) safe = `'${safe}`;
  if (safe.includes(',') || safe.includes('"')) {
    return `"${safe.replace(/"/g, '""')}"`;
  }
  return safe;
}
