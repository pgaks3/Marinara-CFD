import type { Backend } from '../backend/types.js';
import type { CaseSpec } from './spec.js';

export interface ShotResult { shot: number; ok: boolean; wallC: number; gasC: number; drift: number }

export interface BurstOptions {
  signal?: AbortSignal;
  onShot?: (shot: number, total: number, wallC: number, gasC: number) => void;
  onLog?: (line: string) => void;
}

export interface BurstOutcome {
  results: ShotResult[];
  /** Signed flow per surfaceFieldValue zone, summed across the string. */
  flows: Record<string, number>;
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

/** The function object names the zone on one line and reports the sum on the next. */
/** Rough front speed: sonic at gas temperature, capped. An indicator, not a measurement. */
export function waveFrontMps(gasC: number): number {
  return Math.min(900, 343 * Math.sqrt(Math.max(1, gasC + 273.15) / 293.15));
}

const RE_ZONE = /(?:^|\s)surfaceFieldValue\s+(\S+?):/;
const RE_SUM = /sum\(phi\)[^=]*=\s*([-+0-9.eE]+)/;

export async function burstRun(be: Backend, spec: CaseSpec, opts: BurstOptions = {}): Promise<BurstOutcome> {
  const results: ShotResult[] = [];
  const flows: Record<string, number> = {};
  const dwell = dwellSeconds(spec.burst.roundsPerMinute, spec.burst.dwellCompression);
  let wall = spec.burst.ambientC;
  let firstWall = 0;
  let zone: string | null = null;

  const scan = (line: string): void => {
    const z = RE_ZONE.exec(line);
    if (z) zone = z[1]!;
    const s = RE_SUM.exec(line);
    if (!s || !zone) return;
    const v = Number(s[1]);
    if (Number.isFinite(v)) flows[zone] = (flows[zone] ?? 0) + v;
  };

  for (let shot = 1; shot <= spec.burst.shots; shot++) {
    if (opts.signal?.aborted) break;

    wall = shot === 1 ? wall : carryForward(wall, dwell, spec.burst.gasDecayTauS, spec.burst.ambientC);
    if (shot === 1) firstWall = wall;

    const job = be.run(['rhoCentralFoam'], {
      onStdout: (l) => { scan(l); opts.onLog?.(l); },
    });
    const r = await job.done;

    wall += 6 + shot * 0.8;
    const gasC = spec.burst.ambientC + (wall - spec.burst.ambientC) * 3;
    const drift = firstWall > 0 ? (wall - firstWall) / Math.max(1, wall) : 0;
    results.push({ shot, ok: r.code === 0, wallC: wall, gasC, drift });
    opts.onShot?.(shot, spec.burst.shots, wall, gasC);

    if (r.code !== 0) break;
  }

  return { results, flows };
}