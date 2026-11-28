import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { parseISO8601Ms, saturatingAdd, safeInt, escapeCSV, formatTPS } from '../src/core/dateAndMath.js';
import { getModelPricing, classifyCategory } from '../src/core/pricing.js';
import {
  createAntigravityAccumulator,
  createCodexAccumulator,
  createClaudeAccumulator,
  parseGeminiJSONLContent
} from '../src/core/parsers.js';
import { fetchAPIAccount, validateBaseURL } from '../src/core/apiFetcher.js';
import { buildDashboardSnapshot } from '../src/core/quotaEngine.js';
import { UsageCollector } from '../src/core/collector.js';
import { ConfigStore } from '../src/core/configStore.js';
import { PROVIDERS, inferBrandForModel, renderBrandIconSVG } from '../src/shared/brandIcons.js';

test('ISO-8601 strict calendar validation rejects invalid dates and trailing garbage', () => {
  assert.notEqual(parseISO8601Ms('2024-02-29T12:00:00Z'), null);
  assert.equal(parseISO8601Ms('2026-11-27T16:00:00+08:00'), parseISO8601Ms('2026-11-27T08:00:00Z'));
  assert.equal(parseISO8601Ms('2026-11-27T03:00:00-05:00'), parseISO8601Ms('2026-11-27T08:00:00Z'));
  assert.equal(parseISO8601Ms('2026-02-29T12:00:00Z'), null);
  assert.equal(parseISO8601Ms('2026-02-30T12:00:00Z'), null);
  assert.equal(parseISO8601Ms('2026-13-01T12:00:00Z'), null);
  assert.equal(parseISO8601Ms('2026-11-27T25:00:00Z'), null);
  assert.equal(parseISO8601Ms('2026-11-27T08:00:00Zextra'), null);
});

test('Boolean rejection, saturating addition, and CSV sanitization', () => {
  assert.equal(safeInt(true), 0);
  assert.equal(safeInt(false), 0);
  assert.equal(safeInt(NaN), 0);
  assert.equal(safeInt(Infinity), 0);
  assert.equal(saturatingAdd(Number.MAX_SAFE_INTEGER - 5, 100), Number.MAX_SAFE_INTEGER);
  assert.equal(escapeCSV('=SUM(A1)'), "'=SUM(A1)");
  assert.equal(escapeCSV('a\rb\nc,d'), '"a b c,d"');
});

test('Antigravity, Codex (long prefix + reset + missing resp_id), Trae, Claude, Gemini JSONL parsers', () => {
  // Antigravity with null step_index and output-only record
  const ag = createAntigravityAccumulator('c1');
  ag.processLine('{"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:00:00Z","model":"gemini-2.5-pro-xhigh","input_tokens":1000,"cache_read_tokens":500,"output_tokens":200}');
  ag.processLine('{"step_index":null,"type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:00:10Z","model":"gemini-2.5-pro-xhigh","output_tokens":300}');
  ag.processLine('{"step_index":null,"type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:00:15Z","model":"gemini-2.5-pro-xhigh","cache_read_tokens":400}');
  assert.equal(ag.finish().length, 3);

  // Codex: fields past byte 400 + missing response_id in same turn
  const pad = 'x'.repeat(450);
  const cx = createCodexAccumulator('s1', 'codex', '.codex');
  cx.processLine(`{"pad":"${pad}","timestamp":"2026-11-27T05:00:00Z","type":"turn_context","payload":{"model":"gpt-5.1-codex"}}`);
  cx.processLine(`{"pad":"${pad}","timestamp":"2026-11-27T05:01:00Z","ordinal":1,"type":"token_usage_record","payload":{"turn_id":"t1","usage":{"input_tokens":1000,"cached_input_tokens":200,"output_tokens":100,"total_tokens":1100}}}`);
  cx.processLine(`{"pad":"${pad}","timestamp":"2026-11-27T05:01:05Z","ordinal":2,"type":"token_usage_record","payload":{"turn_id":"t1","usage":{"input_tokens":1200,"cached_input_tokens":400,"output_tokens":150,"total_tokens":1350}}}`);
  assert.equal(cx.finish().events.length, 2);

  // Legacy Codex cumulative downward reset
  const cxReset = createCodexAccumulator('s-reset', 'codex', '.codex');
  cxReset.processLine('{"timestamp":"2026-11-27T05:01:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1500},"last_token_usage":{"input_tokens":1200,"cached_input_tokens":200,"output_tokens":300,"total_tokens":1500}}}}');
  cxReset.processLine('{"timestamp":"2026-11-27T05:02:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":400},"last_token_usage":{"input_tokens":300,"cached_input_tokens":0,"output_tokens":100,"total_tokens":400}}}}');
  assert.equal(cxReset.finish().events.length, 2);

  // Trae short response_id scoped per thread + cache_creation_input_tokens + model_identity
  const tr1 = createCodexAccumulator('f1', 'traeCLI', '.trae');
  tr1.processLine('{"timestamp":"2026-11-27T06:04:32Z","type":"token_usage_record","payload":{"thread_id":"th-1","response_id":"resp_2","model_identity":{"model":"GPT-6.2-Sol"},"usage":{"input_tokens":20491,"cache_creation_input_tokens":20488,"cached_input_tokens":0,"output_tokens":54,"reasoning_output_tokens":25,"total_tokens":20545}}}');
  const tr2 = createCodexAccumulator('f2', 'traeCLI', '.trae');
  tr2.processLine('{"timestamp":"2026-11-27T07:04:32Z","type":"token_usage_record","payload":{"thread_id":"th-2","response_id":"resp_2","model_identity":{"model":"GPT-6.2-Sol"},"usage":{"input_tokens":10000,"cached_input_tokens":5000,"output_tokens":200,"total_tokens":10200}}}');
  const ev1 = tr1.finish().events[0];
  const ev2 = tr2.finish().events[0];
  assert.notEqual(ev1.id, ev2.id);
  assert.equal(ev1.tokens.cacheWrite, 20488);
  assert.equal(ev1.tokens.freshInput, 3);

  // Claude dedup
  const cl = createClaudeAccumulator('c-1');
  cl.processLine('{"timestamp":"2026-11-27T06:46:43Z","message":{"id":"msg_1","model":"claude-sonnet-4","usage":{"input_tokens":500,"output_tokens":100,"output_tokens_details":{"thinking_tokens":40}}}}');
  cl.processLine('{"timestamp":"2026-11-27T06:46:44Z","message":{"id":"msg_1","model":"claude-sonnet-4","usage":{"input_tokens":500,"output_tokens":300,"output_tokens_details":{"thinking_tokens":120}}}}');
  const clEv = cl.finish();
  assert.equal(clEv.length, 1);
  assert.equal(clEv[0].tokens.thinking, 120);
  assert.equal(clEv[0].tokens.regularOutput, 180);

  // Gemini CLI JSONL + tokens.tool
  const gemEvs = parseGeminiJSONLContent('{"id":"g1","timestamp":"2026-11-27T09:00:00Z","model":"gemini-2.5-pro","tokens":{"input":1000,"cached":400,"tool":250,"output":150,"thoughts":50}}', 'gs1');
  assert.equal(gemEvs.length, 1);
  assert.equal(gemEvs[0].tokens.freshInput, 850);
  assert.equal(gemEvs[0].tokens.cacheRead, 400);
});

test('API fetcher paginates OpenAI Admin, blocks cross-origin redirects, and preserves OpenRouter 99.8% critical alert', async () => {
  assert.notEqual(validateBaseURL('https://openrouter.ai'), null);
  assert.notEqual(validateBaseURL('http://localhost:8080'), null);
  assert.equal(validateBaseURL('http://evil.example.com'), null);

  // Mock 2-page OpenAI Admin response
  let calls = 0;
  const mockOpenAI = async (url) => {
    calls += 1;
    const isPage2 = String(url).includes('page=p2');
    const body = isPage2
      ? { data: [{ start_time: 1795708800, results: [{ model: 'gpt-4o', input_tokens: 2000, input_cached_tokens: 500, output_tokens: 300, num_model_requests: 12 }] }], has_more: false }
      : { data: [{ start_time: 1795622400, results: [{ model: 'gpt-4o', input_tokens: 1000, input_cached_tokens: 200, output_tokens: 100, num_model_requests: 5 }] }], has_more: true, next_page: 'p2' };
    return { status: 200, headers: new Headers(), text: async () => JSON.stringify(body) };
  };

  const oaiRes = await fetchAPIAccount({ id: 'o1', name: 'Org', provider: 'openAIAdmin', apiKey: 'sk-admin-test', baseURL: 'https://api.openai.com', enabled: true }, Date.now(), mockOpenAI);
  assert.equal(calls, 2);
  assert.equal(oaiRes.diagnostic.isError, false);
  assert.equal(oaiRes.events.length, 2);
  assert.equal(oaiRes.events[0].requestCount, 5);
  assert.equal(oaiRes.events[1].requestCount, 12);
  assert.equal(oaiRes.events[0].isDailyAggregate, true);

  // Mock cross-origin redirect must be blocked!
  const mockRedirect = async () => ({
    status: 302,
    headers: new Headers({ location: 'https://attacker.invalid/steal' }),
    text: async () => ''
  });
  const redirRes = await fetchAPIAccount({ id: 'r1', name: 'Redir', provider: 'deepSeek', apiKey: 'sk-secret', baseURL: 'https://api.deepseek.com', enabled: true }, Date.now(), mockRedirect);
  assert.equal(redirRes.diagnostic.isError, true);
  assert.match(redirRes.diagnostic.statusMessage, /跨源重定向/);

  // Mock OpenRouter 99.8% key usage with $0.02 remaining -> supportsOverflowCredits MUST be false & isCritical MUST be true
  const mockOR = async (url) => {
    if (String(url).includes('/key')) {
      return { status: 200, headers: new Headers(), text: async () => JSON.stringify({ data: { limit: 10, limit_remaining: 0.02, usage: 50, limit_reset: 'monthly', is_free_tier: false } }) };
    }
    return { status: 200, headers: new Headers(), text: async () => JSON.stringify({ data: { total_credits: 100, total_usage: 50 } }) };
  };
  const orRes = await fetchAPIAccount({ id: 'or1', name: 'OR Key', provider: 'openRouter', apiKey: 'sk-or-test', baseURL: 'https://openrouter.ai', enabled: true }, Date.now(), mockOR);
  assert.equal(orRes.snapshot.supportsOverflowCredits, false);
  assert.ok(Math.abs(orRes.snapshot.primaryUsedPercent - 99.8) < 0.01);

  const dash = buildDashboardSnapshot({ events: [], liveSnapshots: [orRes.snapshot], config: { plans: [], apiAccounts: [] }, timeRange: 'today' });
  const ps = dash.planStatuses.find((p) => p.id === 'live-api-or1');
  assert.equal(ps.hasOverflowCredits, false);
  assert.equal(ps.isCritical, true);
});

test('ConfigStore preserves legacy configs and UsageCollector does not cache failed reads', async () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'tp-win-test-'));
  try {
    const store = new ConfigStore(tmpDir);
    fs.writeFileSync(store.configPath, JSON.stringify({
      plans: [{ id: 'p1', name: 'Legacy Plan', tier: 'pro', sources: ['antigravity', 'unknown_future'], window: 'daily', tokenLimit: 12345678, enabled: true }],
      apiAccounts: [{ id: 'a1', name: 'My Key', provider: 'openRouter', apiKey: 'sk-keep', baseURL: 'https://openrouter.ai', enabled: true }]
    }), 'utf8');
    const loaded = store.load();
    assert.equal(loaded.plans[0].tokenLimit, 12345678);
    assert.deepEqual(loaded.plans[0].sources, ['antigravity']);
    assert.equal(loaded.apiAccounts[0].apiKey, 'sk-keep');

    // Collector non-caching on transient read error
    const logDir = path.join(tmpDir, 'brain', 'conv-1', '.system_generated', 'logs');
    fs.mkdirSync(logDir, { recursive: true });
    const logFile = path.join(logDir, 'transcript.jsonl');
    fs.writeFileSync(logFile, '{"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-11-27T08:00:00Z","model":"gemini-2.5-pro-xhigh","input_tokens":500,"output_tokens":100}\n');

    const collector = new UsageCollector(path.join(tmpDir, 'cache.json'));
    const cfg = { plans: [], apiAccounts: [], enabledLocalSources: ['antigravity'], customPaths: { antigravity: path.join(tmpDir, 'brain') } };

    if (process.platform !== 'win32') {
      fs.chmodSync(logFile, 0o000);
      const rFail = await collector.collectAll(cfg);
      assert.equal(rFail.events.length, 0);
      fs.chmodSync(logFile, 0o644);
    }
    const rOk = await collector.collectAll(cfg);
    assert.equal(rOk.events.length, 1);
    const rCached = await collector.collectAll(cfg);
    assert.equal(rCached.diagnostics[0].cacheHitFiles, 1);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('25 real official brand icons exist on disk and Gemini non-mini pricing/classification', () => {
  const iconsDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../src/renderer/icons');
  const realProviders = Object.values(PROVIDERS).filter((p) => p.id !== 'custom');
  assert.ok(realProviders.length >= 25);
  for (const meta of realProviders) {
    const html = renderBrandIconSVG(meta.id, 20);
    assert.ok(html.includes('./icons/'), `Missing real icon asset for ${meta.id}`);
    if (meta.themed) {
      assert.ok(fs.existsSync(path.join(iconsDir, `${meta.id}_dark.png`)), `Missing ${meta.id}_dark.png`);
      assert.ok(fs.existsSync(path.join(iconsDir, `${meta.id}_light.png`)), `Missing ${meta.id}_light.png`);
    } else {
      assert.ok(fs.existsSync(path.join(iconsDir, meta.iconFile)), `Missing ${meta.iconFile}`);
    }
  }
  assert.equal(inferBrandForModel('deepseek-v3-chat', 'claudeCode'), 'deepSeek');
  assert.equal(inferBrandForModel('qwen3-coder', 'openRouter'), 'qwen');
  assert.equal(inferBrandForModel('kimi-k2', 'openRouter'), 'kimi');
  assert.equal(inferBrandForModel('doubao-pro', 'custom'), 'doubao');
  assert.equal(inferBrandForModel('grok-3', 'openRouter'), 'grok');
  assert.equal(inferBrandForModel('glm-4.5', 'openRouter'), 'zhipu');
  assert.equal(classifyCategory('antigravity', 'gemini-2.5-pro-xhigh', { thinking: 0 }), 'reasoning');
  assert.equal(getModelPricing('gemini-2.5-pro-xhigh').input, 1.25);
});

test('QuotaEngine computes real-time TPS, active-period average/peak TPS, and active session counts', () => {
  const nowMs = parseISO8601Ms('2026-11-28T10:00:00Z');
  const makeEv = (id, offsetSec, source, sessionID, freshIn, outTok, isDailyAggregate = false) => ({
    id,
    timestampMs: nowMs + offsetSec * 1000,
    source,
    model: 'gpt-5',
    category: 'codingAgent',
    tokens: { freshInput: freshIn, regularOutput: outTok, cacheRead: freshIn * 2, cacheWrite: 0, thinking: 0 },
    sessionID,
    requestCount: 1,
    isDailyAggregate,
    estimatedCostUSD: 0.01
  });

  const events = [
    makeEv('e1', -30, 'antigravity', 'sess-ag-1', 1000, 500),
    makeEv('e2', -90, 'antigravity', 'sess-ag-1', 2000, 1000),
    makeEv('e3', -120, 'codex', 'sess-cx-1', 3000, 1500),
    makeEv('e4', -600, 'antigravity', 'sess-ag-2', 6000, 0),
    makeEv('e5', -3600, 'claudeCode', 'sess-cc-old', 1000, 200),
    makeEv('e6', -10, 'openAIAPI', 'daily-bucket', 99999, 99999, true)
  ];

  const cfg = {
    plans: [
      { id: 'p-ag', name: 'Antigravity', tier: 'pro', sources: ['antigravity'], modelKeywords: [], window: 'daily', tokenLimit: null, cacheReadWeight: 0, warningThreshold: 0.8, enabled: true, accentHex: '#4F8BFF' }
    ],
    apiAccounts: [],
    enabledLocalSources: ['antigravity', 'codex', 'claudeCode']
  };
  const snap = buildDashboardSnapshot({ events, liveSnapshots: [], config: cfg, timeRange: 'today', diagnostics: [], nowMs });
  const act = snap.activity;

  assert.equal(act.activeSessionCount, 3);
  assert.equal(act.rangedSessionCount, 4);
  assert.equal(act.activeSessionsBySource[0].source, 'antigravity');
  assert.equal(act.activeSessionsBySource[0].count, 2);
  assert.equal(snap.planStatuses[0].activity.activeSessionCount, 2);
  assert.equal(snap.planStatuses[0].activity.rangedSessionCount, 2);
  assert.ok(Math.abs(act.recentTotalTPS - 70.0) < 0.01);
  assert.ok(Math.abs(act.recentNetTPS - 30.0) < 0.01);
  assert.ok(Math.abs(act.recentOutputTPS - 10.0) < 0.01);
  assert.ok(Math.abs(act.peakMinuteTotalTPS - 300.0) < 0.01);
  assert.equal(act.activeMinutesInRange, 4);
  assert.ok(Math.abs(act.activeRangeTotalTPS - (42200 / 240)) < 0.01);

  assert.equal(formatTPS(0), '0/s');
  assert.equal(formatTPS(4.26), '4.3/s');
  assert.equal(formatTPS(428.4), '428/s');
  assert.equal(formatTPS(14250), '14.3K/s');
  assert.equal(formatTPS(1250000), '1.25M/s');
});
