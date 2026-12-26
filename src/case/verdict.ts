export type VerdictLevel = 'good' | 'warn' | 'bad';

export interface Verdict { level: VerdictLevel; title: string; detail: string; }

/** Print-orientation derate on HDT, by how the part sits on the bed. */
export const ORIENTATION_DERATE: Record<string, number> = { flat: 1, upright: 0.9, angled: 0.72, unsupported: 0.55 };

export function effectiveHdt(hdtC: number, orientation: string): number {
  return hdtC * (ORIENTATION_DERATE[orientation] ?? 1);
}

export interface VerdictInput {
  results: { ok: boolean; wallC: number; drift: number; valveRatio?: number }[];
  spec: { materials: { base: string }; orientation: string; load: { kind: 'sub' | 'super' } };
  hdtC: number;
  plannedShots: number;
  worstAreaRatio?: { zone: string; ratio: number };
}

/**
 * Order matters: a failed shot outranks everything, then softening, then margin,
 * then drift, then valve behaviour. First match wins.
 */
export function verdictFor(v: VerdictInput): Verdict {
  const failed = v.results.findIndex(r => !r.ok);
  if (failed >= 0) {
    return { level: 'bad', title: `Shot ${failed + 1} did not converge`, detail: 'The solver stopped early. Drop to Draft detail or shorten the shot.' };
  }

  const hdt = effectiveHdt(v.hdtC, v.spec.orientation);
  const peak = Math.max(...v.results.map(r => r.wallC));

  if (peak >= hdt) {
    return { level: 'bad', title: 'Wall exceeds its softening point', detail: `Peak ${peak.toFixed(0)} °C against a derated limit of ${hdt.toFixed(0)} °C. Fewer shots, slower cadence or a metal insert.` };
  }
  if (peak >= hdt * 0.85) {
    return { level: 'warn', title: 'Close to the softening point', detail: `Peak ${peak.toFixed(0)} °C against ${hdt.toFixed(0)} °C. Fine for one string, not for a long one.` };
  }
  if (v.results.length < v.plannedShots) {
    return { level: 'warn', title: 'Run stopped before the planned shots', detail: `${v.results.length} of ${v.plannedShots} completed.` };
  }

  const drift = Math.max(...v.results.map(r => r.drift));
  if (drift > 0.15) {
    return { level: 'warn', title: 'Wall climbs as the string goes on', detail: `Wall climbed ${(drift * 100).toFixed(0)}% across the string — hot gas is taking a different route.` };
  }

  if (v.worstAreaRatio && (v.worstAreaRatio.ratio > 1.6 || v.worstAreaRatio.ratio < 0.62)) {
    return { level: 'warn', title: `${v.worstAreaRatio.zone} flows unlike its area`, detail: `Measured ${v.worstAreaRatio.ratio.toFixed(2)}× the area share. Check for a short-circuit.` };
  }

  return { level: 'good', title: 'Looks healthy', detail: `Peak wall ${peak.toFixed(0)} °C against a ${hdt.toFixed(0)} °C limit, no flow drift.` };
}