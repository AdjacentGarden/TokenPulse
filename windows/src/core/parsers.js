import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import {
  parseISO8601Ms,
  safeInt,
  safeOptionalInt,
  safeDouble,
  saturatingAdd,
  breakdownTotals
} from './dateAndMath.js';
import { classifyCategory, estimateCostUSD } from './pricing.js';

export function getDefaultLogPath(source, homeDir = os.homedir()) {
  switch (source) {
    case 'antigravity': return path.join(homeDir, '.gemini', 'antigravity', 'brain');
    case 'codex': return path.join(homeDir, '.codex', 'sessions');
    case 'claudeCode': return path.join(homeDir, '.claude', 'projects');
    case 'traeCLI': return path.join(homeDir, '.trae', 'cli');
    case 'geminiCLI': return path.join(homeDir, '.gemini', 'tmp');
    default: return homeDir;
  }
}

export function resolveLogPath(source, customPaths = {}, homeDir = os.homedir()) {
  const raw = customPaths?.[source];
  if (typeof raw === 'string' && raw.trim()) {
    const trimmed = raw.trim();
    if (trimmed.startsWith('~')) {
      return path.join(homeDir, trimmed.slice(1));
    }
    return trimmed;
  }
  return getDefaultLogPath(source, homeDir);
}

function walkFiles(dir, predicate, out = []) {
  if (!fs.existsSync(dir)) return out;
  let entries;
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return out;
  }
  for (const ent of entries) {
    const full = path.join(dir, ent.name);
    if (ent.isDirectory()) {
      walkFiles(full, predicate, out);
    } else if (ent.isFile() && predicate(full, ent.name)) {
      out.push(full);
    }
  }
  return out;
}

// MARK: - Discovery

export function discoverAntigravityFiles(rootDir) {
  if (!fs.existsSync(rootDir)) return [];
  let entries;
  try {
    entries = fs.readdirSync(rootDir, { withFileTypes: true });
  } catch {
    return [];
  }
  const files = [];
  for (const ent of entries) {
    if (!ent.isDirectory() || ent.name.startsWith('.')) continue;
    const tp = path.join(rootDir, ent.name, '.system_generated', 'logs', 'transcript.jsonl');
    if (fs.existsSync(tp)) files.push(tp);
  }
  return files;
}

export function discoverCodexFiles(rootDir) {
  const files = [];
  const isJsonl = (_, name) => name.toLowerCase().endsWith('.jsonl');
  if (fs.existsSync(rootDir)) {
    walkFiles(rootDir, isJsonl, files);
  }
  const parent = path.dirname(rootDir);
  const archived = path.join(parent, 'archived_sessions');
  if (fs.existsSync(archived)) {
    walkFiles(archived, isJsonl, files);
  }
  if (path.basename(parent) === '.codex') {
    const homeDir = path.dirname(parent);
    try {
      for (const ent of fs.readdirSync(homeDir, { withFileTypes: true })) {
        if (ent.isDirectory() && ent.name.startsWith('.codex-')) {
          for (const sub of ['sessions', 'archived_sessions']) {
            const subDir = path.join(homeDir, ent.name, sub);
            if (fs.existsSync(subDir)) walkFiles(subDir, isJsonl, files);
          }
        }
      }
    } catch {
      // ignore home listing errors
    }
  }
  return files;
}

export function discoverTraeFiles(rootDir) {
  const files = [];
  const isJsonl = (_, name) => name.toLowerCase().endsWith('.jsonl');
  for (const sub of ['sessions', 'archived_sessions']) {
    const subDir = path.join(rootDir, sub);
    if (fs.existsSync(subDir)) walkFiles(subDir, isJsonl, files);
  }
  return files;
}

export function discoverClaudeFiles(rootDir) {
  return walkFiles(rootDir, (_, name) => name.toLowerCase().endsWith('.jsonl'));
}

export function discoverGeminiCLIFiles(rootDir) {
  return walkFiles(rootDir, (full, name) => {
    const lower = name.toLowerCase();
    const norm = full.replace(/\\/g, '/');
    return (lower.endsWith('.json') || lower.endsWith('.jsonl')) && norm.includes('/chats/');
  });
}

// MARK: - Streaming Reader Helper (Throws on I/O error; never mmap)

async function streamLines(filePath, onLine) {
  const fd = await fs.promises.open(filePath, 'r');
  try {
    const rs = fd.createReadStream({ encoding: 'utf8', highWaterMark: 262_144 });
    const rl = readline.createInterface({ input: rs, crlfDelay: Infinity });
    for await (const line of rl) {
      if (line.length > 0) onLine(line);
    }
  } finally {
    await fd.close().catch(() => {});
  }
}

// MARK: - Antigravity Parser

export function createAntigravityAccumulator(sessionID) {
  const eventsByKey = new Map();
  let lineIndex = 0;
  return {
    processLine(line) {
      lineIndex += 1;
      if (!line.includes('PLANNER_RESPONSE')) return;
      if (!line.includes('input_tokens') && !line.includes('output_tokens') && !line.includes('cache_read_tokens')) return;
      let obj;
      try { obj = JSON.parse(line); } catch { return; }
      if (!obj || obj.type !== 'PLANNER_RESPONSE') return;
      const tsMs = parseISO8601Ms(obj.created_at);
      if (tsMs === null) return;

      const freshInput = safeInt(obj.input_tokens);
      const cacheRead = safeInt(obj.cache_read_tokens);
      const cacheWrite = safeInt(obj.cache_write_tokens);
      const outputTotal = safeInt(obj.output_tokens);
      const thinking = saturatingAdd(safeInt(obj.thinking_tokens), safeInt(obj.reasoning_tokens));
      const regularOutput = thinking > 0 && thinking <= outputTotal ? outputTotal - thinking : outputTotal;
      const tokens = { freshInput, regularOutput, cacheRead, cacheWrite, thinking };
      const { totalTokens } = breakdownTotals(tokens);
      if (totalTokens <= 0) return;

      const model = (typeof obj.model === 'string' && obj.model.trim()) ? obj.model.trim() : 'antigravity-default';
      const stepInt = safeOptionalInt(obj.step_index);
      const stepKey = stepInt !== null
        ? `step-${stepInt}`
        : (typeof obj.step_index === 'string' && obj.step_index ? `step-${obj.step_index}` : `line-${lineIndex}`);
      const dedupKey = `ag::${sessionID}::${stepKey}`;
      const category = classifyCategory('antigravity', model, tokens);
      const ev = {
        id: dedupKey,
        timestampMs: tsMs,
        source: 'antigravity',
        model,
        category,
        tokens,
        sessionID,
        requestCount: 1,
        isDailyAggregate: false,
        estimatedCostUSD: estimateCostUSD(model, tokens)
      };
      const existing = eventsByKey.get(dedupKey);
      if (!existing || breakdownTotals(ev.tokens).totalTokens >= breakdownTotals(existing.tokens).totalTokens) {
        eventsByKey.set(dedupKey, ev);
      }
    },
    finish() {
      return Array.from(eventsByKey.values());
    }
  };
}

export async function parseAntigravityFile(filePath) {
  const parts = filePath.replace(/\\/g, '/').split('/');
  const logsIdx = parts.lastIndexOf('logs');
  const convID = logsIdx >= 2 ? parts[logsIdx - 2] : path.basename(path.dirname(filePath));
  const acc = createAntigravityAccumulator(convID);
  await streamLines(filePath, (line) => acc.processLine(line));
  return acc.finish();
}

// MARK: - Codex CLI & Trae CLI Parser

function parseCodexUsageDict(usage) {
  const totalIn = safeInt(usage.input_tokens);
  const cacheRead = safeInt(usage.cached_input_tokens);
  const cacheWrite = saturatingAdd(safeInt(usage.cache_write_input_tokens), safeInt(usage.cache_creation_input_tokens));
  const freshInput = Math.max(0, totalIn - saturatingAdd(cacheRead, cacheWrite));
  const totalOut = safeInt(usage.output_tokens);
  const thinking = safeInt(usage.reasoning_output_tokens);
  const regularOutput = Math.max(0, totalOut - thinking);
  return { freshInput, regularOutput, cacheRead, cacheWrite, thinking };
}

function parseCodexRateLimits(rl, capturedAtMs, source, profileID) {
  const planRaw = (typeof rl.plan_type === 'string' && rl.plan_type.trim()) ? rl.plan_type.trim() : 'pro';
  const limitID = (typeof rl.limit_id === 'string' && rl.limit_id.trim()) ? rl.limit_id.trim() : 'codex';
  const toolPrefix = source === 'traeCLI' ? 'Trae' : 'Codex';
  const planLabel = `${toolPrefix} · ${planRaw.charAt(0).toUpperCase()}${planRaw.slice(1)}`;

  let primaryUsedPercent = null;
  let primaryWindowMinutes = null;
  let primaryResetsAtMs = null;
  if (rl.primary && typeof rl.primary === 'object') {
    primaryUsedPercent = safeDouble(rl.primary.used_percent);
    primaryWindowMinutes = safeOptionalInt(rl.primary.window_minutes);
    const epoch = safeDouble(rl.primary.resets_at);
    if (epoch !== null && epoch > 0) primaryResetsAtMs = epoch * 1000;
  }

  let secondaryUsedPercent = null;
  let secondaryWindowMinutes = null;
  let secondaryResetsAtMs = null;
  if (rl.secondary && typeof rl.secondary === 'object') {
    secondaryUsedPercent = safeDouble(rl.secondary.used_percent);
    secondaryWindowMinutes = safeOptionalInt(rl.secondary.window_minutes);
    const epoch = safeDouble(rl.secondary.resets_at);
    if (epoch !== null && epoch > 0) secondaryResetsAtMs = epoch * 1000;
  }

  let creditBalance = null;
  let isUnlimited = false;
  let supportsOverflowCredits = false;
  if (rl.credits && typeof rl.credits === 'object') {
    isUnlimited = rl.credits.unlimited === true;
    const hasCreds = rl.credits.has_credits === true;
    creditBalance = safeDouble(rl.credits.balance);
    supportsOverflowCredits = hasCreds && !isUnlimited && (creditBalance ?? 0) > 0;
  }

  if (primaryUsedPercent === null && secondaryUsedPercent === null && creditBalance === null) return null;

  return {
    source,
    accountID: null,
    profileID,
    limitID,
    planLabel,
    capturedAtMs,
    primaryUsedPercent: primaryUsedPercent !== null ? Math.max(0, Math.min(100, primaryUsedPercent)) : null,
    primaryWindowMinutes,
    primaryResetsAtMs,
    secondaryUsedPercent: secondaryUsedPercent !== null ? Math.max(0, Math.min(100, secondaryUsedPercent)) : null,
    secondaryWindowMinutes,
    secondaryResetsAtMs,
    creditBalance,
    creditLimit: null,
    creditUsed: null,
    currency: 'Credits',
    isUnlimited,
    supportsOverflowCredits,
    note: `来自 ${toolPrefix} (${profileID}) 本地会话 rate_limits`
  };
}

export function inferProfileID(filePath, source) {
  if (source === 'traeCLI') return '.trae';
  const parts = filePath.replace(/\\/g, '/').split('/');
  const match = parts.find((p) => p.startsWith('.codex'));
  return match || '.codex';
}

export function createCodexAccumulator(sessionID, source = 'codex', profileID = '.codex') {
  let currentModel = 'codex-default';
  const turEvents = new Map();
  const fallbackEvents = [];
  const snapshotsByKey = new Map();
  let prevCumulativeTotal = 0;
  let resetEpochIndex = 0;
  let lineIndex = 0;

  return {
    processLine(line) {
      lineIndex += 1;
      const isTUR = line.includes('"token_usage_record"');
      const isTurnCtx = !isTUR && line.includes('"turn_context"');
      const isMeta = !isTUR && !isTurnCtx && line.includes('"session_meta"');
      const isTokenCount = !isTUR && !isTurnCtx && !isMeta && line.includes('"token_count"');
      if (!isTUR && !isTurnCtx && !isMeta && !isTokenCount) return;
      if (line.length > 65_536 && line.slice(0, 512).includes('"response_item"')) return;

      let obj;
      try { obj = JSON.parse(line); } catch { return; }
      if (!obj || !obj.payload || typeof obj.payload !== 'object') return;
      const { type, payload } = obj;

      if (type === 'turn_context') {
        if (typeof payload.model === 'string' && payload.model) currentModel = payload.model;
        return;
      }
      if (type === 'session_meta') {
        if (typeof payload.model === 'string' && payload.model) currentModel = payload.model;
        else if (currentModel === 'codex-default' && typeof payload.model_provider === 'string' && payload.model_provider) {
          currentModel = `codex-${payload.model_provider}`;
        }
        return;
      }
      if (type === 'token_usage_record') {
        const tsMs = parseISO8601Ms(obj.timestamp);
        if (tsMs === null || !payload.usage || typeof payload.usage !== 'object') return;
        const tokens = parseCodexUsageDict(payload.usage);
        if (breakdownTotals(tokens).totalTokens <= 0) return;

        const rid = typeof payload.response_id === 'string' ? payload.response_id : '';
        const threadOrSession = (typeof payload.thread_id === 'string' && payload.thread_id)
          || (typeof payload.session_id === 'string' && payload.session_id)
          || sessionID;
        const prefix = source === 'traeCLI' ? 'trae' : 'codex';
        let dedupKey;
        if (rid) {
          dedupKey = rid.length >= 20 ? `${prefix}::${rid}` : `${prefix}::${threadOrSession}::${rid}`;
        } else {
          const turnPart = (typeof payload.turn_id === 'string' && payload.turn_id) ? payload.turn_id : 'noturn';
          const ord = safeOptionalInt(obj.ordinal);
          const ordPart = ord !== null ? `ord${ord}` : `line${lineIndex}`;
          dedupKey = `${prefix}::${threadOrSession}::${turnPart}::${ordPart}`;
        }

        const identityModel = payload.model_identity && typeof payload.model_identity.model === 'string'
          ? payload.model_identity.model : '';
        const model = (typeof payload.model === 'string' && payload.model) || identityModel || currentModel;
        const category = classifyCategory(source, model, tokens);
        turEvents.set(dedupKey, {
          id: dedupKey,
          timestampMs: tsMs,
          source,
          model,
          category,
          tokens,
          sessionID: threadOrSession,
          requestCount: 1,
          isDailyAggregate: false,
          estimatedCostUSD: estimateCostUSD(model, tokens)
        });
        return;
      }
      if (type === 'event_msg' && payload.type === 'token_count') {
        const tsMs = parseISO8601Ms(obj.timestamp);
        if (tsMs === null) return;

        if (payload.rate_limits && typeof payload.rate_limits === 'object') {
          const snap = parseCodexRateLimits(payload.rate_limits, tsMs, source, profileID);
          if (snap) {
            const snapKey = `${snap.profileID}::${snap.limitID}`;
            const existing = snapshotsByKey.get(snapKey);
            if (!existing || snap.capturedAtMs >= existing.capturedAtMs) {
              snapshotsByKey.set(snapKey, snap);
            }
          }
        }

        if (payload.info && payload.info.total_token_usage) {
          const cumTotal = safeInt(payload.info.total_token_usage.total_tokens);
          let isNewStep = false;
          if (cumTotal > prevCumulativeTotal) {
            isNewStep = true;
            prevCumulativeTotal = cumTotal;
          } else if (cumTotal > 0 && cumTotal < prevCumulativeTotal) {
            resetEpochIndex += 1;
            prevCumulativeTotal = cumTotal;
            isNewStep = true;
          }
          if (isNewStep && payload.info.last_token_usage) {
            const tokens = parseCodexUsageDict(payload.info.last_token_usage);
            if (breakdownTotals(tokens).totalTokens > 0) {
              const prefix = source === 'traeCLI' ? 'trae-tc' : 'codex-tc';
              const dedupKey = `${prefix}::${sessionID}::e${resetEpochIndex}::${cumTotal}`;
              const category = classifyCategory(source, currentModel, tokens);
              fallbackEvents.push({
                id: dedupKey,
                timestampMs: tsMs,
                source,
                model: currentModel,
                category,
                tokens,
                sessionID,
                requestCount: 1,
                isDailyAggregate: false,
                estimatedCostUSD: estimateCostUSD(currentModel, tokens)
              });
            }
          }
        }
      }
    },
    finish() {
      const turList = Array.from(turEvents.values());
      let events;
      if (turList.length === 0) {
        events = fallbackEvents;
      } else if (fallbackEvents.length === 0) {
        events = turList;
      } else {
        const earliestTUR = Math.min(...turList.map((e) => e.timestampMs));
        const preTUR = fallbackEvents.filter((e) => e.timestampMs < earliestTUR - 2000);
        events = [...turList, ...preTUR];
      }
      return { events, snapshots: Array.from(snapshotsByKey.values()) };
    }
  };
}

export async function parseCodexFile(filePath, source = 'codex') {
  const sessionID = path.basename(filePath, path.extname(filePath));
  const profileID = inferProfileID(filePath, source);
  const acc = createCodexAccumulator(sessionID, source, profileID);
  await streamLines(filePath, (line) => acc.processLine(line));
  return acc.finish();
}

// MARK: - Claude Code Parser

export function createClaudeAccumulator(sessionID) {
  const deduped = new Map();
  let lineIndex = 0;

  return {
    processLine(line) {
      lineIndex += 1;
      if (!line.includes('"usage"')) return;
      if (!line.includes('"input_tokens"') && !line.includes('"output_tokens"')) return;
      let obj;
      try { obj = JSON.parse(line); } catch { return; }
      const message = obj?.message;
      const usage = message?.usage;
      if (!message || !usage || typeof usage !== 'object') return;

      const rawModel = (typeof message.model === 'string' && message.model)
        || (typeof obj.requestedModel === 'string' && obj.requestedModel)
        || 'claude-default';
      if (rawModel === '<synthetic>') return;

      const tsMs = parseISO8601Ms(obj.timestamp);
      if (tsMs === null) return;

      const freshInput = safeInt(usage.input_tokens);
      const cacheRead = safeInt(usage.cache_read_input_tokens);
      const cacheWrite = safeInt(usage.cache_creation_input_tokens);
      const outputTotal = safeInt(usage.output_tokens);
      const cacheWrite1h = usage.cache_creation ? safeInt(usage.cache_creation.ephemeral_1h_input_tokens) : 0;
      const thinking = usage.output_tokens_details
        ? saturatingAdd(safeInt(usage.output_tokens_details.thinking_tokens), safeInt(usage.output_tokens_details.reasoning_tokens))
        : 0;
      const regularOutput = thinking > 0 && thinking <= outputTotal ? outputTotal - thinking : outputTotal;
      const tokens = { freshInput, regularOutput, cacheRead, cacheWrite, thinking };
      const totals = breakdownTotals(tokens);
      if (totals.totalTokens <= 0) return;

      let dedupKey;
      if (typeof message.id === 'string' && message.id) dedupKey = `claude::${message.id}`;
      else if (typeof obj.requestRef === 'string' && obj.requestRef) dedupKey = `claude-req::${obj.requestRef}`;
      else if (typeof obj.uuid === 'string' && obj.uuid) dedupKey = `claude-uuid::${sessionID}::${obj.uuid}`;
      else dedupKey = `claude-line::${sessionID}::${lineIndex}`;

      const category = classifyCategory('claudeCode', rawModel, tokens);
      const candidate = {
        id: dedupKey,
        timestampMs: tsMs,
        source: 'claudeCode',
        model: rawModel,
        category,
        tokens,
        sessionID: (typeof obj.sessionId === 'string' && obj.sessionId) ? obj.sessionId : sessionID,
        requestCount: 1,
        isDailyAggregate: false,
        estimatedCostUSD: estimateCostUSD(rawModel, tokens, cacheWrite1h)
      };

      const existing = deduped.get(dedupKey);
      if (!existing) {
        deduped.set(dedupKey, candidate);
      } else {
        const exT = breakdownTotals(existing.tokens);
        if (totals.totalOutput > exT.totalOutput
          || (totals.totalOutput === exT.totalOutput && totals.totalTokens > exT.totalTokens)
          || (totals.totalOutput === exT.totalOutput && totals.totalTokens === exT.totalTokens && candidate.timestampMs >= existing.timestampMs)) {
          deduped.set(dedupKey, candidate);
        }
      }
    },
    finish() {
      return Array.from(deduped.values());
    }
  };
}

export async function parseClaudeFile(filePath) {
  const sessionID = path.basename(filePath, path.extname(filePath));
  const acc = createClaudeAccumulator(sessionID);
  await streamLines(filePath, (line) => acc.processLine(line));
  return acc.finish();
}

// MARK: - Gemini CLI Parser (supports .json & .jsonl + tokens.tool)

function parseGeminiMessage(msg, sessionID, fallbackIdx) {
  const tokensObj = msg?.tokens;
  if (!tokensObj || typeof tokensObj !== 'object') return null;
  const tsMs = parseISO8601Ms(msg.timestamp);
  if (tsMs === null) return null;

  const totalIn = safeInt(tokensObj.input);
  const cacheRead = safeInt(tokensObj.cached);
  const toolTokens = safeInt(tokensObj.tool);
  const freshInput = saturatingAdd(Math.max(0, totalIn - cacheRead), toolTokens);
  const regularOutput = safeInt(tokensObj.output);
  const thinking = safeInt(tokensObj.thoughts);
  const tokens = { freshInput, regularOutput, cacheRead, cacheWrite: 0, thinking };
  if (breakdownTotals(tokens).totalTokens <= 0) return null;

  const model = (typeof msg.model === 'string' && msg.model) ? msg.model : 'gemini-cli';
  const msgID = (typeof msg.id === 'string' && msg.id) ? msg.id : String(fallbackIdx);
  const category = classifyCategory('geminiCLI', model, tokens);
  return {
    id: `gemini-cli::${sessionID}::${msgID}`,
    timestampMs: tsMs,
    source: 'geminiCLI',
    model,
    category,
    tokens,
    sessionID,
    requestCount: 1,
    isDailyAggregate: false,
    estimatedCostUSD: estimateCostUSD(model, tokens)
  };
}

export function parseGeminiJSONLContent(text, sessionID) {
  const events = [];
  const lines = String(text || '').split(/\r?\n/);
  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    if (!line.includes('"tokens"')) continue;
    try {
      const obj = JSON.parse(line);
      const ev = parseGeminiMessage(obj, sessionID, i + 1);
      if (ev) events.push(ev);
    } catch {
      // skip malformed
    }
  }
  return events;
}

export async function parseGeminiCLIFile(filePath) {
  const sessionID = path.basename(filePath, path.extname(filePath));
  if (filePath.toLowerCase().endsWith('.jsonl')) {
    const events = [];
    let idx = 0;
    await streamLines(filePath, (line) => {
      idx += 1;
      if (!line.includes('"tokens"')) return;
      try {
        const obj = JSON.parse(line);
        const ev = parseGeminiMessage(obj, sessionID, idx);
        if (ev) events.push(ev);
      } catch {
        // skip
      }
    });
    return events;
  }
  const raw = await fs.promises.readFile(filePath, 'utf8');
  let obj;
  try { obj = JSON.parse(raw); } catch { return []; }
  const messages = Array.isArray(obj?.messages) ? obj.messages : [];
  const sid = (typeof obj?.sessionId === 'string' && obj.sessionId) ? obj.sessionId : sessionID;
  const events = [];
  for (let i = 0; i < messages.length; i += 1) {
    const ev = parseGeminiMessage(messages[i], sid, i);
    if (ev) events.push(ev);
  }
  return events;
}
