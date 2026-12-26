export interface Plenum {
  id: string;
  volumeMm3: number;
  openingCount: number;
  positionMm: number;
}

/** Smallest dimension of an equal-volume cube, as a stand-in for cavity width. */
export function characteristicWidth(volumeMm3: number): number {
  return Math.cbrt(volumeMm3);
}

/**
 * Clearance must put at least three cells across the narrowest dimension.
 * A plenum squeezed to one cell becomes a pressure reservoir with no transport.
 */
export function clearanceFor(p: Plenum, cellsAcross = 3): number {
  return characteristicWidth(p.volumeMm3) / cellsAcross;
}

/** Openings per unit surface: many small holes behave like a screen, not a chamber. */
export function isChamberLike(p: Plenum): boolean {
  return characteristicWidth(p.volumeMm3) > 6 && p.openingCount <= 4;
}
