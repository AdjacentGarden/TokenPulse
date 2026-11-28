// Zero-dependency localhost-only Web UI mode (`npm run web`) sharing 100% of the Windows Tray UI & core engine.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { ConfigStore, PLAN_PRESETS } from './core/configStore.js';
import { UsageCollector } from './core/collector.js';
import { buildDashboardSnapshot } from './core/quotaEngine.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PORT = Number(process.env.TOKENPULSE_PORT || 17654);

const store = new ConfigStore();
let config = store.load();
const collector = new UsageCollector(store.cachePath);
let lastCollection = { events: [], liveSnapshots: [], diagnostics: [] };
let currentRange = 'today';
let isRefreshing = false;

async function refreshNow(forceFull = false) {
  if (isRefreshing) return;
  isRefreshing = true;
  try {
    if (forceFull) collector.clearCache();
    lastCollection = await collector.collectAll(structuredClone(config), Date.now());
  } finally {
    isRefreshing = false;
  }
}

function getStatePayload() {
  const snapshot = buildDashboardSnapshot({
    events: lastCollection.events,
    liveSnapshots: lastCollection.liveSnapshots,
    config,
    timeRange: currentRange,
    diagnostics: lastCollection.diagnostics
  });
  return { config, snapshot, presets: PLAN_PRESETS, isRefreshing, platform: `${process.platform}-web` };
}

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png'
};

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      try { resolve(chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : {}); }
      catch (e) { reject(e); }
    });
    req.on('error', reject);
  });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://127.0.0.1:${PORT}`);
  const sendJSON = (code, obj) => {
    res.writeHead(code, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify(obj));
  };

  try {
    if (url.pathname === '/api/state' && req.method === 'GET') {
      return sendJSON(200, getStatePayload());
    }
    if (url.pathname === '/api/range' && req.method === 'POST') {
      const body = await readBody(req);
      if (body.range) currentRange = body.range;
      return sendJSON(200, getStatePayload());
    }
    if (url.pathname === '/api/refresh' && req.method === 'POST') {
      const body = await readBody(req);
      await refreshNow(Boolean(body.forceFull));
      return sendJSON(200, getStatePayload());
    }
    if (url.pathname === '/api/config' && req.method === 'POST') {
      const body = await readBody(req);
      store.save(body.config);
      config = store.load();
      if (body.opts?.triggerRefresh) await refreshNow(false);
      return sendJSON(200, { ok: true, state: getStatePayload() });
    }
    if (url.pathname === '/api/export-csv' && req.method === 'POST') {
      const out = store.exportReportCSV(getStatePayload().snapshot);
      return sendJSON(200, { ok: true, path: out });
    }

    // Serve static files from renderer/, renderer/icons/, and shared/
    let filePath;
    if (url.pathname === '/' || url.pathname === '/index.html') {
      filePath = path.join(__dirname, 'renderer', 'index.html');
    } else if (url.pathname.startsWith('/shared/')) {
      filePath = path.join(__dirname, 'shared', path.basename(url.pathname));
    } else if (url.pathname.startsWith('/icons/')) {
      filePath = path.join(__dirname, 'renderer', 'icons', path.basename(url.pathname));
    } else {
      filePath = path.join(__dirname, 'renderer', path.basename(url.pathname));
    }

    if (fs.existsSync(filePath) && fs.statSync(filePath).isFile()) {
      const ext = path.extname(filePath);
      res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
      fs.createReadStream(filePath).pipe(res);
      return;
    }

    res.writeHead(404);
    res.end('Not found');
  } catch (err) {
    sendJSON(500, { ok: false, error: err?.message || String(err) });
  }
});

await refreshNow(false);
server.listen(PORT, '127.0.0.1', () => {
  console.log(`TokenPulse Local Web UI running at http://127.0.0.1:${PORT}`);
});
