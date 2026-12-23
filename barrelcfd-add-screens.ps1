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

Write-Source 'MANIFEST.sha256' ($Manifest -join "`n")
Write-Host "`nScreens, bridge and main process added." -ForegroundColor Green
}
finally { Pop-Location }
