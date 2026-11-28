import fs from 'node:fs';
import path from 'node:path';
import { PROVIDERS, SUPPORTED_LOCAL_SOURCES } from '../shared/brandIcons.js';
import { breakdownTotals } from './dateAndMath.js';
import {
  resolveLogPath,
  discoverAntigravityFiles,
  discoverCodexFiles,
  discoverClaudeFiles,
  discoverTraeFiles,
  discoverGeminiCLIFiles,
  parseAntigravityFile,
  parseCodexFile,
  parseClaudeFile,
  parseGeminiCLIFile
} from './parsers.js';
import { fetchAPIAccount } from './apiFetcher.js';

export class UsageCollector {
  constructor(cacheFilePath) {
    this.cacheFilePath = cacheFilePath;
    this.fileCache = new Map();
    this.hasLoadedCache = false;
    this.cacheGeneration = 0;
  }

  loadCacheIfNeeded() {
    if (this.hasLoadedCache) return;
    this.hasLoadedCache = true;
    try {
      if (!fs.existsSync(this.cacheFilePath)) return;
      const parsed = JSON.parse(fs.readFileSync(this.cacheFilePath, 'utf8'));
      if (parsed && typeof parsed === 'object') {
        for (const [k, v] of Object.entries(parsed)) {
          this.fileCache.set(k, v);
        }
      }
    } catch {
      // rebuild cache cleanly
    }
  }

  saveCache() {
    try {
      fs.mkdirSync(path.dirname(this.cacheFilePath), { recursive: true });
      const tmp = `${this.cacheFilePath}.tmp.${process.pid}.${Date.now()}`;
      const obj = Object.fromEntries(this.fileCache.entries());
      fs.writeFileSync(tmp, JSON.stringify(obj), 'utf8');
      fs.renameSync(tmp, this.cacheFilePath);
    } catch {
      // non-fatal
    }
  }

  clearCache() {
    this.cacheGeneration += 1;
    this.fileCache.clear();
    try {
      if (fs.existsSync(this.cacheFilePath)) fs.unlinkSync(this.cacheFilePath);
    } catch {
      // ignore
    }
  }

  mergeSnapshot(snap, map) {
    const key = `${snap.source}::${snap.accountID || ''}::${snap.profileID || ''}::${snap.limitID || ''}`;
    const existing = map.get(key);
    if (!existing || snap.capturedAtMs >= existing.capturedAtMs) {
      map.set(key, snap);
    }
  }

  async collectAll(config, nowMs = Date.now(), fetchImpl = globalThis.fetch) {
    this.loadCacheIfNeeded();
    const startGen = this.cacheGeneration;

    const allEvents = [];
    const snapshotsByIdentity = new Map();
    const diagnostics = [];
    let cacheDirty = false;

    const enabledSources = Array.isArray(config.enabledLocalSources)
      ? config.enabledLocalSources
      : SUPPORTED_LOCAL_SOURCES;

    for (const source of SUPPORTED_LOCAL_SOURCES) {
      if (!enabledSources.includes(source)) continue;
      const rootDir = resolveLogPath(source, config.customPaths);
      const res = await this.scanLocalSource(source, rootDir, startGen);
      allEvents.push(...res.events);
      for (const snap of res.snapshots) this.mergeSnapshot(snap, snapshotsByIdentity);
      diagnostics.push(res.diagnostic);
      if (res.didMutateCache) cacheDirty = true;
    }

    if (cacheDirty && startGen === this.cacheGeneration) {
      this.saveCache();
    }

    const enabledAccounts = (config.apiAccounts || []).filter((a) => a.enabled !== false);
    if (enabledAccounts.length > 0) {
      const apiResults = await Promise.all(
        enabledAccounts.map((acc) => fetchAPIAccount(acc, nowMs, fetchImpl))
      );
      for (const r of apiResults) {
        allEvents.push(...r.events);
        if (r.snapshot) this.mergeSnapshot(r.snapshot, snapshotsByIdentity);
        diagnostics.push(r.diagnostic);
      }
    }

    // Global deduplication
    const dedup = new Map();
    for (const ev of allEvents) {
      const ex = dedup.get(ev.id);
      if (!ex) {
        dedup.set(ev.id, ev);
      } else {
        const curT = breakdownTotals(ev.tokens);
        const exT = breakdownTotals(ex.tokens);
        if (curT.totalOutput > exT.totalOutput || (curT.totalOutput === exT.totalOutput && curT.totalTokens > exT.totalTokens)) {
          dedup.set(ev.id, ev);
        }
      }
    }

    const sortedEvents = Array.from(dedup.values()).sort((a, b) => a.timestampMs - b.timestampMs);
    return {
      events: sortedEvents,
      liveSnapshots: Array.from(snapshotsByIdentity.values()),
      diagnostics
    };
  }

  async scanLocalSource(source, rootDir, expectedGen) {
    let files = [];
    switch (source) {
      case 'antigravity': files = discoverAntigravityFiles(rootDir); break;
      case 'codex': files = discoverCodexFiles(rootDir); break;
      case 'claudeCode': files = discoverClaudeFiles(rootDir); break;
      case 'traeCLI': files = discoverTraeFiles(rootDir); break;
      case 'geminiCLI': files = discoverGeminiCLIFiles(rootDir); break;
    }

    const sourcePrefix = `${source}::`;
    const activeKeys = new Set(files.map((f) => `${sourcePrefix}${f}`));
    let didMutateCache = false;

    if (expectedGen === this.cacheGeneration) {
      for (const k of Array.from(this.fileCache.keys())) {
        if (k.startsWith(sourcePrefix) && !activeKeys.has(k)) {
          this.fileCache.delete(k);
          didMutateCache = true;
        }
      }
    }

    const meta = PROVIDERS[source] || { displayName: source };
    if (files.length === 0 && !fs.existsSync(rootDir)) {
      return {
        events: [],
        snapshots: [],
        diagnostic: {
          id: `local-${source}`,
          source,
          title: meta.displayName,
          pathOrEndpoint: rootDir,
          fileCount: 0,
          eventCount: 0,
          cacheHitFiles: 0,
          statusMessage: '目录不存在（未安装或尚无日志）',
          isError: false
        },
        didMutateCache
      };
    }

    const collectedEvents = [];
    const snapshotsMap = new Map();
    let cacheHits = 0;
    let readErrors = 0;
    const pending = [];

    for (const filePath of files) {
      let stat;
      try {
        stat = fs.statSync(filePath);
      } catch {
        readErrors += 1;
        continue;
      }
      const mtimeMs = stat.mtimeMs;
      const fileSize = stat.size;
      const key = `${sourcePrefix}${filePath}`;
      const cached = expectedGen === this.cacheGeneration ? this.fileCache.get(key) : null;
      if (cached && Math.abs(cached.mtimeMs - mtimeMs) < 1 && cached.fileSize === fileSize) {
        cacheHits += 1;
        collectedEvents.push(...cached.events);
        for (const s of cached.snapshots || []) this.mergeSnapshot(s, snapshotsMap);
      } else {
        pending.push({ key, filePath, mtimeMs, fileSize });
      }
    }

    // Bounded concurrency parsing
    const concurrency = 6;
    let cursor = 0;
    const workers = Array.from({ length: Math.min(concurrency, pending.length) }, async () => {
      while (cursor < pending.length) {
        const item = pending[cursor++];
        try {
          let events = [];
          let snapshots = [];
          if (source === 'antigravity') events = await parseAntigravityFile(item.filePath);
          else if (source === 'codex') ({ events, snapshots } = await parseCodexFile(item.filePath, 'codex'));
          else if (source === 'claudeCode') events = await parseClaudeFile(item.filePath);
          else if (source === 'traeCLI') ({ events, snapshots } = await parseCodexFile(item.filePath, 'traeCLI'));
          else if (source === 'geminiCLI') events = await parseGeminiCLIFile(item.filePath);

          const entry = { mtimeMs: item.mtimeMs, fileSize: item.fileSize, events, snapshots };
          if (expectedGen === this.cacheGeneration) {
            this.fileCache.set(item.key, entry);
            didMutateCache = true;
          }
          collectedEvents.push(...events);
          for (const s of snapshots) this.mergeSnapshot(s, snapshotsMap);
        } catch {
          // Never cache transient read failures!
          readErrors += 1;
        }
      }
    });
    await Promise.all(workers);

    const errSuffix = readErrors > 0 ? `（${readErrors} 个文件读取失败，将在下次重试）` : '';
    const statusMessage = files.length === 0
      ? '未发现日志文件'
      : `已扫描 ${files.length} 个文件（缓存命中 ${cacheHits}），共 ${collectedEvents.length} 条调用${errSuffix}`;

    return {
      events: collectedEvents,
      snapshots: Array.from(snapshotsMap.values()),
      diagnostic: {
        id: `local-${source}`,
        source,
        title: meta.displayName,
        pathOrEndpoint: rootDir,
        fileCount: files.length,
        eventCount: collectedEvents.length,
        cacheHitFiles: cacheHits,
        statusMessage,
        isError: readErrors > 0 && collectedEvents.length === 0
      },
      didMutateCache
    };
  }
}
