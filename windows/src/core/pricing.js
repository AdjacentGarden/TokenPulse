// Calibrated pricing catalog (1M USD rates) and usage category classifier.

function isFastLightModel(lower) {
  if (lower.includes('flash') || lower.includes('haiku') || lower.includes('lite')) return true;
  return /(?:^|[-_. ])mini\b/.test(lower);
}

export function getModelPricing(model) {
  const lower = String(model || '').toLowerCase();
  if (isFastLightModel(lower)) {
    return { input: 0.30, output: 1.20, cacheRead: 0.03, cacheWrite: 0.375, cacheWrite1h: 0.60, thinking: 1.20 };
  }
  if (lower.includes('deepseek')) {
    return { input: 0.55, output: 2.19, cacheRead: 0.07, cacheWrite: 0.55, cacheWrite1h: 1.10, thinking: 2.19 };
  }
  if (lower.includes('gemini')) {
    return { input: 1.25, output: 10.00, cacheRead: 0.125, cacheWrite: 1.56, cacheWrite1h: 2.50, thinking: 10.00 };
  }
  if (lower.includes('opus')) {
    return { input: 5.00, output: 25.00, cacheRead: 0.50, cacheWrite: 6.25, cacheWrite1h: 10.00, thinking: 25.00 };
  }
  if (lower.includes('claude') || lower.includes('sonnet')) {
    return { input: 3.00, output: 15.00, cacheRead: 0.30, cacheWrite: 3.75, cacheWrite1h: 6.00, thinking: 15.00 };
  }
  if (lower.includes('gpt') || lower.includes('codex') || /^o[134]([-.]|$)/.test(lower)) {
    return { input: 2.50, output: 10.00, cacheRead: 0.25, cacheWrite: 2.50, cacheWrite1h: 5.00, thinking: 10.00 };
  }
  if (lower.includes('qwen') || lower.includes('kimi') || lower.includes('doubao')) {
    return { input: 0.80, output: 2.40, cacheRead: 0.10, cacheWrite: 0.80, cacheWrite1h: 1.60, thinking: 2.40 };
  }
  return { input: 2.00, output: 8.00, cacheRead: 0.20, cacheWrite: 2.50, cacheWrite1h: 4.00, thinking: 8.00 };
}

export function estimateCostUSD(model, tokens, cacheWrite1hTokens = 0) {
  const p = getModelPricing(model);
  const M = 1_000_000;
  const cw1h = Math.max(0, Math.min(cacheWrite1hTokens, tokens.cacheWrite));
  const cw5m = Math.max(0, tokens.cacheWrite - cw1h);
  const cost = (tokens.freshInput / M) * p.input
    + (tokens.regularOutput / M) * p.output
    + (tokens.cacheRead / M) * p.cacheRead
    + (cw5m / M) * p.cacheWrite
    + (cw1h / M) * p.cacheWrite1h
    + (tokens.thinking / M) * p.thinking;
  return Number.isFinite(cost) ? Math.max(0, cost) : 0;
}

export const CATEGORIES = {
  codingAgent: { id: 'codingAgent', displayName: 'Agent 编程', accent: '#4F8BFF' },
  reasoning: { id: 'reasoning', displayName: '深度思考/推理', accent: '#EC4899' },
  fastChat: { id: 'fastChat', displayName: '轻量/Flash', accent: '#10B981' },
  general: { id: 'general', displayName: '通用对话/API', accent: '#F59E0B' }
};

export function classifyCategory(source, model, tokens) {
  const lower = String(model || '').toLowerCase();
  if (isFastLightModel(lower)) return 'fastChat';
  if ((tokens.thinking || 0) > 0 || lower.includes('reason') || lower.includes('xhigh') || lower.includes('-high') || lower.includes('r1') || /^o[34]([-.]|$)/.test(lower)) {
    return 'reasoning';
  }
  if (['antigravity', 'codex', 'claudeCode', 'traeCLI', 'geminiCLI', 'cursor', 'windsurf', 'copilot'].includes(source)) {
    return 'codingAgent';
  }
  return 'general';
}
