import type { CaseSpec } from '../case/spec.js';
import type { BaffleReview } from '../case/pathways.js';

export class SpecError extends Error {}

export type Detail = 'draft' | 'standard' | 'high';

export interface UiSnapshot {
  modelPath: string | null;
  modelName: string | null;
  geometry: { barrelLengthMm: number; chamberLengthMm: number; portRowMm: number; wallMm: number; baffleCount: number; boreMm?: number } | null;
  type: 'integral' | 'reflex' | 'normal';
  cartridge: string | null;
  material: string | null;
  detail: Detail;
  shots: number;
  subdomains: number;
  orientation: 'flat' | 'upright' | 'angled' | 'unsupported';
  insert: string | null;
  brake: string | null;
  brakePlacement: 'in-can' | 'muzzle';
  wallThermal: 'cht' | 'adiabatic';
  baffles: BaffleReview[];
  burst: { shots: number; roundsPerMinute: number; dwellCompression: number; gasDecayTauS: number; ambientC: number };
  reflexBehindMuzzleMm?: number;
  stlPath?: string;
  ends?: { inlet: 'breech' | 'cap'; outlet: 'breech' | 'cap' };
}

export const PRESETS: Record<string, { caliberMm: number; bulletGr: number; chargeGr: number; peakPressureBar: number; kind: 'sub' | 'super' }> = {
  '9x19-sub': { caliberMm: 9.01, bulletGr: 147, chargeGr: 4.1, peakPressureBar: 1400, kind: 'sub' },
  '45acp-sub': { caliberMm: 11.43, bulletGr: 230, chargeGr: 5.0, peakPressureBar: 1200, kind: 'sub' },
  '556-super': { caliberMm: 5.56, bulletGr: 62, chargeGr: 24, peakPressureBar: 3800, kind: 'super' },
  '308-super': { caliberMm: 7.82, bulletGr: 168, chargeGr: 44, peakPressureBar: 4150, kind: 'super' },
};

const Q: Record<Detail, { cpb: number; lvl: number; gap: number; lo: number; clr: number }> = {
  draft: { cpb: 6, lvl: 1, gap: 2, lo: 0.05, clr: 2.0 },
  standard: { cpb: 12, lvl: 2, gap: 2, lo: 0.02, clr: 1.0 },
  high: { cpb: 20, lvl: 3, gap: 1, lo: 0.01, clr: 0.45 },
};

const req = <T>(v: T | null | undefined, m: string): T => {
  if (v === null || v === undefined) throw new SpecError(m);
  return v;
};

export function specFromState(s: UiSnapshot): CaseSpec {
  const g = req(s.geometry, 'no geometry — load a model first');
  const preset = req(s.cartridge ? PRESETS[s.cartridge] : null, 'choose a cartridge');
  const material = req(s.material, 'choose a material');
  const q = Q[s.detail];
  const ends = s.ends ?? { inlet: 'breech' as const, outlet: 'cap' as const };
  if (ends.inlet === ends.outlet) throw new SpecError('the gas cannot enter and leave the same end');
  if (s.type !== 'normal' && g.portRowMm >= g.chamberLengthMm) throw new SpecError('port row sits outside the chamber');

  return {
    id: `case_${Date.now()}`,
    geometry: { ...g, boreMm: preset.caliberMm },
    type: s.type,
    ends,
    ...(s.type === 'reflex' ? { reflexBehindMuzzleMm: s.reflexBehindMuzzleMm ?? 150 } : {}),
    materials: { base: material as any, ...(s.insert ? { insert: s.insert as any } : {}), ...(s.brake ? { brake: s.brake as any } : {}) },
    brakePlacement: s.brakePlacement,
    orientation: s.orientation,
    load: {
      kind: preset.kind, caliberMm: preset.caliberMm, bulletGr: preset.bulletGr, chargeGr: preset.chargeGr,
      peakPressureBar: preset.peakPressureBar, outletPressureBar: 1.013, endTimeMs: 2.5,
    },
    mesh: { annulusCells: q.cpb, maxLevels: q.lvl, cellsBetweenLevels: q.gap, lowerRefineLevel: q.lo, clearanceMm: q.clr },
    baffles: s.baffles,
    burst: { ...s.burst, shots: s.shots },
    wallThermal: s.wallThermal,
    subdomains: s.subdomains,
    ...(s.stlPath ? { stlPath: s.stlPath } : {}),
  };
}
