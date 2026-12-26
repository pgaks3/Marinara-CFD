import type { Pathway } from './pathways.js';

/** Sharp-edged orifice loss coefficient. Higher than 2 for ragged printed cuts. */
export const ORIFICE_K = 2.2;

/**
 * Darcy-Forchheimer coefficients for a thin plate.
 * dP = (1/2) rho u^2 K over thickness t maps to dP/L = D mu u + I (1/2) rho u^2,
 * so the viscous term is negligible and I = K / t. Units: D [1/m^2], I [1/m].
 */
export function coefficients(p: Pathway, k = ORIFICE_K): { D: number; I: number; length: number } {
  if (p.plateThicknessMm <= 0) throw new Error(`pathway ${p.id} has no thickness`);
  const length = p.plateThicknessMm / 1000;
  return { D: 1e5, I: k / length, length };
}

export function describe(p: Pathway): string {
  const { I, length } = coefficients(p);
  return `${p.id}: I=${I.toFixed(0)} 1/m over ${(length * 1000).toFixed(2)} mm (K=${ORIFICE_K})`;
}
