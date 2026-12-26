export interface DonePayload {
  cancelled: boolean;
  caseId: string;
  canRerun: boolean;
  shots?: number;
  verdict: { level: 'good' | 'warn' | 'bad'; title: string; detail: string };
  areaReport: { zone: string; label?: string; areaShare: number; flowShare: number; ratio: number; verdict: string }[];
  dead: string[];
  wallPeakC: number;
  frontPeakMps?: number;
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
    row.textContent = `${r.label ?? r.zone}: ${(r.flowShare * 100).toFixed(1)}% flow vs ${(r.areaShare * 100).toFixed(1)}% area — ${LABEL[r.verdict] ?? r.verdict}`;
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