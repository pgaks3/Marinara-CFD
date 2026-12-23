#requires -Version 7.0
<#
  BarrelCFD — additive module: main process, preload bridge, review/run/setup screens, menu.
  Run AFTER barrelcfd-add-ui.ps1, into the same -Path.

  Usage:
    pwsh -ExecutionPolicy Bypass -File .\barrelcfd-add-screens.ps1 -Path C:\dev\barrelcfd
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

if (-not (Test-Path (Join-Path $Path 'src\ui\state.ts'))) {
    throw "UI state not found at $Path — run barrelcfd-add-ui.ps1 first."
}

function Write-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    $full = Join-Path $Path $Rel
    $dir = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ((Test-Path -LiteralPath $full) -and -not $Force) { Write-Host "  skip  $Rel"; return }
    [IO.File]::WriteAllText($full, ($Body.Trim() -replace "`r`n", "`n") + "`n", $Utf8)
    Write-Host "  write $Rel"
}

Push-Location $Path
try {

# ---------------------------------------------------------------- preload

Write-Source 'src/ui/preload.ts' @'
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

# ---------------------------------------------------------------- preview

Write-Source 'src/ui/screens/preview.ts' @'
import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { STLLoader } from 'three/addons/loaders/STLLoader.js';

export interface PreviewApi {
  load(url: string): Promise<void>;
  setMuzzleEnd(which: 'front' | 'rear'): void;
  dispose(): void;
}

export function createPreview(host: HTMLElement): PreviewApi {
  const renderer = new THREE.WebGLRenderer({ antialias: true });
  renderer.setPixelRatio(devicePixelRatio);
  host.appendChild(renderer.domElement);

  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x14181c);
  const camera = new THREE.PerspectiveCamera(40, 1, 0.1, 5000);
  camera.position.set(120, 90, 160);

  scene.add(new THREE.HemisphereLight(0xffffff, 0x222222, 1.6));
  const key = new THREE.DirectionalLight(0xffffff, 1.4);
  key.position.set(1, 2, 1);
  scene.add(key);

  const controls = new OrbitControls(camera, renderer.domElement);
  controls.enableDamping = true;

  const group = new THREE.Group();
  scene.add(group);

  const marker = new THREE.Mesh(
    new THREE.TorusGeometry(1, 0.12, 8, 32),
    new THREE.MeshBasicMaterial({ color: 0x4cc2ff }),
  );
  marker.visible = false;
  group.add(marker);

  let end: 'front' | 'rear' = 'front';
  let bounds: THREE.Box3 | null = null;

  const place = () => {
    if (!bounds) return;
    const c = bounds.getCenter(new THREE.Vector3());
    const size = bounds.getSize(new THREE.Vector3());
    marker.position.set(c.x, c.y, end === 'front' ? bounds.max.z : bounds.min.z);
    marker.scale.setScalar(Math.max(size.x, size.y) * 0.42);
  };

  const resize = () => {
    const w = host.clientWidth || 320;
    const h = host.clientHeight || 220;
    renderer.setSize(w, h, false);
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
  };

  const tick = () => {
    controls.update();
    renderer.render(scene, camera);
    requestAnimationFrame(tick);
  };
  new ResizeObserver(resize).observe(host);
  resize();
  tick();

  return {
    async load(url) {
      const geo = await new STLLoader().loadAsync(url);
      geo.computeBoundingBox();
      bounds = geo.boundingBox!;
      const mesh = new THREE.Mesh(geo, new THREE.MeshStandardMaterial({ color: 0x9aa6b2, metalness: 0.35, roughness: 0.55 }));
      group.clear();
      group.add(mesh, marker);
      marker.visible = true;
      place();
      const size = bounds.getSize(new THREE.Vector3()).length();
      camera.position.set(size * 0.7, size * 0.5, size * 0.9);
      controls.target.copy(bounds.getCenter(new THREE.Vector3()));
    },
    setMuzzleEnd(which) { end = which; place(); },
    dispose() { renderer.dispose(); },
  };
}
'@

# ---------------------------------------------------------------- review screen

Write-Source 'src/ui/screens/review.html' @'
<!doctype html>
<html><head><meta charset="utf-8"><title>BarrelCFD</title>
<style>
 :root{color-scheme:dark light;--bg:#1f1f1f;--card:#272727;--fg:#eee;--muted:#9aa0a8;--line:#3a3a3a;--acc:#4cc2ff;--bad:#ef4444;--warn:#f59e0b;--good:#22c55e}
 *{box-sizing:border-box} body{margin:0;background:var(--bg);color:var(--fg);font:14px Inter,system-ui,sans-serif;height:100vh;display:flex;flex-direction:column}
 header{padding:14px 18px 10px;border-bottom:1px solid var(--line)}
 h1{font-size:15px;margin:0 0 8px} .row{display:flex;gap:10px;align-items:center}
 button{font:inherit;font-size:12px;padding:7px 12px;border-radius:8px;border:1px solid var(--line);background:var(--card);color:var(--fg);cursor:pointer}
 .cols{flex:1;display:grid;grid-template-columns:1fr 300px;gap:12px;padding:12px 18px;min-height:0}
 .left{overflow:auto} .right{display:flex;flex-direction:column;gap:8px}
 .preview{height:220px;border:1px solid var(--line);border-radius:10px;overflow:hidden;position:relative}
 .f{display:flex;justify-content:space-between;align-items:center;font-size:11.5px;color:var(--muted)}
 select,input{font:inherit;font-size:12px;padding:5px 7px;border-radius:7px;border:1px solid var(--line);background:var(--card);color:var(--fg);width:150px}
 .ends{display:flex;gap:6px} .ends button{flex:1} .ends button.on{border-color:var(--acc);color:var(--acc)}
 .qitem{border:1px solid var(--line);border-radius:9px;margin-bottom:8px;background:var(--card)}
 .qh{display:flex;justify-content:space-between;padding:9px 11px;font-size:12px}
 .qb{padding:0 11px 10px;font-size:11.5px;color:var(--muted)}
 .verdict-ok{color:var(--good)} .verdict-warn{color:var(--warn)} .verdict-error{color:var(--bad)}
 footer{border-top:1px solid var(--line);padding:10px 18px;display:flex;gap:10px;align-items:center;background:var(--card)}
 .gate{flex:1;font-size:11px;color:var(--muted)} .gate.bad{color:var(--bad)}
 #run{font-size:13px;padding:9px 20px;background:var(--acc);color:#00263a;border:none}
 #run:disabled{opacity:.4}
 .hid{display:none} .banner{margin:0 18px 8px;padding:8px 11px;border:1px solid var(--warn);border-radius:8px;font-size:11.5px;color:var(--warn)}
 .recent{display:flex;gap:6px;padding:8px 18px 0;overflow:auto}
</style></head><body>
<header><h1>BarrelCFD</h1>
  <div class="row"><button id="pick">Load STEP file</button><span id="fname" style="font-size:11px;color:var(--muted)"></span></div>
</header>
<div class="recent" id="recent"></div>
<div class="banner hid" id="banner"></div>
<div class="cols">
  <div class="left" id="queue"></div>
  <div class="right">
    <div class="preview" id="preview"></div>
    <label class="f"><span>Gas leaves at</span></label>
    <div class="ends"><button id="endFront" data-end="front">Front end</button><button id="endRear" data-end="rear">Rear end</button></div>
    <label class="f"><span>Type</span><select id="type"><option value="integral">Integral</option><option value="reflex">Reflex</option><option value="normal">Muzzle can</option></select></label>
    <label class="f"><span>Cartridge</span><select id="cart"><option value="">—</option><option value="9x19-sub">9×19 subsonic</option><option value="556-super">5.56 supersonic</option><option value="308-super">.308 supersonic</option></select></label>
    <label class="f"><span>Material</span><select id="mat"><option value="pacf">PA-CF</option><option value="ppacf">PPA-CF</option><option value="174">17-4</option></select></label>
    <label class="f"><span>Shots</span><input id="shots" type="number" value="10" min="1" max="60"></label>
    <label class="f"><span>Detail</span><select id="detail"><option value="draft">Draft</option><option value="standard" selected>Standard</option><option value="high">High</option></select></label>
    <button id="advToggle" style="margin-top:4px">Advanced</button>
    <div id="adv" class="hid">
      <label class="f"><span>Barrel mm</span><input id="barrelMm" type="number" min="20" step="1"></label>
      <label class="f"><span>Chamber mm</span><input id="chamberMm" type="number" min="5" step="1"></label>
      <label class="f"><span>Port row mm</span><input id="portRowMm" type="number" min="0" step="1"></label>
      <label class="f"><span>Wall mm</span><input id="wallMm" type="number" min="0.6" step="0.1"></label>
      <label class="f"><span>Insert</span><select id="insert"><option value="">none</option><option value="316">316L</option><option value="ti">Titanium</option></select></label>
      <label class="f"><span>Brake</span><select id="brake"><option value="">none</option><option value="174">17-4</option></select></label>
      <label class="f"><span>Orientation</span><select id="orient"><option value="flat">Flat</option><option value="upright">Upright</option><option value="angled">Angled</option></select></label>
      <label class="f"><span>Rate rpm</span><input id="rpm" type="number" min="10" step="10" value="60"></label>
    </div>
  </div>
</div>
<footer><span class="gate" id="gate"></span><button id="run" disabled>Run</button></footer>
<div id="modal" class="hid"></div>
<script type="importmap">
{ "imports": { "three": "../../node_modules/three/build/three.module.js", "three/addons/": "../../node_modules/three/examples/jsm/" } }
</script>
<script type="module" src="./review.js"></script>
</body></html>
'@

Write-Source 'src/ui/screens/review.ts' @'
import * as st from '../state.js';
import type { UiState } from '../state.js';
import { createPreview, type PreviewApi } from './preview.js';
import { estimateMinutes, isLong } from '../estimate.js';

const $ = (id: string) => document.getElementById(id)!;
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
  ends: end,
  burst: { shots: Number($('shots').value), roundsPerMinute: Number($('rpm').value), dwellCompression: 10, gasDecayTauS: 0.4, ambientC: 22 },
});

function gate(): void {
  const s = st.snapshot();
  const ready = !!st.geo() && !!$('cart').value && !!$('mat').value && s.canRun;
  $('run').disabled = !ready;
  $('gate').className = 'gate' + (s.banner ? ' bad' : '');
  $('gate').textContent = s.banner ?? (st.geo() ? `${estimateMinutes(snap() as any)} min` : 'load a file to begin');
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

for (const id of ['type', 'cart', 'mat', 'shots', 'detail', 'insert', 'brake', 'orient', 'rpm']) {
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
  st.load(m.baffles, cell, m.geometry);
  preview ??= createPreview($('preview'));
  void preview.load(m.stlUrl);
  render();
});

window.cfd.onBanner((msg) => {
  $('banner').textContent = msg ?? '';
  $('banner').classList.toggle('hid', !msg);
});

$('run').onclick = async () => {
  const s = snap();
  if (isLong(s as any) && !confirm(`About ${estimateMinutes(s as any)} minutes. Start?`)) return;
  $('run').disabled = true;
  const res = await window.cfd.requestRun(s);
  if (!res.ok) { $('gate').textContent = res.errors[0]?.message ?? 'cannot start'; $('run').disabled = false; }
};

window.cfd.listHistory().then((rows: any[]) => {
  for (const r of rows.slice(0, 5)) {
    const b = document.createElement('button');
    b.textContent = `${r.modelName ?? 'run'} — ${r.verdict.title}`;
    b.onclick = () => window.cfd.openHistory(r.caseId);
    $('recent').appendChild(b);
  }
});

render();
'@

# ---------------------------------------------------------------- run screen

Write-Source 'src/ui/screens/run.html' @'
<!doctype html>
<html><head><meta charset="utf-8"><title>Running</title>
<style>
 :root{color-scheme:dark;--bg:#1f1f1f;--card:#272727;--fg:#eee;--muted:#9aa0a8;--line:#3a3a3a;--acc:#4cc2ff;--bad:#ef4444}
 *{box-sizing:border-box} body{margin:0;background:var(--bg);color:var(--fg);font:14px Inter,system-ui,sans-serif;height:100vh;display:flex;flex-direction:column}
 header{padding:14px 18px 8px} h1{font-size:15px;margin:0} .sub{font-size:11px;color:var(--muted)}
 .bar{height:3px;background:var(--line)} .bar i{display:block;height:100%;width:0;background:var(--acc);transition:width .3s}
 .stats{display:flex;gap:18px;padding:10px 18px;font-size:11px;color:var(--muted)} .stats b{display:block;color:var(--fg);font-size:14px}
 main{flex:1;overflow:auto;padding:0 18px} .log{height:120px;overflow:auto;background:#111;color:#9aa0a8;font:11px ui-monospace,monospace;padding:8px 12px;white-space:pre-wrap}
 footer{border-top:1px solid var(--line);padding:10px 18px;display:flex;gap:10px;align-items:center}
 .gate{flex:1;font-size:11px;color:var(--muted)} .gate.bad{color:var(--bad)}
 .verdict{border:1px solid var(--line);border-radius:10px;padding:12px;margin-bottom:10px} .verdict.good{border-color:#22c55e} .verdict.warn{border-color:#f59e0b} .verdict.bad{border-color:var(--bad)}
 .clip{width:100%;border-radius:9px;margin-bottom:10px}
</style></head><body>
<header><h1 id="title">Running</h1><div class="sub" id="phase">starting</div></header>
<div class="bar"><i id="fill"></i></div>
<div class="stats"><div><span>shot</span><b id="shot">0 / 0</b></div><div><span>wall</span><b id="wall">—</b></div><div><span>peak</span><b id="peak">—</b></div></div>
<main id="out"></main>
<div class="log" id="log"></div>
<footer><span class="gate" id="gate"></span><button id="cancel">Cancel</button></footer>
<script type="module" src="./run.js"></script>
</body></html>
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
  renderResults($('out'), p);
}

window.cfd.onProgress((p: any) => {
  if (typeof p.percent === 'number') $('fill').style.width = `${p.percent}%`;
  if (p.phase) $('phase').textContent = p.phase;
  if (p.shot) $('shot').textContent = `${p.shot} / ${p.shots}`;
  if (p.wallC) $('wall').textContent = `${Math.round(p.wallC)} °C`;
  if (p.peakBar) $('peak').textContent = `${p.peakBar.toFixed(1)} bar`;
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
  if (done) return window.cfd.historyPayload();
  await window.cfd.cancel();
};

window.cfd.onDone((p) => render(p as DonePayload));

const payload = await window.cfd.historyPayload();
if (payload) render(payload as DonePayload);
else await window.cfd.begin();
'@

Write-Source 'src/ui/screens/results.ts' @'
export interface DonePayload {
  cancelled: boolean;
  caseId: string;
  canRerun: boolean;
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

  for (const r of p.areaReport) {
    const row = document.createElement('div');
    row.className = 'sub';
    row.textContent = `${r.zone}: ${(r.flowShare * 100).toFixed(1)}% flow vs ${(r.areaShare * 100).toFixed(1)}% area — ${LABEL[r.verdict] ?? r.verdict}`;
    root.appendChild(row);
  }

  if (p.dead.length) {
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

# ---------------------------------------------------------------- setup screen

Write-Source 'src/ui/screens/setup.html' @'
<!doctype html>
<html><head><meta charset="utf-8"><title>Setting up BarrelCFD</title>
<style>
 :root{color-scheme:dark;--bg:#1f1f1f;--card:#272727;--fg:#eee;--muted:#9aa0a8;--line:#3a3a3a;--acc:#4cc2ff;--bad:#ef4444;--good:#22c55e}
 *{box-sizing:border-box} body{margin:0;background:var(--bg);color:var(--fg);font:14px Inter,system-ui,sans-serif;display:grid;place-items:center;height:100vh}
 .box{width:520px;background:var(--card);border:1px solid var(--line);border-radius:14px;padding:22px}
 h1{font-size:16px;margin:0 0 6px} .sub{font-size:12px;color:var(--muted);margin-bottom:14px}
 li{font-size:12px;color:var(--muted);margin:5px 0;list-style:none} li.ok{color:var(--good)} li.bad{color:var(--bad)}
 .bar{height:4px;background:var(--line);border-radius:2px;overflow:hidden;margin:12px 0} .bar i{display:block;height:100%;width:0;background:var(--acc);transition:width .3s}
 button{font:inherit;font-size:12px;padding:8px 14px;border-radius:8px;border:1px solid var(--line);background:var(--bg);color:var(--fg);cursor:pointer}
 #go{background:var(--acc);color:#00263a;border:none}
 .hid{display:none} textarea{width:100%;height:90px;font:11px ui-monospace,monospace;background:#111;color:#9aa0a8;border:1px solid var(--line);border-radius:8px}
</style></head><body>
<div class="box">
  <h1 id="title">Setting up the simulation engine</h1>
  <div class="sub" id="sub">About 4 minutes. You can leave it running.</div>
  <ul id="steps">
    <li data-s="check">Checking Windows features</li>
    <li data-s="wsl">Installing the Linux layer</li>
    <li data-s="rootfs">Downloading Ubuntu</li>
    <li data-s="import">Creating the engine</li>
    <li data-s="provision">Installing OpenFOAM</li>
    <li data-s="verify">Test shot</li>
  </ul>
  <div class="bar"><i id="fill"></i></div>
  <div class="sub" id="msg"></div>
  <div id="fail" class="hid"><textarea id="details" readonly></textarea>
    <div style="display:flex;gap:8px;margin-top:8px">
      <button id="diag">Save diagnostics</button><button id="copy">Copy details</button>
      <button id="uninst">Remove everything</button></div></div>
  <div style="display:flex;gap:8px;margin-top:14px">
    <button id="go">Start</button><button id="retry" class="hid">Try again</button><button id="quit">Quit</button></div>
</div>
<script type="module" src="./setup.js"></script>
</body></html>
'@

Write-Source 'src/ui/screens/setup.ts' @'
const $ = (id: string) => document.getElementById(id)!;
const steps = [...document.querySelectorAll<HTMLElement>('#steps li')];

const mark = (stage: string, cls: string) => {
  const el = steps.find(s => s.dataset.s === stage);
  if (el) el.className = cls;
};

const percent = (p: number) => { $('fill').style.width = `${p}%`; };

window.setup.onProgress((p: any) => {
  mark(p.stage, 'ok');
  $('msg').textContent = p.message ?? '';
  if (typeof p.percent === 'number') percent(p.percent);
});

window.setup.onReboot(() => {
  $('title').textContent = 'Windows needs a restart';
  $('sub').textContent = 'Setup continues automatically after the restart.';
  $('go').textContent = 'Restart now';
  $('go').classList.remove('hid');
  $('go').dataset.mode = 'reboot';
  percent(30);
});

window.setup.onResume((stage: string, reboots: number) => {
  if (reboots > 2) {
    $('msg').textContent = 'Restarted more than twice — try again, and if it repeats run the installer as administrator.';
    $('retry').classList.remove('hid');
    return;
  }
  const at = steps.findIndex(s => s.dataset.s === stage);
  steps.forEach((s, i) => { if (i < at) s.className = 'ok'; });
  $('title').textContent = 'Picking up where setup stopped';
  $('go').classList.remove('hid');
});

window.setup.onError((message: string, stage: string) => {
  mark(stage, 'bad');
  $('msg').textContent = message;
  $('fail').classList.remove('hid');
  $('details').value = `${stage}: ${message}`;
  $('retry').classList.remove('hid');
  $('retry').dataset.stage = stage;
});

window.setup.onFailed((f: any) => {
  mark(f.stage, 'bad');
  $('title').textContent = 'Setup could not finish';
  $('msg').textContent = f.message;
  $('details').value = `${f.stage}\n${f.detail}\n\n${f.next}`;
  $('fail').classList.remove('hid');
  $('retry').classList.remove('hid');
});

$('go').onclick = () => {
  if ($('go').dataset.mode === 'reboot') return window.setup.reboot();
  $('go').classList.add('hid');
  void window.setup.start();
};
$('retry').onclick = () => { $('retry').classList.add('hid'); $('fail').classList.add('hid'); void window.setup.start(); };
$('quit').onclick = () => window.setup.finish();
$('diag').onclick = () => window.setup.diagnostics();
$('copy').onclick = () => window.setup.copyDetails($('details').value);
$('uninst').onclick = () => window.setup.uninstall();
'@

# ---------------------------------------------------------------- menu

Write-Source 'src/ui/menu.ts' @'
import { app, Menu, clipboard, shell, type BrowserWindow } from 'electron';
import { buildDiagnostics } from '../provision/diagnostics.js';
import { logPath } from '../provision/log.js';
import { BUILD } from '../buildinfo.js';

export function installMenu(win: BrowserWindow): void {
  const diag = async () => {
    win.webContents.send('help:busy', true);
    try {
      const zip = await buildDiagnostics();
      shell.showItemInFolder(zip);
      win.webContents.send('help:done', 'Diagnostics saved');
    } catch (e) {
      win.webContents.send('help:done', `Could not collect: ${(e as Error).message}`);
    } finally {
      win.webContents.send('help:busy', false);
    }
  };

  Menu.setApplicationMenu(Menu.buildFromTemplate([
    { label: 'File', submenu: [{ role: 'quit' }] },
    { label: 'Edit', submenu: [{ role: 'copy' }, { role: 'paste' }] },
    { label: 'View', submenu: [{ role: 'reload' }, { role: 'toggleDevTools' }, { type: 'separator' }, { role: 'resetZoom' }, { role: 'zoomIn' }, { role: 'zoomOut' }] },
    {
      label: 'Help',
      submenu: [
        { label: 'Save diagnostics…', click: diag },
        { label: 'Open logs folder', click: () => shell.showItemInFolder(logPath('provision')) },
        { label: 'Copy version info', click: () => clipboard.writeText(`BarrelCFD ${app.getVersion()} (${BUILD.commit.slice(0, 8)}, ${BUILD.date})`) },
        { type: 'separator' },
        { label: 'About BarrelCFD', click: () => win.webContents.send('help:about', { version: app.getVersion(), build: BUILD }) },
      ],
    },
  ]));
}
'@

# ---------------------------------------------------------------- main process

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

const wsl = { distro: 'BarrelCFD', user: 'cfd', caseRoot: '/home/cfd/cases',
  openfoamBashrc: '/usr/lib/openfoam/openfoam2406/etc/bashrc' };
let win: BrowserWindow;
let backend: Awaited<ReturnType<typeof createBackend>>['backend'];
let detail: 'draft' | 'standard' | 'high' = 'standard';
let lastHistory: string | null = null;

async function boot(): Promise<void> {
  const sel = await createBackend({ wsl, allowMock: !app.isPackaged });
  backend = sel.backend;
  win = new BrowserWindow({ width: 1180, height: 840,
    webPreferences: { preload: fileURLToPath(new URL('./preload.js', import.meta.url)), contextIsolation: true } });
  installMenu(win);

  const state = await readState();
  const installed = await isInstalled();
  if (!installed && (state || app.isPackaged)) {
    await win.loadFile(uiPath('setup.html'));
    if (state?.stage) win.webContents.send('setup:resume', state.stage, state.reboots);
    return;
  }
  await win.loadFile(uiPath('review.html'));
}

ipcMain.handle('model:pick', async () => {
  const r = await dialog.showOpenDialog(win, { properties: ['openFile'], filters: [{ name: 'STEP', extensions: ['step', 'stp'] }] });
  if (r.canceled || !r.filePaths[0]) return null;
  const file = r.filePaths[0];
  try {
    await backend.init(`parse_${Date.now()}`);
    await backend.writeFile('parse/parse.py', await readAsset('case/parse.py'));
    const model = await parseStep(backend, file);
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
  const errors = await preflight(s);
  if (errors.length) return { ok: false, errors };
  stash(s);
  session.save(s);
  await win.loadFile(uiPath('run.html'));
  void startRun(s, {
    backend, wsl, send: (ch, ...a) => win.webContents.send(ch, ...a),
    detail: s.detail, onCase: (id) => { lastHistory = id; },
  });
  return { ok: true, errors: [] };
});

ipcMain.handle('run:cancel', () => cancelRun());
ipcMain.handle('run:begin', () => ({ ok: true }));
ipcMain.handle('run:preflight', (_e, s: UiSnapshot) => preflight(s));

ipcMain.handle('history:payload', async () => (lastHistory ? hist.summary(lastHistory) : null));
ipcMain.handle('history:list', () => hist.list());
ipcMain.handle('history:open', async (_e, id: string) => {
  lastHistory = id;
  await win.loadFile(uiPath('run.html'));
});
ipcMain.handle('history:remove', (_e, id: string) => hist.remove(id));
ipcMain.handle('history:rerun', async (_e, id: string) => {
  const snap = (await hist.snapshotFor(id)) as UiSnapshot | null;
  if (!snap) return { ok: false };
  const prior = take();
  if (prior) void prior;
  session.save(snap);
  await win.loadFile(uiPath('review.html'));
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
    if (await isInstalled()) { await win.loadFile(uiPath('review.html')); return; }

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
    await win.loadFile(uiPath('review.html'));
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
'@

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nScreens, bridge and main process added." -ForegroundColor Green
}
finally { Pop-Location }
