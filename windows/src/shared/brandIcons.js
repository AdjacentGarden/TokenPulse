// 25 authentic official AI brand icons bundled offline in `windows/src/renderer/icons/`
// (sourced from @lobehub/icons-static-svg / @lobehub/icons-static-png + official Antigravity.app icon).

export const PROVIDERS = {
  antigravity: { id: 'antigravity', displayName: 'Antigravity', shortName: 'AGY', isLocal: true, accent: '#4F8BFF', iconFile: 'antigravity.png', themed: false },
  codex:       { id: 'codex',       displayName: 'Codex CLI', shortName: 'Codex', isLocal: true, accent: '#10B981', themed: true },
  openAIAPI:   { id: 'openAIAPI',   displayName: 'OpenAI API', shortName: 'OpenAI', isLocal: false, accent: '#10A37F', themed: true },
  claudeCode:  { id: 'claudeCode',  displayName: 'Claude Code', shortName: 'Claude', isLocal: true, accent: '#D97757', iconFile: 'claudeCode.svg', themed: false },
  anthropicAPI:{ id: 'anthropicAPI',displayName: 'Anthropic API', shortName: 'Anthropic', isLocal: false, accent: '#C96442', themed: true },
  traeCLI:     { id: 'traeCLI',     displayName: 'Trae CLI', shortName: 'Trae', isLocal: true, accent: '#00D084', iconFile: 'traeCLI.svg', themed: false },
  geminiCLI:   { id: 'geminiCLI',   displayName: 'Gemini CLI', shortName: 'Gemini', isLocal: true, accent: '#8B5CF6', iconFile: 'geminiCLI.svg', themed: false },
  deepSeek:    { id: 'deepSeek',    displayName: 'DeepSeek', shortName: 'DeepSeek', isLocal: false, accent: '#4D6BFE', iconFile: 'deepSeek.svg', themed: false },
  openRouter:  { id: 'openRouter',  displayName: 'OpenRouter', shortName: 'OpenRouter', isLocal: false, accent: '#EC4899', themed: true },
  cursor:      { id: 'cursor',      displayName: 'Cursor', shortName: 'Cursor', isLocal: false, accent: '#38BDF8', themed: true },
  windsurf:    { id: 'windsurf',    displayName: 'Windsurf', shortName: 'Windsurf', isLocal: false, accent: '#06B6D4', themed: true },
  copilot:     { id: 'copilot',     displayName: 'GitHub Copilot', shortName: 'Copilot', isLocal: false, accent: '#6E7681', themed: true },
  qwen:        { id: 'qwen',        displayName: '通义千问 Qwen', shortName: 'Qwen', isLocal: false, accent: '#615CED', iconFile: 'qwen.svg', themed: false },
  kimi:        { id: 'kimi',        displayName: 'Kimi', shortName: 'Kimi', isLocal: false, accent: '#2563EB', iconFile: 'kimi.svg', themed: false },
  volcengine:  { id: 'volcengine',  displayName: '火山方舟 Ark', shortName: 'Ark', isLocal: false, accent: '#FF5A36', iconFile: 'volcengine.svg', themed: false },
  doubao:      { id: 'doubao',      displayName: '豆包 Doubao', shortName: 'Doubao', isLocal: false, accent: '#3B82F6', iconFile: 'doubao.svg', themed: false },
  ollama:      { id: 'ollama',      displayName: 'Ollama', shortName: 'Ollama', isLocal: false, accent: '#A3A3A3', themed: true },
  grok:        { id: 'grok',        displayName: 'xAI Grok', shortName: 'Grok', isLocal: false, accent: '#71717A', themed: true },
  perplexity:  { id: 'perplexity',  displayName: 'Perplexity', shortName: 'Perplexity', isLocal: false, accent: '#20B2AA', iconFile: 'perplexity.svg', themed: false },
  mistral:     { id: 'mistral',     displayName: 'Mistral AI', shortName: 'Mistral', isLocal: false, accent: '#FA520F', iconFile: 'mistral.svg', themed: false },
  zhipu:       { id: 'zhipu',       displayName: '智谱 GLM', shortName: 'GLM', isLocal: false, accent: '#3859FF', iconFile: 'zhipu.svg', themed: false },
  minimax:     { id: 'minimax',     displayName: 'MiniMax', shortName: 'MiniMax', isLocal: false, accent: '#F43F5E', iconFile: 'minimax.svg', themed: false },
  vertexAI:    { id: 'vertexAI',    displayName: 'Vertex AI', shortName: 'Vertex', isLocal: false, accent: '#4285F4', iconFile: 'vertexAI.svg', themed: false },
  bedrock:     { id: 'bedrock',     displayName: 'AWS Bedrock', shortName: 'Bedrock', isLocal: false, accent: '#FF9900', iconFile: 'bedrock.svg', themed: false },
  azureAI:     { id: 'azureAI',     displayName: 'Azure AI', shortName: 'Azure', isLocal: false, accent: '#0078D4', iconFile: 'azureAI.svg', themed: false },
  custom:      { id: 'custom',      displayName: '自定义', shortName: 'Custom', isLocal: false, accent: '#64748B', iconFile: null, themed: false }
};

export const SUPPORTED_LOCAL_SOURCES = ['antigravity', 'codex', 'claudeCode', 'traeCLI', 'geminiCLI'];

export function getProviderMeta(id) {
  return PROVIDERS[id] || PROVIDERS.custom;
}

export function inferBrandForModel(model, fallback = 'custom') {
  const lower = String(model || '').toLowerCase();
  if (lower.includes('deepseek')) return 'deepSeek';
  if (lower.includes('claude') || lower.includes('sonnet') || lower.includes('opus') || lower.includes('haiku')) {
    return fallback === 'claudeCode' ? 'claudeCode' : 'anthropicAPI';
  }
  if (lower.includes('gemini')) {
    return fallback === 'antigravity' ? 'antigravity' : 'geminiCLI';
  }
  if (lower.includes('qwen') || lower.includes('qwq')) return 'qwen';
  if (lower.includes('kimi') || lower.includes('moonshot')) return 'kimi';
  if (lower.includes('doubao')) return 'doubao';
  if (lower.includes('ark') || lower.includes('skylark') || lower.includes('seed-')) return 'volcengine';
  if (lower.includes('grok')) return 'grok';
  if (lower.includes('sonar') || lower.includes('perplexity')) return 'perplexity';
  if (lower.includes('mistral') || lower.includes('mixtral') || lower.includes('codestral')) return 'mistral';
  if (lower.includes('glm') || lower.includes('chatglm') || lower.includes('zhipu')) return 'zhipu';
  if (lower.includes('minimax') || lower.includes('abab')) return 'minimax';
  if (lower.includes('gpt') || lower.includes('codex') || /^o[134]([-.]|$)/.test(lower)) {
    return fallback === 'codex' ? 'codex' : 'openAIAPI';
  }
  if (lower.includes('llama') || lower.includes('ollama')) return 'ollama';
  return PROVIDERS[fallback] ? fallback : 'custom';
}

/**
 * Renders the real official bundled icon file (`./icons/...`) with automatic dark/light switching via <picture>.
 */
export function renderBrandIconSVG(providerId, size = 20) {
  const meta = getProviderMeta(providerId);
  const r = Math.round(size * 0.22);
  if (meta.themed) {
    return `<picture class="brand-icon" style="width:${size}px;height:${size}px;display:inline-flex;align-items:center;justify-content:center">
      <source srcset="./icons/${meta.id}_dark.png" media="(prefers-color-scheme: dark)" />
      <img src="./icons/${meta.id}_light.png" width="${size}" height="${size}" alt="${meta.displayName}" style="width:${size}px;height:${size}px;object-fit:contain;border-radius:${r}px" />
    </picture>`;
  }
  if (meta.iconFile) {
    return `<img class="brand-icon" src="./icons/${meta.iconFile}" width="${size}" height="${size}" alt="${meta.displayName}" style="width:${size}px;height:${size}px;object-fit:contain;border-radius:${r}px" />`;
  }
  return `<span class="brand-icon" style="width:${size}px;height:${size}px;border-radius:${r}px;background:${meta.accent}28;color:${meta.accent};display:inline-grid;place-items:center;font-size:${Math.max(9, Math.round(size * 0.55))}px;font-weight:700">⚙</span>`;
}
