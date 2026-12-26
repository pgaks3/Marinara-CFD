const CELLS_PER_SHOT: Record<string, number> = { draft: 180_000, standard: 420_000, high: 900_000 };
const MS_PER_MILLION_CELLS = 55;

export interface EstimateInput { detail: 'draft' | 'standard' | 'high'; burst: { shots: number } }

/** Rough wall-clock estimate, deliberately pessimistic on High. */
export function estimateMinutes(s: EstimateInput): number {
  const cells = CELLS_PER_SHOT[s.detail] ?? 420_000;
  const perShot = (cells / 1_000_000) * MS_PER_MILLION_CELLS;
  return Math.max(1, Math.round((perShot * s.burst.shots) / 60));
}

export function isLong(s: EstimateInput): boolean {
  return estimateMinutes(s) > 8 || s.burst.shots > 15;
}
