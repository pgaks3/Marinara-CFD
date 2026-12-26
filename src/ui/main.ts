import { app, BrowserWindow, ipcMain, dialog, shell } from 'electron';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { createBackend } from '../backend/index.js';
import { parseStep } from '../case/parse.js';
import { explainParse } from '../case/describeParse.js';
import { session } from './session.js';
import { startRun, cancelRun, preflight } from './runHandler.js';
import * as hist from './history.js';
import { stash, take } from './undo.js';
import type { UiSnapshot } from './specFromState.js';
import { uiPath, assetPath } from '../paths.js';
import { installMenu } from './menu.js';
import { buildDiagnostics } from '../provision/diagnostics.js';
import { uninstallEverything } from '../provision/uninstall.js';
import { appendLog } from '../provision/log.js';
import { read as readState, save as saveState, fail as failState, bumpReboot, MAX_REBOOTS } from '../provision/state.js';
import { fetchVerified } from '../provision/fetch.js';
import { importDistro, isInstalled, installWsl, enableFeatures } from '../provision/wsl.js';
import { provision, verify } from '../provision/index.js';
import { explain } from '../provision/describe.js';
import { startCrashCapture } from '../crash.js';
import { bindWindow, setScreen, noteContext, watchIpc } from './context.js';

const wsl = { distro: 'BarrelCFD', user: 'cfd', caseRoot: '/home/cfd/cases',
  openfoamBashrc: '/usr/lib/openfoam/openfoam2406/etc/bashrc' };
let win: BrowserWindow;
let backend: Awaited<ReturnType<typeof createBackend>>['backend'];
let detail: 'draft' | 'standard' | 'high' = 'standard';
let lastHistory: string | null = null;

startCrashCapture();
watchIpc(ipcMain);

async function boot(): Promise<void> {
  win = new BrowserWindow({ width: 1180, height: 840,
    icon: path.join(app.getAppPath(), 'installer', 'barrelcfd-256.png'),
    webPreferences: { preload: fileURLToPath(new URL('./preload.cjs', import.meta.url)), contextIsolation: true } });
  bindWindow(win);
  installMenu(win);

  try {
    const sel = await createBackend({ wsl, allowMock: !app.isPackaged });
    backend = sel.backend;
  } catch (e) {
    await win.loadFile((setScreen('setup'), uiPath('setup.html')));
    win.webContents.send('setup:error', 'No simulation engine yet. Press Start to install it.', 'check', (e as Error).message);
    return;
  }

  const state = await readState();
  const installed = await isInstalled();
  if (!installed && (state || app.isPackaged)) {
    await win.loadFile((setScreen('setup'), uiPath('setup.html')));
    if (state?.stage) win.webContents.send('setup:resume', state.stage, state.reboots);
    return;
  }
  await win.loadFile((setScreen('review'), uiPath('review.html')));
}
/** The mock cannot run gmsh, so the picker returns a fixed three-baffle part. */
function demoModel(file: string) {
  const pathway = (n: number) => ({
    id: `p${n}`, kind: 'clip' as const, widthMm: 1.8, areaMm2: 32,
    plateThicknessMm: 1.2, treatment: 'resolve' as const,
    discharge: 'bore' as const, confirmed: false,
  });
  return {
    name: path.basename(file),
    path: file,
    stlUrl: '',
    cellMm: 0.8,
    confidence: 'medium',
    notes: ['mock engine — geometry is a stand-in'],
    geometry: { barrelLengthMm: 180, chamberLengthMm: 40, portRowMm: 12, wallMm: 2.5, baffleCount: 3 },
    baffles: [1, 2, 3].map(i => ({
      baffleId: `baffle_0${i}`, index: i, confidence: 'medium' as const,
      accepted: false, pathways: [pathway(i)],
    })),
  };
}
ipcMain.handle('model:pick', async () => {
  const r = await dialog.showOpenDialog(win, { properties: ['openFile'], filters: [{ name: 'STEP', extensions: ['step', 'stp'] }] });
  if (r.canceled || !r.filePaths[0]) return null;
  const file = r.filePaths[0];
  if (backend.kind === 'mock') {
    const demo = demoModel(file);
    noteContext({ model: file, modelName: demo.name, demo: true });
    win.webContents.send('model:loaded', demo, demo.cellMm);
    win.webContents.send('review:banner', 'Mock engine — this is a stand-in model, not your file.');
    return file;
  }
  try {
    await backend.init(`parse_${Date.now()}`);
    await backend.writeFile('parse/parse.py', await readAsset('case/parse.py'));
    const model = await parseStep(backend, file);
    noteContext({ model: file, modelName: path.basename(file) });
    const stlHost = model.stlPath ? backend.toHostPath(backend.caseDir + '/' + model.stlPath) : '';
    const stlUrl = stlHost ? 'file:///' + stlHost.replace(/\\/g, '/') : '';
    win.webContents.send('model:loaded', { ...model, path: file, name: path.basename(file), stlUrl, stlHost }, model.cellMm);
    return file;
  } catch (e) {
    win.webContents.send('review:banner', explainParse((e as Error).message));
    return null;
  }
});

async function readAsset(rel: string): Promise<string> {
  const { readFile } = await import('node:fs/promises');
  return readFile(assetPath(rel), 'utf8');
}

ipcMain.handle('run:request', async (_e, s: UiSnapshot) => {
  detail = s.detail;
  noteContext({ detail: s.detail, snapshotKeys: Object.keys(s), baffleCount: Array.isArray((s as any).baffles) ? (s as any).baffles.length : 0 });
  const errors = await preflight(s);
  if (errors.length) return { ok: false, errors };
  stash(s);
  session.save(s);
  await win.loadFile((setScreen('run'), uiPath('run.html')));
  void startRun(s, {
    backend, wsl, send: (ch, ...a) => win.webContents.send(ch, ...a),
    detail: s.detail, onCase: (id) => { lastHistory = id; },
  });
  return { ok: true, errors: [] };
});

ipcMain.handle('run:cancel', () => cancelRun());
ipcMain.handle('run:begin', () => ({ ok: true }));
ipcMain.handle('run:preflight', (_e, s: UiSnapshot) => preflight(s));

ipcMain.handle('review:pending', () => session.take());

ipcMain.handle('history:payload', async () => {
  const entry = lastHistory ? await hist.summary(lastHistory) : null;
  return entry?.payload ?? null;
});
ipcMain.handle('history:list', () => hist.list());
ipcMain.handle('history:open', async (_e, id: string) => {
  lastHistory = id;
  await win.loadFile((setScreen('run'), uiPath('run.html')));
});
ipcMain.handle('history:remove', (_e, id: string) => hist.remove(id));
ipcMain.handle('history:rerun', async (_e, id: string) => {
  const snap = (await hist.snapshotFor(id)) as UiSnapshot | null;
  if (!snap) return { ok: false };
  const prior = take();
  if (prior) void prior;
  session.save(snap);
  await win.loadFile((setScreen('review'), uiPath('review.html')));
  win.webContents.send('review:restore', snap);
  return { ok: true };
});

ipcMain.handle('help:diagnostics', () => buildDiagnostics());
ipcMain.handle('setup:diagnostics', () => buildDiagnostics());

ipcMain.handle('setup:start', async () => {
  const state = await readState();
  const stage = state?.stage;
  const reboots = state?.reboots ?? 0;
  if (reboots > MAX_REBOOTS) {
    const e = explain(stage ?? 'features', `gave up after ${reboots} restarts`);
    await failState(stage ?? 'features', e.friendly, e.detail);
    win.webContents.send('setup:failed', { stage, message: e.friendly, detail: e.detail, next: e.next });
    return;
  }

  const send = (st: string, message: string, percent: number) => win.webContents.send('setup:progress', { stage: st, message, percent });
  try {
    const installed = await isInstalled();

    if (!installed) {
      if (stage !== 'import') {
        await saveState('features');
        if (await enableFeatures(p => send(p.stage, p.message, p.percent))) { await bumpReboot(); win.webContents.send('setup:reboot'); return; }
        await saveState('wsl');
        if (await installWsl(p => send(p.stage, p.message, p.percent))) { await bumpReboot(); win.webContents.send('setup:reboot'); return; }
      }

      await saveState('rootfs');
      const rootfs = path.join(app.getPath('userData'), 'rootfs', 'ubuntu-noble.rootfs.tar.gz');
      if (!(await hist.exists(rootfs))) {
        await fetchVerified('https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64-root.tar.xz',
          'https://cloud-images.ubuntu.com/noble/current/SHA256SUMS', rootfs,
          p => send('rootfs', `Downloading — ${Math.round(p.received / 1048576)} MB`, 40));
      }

      await saveState('import');
      await importDistro(rootfs, path.join(app.getPath('userData'), 'wsl'), p => send(p.stage, p.message, p.percent));
    }

    if (stage !== 'verify' && stage !== 'done') {
      await saveState('provision');
      await provision(p => send(p.stage, p.message, p.percent), await readAsset('provision/provision.sh'));
    }

    if (stage !== 'done') {
      await saveState('verify');
      await verify(p => send(p.stage, p.message, p.percent));
    }

    await saveState('done');
    try {
      const sel = await createBackend({ wsl, allowMock: !app.isPackaged });
      backend = sel.backend;
    } catch (e) {
      win.webContents.send('setup:error', 'The engine installed but could not be started.', 'verify', (e as Error).message);
      return;
    }
    await win.loadFile((setScreen('review'), uiPath('review.html')));
  } catch (e) {
    const err = e as { message?: string; stage?: string };
    const where = err?.stage ?? '';
    const message = err?.message ?? String(e);
    const ex = where
      ? explain(where, message)
      : { friendly: 'Setup stopped unexpectedly.', detail: message, next: 'Save diagnostics and send them on.' };
    win.webContents.send('setup:error', ex.friendly, where || 'check', `${ex.detail}` + "\n" + `${ex.next}`);
  }
});

ipcMain.handle('setup:reboot', () => { app.relaunch(); app.exit(0); });
ipcMain.handle('setup:finish', () => app.quit());
ipcMain.handle('setup:copyDetails', (_e, text: string) => { require('electron').clipboard.writeText(text); });
ipcMain.handle('setup:uninstall', async () => {
  const report = await uninstallEverything();
  return report;
});

if (process.argv.includes('--uninstall-cleanup')) {
  app.whenReady().then(async () => {
    const report = await uninstallEverything();
    await appendLog('uninstall', report.map(r => `${r.ok ? 'ok  ' : 'FAIL'} ${r.step}${r.note ? ` — ${r.note}` : ''}`).join('\n'));
    app.exit(report.every(r => r.ok) ? 0 : 1);
  });
} else {
  app.whenReady().then(boot);
}

void shell;
void detail;