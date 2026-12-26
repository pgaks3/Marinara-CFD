import { renderResults, type DonePayload } from './results.js';

const $ = (id: string) => document.getElementById(id)!;
let done = false;

function render(p: DonePayload): void {
  done = true;
  document.title = 'BarrelCFD results';
  $('title').textContent = p.cancelled ? 'Stopped early' : 'Results';
  $('phase').textContent = p.cancelled ? 'stopped early' : 'finished';
  $('cancel').textContent = 'Back';
  if (p.shots) $('shot').textContent = `${p.shots} / ${p.shots}`;
  if (p.wallPeakC) $('wall').textContent = `${Math.round(p.wallPeakC)} \u00B0C`;
  if (p.frontPeakMps) $('front').textContent = `${Math.round(p.frontPeakMps)} m/s`;
  renderResults($('out'), p);
}

window.cfd.onProgress((p: any) => {
  if (typeof p.percent === 'number') $('fill').style.width = `${p.percent}%`;
  if (p.phase) $('phase').textContent = p.phase;
  if (p.shot) $('shot').textContent = `${p.shot} / ${p.shots}`;
  if (p.wallC) $('wall').textContent = `${Math.round(p.wallC)} \u00B0C`;
  if (p.frontMps) $('front').textContent = `${Math.round(p.frontMps)} m/s`;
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
  if (done) return window.cfd.rerun((await window.cfd.historyPayload())?.caseId ?? '');
  await window.cfd.cancel();
};

window.cfd.onDone((p) => render(p as DonePayload));

const payload = await window.cfd.historyPayload();
if (payload) render(payload as DonePayload);
else await window.cfd.begin();