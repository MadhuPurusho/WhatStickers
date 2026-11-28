const { contextBridge, ipcRenderer, webUtils } = require('electron');

const invoke = (channel, ...args) => ipcRenderer.invoke(`studio:${channel}`, ...args);

contextBridge.exposeInMainWorld('studio', {
  pick: () => invoke('pick'),
  drop: file => invoke('drop', webUtils.getPathForFile(file)),
  convert: range => invoke('convert', range),
  export: () => invoke('export'),
  reveal: () => invoke('reveal'),
  session: () => invoke('session'),
  link: () => invoke('link'),
  send: () => invoke('send'),
  cancel: () => invoke('cancel'),
  forget: () => invoke('forget'),
  onProgress: callback => ipcRenderer.on('studio:progress', (_event, progress) => callback(progress)),
});
