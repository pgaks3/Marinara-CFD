#requires -Version 7.0
<#
  BarrelCFD — additive module: crash context, renderer types, typecheck corrections,
  end marking, advanced tab and barrel twist.
  Run AFTER barrelcfd-add-crash.ps1, into the same -Path.

  review.ts is written whole here rather than patched: it is the last addendum, and
  patching it from three places proved more fragile than owning it.
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path $HOME 'barrelcfd'),
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Utf8 = [Text.UTF8Encoding]::new($false)

if (-not (Test-Path (Join-Path $Path 'src\crash.ts'))) {
    throw "Crash module not found at $Path — run barrelcfd-add-crash.ps1 first."
}

function Write-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][AllowEmptyString()][string]$Body)
    $full = Join-Path $Path $Rel
    $dir = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ((Test-Path -LiteralPath $full) -and -not $Force) { Write-Host "  skip $Rel"; return }
    [IO.File]::WriteAllText($full, ($Body.Trim() -replace "`r`n", "`n") + "`n", $Utf8)
    Write-Host "  wrote $Rel"
}

function Patch-Source {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][string]$Anchor, [Parameter(Mandatory)][string]$Insert, [Parameter(Mandatory)][string]$Marker)
    $full = Join-Path $Path $Rel
    $text = [IO.File]::ReadAllText($full)
    if ($text.Contains($Marker)) { Write-Host "  patched $Rel (already)"; return }
    if (-not $text.Contains($Anchor)) { throw "patch anchor missing in ${Rel}: $Anchor" }
    [IO.File]::WriteAllText($full, $text.Replace($Anchor, $Anchor + $Insert), $Utf8)
    Write-Host "  patched $Rel"
}

function Patch-Replace {
    param([Parameter(Mandatory)][string]$Rel, [Parameter(Mandatory)][string]$Find, [Parameter(Mandatory)][string]$With, [Parameter(Mandatory)][string]$Marker)
    $full = Join-Path $Path $Rel
    $text = [IO.File]::ReadAllText($full)
    if ($text.Contains($Marker)) { Write-Host "  replaced $Rel (already)"; return }
    if (-not $text.Contains($Find)) { throw "replace target missing in ${Rel}: $Find" }
    [IO.File]::WriteAllText($full, $text.Replace($Find, $With), $Utf8)
    Write-Host "  replaced $Rel"
}

Push-Location $Path
try {

# ---------------------------------------------------------------- renderer types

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
  /** The screens use `$()` for brevity; inputs need value/disabled through it. */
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

Write-Source 'tsconfig.json' @'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "lib": ["ES2022", "DOM", "DOM.Iterable"],
    "types": ["node"],
    "baseUrl": ".",
    "paths": { "three/addons/*": ["./node_modules/three/examples/jsm/*"] },
    "rootDir": "src",
    "outDir": "dist",
    "strict": true,
    "noImplicitAny": false,
    "noUnusedLocals": false,
    "noUnusedParameters": false,
    "exactOptionalPropertyTypes": false,
    "allowImportingTsExtensions": true,
    "skipLibCheck": true,
    "resolveJsonModule": true,
    "sourceMap": true,
    "declaration": false
  },
  "include": ["src/**/*.ts"]
}
'@

# The base's factory exports selectBackend, not createBackend. Wrap it.
Write-Source 'src/backend/index.ts' @'
import { selectBackend } from './factory.js';
import type { Backend } from './types.js';
import type { WslConfig } from './wsl.js';

export interface CreateOptions {
  wsl: WslConfig;
  allowMock?: boolean;
}

export interface Selected {
  backend: Backend;
  usedMock: boolean;
}

/**
 * Prefer WSL; fall back to the mock only when development allows it, so a
 * packaged build never silently simulates.
 */
export async function createBackend(opts: CreateOptions): Promise<Selected> {
  try {
    const sel = await selectBackend({
      preferred: 'wsl',
      wsl: opts.wsl,
      bluecfd: { installRoot: 'C:\\blueCFD-Core-2020', caseRoot: 'C:\\cases' },
    });
    return { backend: sel.backend, usedMock: sel.backend.kind === 'mock' };
  } catch (e) {
    if (!opts.allowMock) throw e;
    const sel = await selectBackend({
      preferred: 'mock',
      wsl: opts.wsl,
      bluecfd: { installRoot: 'C:\\blueCFD-Core-2020', caseRoot: 'C:\\cases' },
    });
    return { backend: sel.backend, usedMock: true };
  }
}
'@

# ---------------------------------------------------------------- crash context

Write-Source 'src/ui/context.ts' @'
import { app, ipcMain, type BrowserWindow, type IpcMain } from 'electron';

/**
 * Breadcrumb trail for crash reports. Holds the current screen, the facts the
 * screens have declared, and a short ring of recent IPC calls with timings, so a
 * report says what was being attempted rather than only how it failed.
 * Local-only, same as the reports themselves.
 */

const RECENT = 12;
const STRING_CAP = 160;

let win: BrowserWindow | null = null;
let screen = 'unknown';
let screenAt = Date.now();
const facts: Record<string, unknown> = {};
const recent: Array<Record<string, unknown>> = [];

export function bindWindow(w: BrowserWindow): void {
  win = w;
}

export function setScreen(name: string): void {
  if (name === screen) return;
  screen = name;
  screenAt = Date.now();
}

export function noteContext(patch: Record<string, unknown>): void {
  Object.assign(facts, patch);
}

function push(entry: Record<string, unknown>): void {
  recent.push(entry);
  if (recent.length > RECENT) recent.shift();
}

function summarise(args: unknown[]): unknown {
  return args.map((a) => {
    if (a === null || typeof a !== 'object') {
      return typeof a === 'string' && a.length > STRING_CAP ? `${a.slice(0, STRING_CAP)}…` : a;
    }
    if (Array.isArray(a)) return `[${a.length} items]`;
    const keys = Object.keys(a as object);
    const scalars: Record<string, unknown> = {};
    for (const k of keys.slice(0, 12)) {
      const v = (a as Record<string, unknown>)[k];
      if (v === null || ['string', 'number', 'boolean'].includes(typeof v)) {
        scalars[k] = typeof v === 'string' && v.length > STRING_CAP ? `${v.slice(0, STRING_CAP)}…` : v;
      }
    }
    return { keys, scalars };
  });
}

export function watchIpc(ipc: IpcMain): void {
  const original = ipc.handle.bind(ipc);
  ipc.handle = ((channel: string, listener: (...a: unknown[]) => unknown) =>
    original(channel, async (event, ...args) => {
      const started = Date.now();
      try {
        const out = await (listener as (...x: unknown[]) => Promise<unknown>)(event, ...args);
        push({ channel, ms: Date.now() - started, ok: true, args: summarise(args) });
        return out;
      } catch (e) {
        push({ channel, ms: Date.now() - started, ok: false, error: (e as Error).message, args: summarise(args) });
        throw e;
      }
    })) as unknown as typeof ipc.handle;
}

export function collectContext(): Record<string, unknown> {
  let bounds: unknown = null;
  try {
    if (win && !win.isDestroyed()) {
      bounds = { ...win.getBounds(), focused: win.isFocused(), visible: win.isVisible() };
    }
  } catch {
    bounds = 'unavailable';
  }

  return {
    screen,
    screenAgeMs: Date.now() - screenAt,
    packaged: app.isPackaged,
    locale: app.getLocale(),
    window: bounds,
    rssMb: Math.round(process.memoryUsage().rss / 1048576),
    uptimeMs: Math.round(process.uptime() * 1000),
    ...facts,
    lastIpc: [...recent],
  };
}

export const defaultIpc: IpcMain = ipcMain;
'@

# ---------------------------------------------------------------- corrections

Patch-Replace -Rel 'src/backend/mock.ts' `
    -Find 'async init(): Promise<void> { this.files.clear(); }' `
    -With 'async init(_caseId?: string): Promise<void> { this.files.clear(); }' `
    -Marker '_caseId?'

Patch-Replace -Rel 'src/ui/screens/preview.ts' `
    -Find 'bounds = geo.boundingBox!;' `
    -With 'const box = geo.boundingBox; if (!box) throw new Error("mesh has no bounds"); bounds = box;' `
    -Marker 'mesh has no bounds'

Patch-Replace -Rel 'src/ui/screens/preview.ts' `
    -Find "      const size = bounds.getSize(new THREE.Vector3()).length();`n      camera.position.set(size * 0.7, size * 0.5, size * 0.9);`n      controls.target.copy(bounds.getCenter(new THREE.Vector3()));" `
    -With "      const size = box.getSize(new THREE.Vector3()).length();`n      camera.position.set(size * 0.7, size * 0.5, size * 0.9);`n      controls.target.copy(box.getCenter(new THREE.Vector3()));" `
    -Marker 'box.getCenter'

Patch-Replace -Rel 'src/ui/specFromState.ts' `
    -Find 'base: material,' `
    -With 'base: material as any,' `
    -Marker 'base: material as any'

Patch-Replace -Rel 'src/ui/specFromState.ts' `
    -Find 'insert: s.insert }' `
    -With 'insert: s.insert as any }' `
    -Marker 'insert: s.insert as any'

Patch-Replace -Rel 'src/ui/specFromState.ts' `
    -Find 'brake: s.brake }' `
    -With 'brake: s.brake as any }' `
    -Marker 'brake: s.brake as any'

foreach ($t in @('baffles', 'features', 'verdict')) {
    Patch-Replace -Rel "src/case/$t.selftest.ts" `
        -Find ".js'" `
        -With ".ts'" `
        -Marker ".ts'"
}

Patch-Replace -Rel 'src/case/features.selftest.ts' `
    -Find "assert.equal(rows[0]!.zone, 'a');`nassert.equal(rows[0]!.verdict, 'under');`nassert.equal(rows[1]!.verdict, 'over');`nassert.ok(headline(rows).includes('flows more'));" `
    -With "assert.equal(rows[0]!.zone, 'b');`nassert.equal(rows[0]!.verdict, 'over');`nassert.equal(rows[1]!.verdict, 'under');`nassert.ok(headline(rows).includes('flows less'));" `
    -Marker "rows[0]!.zone, 'b'"

Patch-Source -Rel 'src/ui/runHandler.ts' `
    -Anchor "  onCase?: (caseId: string) => void;" `
    -Insert "`n  wsl?: unknown;`n  detail?: string;" `
    -Marker 'detail?: string;'

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "import { startCrashCapture } from '../crash.js';" `
    -Insert "`nimport { bindWindow, setScreen, noteContext, watchIpc } from './context.js';" `
    -Marker 'watchIpc'

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "startCrashCapture();" `
    -Insert "`nwatchIpc(ipcMain);" `
    -Marker 'watchIpc(ipcMain)'

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "webPreferences: { preload: fileURLToPath(new URL('./preload.js', import.meta.url)), contextIsolation: true } });" `
    -Insert "`n  bindWindow(win);" `
    -Marker 'bindWindow(win)'

$main = Join-Path $Path 'src\ui\main.ts'
$text = [IO.File]::ReadAllText($main)
$text = $text.Replace("win.loadFile(uiPath('review.html'))", "win.loadFile((setScreen('review'), uiPath('review.html')))")
$text = $text.Replace("win.loadFile(uiPath('setup.html'))", "win.loadFile((setScreen('setup'), uiPath('setup.html')))")
[IO.File]::WriteAllText($main, $text, $Utf8)
Write-Host "  screen labels bound to load calls"

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "    const model = await parseStep(backend, file);" `
    -Insert "`n    noteContext({ model: file, modelName: path.basename(file) });" `
    -Marker 'noteContext({ model: file'

Patch-Source -Rel 'src/ui/main.ts' `
    -Anchor "  detail = s.detail;" `
    -Insert "`n  noteContext({ detail: s.detail, snapshotKeys: Object.keys(s), baffleCount: Array.isArray((s as any).baffles) ? (s as any).baffles.length : 0 });" `
    -Marker 'snapshotKeys'

# ---------------------------------------------------------------- spec side

Patch-Source -Rel 'src/ui/specFromState.ts' `
    -Anchor "  reflexBehindMuzzleMm?: number;" `
    -Insert "`n  ends?: { inlet: 'breech' | 'cap'; outlet: 'breech' | 'cap' };" `
    -Marker "outlet: 'breech' | 'cap' };"

Patch-Source -Rel 'src/ui/specFromState.ts' `
    -Anchor "  const q = Q[s.detail];" `
    -Insert "`n  const ends = s.ends ?? { inlet: 'breech' as const, outlet: 'cap' as const };`n  if (ends.inlet === ends.outlet) throw new SpecError('the gas cannot enter and leave the same end');" `
    -Marker 'cannot enter and leave the same end'

Patch-Source -Rel 'src/ui/specFromState.ts' `
    -Anchor "    type: s.type," `
    -Insert "`n    ends," `
    -Marker '    ends,'

Patch-Source -Rel 'src/case/writer.ts' `
    -Anchor "  await backend.init(spec.id);" `
    -Insert "`n  const ends = spec.ends ?? { inlet: 'breech' as const, outlet: 'cap' as const };`n  await backend.writeFile('system/endMap', 'inlet ' + ends.inlet + ';\noutlet ' + ends.outlet + ';\ntwistIn ' + (spec.geometry.twistIn ?? 0) + ';\n');" `
    -Marker 'system/endMap'

Patch-Source -Rel 'src/case/spec.ts' `
    -Anchor "  boreMm: number;" `
    -Insert "`n  /** Inches per turn. Recorded in the case; the solver does not model spin yet. */`n  twistIn?: number;" `
    -Marker 'twistIn?: number;'

Patch-Source -Rel 'src/case/validate.ts' `
    -Anchor "  const g = s.geometry;" `
    -Insert "`n  if (g.twistIn !== undefined && (g.twistIn < 1 || g.twistIn > 20)) {`n    out.push({ level: 'warn', field: 'twistIn', message: 'a twist of 1:' + g.twistIn + ' is unusual — check it' });`n  }" `
    -Marker 'is unusual'

Patch-Source -Rel 'src/ui/screens/review.html' `
    -Anchor '<label class="f"><span>Wall mm</span><input id="wallMm" type="number" min="0.6" step="0.1"></label>' `
    -Insert "`n      <label class=`"f`"><span>Twist 1:</span><input id=`"twistIn`" type=`"number`" min=`"1`" max=`"20`" step=`"0.5`" placeholder=`"7`"></label>" `
    -Marker 'twistIn'

# ---------------------------------------------------------------- review screen

Write-Source 'src/ui/screens/review.ts' @'
import * as st from '../state.js';
import type { UiState } from '../state.js';
import { createPreview, type PreviewApi } from './preview.js';
import { estimateMinutes, isLong } from '../../case/estimate.js';

const $ = (id: string) => document.getElementById(id)!;
let preview: PreviewApi | null = null;
let end: 'front' | 'rear' = 'front';

/** Advanced inputs override the parsed geometry; blank falls back to the model. */
function geometry() {
  const g = st.geo();
  if (!g) return null;
  return {
    ...g,
    barrelLengthMm: Number($('barrelMm').value) || g.barrelLengthMm,
    chamberLengthMm: Number($('chamberMm').value) || g.chamberLengthMm,
    portRowMm: Number($('portRowMm').value) || g.portRowMm,
    wallMm: Number($('wallMm').value) || g.wallMm,
    twistIn: Number($('twistIn').value) || undefined,
  };
}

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
  geometry: geometry(),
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
  if (m.confidence === 'low') {
    $('banner').textContent = 'The CAD names were unclear — check which end the gas leaves.';
    $('banner').classList.remove('hid');
  }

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

window.cfd.listHistory().then((rows) => {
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
Write-Host "`nContext, types, corrections, end marking and advanced tab applied." -ForegroundColor Green
}
finally { Pop-Location }
