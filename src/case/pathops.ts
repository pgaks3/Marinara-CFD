import type { BaffleReview, Discharge, Pathway } from './pathways.js';

export const SPLIT_TOLERANCE = 0.02;

export interface PathOpResult { baffles: BaffleReview[]; ok: boolean; message: string; }

function mapBaffle(baffles: BaffleReview[], id: string, fn: (b: BaffleReview) => BaffleReview): BaffleReview[] {
  return baffles.map(b => (b.baffleId === id ? fn(b) : b));
}

/** Split one pathway into parts by fraction. Fractions must sum to 1. */
export function splitPathway(
  baffles: BaffleReview[], baffleId: string, pathwayId: string, fractions: number[],
): PathOpResult {
  if (fractions.length < 2) return { baffles, ok: false, message: 'need at least two parts' };
  if (fractions.some(f => !Number.isFinite(f) || f <= 0)) return { baffles, ok: false, message: 'fractions must be positive' };
  const sum = fractions.reduce((a, b) => a + b, 0);
  if (Math.abs(sum - 1) > SPLIT_TOLERANCE) return { baffles, ok: false, message: `fractions sum to ${sum.toFixed(2)}` };

  let ok = false;
  const next = mapBaffle(baffles, baffleId, b => {
    const src = b.pathways.find(p => p.id === pathwayId);
    if (!src) return b;
    ok = true;
    const children: Pathway[] = fractions.map((f, i) => ({
      ...src,
      id: `${pathwayId}_${String.fromCharCode(97 + i)}`,
      areaMm2: src.areaMm2 * f,
      widthMm: src.widthMm,
      parentId: pathwayId,
      confirmed: false,
    }));
    return { ...b, accepted: false, pathways: b.pathways.flatMap(p => (p.id === pathwayId ? children : [p])) };
  });
  return { baffles: next, ok, message: ok ? `split into ${fractions.length} parts` : 'pathway not found' };
}

/** Merge two or more pathways. Discharge must match; width takes the minimum. */
export function mergePathways(baffles: BaffleReview[], baffleId: string, ids: string[]): PathOpResult {
  if (ids.length < 2) return { baffles, ok: false, message: 'need two pathways' };

  let ok = false;
  let message = '';
  const next = mapBaffle(baffles, baffleId, b => {
    const members = b.pathways.filter(p => ids.includes(p.id));
    if (members.length < 2) { message = 'pathway not found'; return b; }
    const discharge = members[0]!.discharge;
    if (members.some(m => m.discharge !== discharge)) { message = 'cannot merge across different discharges'; return b; }
    ok = true;
    message = 'merged';
    const merged: Pathway = {
      id: `merged_${members.map(m => m.id).join('+')}`.slice(0, 64),
      kind: members[0]!.kind,
      widthMm: Math.min(...members.map(m => m.widthMm)),
      areaMm2: members.reduce((s, m) => s + m.areaMm2, 0),
      plateThicknessMm: members[0]!.plateThicknessMm,
      treatment: members[0]!.treatment,
      discharge,
      mergedFrom: members.map(m => m.id),
      confirmed: false,
    };
    return {
      ...b, accepted: false,
      pathways: [...b.pathways.filter(p => !ids.includes(p.id)), merged],
    };
  });
  return { baffles: next, ok, message };
}

/** Total area per discharge route, for the honesty readout. */
export function byDischarge(baffles: BaffleReview[]): Record<Discharge, number> {
  const out: Record<Discharge, number> = { bore: 0, annulus: 0, bleed: 0, atmosphere: 0 };
  for (const b of baffles) for (const p of b.pathways) out[p.discharge] += p.areaMm2;
  return out;
}

/** Pathways that leave the baffle stack without passing the bore. */
export function bypassShare(baffles: BaffleReview[]): number {
  const d = byDischarge(baffles);
  const total = d.bore + d.annulus + d.bleed + d.atmosphere;
  return total > 0 ? (d.bleed + d.atmosphere) / total : 0;
}
