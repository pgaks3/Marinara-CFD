import type { BaffleReview, Pathway } from './pathways.js';
import { pathwayStatus, openFraction } from './pathways.js';

export interface VerifyIssue { baffleId: string; severity: 'error' | 'warn'; message: string; }

export function needsReview(baffles: BaffleReview[]): BaffleReview[] {
  return baffles.filter(b => b.confidence !== 'high' || !b.accepted);
}

export function isVerified(baffles: BaffleReview[]): boolean {
  return baffles.length > 0 && baffles.every(b => b.accepted);
}

/**
 * Blocking problems. A sealed baffle silently turns a ported can into a straight
 * pipe, so it is an error, not a warning.
 */
export function reviewIssues(baffles: BaffleReview[], cellMm: number, plateAreaMm2: number): VerifyIssue[] {
  const out: VerifyIssue[] = [];
  for (const b of baffles) {
    if (!b.accepted) { out.push({ baffleId: b.baffleId, severity: 'error', message: 'not confirmed yet' }); continue; }
    if (b.pathways.length === 0) { out.push({ baffleId: b.baffleId, severity: 'error', message: 'no pathways — baffle will be a solid disc' }); continue; }
    for (const p of b.pathways) {
      const s = pathwayStatus(p, cellMm);
      if (s.level === 'error') out.push({ baffleId: b.baffleId, severity: 'error', message: `${p.id}: ${s.message}` });
      else if (s.level === 'warn') out.push({ baffleId: b.baffleId, severity: 'warn', message: `${p.id}: ${s.message}` });
    }
    const open = openFraction(b.pathways, plateAreaMm2);
    if (open < 0.02) out.push({ baffleId: b.baffleId, severity: 'error', message: `only ${(open * 100).toFixed(1)}% of the plate is open` });
  }
  return out;
}

export function applyTreatment(baffles: BaffleReview[], baffleId: string, pathwayId: string, treatment: Pathway['treatment']): BaffleReview[] {
  return baffles.map(b => b.baffleId !== baffleId ? b : {
    ...b, pathways: b.pathways.map(p => (p.id === pathwayId ? { ...p, treatment, confirmed: true } : p)),
  });
}

export function acceptAll(baffles: BaffleReview[]): BaffleReview[] {
  return baffles.map(b => ({ ...b, accepted: true, pathways: b.pathways.map(p => ({ ...p, confirmed: true })) }));
}
