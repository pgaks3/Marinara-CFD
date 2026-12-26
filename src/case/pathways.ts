export type Treatment = 'resolve' | 'porous' | 'lump';

export type PathKind = 'bore' | 'clip' | 'scallop' | 'mousehole' | 'port';

/** Where a path discharges. The designer picks this; the split only expresses it. */
export type Discharge = 'bore' | 'annulus' | 'bleed' | 'atmosphere';

export interface Pathway {
  id: string;
  kind: PathKind;
  /** Measured minimum width, mm. */
  widthMm: number;
  /** Measured area, mm^2. */
  areaMm2: number;
  plateThicknessMm: number;
  treatment: Treatment;
  discharge: Discharge;
  confirmed: boolean;
  /** Set on both halves when a path was split. */
  parentId?: string;
  /** Set when the user merged paths; members are retained for traceability. */
  mergedFrom?: string[];
}

export interface BaffleReview {
  baffleId: string;
  index: number;
  /** Detector confidence in this baffle as a whole. */
  confidence: 'high' | 'medium' | 'low';
  accepted: boolean;
  pathways: Pathway[];
}

export const RESOLVE_CELLS = 2;

/** Share of the plate that is open, for the sealed-disc check. */
export function openFraction(pathways: Pathway[], plateAreaMm2: number): number {
  const open = pathways.filter(p => p.treatment !== 'lump').reduce((s, p) => s + p.areaMm2, 0);
  return plateAreaMm2 > 0 ? open / plateAreaMm2 : 0;
}

export function pathwayStatus(p: Pathway, cellMm: number): { level: 'ok' | 'warn' | 'error'; message: string } {
  if (p.treatment === 'lump') return { level: 'ok', message: 'folded into the annulus, not measured' };
  if (p.treatment === 'porous') {
    return p.widthMm >= RESOLVE_CELLS * cellMm
      ? { level: 'warn', message: 'porous works, but this would resolve' }
      : { level: 'ok', message: 'porous pair with derived resistance' };
  }
  return p.widthMm >= RESOLVE_CELLS * cellMm
    ? { level: 'ok', message: 'resolved as internal faces, tagged for measurement' }
    : { level: 'error', message: `under ${RESOLVE_CELLS} cells — will seal` };
}

/** OpenFOAM word-safe id: no +, no spaces, capped. */
export function sanitise(id: string): string {
  return id.replace(/[^A-Za-z0-9_]/g, '_').slice(0, 60);
}
