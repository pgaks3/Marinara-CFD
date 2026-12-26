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
  if (m.stlUrl) void preview.load(m.stlUrl).catch((e: unknown) => {
    $('banner').textContent = `preview failed: ${(e as Error).message}`;
    $('banner').classList.remove('hid');
  });
  window.cfd.onRestore((snap) => {
  const s = snap as any;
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

window.cfd.listHistory().then((rows: any[]) => {
  for (const r of rows.slice(0, 5)) {
    const b = document.createElement('button');
    b.textContent = `${r.modelName ?? 'run'} — ${r.verdict.title}`;
    b.onclick = () => window.cfd.openHistory(r.caseId);
    $('recent').appendChild(b);
  }
});

render();