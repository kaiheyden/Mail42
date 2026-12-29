'use strict';
const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('ui', {
  cmd: (name, a, b) => ipcRenderer.invoke('ui', name, a, b),
  on: (channel, fn) => ipcRenderer.on(channel, (_e, data) => fn(data)),
});
