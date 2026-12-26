#requires -Version 5.1
# BarrelCFD — selectable pathways, split with a settable ratio, visible messages.
[CmdletBinding()]
param([string]$Path = 'D:\dev\barrelcfd')

$ErrorActionPreference = 'Stop'
$Utf8 = [Text.UTF8Encoding]::new($false)

Push-Location $Path
try {

$rel = 'src/ui/state.ts'
$full = Join-Path $Path $rel
$text = [IO.File]::ReadAllText($full)
if ($text.Contains('export function cancelSplit')) {
    Write-Host '  state.ts already has cancelSplit' -ForegroundColor DarkGray
} else {
    $anchor = 'export function applySplit(): void {'
    if (-not $text.Contains($anchor)) { throw 'applySplit anchor missing in state.ts' }
    $text = $text.Replace($anchor, "export function cancelSplit(): void {`n  splitDraft = null;`n}`n`n" + $anchor)
    [IO.File]::WriteAllText($full, $text, $Utf8)
    Write-Host '  patched src/ui/state.ts' -ForegroundColor DarkGreen
}

[IO.File]::WriteAllText((Join-Path $Path 'src\ui\screens\review.ts'), @'
import * as st from '../state.js';
import type { UiState } from '../state.js';
import { createPreview, type PreviewApi } from './preview.js';
import { estimateMinutes, isLong } from '../../case/estimate.js';

const $ = (id: string) => document.getElementById(id)!;
if (!window.cfd) throw new Error('preload bridge missing: window.cfd is undefined - check that dist/ui/preload.cjs was built');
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
  const note = s.banner ?? s.message;
  $('gate').className = 'gate' + (note ? ' bad' : '');
  $('gate').textContent = note
    ?? (!st.geo() ? 'load a file to begin'
      : !wallOk ? 'wall under 1.2 mm \u2014 it will deflect'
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
        const chosen = s.selection.includes(`${row.id}:${p.id}`);
        const draft = !!s.splitDraft && s.splitDraft.baffleId === row.id && s.splitDraft.pathwayId === p.id;
        body.insertAdjacentHTML('beforeend',
          `<div data-a="sel" data-b="${row.id}" data-c="${p.id}" style="display:flex;gap:6px;align-items:center;padding:2px 0${chosen ? ';outline:1px solid var(--acc)' : ''}">
            <span style="flex:1">${p.label} \u2014 ${p.widthMm.toFixed(2)} mm <span class="verdict-${p.verdict.level}">${p.verdict.message}</span></span>
            <button data-a="split" data-b="${row.id}" data-c="${p.id}">Split</button>
          </div>`);
        if (draft) {
          body.insertAdjacentHTML('beforeend',
            `<div style="display:flex;gap:6px;align-items:center;margin:2px 0 6px">
              <input type="range" min="10" max="90" step="5" value="${s.splitDraft!.a}" data-a="ratio" style="width:120px">
              <span style="color:var(--muted)">${s.splitDraft!.a} / ${s.splitDraft!.b}</span>
              <button data-a="applySplit" data-b="${row.id}">Apply</button>
              <button data-a="cancelSplit" data-b="${row.id}">Cancel</button>
            </div>`);
        }
      }
      body.insertAdjacentHTML('beforeend', `<div class="row" style="margin-top:6px">
        <button data-a="merge" data-b="${row.id}">Merge picked</button></div>`);
      el.appendChild(body);
    }
    q.appendChild(el);
  }
  gate();
}

$('queue').addEventListener('click', (ev) => {
  const target = ev.target as HTMLElement;
  const b = target.closest('button') as HTMLButtonElement | null;
  if (b) {
    const id = b.dataset.b!;
    if (b.dataset.a === 'y') { st.accept(id); render(); }
    if (b.dataset.a === 'n') { st.reject(id); render(); }
    if (b.dataset.a === 'merge') { st.applyMerge(); render(); }
    if (b.dataset.a === 'split') { st.beginSplit(id, b.dataset.c!); render(); }
    if (b.dataset.a === 'applySplit') { st.applySplit(); render(); }
    if (b.dataset.a === 'cancelSplit') { st.cancelSplit(); render(); }
    return;
  }
  const prow = target.closest('[data-a="sel"]') as HTMLElement | null;
  if (prow) {
    st.select(prow.dataset.b!, prow.dataset.c!, ev.ctrlKey || ev.metaKey);
    render();
  }
});

$('queue').addEventListener('input', (ev) => {
  const r = ev.target as HTMLInputElement;
  if (r.dataset.a !== 'ratio') return;
  st.setSplit(Number(r.value));
  const label = r.parentElement?.querySelector('span');
  if (label) label.textContent = `${r.value} / ${100 - Number(r.value)}`;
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

function applyRestore(s: any): void {
  if (!s?.baffles) return;
  const set = (id: string, v: string) => { const el = document.getElementById(id); if (el) el.value = v; };
  $('fname').textContent = s.modelName ?? '';
  $('fname').dataset.path = s.modelPath ?? '';
  if (s.geometry) {
    set('barrelMm', String(Math.round(s.geometry.barrelLengthMm)));
    set('chamberMm', String(Math.round(s.geometry.chamberLengthMm)));
    set('portRowMm', String(Math.round(s.geometry.portRowMm)));
    set('wallMm', String(s.geometry.wallMm));
    if (s.geometry.twistIn) set('twistIn', String(s.geometry.twistIn));
  }
  set('type', s.type ?? 'integral');
  set('cart', s.cartridge ?? '');
  set('mat', s.material ?? 'pacf');
  set('detail', s.detail ?? 'standard');
  set('shots', String(s.shots ?? 10));
  set('insert', s.insert ?? '');
  set('brake', s.brake ?? '');
  set('orient', s.orientation ?? 'flat');
  set('rpm', String(s.burst?.roundsPerMinute ?? 60));
  end = s.ends?.outlet === 'breech' ? 'rear' : 'front';
  $('endFront').classList.toggle('on', end === 'front');
  $('endRear').classList.toggle('on', end === 'rear');
  st.load(s.baffles, 0.8, s.geometry ?? null);
  render();
}

window.cfd.onRestore(applyRestore);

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
    b.textContent = `${r.modelName ?? 'run'} \u2014 ${r.verdict.title}`;
    b.onclick = () => window.cfd.openHistory(r.caseId);
    $('recent').appendChild(b);
  }
});

const pending = await window.cfd.pendingRestore();
if (pending) applyRestore(pending); else render();
'@)
Write-Host '  wrote src/ui/screens/review.ts' -ForegroundColor DarkGreen

npm run build
if ($LASTEXITCODE -ne 0) { throw 'build failed — nothing committed' }

git add -A
git commit -m "feat: pathway selection, split with ratio, visible messages"
git push
Write-Host "`nApplied, built and pushed." -ForegroundColor Green
}
finally { Pop-Location }