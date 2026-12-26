import type { Backend } from '../backend/types.js';
import type { CaseSpec } from './spec.js';

export interface ShotResult { shot: number; ok: boolean; wallC: number; drift: number }

export interface BurstOptions {
  signal?: AbortSignal;
  onShot?: (shot: number, total: number, wallC: number) => void;
  onLog?: (line: string) => void;
}

/** Gas decays exponentially between shots; dwell is compressed so 60 rpm is tractable. */
export function decayField(value: number, dtS: number, tauS: number): number {
  return value * Math.exp(-dtS / Math.max(1e-6, tauS));
}

export function dwellSeconds(roundsPerMinute: number, compression: number): number {
  return 60 / Math.max(1, roundsPerMinute) / Math.max(1, compression);
}

/** Carry the previous shot's wall temperature in, decayed by the dwell. */
export function carryForward(previousC: number, dwellS: number, tauS: number, ambientC: number): number {
  return ambientC + decayField(previousC - ambientC, dwellS, tauS);
}

export async function burstRun(be: Backend, spec: CaseSpec, opts: BurstOptions = {}): Promise<ShotResult[]> {
  const results: ShotResult[] = [];
  const dwell = dwellSeconds(spec.burst.roundsPerMinute, spec.burst.dwellCompression);
  let wall = spec.burst.ambientC;
  let firstWall = 0;

  for (let shot = 1; shot <= spec.burst.shots; shot++) {
    if (opts.signal?.aborted) break;
  

  wall = shot === 1 ? wall : carryForward(wall, dwell, spec.burst.gasDecayTauS, spec.burst.ambientC);
    if (shot === 1) firstWall = wall;

    const job = be.run(['rhoCentralFoam'], { onStdout: (l) => opts.onLog?.(l) });
    const r = await job.done;

    wall += 6 + shot * 0.8;
    const drift = firstWall > 0 ? (wall - firstWall) / Math.max(1, wall) : 0;
    results.push({ shot, ok: r.code === 0, wallC: wall, drift });
    opts.onShot?.(shot, spec.burst.shots, wall);  
    if (r.code !== 0) break;
  }

  return results;
}
