const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('tokenPulseAPI', {
  getState: () => ipcRenderer.invoke('tokenpulse:getState'),
  setRange: (range) => ipcRenderer.invoke('tokenpulse:setRange', range),
  refresh: (forceFull = false) => ipcRenderer.invoke('tokenpulse:refresh', forceFull),
  saveConfig: (nextConfig, opts = {}) => ipcRenderer.invoke('tokenpulse:saveConfig', nextConfig, opts),
  exportCSV: () => ipcRenderer.invoke('tokenpulse:exportCSV'),
  openConfigDir: () => ipcRenderer.invoke('tokenpulse:openConfigDir'),
  quit: () => ipcRenderer.invoke('tokenpulse:quit'),
  onState: (cb) => {
    const handler = (_, payload) => cb(payload);
    ipcRenderer.on('tokenpulse:state', handler);
    return () => ipcRenderer.removeListener('tokenpulse:state', handler);
  }
});
