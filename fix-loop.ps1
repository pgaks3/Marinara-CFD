#requires -Version 7.0
# BarrelCFD — repair pass: restore pull, history payload, mock demo model, UTF-8 screens.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

function Write-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    $full = Join-Path $Path $Rel
    New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force | Out-Null
    [IO.File]::WriteAllText($full, ($Body.Trim() -replace "`r`n", "`n") + "`n", $Utf8)
    Write-Host "  wrote $Rel" -ForegroundColor DarkGreen
}

Push-Location $Path
try {

Write-Source 'src/ui/preload.cts' @'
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
'@

Write-Source 'src/ui/global.d.ts' @'
import type { DonePayload } from './screens/results.js';
import type { BaffleReview } from '../case/pathways.js';

export interface LoadedModel {
  name: string;
  path: string;
  stlUrl: string;
  cellMm: number;
  confidence: 'high' | 'medium' | 'low';
  notes: string[];
  geometry: {
    barrelLengthMm: number;
    chamberLengthMm: number;
    portRowMm: number;
    wallMm: number;
    baffleCount: number;
  };
  baffles: BaffleReview[];
}

declare global {
  interface HTMLElement {
    value: string;
    disabled: boolean;
  }

  interface Window {
    cfd: {
      pickModel(): Promise<string | null>;
      requestRun(snapshot: unknown): Promise<{ ok: boolean; errors: { message: string }[] }>;
      cancel(): Promise<void>;
      preflight(): Promise<unknown>;
      begin(): Promise<{ ok: boolean }>;
      historyPayload(): Promise<DonePayload | null>;
      listHistory(): Promise<{ caseId: string; modelName: string | null; verdict: { title: string } }[]>;
      openHistory(id: string): Promise<void>;
      removeHistory(id: string): Promise<void>;
      rerun(id: string): Promise<{ ok: boolean }>;
      pendingRestore(): Promise<unknown>;
      diagnostics(): Promise<string>;
      onModelLoaded(cb: (model: LoadedModel, cellMm: number) => void): void;
      onBanner(cb: (message: string | null) => void): void;
      onRestore(cb: (snapshot: unknown) => void): void;
      onProgress(cb: (progress: Record<string, unknown>) => void): void;
      onLog(cb: (line: string) => void): void;
      onDone(cb: (payload: DonePayload) => void): void;
      onRunErrors(cb: (errors: { message: string }[]) => void): void;
      onHelpDone(cb: (message: string) => void): void;
    };
    setup: {
      start(): Promise<void>;
      reboot(): Promise<void>;
      finish(): void;
      uninstall(): Promise<unknown>;
      diagnostics(): Promise<string>;
      copyDetails(text: string): Promise<void>;
      onProgress(cb: (progress: { stage: string; message: string; percent: number }) => void): void;
      onError(cb: (message: string, stage: string) => void): void;
      onReboot(cb: () => void): void;
      onResume(cb: (stage: string, reboots: number) => void): void;
      onFailed(cb: (failure: { stage: string; message: string; detail: string; next: string }) => void): void;
    };
  }
}

export {};
'@

Write-Source 'src/ui/runHandler.ts' @'
import type { Backend } from '../backend/types.js';
import { specFromState, type UiSnapshot } from './specFromState.js';
import { validateSpec } from '../case/validate.js';
import { verdictFor } from '../case/verdict.js';
import { isVerified } from '../case/verify.js';
import { save as saveHistory } from './history.js';

export interface RunDeps {
  backend: Backend;
  send: (channel: string, ...args: unknown[]) => void;
  onCase?: (caseId: string) => void;
  wsl?: unknown;
  detail?: string;
}

let active: AbortController | null = null;

export interface Issue { message: string }

/** Cheap checks only — nothing is written and no solver starts. */
export async function preflight(s: UiSnapshot): Promise<Issue[]> {
  const issues: Issue[] = [];
  if (!isVerified(s.baffles)) issues.push({ message: 'confirm the baffles before running' });
  try {
    const spec = specFromState(s);
    for (const v of validateSpec(spec)) {
      if (v.level === 'error') issues.push({ message: v.message });
    }
  } catch (e) {
    issues.push({ message: (e as Error).message });
  }
  return issues;
}

export async function startRun(s: UiSnapshot, deps: RunDeps): Promise<void> {
  const spec = specFromState(s);
  active = new AbortController();
  deps.onCase?.(spec.id);

  try {
    deps.send('run:progress', { phase: 'writing case', percent: 2 });
    const { writeCase } = await import('../case/writer.js');
    await writeCase(deps.backend, spec);

    const { burstRun } = await import('../case/burst.js');
    const results = await burstRun(deps.backend, spec, {
      signal: active.signal,
      onShot: (shot: number, total: number, wallC: number) =>
        deps.send('run:progress', { phase: 'solving', shot, shots: total, wallC, peakBar: 0, percent: 5 + (shot / total) * 85 }),
      onLog: (line: string) => deps.send('run:log', line),
    });

    const verdict = verdictFor({ results, spec, plannedShots: spec.burst.shots, hdtC: 180 });
    const done = {
      cancelled: false, verdict, caseId: spec.id, canRerun: true,
      shots: spec.burst.shots,
      areaReport: [] as { zone: string; areaShare: number; flowShare: number; ratio: number; verdict: string }[],
      dead: [] as string[],
      wallPeakC: Math.max(...results.map(r => r.wallC), 0),
    };
    await saveHistory(spec.id, { modelName: s.modelName, verdict, snapshot: s, payload: done });
    deps.send('run:done', done);
  } catch (e) {
    deps.send('run:errors', [{ message: (e as Error).message }]);
  } finally {
    active = null;
  }
}

export async function cancelRun(): Promise<void> {
  active?.abort();
}
'@

Write-Source 'src/ui/screens/results.ts' @'
export interface DonePayload {
  cancelled: boolean;
  caseId: string;
  canRerun: boolean;
  shots?: number;
  verdict: { level: 'good' | 'warn' | 'bad'; title: string; detail: string };
  areaReport: { zone: string; areaShare: number; flowShare: number; ratio: number; verdict: string }[];
  dead: string[];
  wallPeakC: number;
  video?: string;
}

const LABEL: Record<string, string> = {
  under: 'flows more than its area',
  over: 'flows less than its area',
  tracks: 'tracks its area',
};

export function renderResults(root: HTMLElement, p: DonePayload): void {
  root.innerHTML = '';

  const card = document.createElement('div');
  card.className = `verdict ${p.verdict.level}`;
  card.innerHTML = '<div class="vt"></div><div class="vd"></div>';
  card.querySelector('.vt')!.textContent = p.cancelled ? `Stopped early — ${p.verdict.title}` : p.verdict.title;
  card.querySelector('.vd')!.textContent = p.verdict.detail;
  root.appendChild(card);

  if (p.video) {
    const v = document.createElement('video');
    v.src = p.video;
    v.controls = true;
    v.className = 'clip';
    root.appendChild(v);
  }

  for (const r of p.areaReport ?? []) {
    const row = document.createElement('div');
    row.className = 'sub';
    row.textContent = `${r.zone}: ${(r.flowShare * 100).toFixed(1)}% flow vs ${(r.areaShare * 100).toFixed(1)}% area — ${LABEL[r.verdict] ?? r.verdict}`;
    root.appendChild(row);
  }

  if (p.dead?.length) {
    const d = document.createElement('div');
    d.className = 'gate bad';
    d.textContent = `No measurable flow through: ${p.dead.join(', ')}`;
    root.appendChild(d);
  }

  const acts = document.createElement('div');
  acts.style.cssText = 'display:flex;gap:8px;margin-top:10px';
  acts.innerHTML = '<button data-a="folder">Open results folder</button>';
  if (p.canRerun) acts.insertAdjacentHTML('beforeend', '<button data-a="rerun">Run again</button>');
  root.appendChild(acts);

  acts.querySelector('[data-a=folder]')?.addEventListener('click', () => window.cfd.openHistory(p.caseId));
  acts.querySelector('[data-a=rerun]')?.addEventListener('click', () => window.cfd.rerun(p.caseId));
}
'@

Write-Source 'src/ui/screens/run.ts' @'
import { renderResults, type DonePayload } from './results.js';

const $ = (id: string) => document.getElementById(id)!;
let done = false;

function render(p: DonePayload): void {
  done = true;
  $('title').textContent = p.verdict.title;
  $('phase').textContent = p.cancelled ? 'stopped early' : 'finished';
  $('cancel').textContent = 'Back';
  if (p.shots) $('shot').textContent = `${p.shots} / ${p.shots}`;
  if (p.wallPeakC) $('wall').textContent = `${Math.round(p.wallPeakC)} °C`;
  renderResults($('out'), p);
}

window.cfd.onProgress((p: any) => {
  if (typeof p.percent === 'number') $('fill').style.width = `${p.percent}%`;
  if (p.phase) $('phase').textContent = p.phase;
  if (p.shot) $('shot').textContent = `${p.shot} / ${p.shots}`;
  if (p.wallC) $('wall').textContent = `${Math.round(p.wallC)} °C`;
  const peak = document.getElementById('peak');
  if (peak && p.peakBar) peak.textContent = `${p.peakBar.toFixed(1)} bar`;
});

window.cfd.onLog((line: string) => {
  const log = $('log');
  log.textContent += `${line}\n`;
  log.scrollTop = log.scrollHeight;
});

window.cfd.onRunErrors((errors: any[]) => {
  $('gate').className = 'gate bad';
  $('gate').textContent = errors[0]?.message ?? 'cannot start';
  $('cancel').textContent = 'Back';
});

$('cancel').onclick = async () => {
  if (done) {
    const p = await window.cfd.historyPayload();
    return window.cfd.rerun(p?.caseId ?? '');
  }
  await window.cfd.cancel();
};

window.cfd.onDone((p) => render(p as DonePayload));

const payload = await window.cfd.historyPayload();
if (payload) render(payload as DonePayload);
else await window.cfd.begin();
'@

Write-Source 'src/ui/screens/review.ts' @'
import * as st from '../state.js';
import type { UiState } from '../state.js';
import { createPreview, type PreviewApi } from './preview.js';
import { estimateMinutes, isLong } from '../../case/estimate.js';

const $ = (id: string) => document.getElementById(id)!;
if (!window.cfd) throw new Error('preload bridge missing: window.cfd is undefined — check that dist/ui/preload.cjs was built');
let preview: PreviewApi | null = null;
let end: 'front' | 'rear' = 'front';

const snap = () => ({
  ...st.snapshot(),
  modelPath: $('fname').dataset.path ?? null,
  modelName: $('fname').textContent ?? null,
  type: $('type').value as any,
  cartridge: $('cart').value || null,
  material: $('mat').value as any,
  detail: $('detail').value as any,
  shots: Number($('shots').value),
  subdomains: 8,
  orientation: $('orient').value as any,
  insert: $('insert').value || null,
  brake: $('brake').value || null,
  brakePlacement: 'in-can' as const,
  wallThermal: 'cht' as const,
  geometry: st.geo(),
  baffles: st.all(),
  ends: end === 'front'
    ? { inlet: 'breech' as const, outlet: 'cap' as const }
    : { inlet: 'cap' as const, outlet: 'breech' as const },
  burst: { shots: Number($('shots').value), roundsPerMinute: Number($('rpm').value), dwellCompression: 10, gasDecayTauS: 0.4, ambientC: 22 },
});

function gate(): void {
  const s = st.snapshot();
  const wallOk = Number($('wallMm').value) >= 1.2;
  const ready = !!st.geo() && !!$('cart').value && !!$('mat').value && wallOk && s.canRun;
  $('run').disabled = !ready;
  $('gate').className = 'gate' + (s.banner ? ' bad' : '');
  $('gate').textContent = s.banner
    ?? (!st.geo() ? 'load a file to begin'
      : !wallOk ? 'wall under 1.2 mm — it will deflect'
      : `${estimateMinutes(snap() as any)} min`);
}

function render(): void {
  const s: UiState = st.snapshot();
  const q = $('queue');
  q.innerHTML = '';
  for (const row of s.rows) {
    const el = document.createElement('div');
    el.className = 'qitem';
    el.innerHTML = `<div class="qh"><span>${row.title} <span style="color:var(--muted)">${row.subtitle}</span></span>
      <span><button data-a="y" data-b="${row.id}">Looks right</button> <button data-a="n" data-b="${row.id}">Not a baffle</button></span></div>`;
    if (row.expanded) {
      const body = document.createElement('div');
      body.className = 'qb';
      for (const p of row.pathways) {
        body.insertAdjacentHTML('beforeend',
          `<div>${p.label} — ${p.widthMm.toFixed(2)} mm <span class="verdict-${p.verdict.level}">${p.verdict.message}</span></div>`);
      }
      body.insertAdjacentHTML('beforeend', `<div class="row" style="margin-top:6px">
        <button data-a="split" data-b="${row.id}">Split</button>
        <button data-a="merge" data-b="${row.id}">Merge picked</button></div>`);
      el.appendChild(body);
    }
    q.appendChild(el);
  }
  gate();
}

$('queue').addEventListener('click', (ev) => {
  const b = (ev.target as HTMLElement).closest('button') as HTMLButtonElement | null;
  if (!b) return;
  const id = b.dataset.b!;
  if (b.dataset.a === 'y') { st.accept(id); render(); }
  if (b.dataset.a === 'n') { st.reject(id); render(); }
  if (b.dataset.a === 'merge') { st.applyMerge(); render(); }
  if (b.dataset.a === 'split') {
    const first = st.snapshot().rows.find(r => r.id === id)?.pathways[0];
    if (first) { st.beginSplit(id, first.id); st.applySplit(); render(); }
  }
});

for (const id of ['type', 'cart', 'mat', 'shots', 'detail', 'insert', 'brake', 'orient', 'rpm',
                  'barrelMm', 'chamberMm', 'portRowMm', 'wallMm', 'twistIn']) {
  $(id).addEventListener('change', gate);
}

$('advToggle').onclick = () => $('adv').classList.toggle('hid');

for (const which of ['front', 'rear'] as const) {
  $(which === 'front' ? 'endFront' : 'endRear').onclick = () => {
    end = which;
    $('endFront').classList.toggle('on', which === 'front');
    $('endRear').classList.toggle('on', which === 'rear');
    preview?.setMuzzleEnd(which);
  };
}
$('endFront').classList.add('on');

$('pick').onclick = async () => {
  const path = await window.cfd.pickModel();
  if (path) $('fname').dataset.path = path;
};

window.cfd.onModelLoaded((m, cell) => {
  $('fname').textContent = m.name;
  $('fname').dataset.path = m.path;
  $('barrelMm').value = String(Math.round(m.geometry.barrelLengthMm));
  $('chamberMm').value = String(Math.round(m.geometry.chamberLengthMm));
  $('portRowMm').value = String(Math.round(m.geometry.portRowMm));
  $('wallMm').value = String(m.geometry.wallMm);
  end = 'front';
  $('endFront').classList.add('on');
  $('endRear').classList.remove('on');
  st.load(m.baffles, cell, m.geometry);
  preview ??= createPreview($('preview'));
  if (m.stlUrl) void preview.load(m.stlUrl).catch((e: unknown) => {
    $('banner').textContent = `preview failed: ${(e as Error).message}`;
    $('banner').classList.remove('hid');
  });
  render();
});

function applyRestore(s: any): void {
  if (!s?.baffles) return;
  $('fname').textContent = s.modelName ?? '';
  $('fname').dataset.path = s.modelPath ?? '';
  if (s.geometry) {
    $('barrelMm').value = String(Math.round(s.geometry.barrelLengthMm));
    $('chamberMm').value = String(Math.round(s.geometry.chamberLengthMm));
    $('portRowMm').value = String(Math.round(s.geometry.portRowMm));
    $('wallMm').value = String(s.geometry.wallMm);
  }
  st.load(s.baffles, 0.8, s.geometry ?? null);
  render();
}

window.cfd.onRestore(applyRestore);

window.cfd.onBanner((msg) => {
  $('banner').textContent = msg ?? '';
  $('banner').classList.toggle('hid', !msg);
});

$('run').onclick = async () => {
  const s = snap();
  if (isLong(s as any) && !confirm(`About ${estimateMinutes(s as any)} minutes. Start?`)) return;
  $('run').disabled = true;
  try {
    const res = await window.cfd.requestRun(s);
    if (!res.ok) { $('gate').textContent = res.errors[0]?.message ?? 'cannot start'; $('run').disabled = false; }
  } catch (e) {
    $('gate').textContent = `run request failed: ${(e as Error).message}`;
    $('run').disabled = false;
  }
};

window.cfd.listHistory().then((rows) => {
  for (const r of rows.slice(0, 5)) {
    const b = document.createElement('button');
    b.textContent = `${r.modelName ?? 'run'} — ${r.verdict.title}`;
    b.onclick = () => window.cfd.openHistory(r.caseId);
    $('recent').appendChild(b);
  }
});

const pending = await window.cfd.pendingRestore();
if (pending) applyRestore(pending); else render();
'@

Write-Source 'src/ui/main.ts' @'
import { app, BrowserWindow, ipcMain, dialog, shell } from 'electron';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { createBackend } from '../backend/index.js';
import { parseStep } from '../case/parse.js';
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

async function boot(): Promise<void> {
  const sel = await createBackend({ wsl, allowMock: !app.isPackaged });
  backend = sel.backend;
  win = new BrowserWindow({ width: 1180, height: 840,
    webPreferences: { preload: fileURLToPath(new URL('./preload.cjs', import.meta.url)), contextIsolation: true } });
  bindWindow(win);
  installMenu(win);

  const state = await readState();
  const installed = await isInstalled();
  if (!installed && (state || app.isPackaged)) {
    await win.loadFile((setScreen('setup'), uiPath('setup.html')));
    if (state?.stage) win.webContents.send('setup:resume', state.stage, state.reboots);
    return;
  }
  await win.loadFile((setScreen('review'), uiPath('review.html')));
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
    win.webContents.send('model:loaded', { ...model, path: file, name: path.basename(file), stlUrl: '' }, model.cellMm);
    return file;
  } catch (e) {
    win.webContents.send('review:banner', (e as Error).message);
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
  const stage = (await readState())?.stage;
  const reboots = await bumpReboot();
  if (reboots > MAX_REBOOTS) {
    const e = explain(stage ?? 'features', `gave up after ${reboots} restarts`);
    await failState(stage ?? 'features', e.friendly, e.detail);
    win.webContents.send('setup:failed', { stage, message: e.friendly, detail: e.detail, next: e.next });
    return;
  }

  const send = (st: string, message: string, percent: number) => win.webContents.send('setup:progress', { stage: st, message, percent });
  try {
    if (await isInstalled()) { await win.loadFile((setScreen('review'), uiPath('review.html'))); return; }

    if (!['rootfs', 'import', 'provision', 'verify', 'done'].includes(stage ?? '')) {
      await saveState('features');
      if (await enableFeatures(p => send(p.stage, p.message, p.percent))) { win.webContents.send('setup:reboot'); return; }
      await saveState('wsl');
      if (await installWsl(p => send(p.stage, p.message, p.percent))) { win.webContents.send('setup:reboot'); return; }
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

    await saveState('provision');
    await provision(p => send(p.stage, p.message, p.percent), await readAsset('provision/provision.sh'));

    await saveState('verify');
    await verify(p => send(p.stage, p.message, p.percent));
    await saveState('done');
    await win.loadFile((setScreen('review'), uiPath('review.html')));
  } catch (e) {
    const err = e as Error & { stage?: string };
    const ex = explain(err.stage ?? 'check', err.message);
    win.webContents.send('setup:error', ex.friendly, err.stage ?? 'check');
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
'@

Get-ChildItem 'src\ui\screens\*.html' | ForEach-Object {
    $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
    [IO.File]::WriteAllText($_.FullName, $t, [Text.UTF8Encoding]::new($true))
}
Write-Host '  html re-encoded as UTF-8 with BOM' -ForegroundColor DarkGreen

Write-Host "`nBuilding..." -ForegroundColor Cyan
npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed' }

Write-Host "`nRepair applied. Now: npm run dev" -ForegroundColor Green
}
finally { Pop-Location }