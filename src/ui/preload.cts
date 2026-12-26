import { contextBridge, ipcRenderer } from 'electron';

const on = (channel: string, cb: (...a: any[]) => void) => {
  ipcRenderer.on(channel, (_e, ...a) => cb(...a));
};

contextBridge.exposeInMainWorld('cfd', {
  pickModel: () => ipcRenderer.invoke('model:pick'),
  requestRun: (snap: unknown) => ipcRenderer.invoke('run:request', snap),
  cancel: () => ipcRenderer.invoke('run:cancel'),
  preflight: () => ipcRenderer.invoke('run:preflight'),
  begin: () => ipcRenderer.invoke('run:begin'),
  historyPayload: () => ipcRenderer.invoke('history:payload'),
  listHistory: () => ipcRenderer.invoke('history:list'),
  openHistory: (id: string) => ipcRenderer.invoke('history:open', id),
  removeHistory: (id: string) => ipcRenderer.invoke('history:remove', id),
  rerun: (id: string) => ipcRenderer.invoke('history:rerun', id),
  pendingRestore: () => ipcRenderer.invoke('review:pending'),
  diagnostics: () => ipcRenderer.invoke('help:diagnostics'),

  onModelLoaded: (cb: (m: any, cell: number) => void) => on('model:loaded', cb),
  onBanner: (cb: (m: string | null) => void) => on('review:banner', cb),
  onRestore: (cb: (s: unknown) => void) => on('review:restore', cb),
  onProgress: (cb: (p: any) => void) => on('run:progress', cb),
  onLog: (cb: (line: string) => void) => on('run:log', cb),
  onDone: (cb: (p: unknown) => void) => on('run:done', cb),
  onRunErrors: (cb: (e: any[]) => void) => on('run:errors', cb),
  onHelpDone: (cb: (m: string) => void) => on('help:done', cb),
});

contextBridge.exposeInMainWorld('setup', {
  start: () => ipcRenderer.invoke('setup:start'),
  reboot: () => ipcRenderer.invoke('setup:reboot'),
  finish: () => ipcRenderer.invoke('setup:finish'),
  uninstall: () => ipcRenderer.invoke('setup:uninstall'),
  diagnostics: () => ipcRenderer.invoke('setup:diagnostics'),
  copyDetails: (t: string) => ipcRenderer.invoke('setup:copyDetails', t),
  onProgress: (cb: (p: any) => void) => on('setup:progress', cb),
  onError: (cb: (m: string, stage: string) => void) => on('setup:error', cb),
  onReboot: (cb: () => void) => on('setup:reboot', cb),
  onResume: (cb: (stage: string, reboots: number) => void) => on('setup:resume', cb),
  onFailed: (cb: (f: any) => void) => on('setup:failed', cb),
});
