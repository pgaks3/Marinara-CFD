import type { Backend } from '../backend/types.js';
import { specFromState, type UiSnapshot } from './specFromState.js';
import { validateSpec } from '../case/validate.js';
import { verdictFor } from '../case/verdict.js';
import { isVerified } from '../case/verify.js';
import { sanitise } from '../case/pathways.js';
import { buildAreaReport, deadZones } from '../case/areareport.js';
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

/** Cheap checks only â€” nothing is written and no solver starts. */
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

/** Zone names match what the writer emits, so measured flow lands on the right area. */
function zoneAreas(spec: { baffles: { baffleId: string; pathways: { id: string; areaMm2: number; treatment: string }[] }[] }): Record<string, number> {
  const out: Record<string, number> = {};
  for (const b of spec.baffles) {
    for (const p of b.pathways) {
      if (p.treatment !== 'resolve') continue;
      const zone = sanitise(b.baffleId + '_' + p.id);
      out[zone] = (out[zone] ?? 0) + p.areaMm2;
    }
  }
  return out;
}

export async function startRun(s: UiSnapshot, deps: RunDeps): Promise<void> {
  const spec = specFromState(s);
  active = new AbortController();
  deps.onCase?.(spec.id);

  try {
    deps.send('run:progress', { phase: 'writing case', percent: 2 });
    const { writeCase } = await import('../case/writer.js');
    await writeCase(deps.backend, spec);

    const areas = zoneAreas(spec);
    if (deps.backend.kind === 'mock') {
      (deps.backend as unknown as { zones: string[] }).zones = Object.keys(areas);
    }

    const { burstRun } = await import('../case/burst.js');
    const { results, flows } = await burstRun(deps.backend, spec, {
      signal: active.signal,
      onShot: (shot: number, total: number, wallC: number) =>
        deps.send('run:progress', { phase: 'solving', shot, shots: total, wallC, peakBar: 0, percent: 5 + (shot / total) * 85 }),
      onLog: (line: string) => deps.send('run:log', line),
    });

    const areaReport = buildAreaReport(areas, flows);
    const dead = deadZones(flows);
    const worst = areaReport[0];
    const worstAreaRatio = worst && worst.verdict !== 'tracks'
      ? { zone: worst.zone, ratio: worst.ratio }
      : undefined;

    const verdict = verdictFor({ results, spec, plannedShots: spec.burst.shots, hdtC: 180, worstAreaRatio });
    const done = {
      cancelled: false, verdict, caseId: spec.id, canRerun: true,
      shots: spec.burst.shots,
      areaReport, dead,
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