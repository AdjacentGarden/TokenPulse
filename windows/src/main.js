import { app, BrowserWindow, ipcMain, Menu, nativeImage, screen, shell, Tray } from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import zlib from 'node:zlib';
import { ConfigStore, PLAN_PRESETS } from './core/configStore.js';
import { UsageCollector } from './core/collector.js';
import { buildDashboardSnapshot } from './core/quotaEngine.js';
import { formatCompact, formatTPS } from './core/dateAndMath.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

const store = new ConfigStore();
let config = store.load();
const collector = new UsageCollector(store.cachePath);

let tray = null;
let popover = null;
let lastCollection = { events: [], liveSnapshots: [], diagnostics: [] };
let currentRange = 'today';
let refreshTimer = null;

// Coalesced refresh queue
let isRefreshing = false;
let pendingRefresh = false;
let pendingForceRescan = false;

// Minimal pure-JS PNG encoder so Windows Tray gets a crisp 32x32 icon with zero external binaries
function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) {
    c ^= buf[i];
    for (let k = 0; k < 8; k += 1) {
      c = (c >>> 1) ^ (0xedb88320 & -(c & 1));
    }
  }
  return (c ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const typeBuf = Buffer.from(type, 'ascii');
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([len, typeBuf, data, crcBuf]);
}

function generateTrayIconPNG(state = 'normal') {
  const size = 32;
  const raw = Buffer.alloc(size * (size * 4 + 1));
  const accent = state === 'critical' ? [239, 68, 68]
    : state === 'warning' ? [245, 158, 11]
      : [52, 211, 153];
  const bg = [28, 52, 128];

  for (let y = 0; y < size; y += 1) {
    const rowStart = y * (size * 4 + 1);
    raw[rowStart] = 0;
    for (let x = 0; x < size; x += 1) {
      const px = rowStart + 1 + x * 4;
      const dx = x - 15.5;
      const dy = y - 15.5;
      const dist = Math.hypot(dx, dy);
      const inBox = Math.abs(dx) <= 13 && Math.abs(dy) <= 13 && (Math.abs(dx) <= 9 || Math.abs(dy) <= 9 || Math.hypot(Math.abs(dx) - 9, Math.abs(dy) - 9) <= 4);

      if (!inBox) {
        raw[px + 3] = 0;
        continue;
      }
      // Gauge ring
      const angle = Math.atan2(dy, dx);
      if (dist >= 6.8 && dist <= 10.2 && !(angle > 0.65 && angle < 2.49)) {
        raw[px] = accent[0];
        raw[px + 1] = accent[1];
        raw[px + 2] = accent[2];
        raw[px + 3] = 255;
      } else if (dist <= 3.0) {
        raw[px] = 79;
        raw[px + 1] = 139;
        raw[px + 2] = 255;
        raw[px + 3] = 255;
      } else {
        raw[px] = bg[0];
        raw[px + 1] = bg[1];
        raw[px + 2] = bg[2];
        raw[px + 3] = 255;
      }
    }
  }

  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0);
  ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  const idat = zlib.deflateSync(raw);
  const sig = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
  return Buffer.concat([sig, pngChunk('IHDR', ihdr), pngChunk('IDAT', idat), pngChunk('IEND', Buffer.alloc(0))]);
}

function getCurrentSnapshot() {
  return buildDashboardSnapshot({
    events: lastCollection.events,
    liveSnapshots: lastCollection.liveSnapshots,
    config,
    timeRange: currentRange,
    diagnostics: lastCollection.diagnostics
  });
}

function updateTrayAppearance(snapshot) {
  if (!tray) return;
  const todayTokens = config.preferNetTokensHeadline
    ? snapshot.todayTotals.nonCachedTokens
    : snapshot.todayTotals.totalTokens;
  const headlinePS = snapshot.planStatuses.find((ps) => ps.id === snapshot.headlinePlanID);
  const state = headlinePS?.isCritical ? 'critical' : (headlinePS?.isWarning ? 'warning' : 'normal');
  const icon = nativeImage.createFromBuffer(generateTrayIconPNG(state));
  tray.setImage(icon.resize({ width: 18, height: 18 }));

  let tip = `TokenPulse · 今日 ${formatCompact(todayTokens)} tokens`;
  if (snapshot.activity) {
    const tps = config.preferNetTokensHeadline ? snapshot.activity.recentNetTPS : snapshot.activity.recentTotalTPS;
    tip += ` · 活跃 ${snapshot.activity.activeSessionCount} 会话 · 实时 ${formatTPS(tps)}`;
  }
  if (headlinePS?.hasOverflowCredits) {
    tip += ` · ${headlinePS.plan.name} 积分接管中`;
  } else if (snapshot.headlineRemainingPercent !== null) {
    tip += ` · ${snapshot.headlinePlanName} 余量 ${snapshot.headlineRemainingPercent.toFixed(1)}%`;
  }
  tray.setToolTip(tip);
}

function broadcastState() {
  const snapshot = getCurrentSnapshot();
  updateTrayAppearance(snapshot);
  if (popover && !popover.isDestroyed()) {
    popover.webContents.send('tokenpulse:state', {
      config,
      snapshot,
      presets: PLAN_PRESETS,
      isRefreshing,
      platform: process.platform
    });
  }
}

async function refreshNow(forceFullRescan = false) {
  if (isRefreshing) {
    pendingRefresh = true;
    if (forceFullRescan) pendingForceRescan = true;
    return getCurrentSnapshot();
  }
  let nextForce = forceFullRescan;
  while (true) {
    isRefreshing = true;
    broadcastState();
    if (nextForce) collector.clearCache();
    const cfgCopy = structuredClone(config);
    lastCollection = await collector.collectAll(cfgCopy, Date.now());
    if (pendingRefresh) {
      nextForce = pendingForceRescan;
      pendingRefresh = false;
      pendingForceRescan = false;
      continue;
    }
    isRefreshing = false;
    broadcastState();
    break;
  }
  return getCurrentSnapshot();
}

function scheduleAutoRefresh() {
  if (refreshTimer) clearInterval(refreshTimer);
  const intervalMs = Math.max(15, config.refreshIntervalSeconds || 60) * 1000;
  refreshTimer = setInterval(() => { refreshNow(false); }, intervalMs);
}

function positionPopoverNearTray() {
  if (!popover || !tray) return;
  const trayBounds = tray.getBounds();
  const winBounds = popover.getBounds();
  const display = screen.getDisplayNearestPoint({ x: trayBounds.x, y: trayBounds.y });
  const workArea = display.workArea;

  let x = Math.round(trayBounds.x + trayBounds.width / 2 - winBounds.width / 2);
  let y = Math.round(trayBounds.y - winBounds.height - 8);
  if (y < workArea.y) {
    y = Math.round(trayBounds.y + trayBounds.height + 8);
  }
  x = Math.max(workArea.x + 8, Math.min(x, workArea.x + workArea.width - winBounds.width - 8));
  y = Math.max(workArea.y + 8, Math.min(y, workArea.y + workArea.height - winBounds.height - 8));
  popover.setPosition(x, y, false);
}

function togglePopover() {
  if (!popover) return;
  if (popover.isVisible()) {
    popover.hide();
  } else {
    positionPopoverNearTray();
    popover.show();
    popover.focus();
    broadcastState();
  }
}

function resolveAppIconPath() {
  const filename = process.platform === 'win32' ? 'icon.ico' : 'icon.png';
  const packagedPath = path.join(process.resourcesPath || '', filename);
  if (app.isPackaged && fs.existsSync(packagedPath)) return packagedPath;
  const devPath = path.join(__dirname, '..', 'build', filename);
  if (fs.existsSync(devPath)) return devPath;
  return undefined;
}

function createPopoverWindow() {
  const winIconPath = resolveAppIconPath();
  popover = new BrowserWindow({
    width: 440,
    height: 640,
    show: false,
    frame: false,
    resizable: false,
    skipTaskbar: true,
    alwaysOnTop: true,
    ...(winIconPath ? { icon: winIconPath } : {}),
    backgroundColor: '#121622',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });
  popover.loadFile(path.join(__dirname, 'renderer', 'index.html'));
  popover.on('blur', () => {
    if (popover && popover.isVisible()) popover.hide();
  });
}

function createTray() {
  const icon = nativeImage.createFromBuffer(generateTrayIconPNG('normal')).resize({ width: 18, height: 18 });
  tray = new Tray(icon);
  tray.setToolTip('TokenPulse · AI Token & Plan 配额监控');
  tray.on('click', togglePopover);
  const ctxMenu = Menu.buildFromTemplate([
    { label: '打开 TokenPulse 面板', click: togglePopover },
    { label: '立即刷新统计', click: () => refreshNow(false) },
    { type: 'separator' },
    { label: '打开配置目录', click: () => shell.openPath(store.baseDir) },
    { type: 'separator' },
    { label: '退出 TokenPulse', click: () => app.quit() }
  ]);
  tray.setContextMenu(ctxMenu);
}

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
} else {
  app.on('second-instance', () => { togglePopover(); });
  app.whenReady().then(() => {
    if (process.platform === 'darwin' && app.dock) app.dock.hide();
    createPopoverWindow();
    createTray();
    scheduleAutoRefresh();
    refreshNow(false);
  });
  app.on('window-all-closed', (e) => e.preventDefault());
}

// MARK: - IPC Handlers

ipcMain.handle('tokenpulse:getState', () => ({
  config,
  snapshot: getCurrentSnapshot(),
  presets: PLAN_PRESETS,
  isRefreshing,
  platform: process.platform
}));

ipcMain.handle('tokenpulse:setRange', (_, range) => {
  currentRange = range;
  broadcastState();
  return getCurrentSnapshot();
});

ipcMain.handle('tokenpulse:refresh', (_, forceFull) => refreshNow(Boolean(forceFull)));

ipcMain.handle('tokenpulse:saveConfig', async (_, nextConfig, opts = {}) => {
  try {
    store.save(nextConfig);
    config = store.load();
    if (opts.restartTimer) scheduleAutoRefresh();
    broadcastState();
    if (opts.triggerRefresh) refreshNow(false);
    return { ok: true, config };
  } catch (err) {
    return { ok: false, error: err?.message || String(err) };
  }
});

ipcMain.handle('tokenpulse:exportCSV', () => {
  try {
    const out = store.exportReportCSV(getCurrentSnapshot());
    shell.showItemInFolder(out);
    return { ok: true, path: out };
  } catch (err) {
    return { ok: false, error: err?.message || String(err) };
  }
});

ipcMain.handle('tokenpulse:openConfigDir', () => {
  shell.openPath(store.baseDir);
  return { ok: true };
});

ipcMain.handle('tokenpulse:quit', () => {
  app.quit();
});
