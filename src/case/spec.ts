import type { BaffleReview } from './pathways.js';
import type { MaterialKey } from './materials.js';

export interface Geometry {
  barrelLengthMm: number;
  chamberLengthMm: number;
  portRowMm: number;
  wallMm: number;
  baffleCount: number;
  boreMm: number;
  /** Radius of the fluid surface, mm. Sizes the background mesh. */
  outerRadiusMm?: number;
  /** Inches per turn. Recorded in the case; the solver does not model spin yet. */
  twistIn?: number;
}

export interface Load {
  kind: 'sub' | 'super';
  caliberMm: number;
  bulletGr: number;
  chargeGr: number;
  peakPressureBar: number;
  outletPressureBar: number;
  endTimeMs: number;
}

export interface MeshPlan {
  annulusCells: number;
  maxLevels: number;
  cellsBetweenLevels: number;
  lowerRefineLevel: number;
  clearanceMm: number;
}

export interface BurstPlan {
  shots: number;
  roundsPerMinute: number;
  dwellCompression: number;
  gasDecayTauS: number;
  ambientC: number;
}

export interface CaseSpec {
  id: string;
  geometry: Geometry;
  type: 'integral' | 'reflex' | 'normal';
  reflexBehindMuzzleMm?: number;
  materials: { base: MaterialKey; insert?: MaterialKey; brake?: MaterialKey };
  brakePlacement: 'in-can' | 'muzzle';
  orientation: 'flat' | 'upright' | 'angled' | 'unsupported';
  load: Load;
  mesh: MeshPlan;
  baffles: BaffleReview[];
  burst: BurstPlan;
  wallThermal: 'cht' | 'adiabatic';
  subdomains: number;
  /** Host path of the fluid surface to copy into the case. */
  stlPath?: string;
  ends?: { inlet: 'breech' | 'cap'; outlet: 'breech' | 'cap' };
}
