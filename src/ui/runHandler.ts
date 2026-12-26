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